"""Deliveries (migration 0044): one record per invoice stop on a route dispatch, with append-only attempts and events.

Every change goes through the SECURITY DEFINER functions delivery_assign / delivery_record / delivery_review / delivery_dispatch_close / delivery_reminder_ack; this module calls
them, audits, and shapes the read side. Stock: an order-linked invoice never posts stock here (order_fulfil already did); a manual invoice posts only when the admin setting
'delivery.stock_posting' is on (default off), inside delivery_record(), once per attempt line.
"""
import json
from datetime import datetime
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.db import apply_context
from app.core.errors import bad_request, not_found
from app.security.principal import Principal
from app.services.inventory import translate

_HEAD = """
select d.id, d.delivery_number, d.status, d.attempts_used, d.attempt_limit, d.review_required, d.review_note, d.created_at, d.updated_at, d.closed_at, d.delivered_at,
       d.invoice_id, c.invoice_number, c.invoice_source, d.order_id, d.customer_id, c.shop_name, c.owner_name, c.phone, c.address,
       d.dispatch_id, rd.dispatch_number, rd.dispatch_date, d.dispatch_invoice_id, d.vehicle_id, v.registration_number, d.assigned_salesman_id as salesman_id, u.full_name as salesman_name,
       (select coalesce(sum(quantity_pieces), 0)::bigint from delivery_items x where x.delivery_id = d.id) as total_pieces,
       (select coalesce(sum(delivered_quantity_pieces), 0)::bigint from delivery_items x where x.delivery_id = d.id) as delivered_pieces,
       (select coalesce(sum(returned_quantity_pieces), 0)::bigint from delivery_items x where x.delivery_id = d.id) as returned_pieces,
       (select coalesce(sum(x.quantity_pieces / cs.piece_quantity), 0)::bigint from delivery_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.delivery_id = d.id) as total_cases,
       (select coalesce(sum(case when cs.piece_quantity is null then x.quantity_pieces else x.quantity_pieces % cs.piece_quantity end), 0)::bigint from delivery_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.delivery_id = d.id) as total_loose_pieces,
       (select coalesce(sum(x.delivered_quantity_pieces / cs.piece_quantity), 0)::bigint from delivery_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.delivery_id = d.id) as delivered_cases,
       (select coalesce(sum(case when cs.piece_quantity is null then x.delivered_quantity_pieces else x.delivered_quantity_pieces % cs.piece_quantity end), 0)::bigint from delivery_items x left join product_packaging_options cs on cs.product_id = x.product_id and cs.unit_code = 'CASE' and cs.active where x.delivery_id = d.id) as delivered_loose_pieces,
       (select coalesce(sum(closed_undelivered_pieces), 0)::bigint from delivery_items x where x.delivery_id = d.id) as closed_undelivered_pieces, d.closure_kind, d.previous_delivery_id, (select p.delivery_number from deliveries p where p.id = d.previous_delivery_id) as previous_delivery_number,
       (select n.id from deliveries n where n.previous_delivery_id = d.id order by n.created_at desc limit 1) as next_delivery_id,
       (select r.status from delivery_reminders r where r.delivery_id = d.id and r.status <> 'STOPPED' order by r.sequence desc limit 1) as reminder_status,
       (select max(r.sequence) from delivery_reminders r where r.delivery_id = d.id and r.status <> 'STOPPED') as reminder_count,
       (select i.invoice_date from invoices i where i.id = d.invoice_id) as invoice_date,
       (select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = d.invoice_id) as invoice_total,
       (select m.paid_total from delivery_bill_money(d.invoice_id) m) as paid_total,
       (select m.pending_total from delivery_bill_money(d.invoice_id) m) as pending_total
from deliveries d join lateral delivery_context(d.id) c on true left join route_dispatches rd on rd.id = d.dispatch_id
left join vehicles v on v.id = d.vehicle_id left join users u on u.id = d.assigned_salesman_id
"""
_STAGES = {
    "active": "d.closed_at is null and not d.review_required",
    "review": "d.review_required and d.closed_at is null",
    "delivered": "d.status in ('DELIVERED','PARTIALLY_DELIVERED') and d.closed_at is not null",
    "closed": "d.closed_at is not null",
}


def _shape(r) -> dict:
    d = dict(r)
    d["outstanding_pieces"] = int(d["total_pieces"]) - int(d["delivered_pieces"]) - int(d["returned_pieces"]) - int(d["closed_undelivered_pieces"])
    total, paid, pend = d.get("invoice_total"), d.get("paid_total"), d.get("pending_total")
    d["payment_status"] = None if total is None else ("PAID" if (paid or 0) >= total else ("PARTIALLY_PAID" if (paid or 0) > 0 else "UNPAID"))
    d["collected_pending"] = pend if total is not None else None      # reported by the salesman, not yet verified: never subtracted from anything
    return d


def _scope(principal: Principal, where: list[str], p: dict) -> None:
    if principal.role == "SALESMAN":                       # RLS repeats this; the explicit filter keeps counts and lists honest
        where.append("d.assigned_salesman_id = :me"); p["me"] = principal.user_id
    elif not principal.is_staff:
        where.append("false")


def list_deliveries(db: Session, principal: Principal, *, stage: str | None, status: str | None, salesman_id: UUID | None, search: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    _scope(principal, where, p)
    if stage:
        where.append(_STAGES[stage])
    if status:
        where.append("d.status = :st"); p["st"] = status
    if salesman_id and principal.is_staff:
        where.append("d.assigned_salesman_id = :sm"); p["sm"] = salesman_id
    if search and search.strip():
        where.append("(d.delivery_number ilike :q or c.invoice_number ilike :q or c.shop_name ilike :q or rd.dispatch_number ilike :q)"); p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text(f"select count(*) from deliveries d join lateral delivery_context(d.id) c on true left join route_dispatches rd on rd.id = d.dispatch_id{w}"), p).scalar_one()
    rows = [_shape(r) for r in db.execute(text(f"{_HEAD}{w} order by d.closed_at is not null, d.created_at desc limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def counts(db: Session, principal: Principal) -> dict:
    where, p = ["true"], {}
    _scope(principal, where, p)
    w = " and ".join(where)
    row = db.execute(text(f"""select count(*) filter (where d.closed_at is null and not d.review_required) as active, count(*) filter (where d.review_required and d.closed_at is null) as review,
              count(*) filter (where d.status in ('DELIVERED','PARTIALLY_DELIVERED') and d.closed_at is not null) as delivered, count(*) as total,
              count(*) filter (where d.closed_at is null and exists (select 1 from delivery_reminders r where r.delivery_id = d.id and r.status = 'SENT')) as reminders_open
            from deliveries d where {w}"""), p).mappings().one()
    return dict(row)


def get_delivery(db: Session, principal: Principal, delivery_id: UUID) -> dict:
    head = db.execute(text(f"{_HEAD} where d.id = :i"), {"i": delivery_id}).mappings().first()
    if not head or (principal.role == "SALESMAN" and head["salesman_id"] != principal.user_id) or (not principal.is_staff and principal.role != "SALESMAN"):
        raise not_found("Delivery")
    out = _shape(head)
    out["items"] = [dict(r) | {"outstanding_pieces": int(r["quantity_pieces"]) - int(r["delivered_quantity_pieces"]) - int(r["returned_quantity_pieces"]) - int(r["closed_undelivered_quantity_pieces"])} for r in db.execute(text(
        """select di.id, di.product_id, coalesce(p.name, '') as name, p.product_code as code, di.quantity_pieces, di.delivered_quantity_pieces, di.returned_quantity_pieces, di.closed_undelivered_pieces as closed_undelivered_quantity_pieces,
                  delivery_item_deliverable(di.id)::bigint as deliverable_pieces, coalesce(ii.pieces_per_case, (select cs.piece_quantity from product_packaging_options cs where cs.product_id = di.product_id and cs.unit_code = 'CASE' and cs.active)) as pieces_per_case, ii.unit_price, ii.line_total, ii.discount
           from delivery_items di join products p on p.id = di.product_id left join invoice_items ii on ii.id = di.invoice_item_id where di.delivery_id = :i order by ii.line_no nulls last, di.id"""),
        {"i": delivery_id}).mappings()]
    # an order-linked delivery can only hand over what the office fulfilled; the screens show this instead of letting the salesman hit a refusal
    out["order_status"] = db.execute(text("select status from orders where id = :o"), {"o": out["order_id"]}).scalar() if out.get("order_id") and principal.is_staff else None
    out["fulfilment_blocked"] = bool(out.get("order_id")) and out["outstanding_pieces"] > 0 and sum(int(i["deliverable_pieces"] or 0) for i in out["items"]) == 0
    attempts = [dict(r) for r in db.execute(text("""select a.id, a.attempt_no, a.outcome, a.reason, a.recorded_at, a.dispatch_id, rd.dispatch_number, u.full_name as recorded_by_name
            from delivery_attempts a join users u on u.id = a.recorded_by left join route_dispatches rd on rd.id = a.dispatch_id where a.delivery_id = :i order by a.attempt_no"""), {"i": delivery_id}).mappings()]
    lines = db.execute(text("""select ai.attempt_id, ai.delivery_item_id as item_id, ai.delivered_pieces, ai.returned_pieces, ai.stock_posted from delivery_attempt_items ai
            join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :i order by ai.id"""), {"i": delivery_id}).mappings().all()
    for a in attempts:
        a["lines"] = [dict(x) for x in lines if x["attempt_id"] == a["id"]]
        for x in a["lines"]:
            x.pop("attempt_id", None)
    out["attempts"] = attempts
    out["collection"] = _collection(db, out, principal)
    out["events"] = [dict(r) for r in db.execute(text("""select e.event, e.from_status, e.to_status, e.note, e.created_at, u.full_name as by_name from delivery_events e
            left join users u on u.id = e.actor_id where e.delivery_id = :i order by e.created_at, e.id"""), {"i": delivery_id}).mappings()]
    out["reminders"] = [dict(r) for r in db.execute(text("""select r.sequence, r.reminder_type, r.status, r.sent_at, r.acknowledged_at, u.full_name as acknowledged_by_name from delivery_reminders r
            left join users u on u.id = r.acknowledged_by where r.delivery_id = :i order by r.sequence"""), {"i": delivery_id}).mappings()] if principal.is_staff else []
    return out


def _collection(db: Session, d: dict, principal: Principal) -> dict | None:
    """Money side of a delivery, read from the existing ledger views (nothing is stored on the delivery): the invoice's confirmed and pending money, each collection, and what the customer
    still owes. A pending collection is shown but never subtracted: only the office's verification reduces the balance."""
    if not d.get("invoice_id"):
        return None
    inv = db.execute(text("""select v.grand_total, s.paid_total, s.pending_on_invoice from invoices i join invoice_versions v on v.id = i.current_version_id
            join v_invoice_payment_summary s on s.invoice_id = i.id where i.id = :i"""), {"i": d["invoice_id"]}).mappings().first()
    if not inv:
        return None
    pays = [dict(r) for r in db.execute(text("""select p.id, p.payment_reference, p.payment_method::text as method, p.amount, p.status, p.transaction_reference as reference, p.submitted_at, p.verified_at,
            u.full_name as collected_by_name, p.received_at as recorded_at from payments p join users u on u.id = p.received_by where p.context_invoice_id = :i order by p.received_at, p.id"""), {"i": d["invoice_id"]}).mappings()]
    owed = db.execute(text("""select coalesce(sum(greatest(v.grand_total - s.paid_total, 0)), 0)::numeric(14,2) from invoices i join invoice_versions v on v.id = i.current_version_id
            join v_invoice_payment_summary s on s.invoice_id = i.id where i.customer_id = :c and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED')"""), {"c": d["customer_id"]}).scalar()
    total, paid = inv["grand_total"], inv["paid_total"]
    return {"invoice_total": total, "paid_total": paid, "pending_total": inv["pending_on_invoice"], "invoice_remaining": max(total - paid, 0),
            "payment_status": "PAID" if paid >= total else ("PARTIALLY_PAID" if paid > 0 else "UNPAID"), "customer_outstanding": owed, "payments": pays, **_position(db, d, principal)}


def _position(db: Session, d: dict, principal: Principal) -> dict:
    """This bill / older bills / money waiting for the office / credit. Staff and the shop's salesman only."""
    if not (principal.is_staff or (principal.role == "SALESMAN" and db.execute(text("select app_salesman_has_customer(:c)"), {"c": d["customer_id"]}).scalar())):
        return {}
    pos = db.execute(text("select collection_position(:i)"), {"i": d["invoice_id"]}).scalar()
    return {"position": {"this_bill_due": f"{pos['thisBillDue']:.2f}", "older_due": f"{pos['olderDue']:.2f}", "awaiting_office": f"{pos['awaitingOffice']:.2f}", "credit": f"{pos['credit']:.2f}"}} if pos else {}


def _fail(db: Session, e: DBAPIError):
    db.rollback()
    raise translate(e) from e


def record(db: Session, principal: Principal, delivery_id: UUID, body, key: str | None) -> dict:
    if not key:
        raise bad_request("IDEMPOTENCY_KEY_REQUIRED", "Send an Idempotency-Key header so a retry cannot record the attempt twice")
    lines = json.dumps([{"itemId": str(x.item_id), "delivered": x.delivered, "returned": x.returned} for x in body.lines])
    try:
        aid = db.execute(text("select delivery_record(:d, :k, :o, :r, cast(:l as jsonb))"), {"d": delivery_id, "k": key, "o": body.outcome, "r": body.reason, "l": lines}).scalar()
        audit(db, actor_id=principal.user_id, action="delivery.record", entity_type="delivery", entity_id=delivery_id, detail={"outcome": body.outcome, "attempt": str(aid), "reason": body.reason})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return get_delivery(db, principal, delivery_id)


def complete(db: Session, principal: Principal, delivery_id: UUID, body, key: str | None) -> dict:
    """Delivered Successfully + money collected, in one database transaction (delivery_complete_with_collection, migration 0056). The salesman is the signed-in person, never a value from the client."""
    if not key:
        raise bad_request("IDEMPOTENCY_KEY_REQUIRED", "Send an Idempotency-Key header so a retry cannot record the delivery or the money twice")
    try:
        r = db.execute(text("select delivery_complete_with_collection(:d, :k, :a, :m, :r)"), {"d": delivery_id, "k": key, "a": body.amount, "m": body.method, "r": body.reference}).scalar()
        if not r.get("replay"):
            audit(db, actor_id=principal.user_id, action="delivery.complete", entity_type="delivery", entity_id=delivery_id,
                  detail={"attempt": str(r["attemptId"]), "payment": r.get("paymentId") and str(r["paymentId"]), "amount": str(body.amount), "method": body.method})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return get_delivery(db, principal, delivery_id)


def review(db: Session, principal: Principal, delivery_id: UUID, body) -> dict:
    try:
        db.execute(text("select delivery_review(:d, :x, :n)"), {"d": delivery_id, "x": body.decision, "n": body.note})
        audit(db, actor_id=principal.user_id, action="delivery.review", entity_type="delivery", entity_id=delivery_id, detail={"decision": body.decision, "note": body.note})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return get_delivery(db, principal, delivery_id)


def acknowledge(db: Session, principal: Principal, delivery_id: UUID) -> dict:
    try:
        db.execute(text("select delivery_reminder_ack(:d)"), {"d": delivery_id})
        audit(db, actor_id=principal.user_id, action="delivery.reminder_ack", entity_type="delivery", entity_id=delivery_id, detail={})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return get_delivery(db, principal, delivery_id)


def run_reminders(db: Session, principal: Principal, now: datetime | None = None) -> dict:
    """Creates the reminders due now (idempotent): delivery reminders and reminders for confirmed orders not yet dispatched. Called by the scheduler and by the 'run now' button."""
    try:
        made = db.execute(text("select delivery_reminders_run(coalesce(cast(:n as timestamptz), now()))"), {"n": now}).scalar() or 0
        made_orders = db.execute(text("select order_reminders_run(coalesce(cast(:n as timestamptz), now()))"), {"n": now}).scalar() or 0
        audit(db, actor_id=principal.user_id, action="delivery.reminders_run", entity_type="delivery", entity_id=None, detail={"created": made + made_orders, "deliveries": made, "orders": made_orders})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return {"created": made + made_orders, "deliveries": made, "orders": made_orders}


def run_scheduled(db: Session, now: datetime | None = None) -> dict:
    """The scheduler's entry point: same idempotent generators as the manual button, with no signed-in person. Safe to repeat, retry or run twice at once
    (each generator takes a database lock and skips if another run holds it). An audit row is written only when something was created, so a 30-minute schedule adds no noise."""
    apply_context(db, worker=True)        # the database's own "background worker" identity: it may write the audit row, and nothing else changes
    try:
        made = db.execute(text("select delivery_reminders_run(coalesce(cast(:n as timestamptz), now()))"), {"n": now}).scalar() or 0
        made_orders = db.execute(text("select order_reminders_run(coalesce(cast(:n as timestamptz), now()))"), {"n": now}).scalar() or 0
        if made + made_orders:
            audit(db, actor_id=None, action="delivery.reminders_scheduled_run", entity_type="delivery", entity_id=None, detail={"created": made + made_orders, "deliveries": made, "orders": made_orders})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return {"created": made + made_orders, "deliveries": made, "orders": made_orders}


def list_order_reminders(db: Session, principal: Principal) -> dict:
    """Confirmed orders that are still waiting for a dispatch and have an open reminder (staff only)."""
    if not principal.is_staff:
        raise not_found("Order reminders")
    rows = [dict(r) for r in db.execute(text("""
        select o.id as order_id, o.order_number, o.status as order_status, o.created_at as order_date, c.shop_name, r.sequence, r.status, r.sent_at, r.acknowledged_at
        from order_reminders r join orders o on o.id = r.order_id join customers c on c.id = o.customer_id
        where r.status in ('SENT','ACKNOWLEDGED') and r.sequence = (select max(x.sequence) from order_reminders x where x.order_id = r.order_id and x.status <> 'STOPPED')
          and order_awaits_dispatch(o.id) order by o.created_at""")).mappings()]
    return {"items": rows, "total": len(rows)}


def acknowledge_order(db: Session, principal: Principal, order_id: UUID) -> dict:
    try:
        db.execute(text("select order_reminder_ack(:o)"), {"o": order_id})
        audit(db, actor_id=principal.user_id, action="order.reminder_ack", entity_type="order", entity_id=order_id, detail={})
        db.commit()
    except DBAPIError as e:
        _fail(db, e)
    return list_order_reminders(db, principal)
