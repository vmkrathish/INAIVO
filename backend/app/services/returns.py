"""Customer returns and daily vehicle closing (Phase 2). Posting to the ledger happens only inside return_resolve / closing_review (migration 0013)."""
import logging
from uuid import UUID
import json

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.notifications import events
from app.core.errors import bad_request, conflict, forbidden, not_found
from app.security.principal import Principal
from app.services.inventory import _next, translate, with_case_size
from app.services.orders import _customer_id, _vehicle_location

# ---- returns --------------------------------------------------------------------------------------------------------------------------------------------

_ELIGIBLE_SQL = """
select i.product_id, max(i.product_name_snapshot) as product_name, max(i.product_code_snapshot) as product_code,
       sum(i.fulfilled_pieces)::bigint as delivered_pieces,
       coalesce((select sum(case when r.status = 'REQUESTED' then ri.quantity_pieces else ri.approved_quantity_pieces end) from returns r join return_items ri on ri.return_id = r.id
                  where r.order_id = :o and r.status <> 'REJECTED' and ri.product_id = i.product_id), 0)::bigint as returned_pieces,
       coalesce(return_unit_value(:o, i.product_id), sum(i.line_total) / nullif(sum(i.quantity_pieces), 0))::numeric(14,4) as unit_value
from order_items i where i.order_id = :o group by i.product_id having sum(i.fulfilled_pieces) > 0 order by 2
"""


def eligible_items(db: Session, order_id: UUID) -> list[dict]:
    o = db.execute(text("select status from orders where id = :o"), {"o": order_id}).first()
    if o is None:
        raise not_found("Order")
    rows = [dict(r) for r in db.execute(text(_ELIGIBLE_SQL), {"o": order_id}).mappings()]
    for r in rows:
        r["eligible_pieces"] = max(int(r["delivered_pieces"]) - int(r["returned_pieces"]), 0)
    return with_case_size(db, rows)


def create_return(db: Session, principal: Principal, req) -> dict:
    cid = _customer_id(db, principal)
    order = db.execute(text("select customer_id, status from orders where id = :o"), {"o": req.order_id}).first()
    if order is None or order[0] != cid:
        raise not_found("Order")
    if order[1] not in ("DELIVERED", "PARTIALLY_DELIVERED"):
        raise conflict("NOT_DELIVERED", "Only delivered goods can be returned")
    elig = {r["product_id"]: r for r in eligible_items(db, req.order_id)}
    for it in req.items:
        e = elig.get(it.product_id)
        if e is None:
            raise bad_request("NOT_ON_ORDER", "One of the products was not delivered on this order")
        if it.quantity_pieces > e["eligible_pieces"]:
            raise conflict("RETURN_EXCEEDS_DELIVERED", f"You can return at most {e['eligible_pieces']} pieces of {e['product_name']}")
    if req.evidence_file_id and db.execute(text("select 1 from file_assets where id = :f and owner_user_id = :u"), {"f": req.evidence_file_id, "u": principal.user_id}).first() is None:
        raise bad_request("EVIDENCE_NOT_FOUND", "The photo you attached could not be found")
    try:
        rid = db.execute(text("""insert into returns (return_number, customer_id, status, reason, order_id, evidence_file_id) values (:n, :c, 'REQUESTED', :r, :o, :f) returning id"""),
                         {"n": _next(db, "doc_return_seq", "RET"), "c": cid, "r": req.reason.strip(), "o": req.order_id, "f": req.evidence_file_id}).scalar_one()
        for it in req.items:
            db.execute(text("insert into return_items (return_id, product_id, quantity_pieces, unit_value) values (:r, :p, :q, :v)"),
                       {"r": rid, "p": it.product_id, "q": it.quantity_pieces, "v": elig[it.product_id]["unit_value"]})
        audit(db, actor_id=principal.user_id, action="return.requested", entity_type="return", entity_id=rid, detail={"order_id": str(req.order_id), "lines": len(req.items)})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    events.return_asked(db, principal.user_id, rid)
    return get_return(db, principal, rid)


_RET_SQL = """
select r.id, r.return_number, r.status, r.requested_at, r.reason, r.order_id, o.order_number, r.customer_id, c.shop_name, r.review_note, r.reviewed_at, r.completed_at, ru.full_name as reviewed_by_name,
       r.evidence_file_id, r.inspector_id, iu.full_name as inspector_name, r.assigned_at, r.inspection_result, r.inspection_note, r.inspected_at,
       (select count(*) from return_items i where i.return_id = r.id) as line_count,
       (select coalesce(sum(i.quantity_pieces), 0)::bigint from return_items i where i.return_id = r.id) as pieces,
       (select count(*) from return_item_outcomes x join return_items i on i.id = x.return_item_id where i.return_id = r.id and x.outcome = 'PENDING_INSPECTION') as pending_inspection
from returns r left join orders o on o.id = r.order_id left join customers c on c.id = r.customer_id left join users ru on ru.id = r.reviewed_by left join users iu on iu.id = r.inspector_id
"""


def list_returns(db: Session, *, status: str | None, search: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("r.status = :st")
        p["st"] = status
    if search and search.strip():
        where.append("(r.return_number ilike :q or c.shop_name ilike :q or o.order_number ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from returns r left join orders o on o.id = r.order_id left join customers c on c.id = r.customer_id" + w), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(_RET_SQL + w + " order by r.requested_at desc limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def get_return(db: Session, principal: Principal, return_id: UUID) -> dict:
    head = db.execute(text(_RET_SQL + " where r.id = :i"), {"i": return_id}).mappings().first()
    if head is None:
        raise not_found("Return")
    items = [dict(r) for r in db.execute(text("""
        select i.id, i.product_id, p.product_code, p.name as product_name, i.quantity_pieces, i.approved_quantity_pieces, i.unit_value, i.approved_value,
               x.outcome, x.posted_at, l.name as location, x.note
        from return_items i join products p on p.id = i.product_id left join return_item_outcomes x on x.return_item_id = i.id left join stock_locations l on l.id = x.stock_location_id
        where i.return_id = :i order by p.name"""), {"i": return_id}).mappings()]
    with_case_size(db, items)
    head = dict(head)
    if not principal.is_staff:
        for it in items:
            it.pop("location", None)
        for k in ("inspector_id", "inspector_name", "assigned_at", "inspection_result", "inspection_note", "inspected_at"):
            head.pop(k, None)
    return {**head, "items": items}


def resolve_return(db: Session, principal: Principal, return_id: UUID, req) -> dict:
    decisions = [{"itemId": str(d.item_id), "outcome": d.outcome, "approvedPieces": d.approved_pieces} for d in req.decisions]
    try:
        db.execute(text("select return_resolve(:r, cast(:d as jsonb), :l, :n)"), {"r": return_id, "d": json.dumps(decisions), "l": req.location_id, "n": (req.note or "").strip() or None})
        audit(db, actor_id=principal.user_id, action="return.resolved", entity_type="return", entity_id=return_id, detail={"outcomes": [d["outcome"] for d in decisions]})
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    events.return_decided(db, principal.user_id, return_id)
    return get_return(db, principal, return_id)


# ---- inspection: staff assign a return; the assigned person sees only their own and replies on it -------------------------------------------------------------

def _run(db: Session, sql: str, params: dict) -> None:
    try:
        db.execute(text(sql), params)
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e


def inspectors(db: Session) -> list[dict]:
    return db.execute(text("select return_inspectors()")).scalar_one()


def assign_return(db: Session, principal: Principal, return_id: UUID, req) -> dict:
    _run(db, "select return_assign(:r, :u, :n)", {"r": return_id, "u": req.user_id, "n": (req.note or "").strip() or None})
    audit(db, actor_id=principal.user_id, action="return.assigned", entity_type="return", entity_id=return_id, detail={"user_id": str(req.user_id)})
    db.commit()
    events.return_assigned(db, principal.user_id, return_id, req.user_id)
    events.return_decided(db, principal.user_id, return_id)
    return get_return(db, principal, return_id)


def assigned_returns(db: Session, return_id: UUID | None = None) -> list[dict]:
    rows = db.execute(text("select return_inspection_list(:r)"), {"r": return_id}).scalar_one()
    for r in rows:
        items = [{**i, "product_id": UUID(i["product_id"])} for i in r["items"] or []]
        with_case_size(db, items)
        r["items"] = items
    return rows


def assigned_return(db: Session, return_id: UUID) -> dict:
    rows = assigned_returns(db, return_id)
    if not rows:
        raise not_found("Return")
    return rows[0]


def inspect_return(db: Session, principal: Principal, return_id: UUID, req) -> dict:
    _run(db, "select return_inspect(:r, :x, :n)", {"r": return_id, "x": req.result, "n": req.note.strip()})
    audit(db, actor_id=principal.user_id, action="return.inspected", entity_type="return", entity_id=return_id, detail={"result": req.result})
    db.commit()
    events.return_inspected(db, principal.user_id, return_id)
    return assigned_return(db, return_id)


# ---- daily vehicle closing ------------------------------------------------------------------------------------------------------------------------------------

def closing_preview(db: Session, principal: Principal, vehicle_id: UUID | None = None) -> dict:
    """What to count. Expected quantities are deliberately NOT shown before the count is submitted."""
    loc = _vehicle_location(db, vehicle_id)
    if loc is None and vehicle_id is not None:
        raise forbidden("That vehicle is not assigned to you")
    if loc is None:
        return {"vehicle": None, "products": [], "today": None}
    v = db.execute(text("select ve.id, ve.vehicle_name, ve.registration_number from vehicles ve join stock_locations sl on sl.vehicle_id = ve.id where sl.id = :l"), {"l": loc}).mappings().first()
    tz = db.execute(text("select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata')")).scalar()
    products = [dict(r) for r in db.execute(text("""
        select p.id as product_id, p.product_code, p.name as product_name, cs.piece_quantity as pieces_per_case from stock_movements m join products p on p.id = m.product_id
        left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active
        where m.stock_location_id = :l group by p.id, p.product_code, p.name, cs.piece_quantity having sum(m.quantity_delta_pieces) <> 0 order by p.name"""), {"l": loc}).mappings()]
    today = db.execute(text("select id, closing_number, status from vehicle_closings where vehicle_id = :v and closing_date = (now() at time zone :tz)::date and status <> 'REJECTED'"),
                       {"v": v["id"], "tz": tz}).mappings().first()
    return {"vehicle": dict(v), "products": products, "today": dict(today) if today else None}


def submit_closing(db: Session, principal: Principal, req) -> dict:
    loc = _vehicle_location(db, req.vehicle_id)
    if loc is None and req.vehicle_id and _vehicle_location(db):
        raise forbidden("That vehicle is not assigned to you")
    if loc is None:
        raise conflict("NO_VEHICLE", "You have no active vehicle assigned")
    vid = db.execute(text("select vehicle_id from stock_locations where id = :l"), {"l": loc}).scalar_one()
    if req.vehicle_id and req.vehicle_id != vid:
        raise forbidden("That vehicle is not assigned to you")
    lines = [{"productId": str(line.product_id), "actualPieces": line.actual_pieces} for line in req.lines]
    try:
        cid = db.execute(text("select closing_submit(:v, cast(:l as jsonb), :n, :num)"), {"v": vid, "l": json.dumps(lines), "n": req.notes, "num": _next(db, "seq_closing", "CLS")}).scalar_one()
        audit(db, actor_id=principal.user_id, action="closing.submitted", entity_type="vehicle_closing", entity_id=cid, detail={"lines": len(lines)})
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise conflict("ALREADY_SUBMITTED", "Today's closing for this vehicle has already been submitted") from e
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_closing(db, cid)


logger = logging.getLogger("inaivo.closing")

_CLOSING_SQL = """
select c.id, c.closing_number, c.closing_date, c.status, c.submitted_at, c.reviewed_at, c.review_note, c.notes, c.vehicle_id, ve.vehicle_name, ve.registration_number, c.salesman_id, u.full_name as salesman_name,
       rv.full_name as reviewed_by_name,
       (select count(*) from vehicle_closing_items i where i.closing_id = c.id) as line_count,
       (select count(*) from vehicle_closing_items i where i.closing_id = c.id and i.variance_pieces <> 0) as variance_lines,
       (select coalesce(sum(abs(i.variance_pieces)), 0)::bigint from vehicle_closing_items i where i.closing_id = c.id) as variance_pieces,
       (select count(*) from vehicle_closing_items i join stock_adjustments a on a.id = i.adjustment_id where i.closing_id = c.id and a.status = 'PENDING') as pending_adjustments
from vehicle_closings c join vehicles ve on ve.id = c.vehicle_id join users u on u.id = c.salesman_id left join users rv on rv.id = c.reviewed_by
"""


def _state(r: dict) -> dict:
    # CLOSED = reviewed and no adjustment is still waiting for the administrator; the stock only moves when that approval happens
    r["stage"] = ("AWAITING_REVIEW" if r["status"] == "SUBMITTED" else "SENT_BACK" if r["status"] == "REJECTED"
                  else "AWAITING_ADMIN" if r["pending_adjustments"] else "CLOSED")
    return r


def list_closings(db: Session, *, status: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("c.status = :st")
        p["st"] = status
    w = " where " + " and ".join(where)
    total = db.execute(text("select count(*) from vehicle_closings c" + w), p).scalar_one()
    rows = [_state(dict(r)) for r in db.execute(text(_CLOSING_SQL + w + " order by c.closing_date desc, c.submitted_at desc limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def get_closing(db: Session, closing_id: UUID) -> dict:
    head = db.execute(text(_CLOSING_SQL + " where c.id = :i"), {"i": closing_id}).mappings().first()
    if head is None:
        raise not_found("Closing")
    items = [dict(r) for r in db.execute(text("""
        select i.id, i.product_id, p.product_code, p.name as product_name, i.expected_pieces, i.actual_pieces, i.variance_pieces, a.adjustment_number, a.status as adjustment_status, a.kind as adjustment_kind
        from vehicle_closing_items i join products p on p.id = i.product_id left join stock_adjustments a on a.id = i.adjustment_id where i.closing_id = :i order by p.name"""), {"i": closing_id}).mappings()]
    with_case_size(db, items)
    paid = _day_money(db, closing_id)
    total = lambda method: f"{sum((r['amount'] for r in paid if r['method'] == method), 0):.2f}"
    cash, upi = total("CASH"), total("UPI")
    for r in paid:
        r["amount"] = f"{r['amount']:.2f}"
        r["extra_older"], r["extra_wallet"] = f"{r['extra_older'] or 0:.2f}", f"{r['extra_wallet'] or 0:.2f}"
    return {**_state(dict(head)), "items": items, "money": {"cash": cash, "upi": upi, "payments": paid}}


def review_closing(db: Session, principal: Principal, closing_id: UUID, approve: bool, note: str | None) -> dict:
    try:
        db.execute(text("select closing_review(:c, :a, :n)"), {"c": closing_id, "a": approve, "n": (note or "").strip() or None})
        audit(db, actor_id=principal.user_id, action="closing.reviewed" if approve else "closing.sent_back", entity_type="vehicle_closing", entity_id=closing_id, detail={"note": note})
        if approve:
            _confirm_day_cash(db, principal, closing_id)
        db.commit()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    return get_closing(db, closing_id)


def _day_money(db: Session, closing_id: UUID) -> list[dict]:
    """The money the salesman of this closing took that day: his own collections and the line sales of the vehicle."""
    line = ""
    if db.execute(text("select to_regclass('public.line_sales') is not null")).scalar_one():
        line = """ or p.id in (select s.payment_id from line_sales s where s.vehicle_id = c.vehicle_id and (s.created_at at time zone 'Asia/Kolkata')::date = c.closing_date and s.cancelled_at is null)"""
    return [dict(r) for r in db.execute(text(f"""
        select p.id, cu.shop_name, i.invoice_number, p.payment_method::text as method, p.amount, p.status, p.transaction_reference as reference, p.submitted_at is not null as submitted,
               x.older as extra_older, x.wallet as extra_wallet
        from vehicle_closings c
        join payments p on p.status in ('PENDING', 'CONFIRMED') and p.payment_method::text <> 'RETURN_CREDIT' and (p.received_at at time zone 'Asia/Kolkata')::date = c.closing_date
                       and (p.received_by = c.salesman_id{line})
        join customers cu on cu.id = p.customer_id left join invoices i on i.id = p.context_invoice_id left join lateral payment_extra(p.id) x on true
        where c.id = :i order by p.received_at, p.id"""), {"i": closing_id}).mappings()]


def _confirm_day_cash(db: Session, principal: Principal, closing_id: UUID) -> None:
    """Cash needs no separate office check: the office counts the day's total and accepting the closing receives it.
    A payment that cannot be confirmed (for example the shop owes less by now) stays waiting and does not stop the closing. UPI is never touched."""
    for pay in [r["id"] for r in _day_money(db, closing_id) if r["method"] == "CASH" and r["status"] == "PENDING" and r["submitted"]]:
        try:
            with db.begin_nested():
                db.execute(text("select payment_verify(:p)"), {"p": pay})
                audit(db, actor_id=principal.user_id, action="payment.verified", entity_type="payment", entity_id=pay, detail={"by": "closing", "closing_id": str(closing_id)})
        except DBAPIError:
            logger.warning("cash %s not confirmed with closing %s", pay, closing_id)
