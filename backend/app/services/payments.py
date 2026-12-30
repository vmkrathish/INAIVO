"""Payments workflow (migration 0043).

Money states: PENDING (a salesman's collection; NEVER reduces what a customer owes) -> CONFIRMED (verified by the office, allocated FIFO) -> REVERSED (admin only, history kept),
or PENDING -> REJECTED. All rules live in the SECURITY DEFINER functions payment_*; this module calls them, audits, and shapes the read side. Balances are never computed here:
every sum of money received comes from the view v_invoice_payment_summary.
"""
from decimal import Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core.errors import not_found
from app.security.principal import Principal
from app.services.inventory import translate

_HEAD = """
select p.id, p.payment_reference, p.status, p.payment_method as method, p.amount, p.transaction_reference as reference, p.received_at, p.submitted_at,
       p.customer_id, c.shop_name, c.owner_name, p.context_invoice_id as invoice_id, i.invoice_number,
       p.received_by as collector_id, ru.full_name as collector_name, ru.role as collector_role,
       p.verified_by as verifier_id, vu.full_name as verifier_name, p.verified_at,
       p.rejected_at, rju.full_name as rejected_by_name, p.review_note, p.flag_reason, p.flagged_at,
       p.reversed_at, rvu.full_name as reversed_by_name,
       (select r.id from payment_reversals r where r.payment_id = p.id and r.status = 'REQUESTED') as open_reversal_id,
       (select r.reason from payment_reversals r where r.payment_id = p.id and r.status = 'REQUESTED') as open_reversal_reason,
       case when p.status = 'PENDING' and p.submitted_at is not null then 'AWAITING_VERIFICATION'
            when p.status = 'PENDING' and p.flag_reason is not null then 'FLAGGED'
            when p.status = 'PENDING' then 'NOT_SUBMITTED' else p.status end as stage
from payments p join customers c on c.id = p.customer_id left join invoices i on i.id = p.context_invoice_id
left join users ru on ru.id = p.received_by left join users vu on vu.id = p.verified_by left join users rju on rju.id = p.rejected_by left join users rvu on rvu.id = p.reversed_by
"""

_STAFF_ONLY = ("collector_id", "collector_name", "collector_role", "verifier_id", "verifier_name", "verified_at", "rejected_at", "rejected_by_name", "review_note", "flag_reason",
               "flagged_at", "reversed_at", "reversed_by_name", "open_reversal_id", "open_reversal_reason", "submitted_at")


_MODE_WORDS = {"CASH": "Cash", "UPI": "UPI", "BANK_TRANSFER": "Bank", "OTHER": "Other", "RETURN_CREDIT": "Return credit"}


def modes_of(db: Session, invoice_ids: list) -> dict:
    """How money came in for each invoice, in words ("Cash + UPI"): confirmed amounts and collections still waiting. No entry = nothing paid yet."""
    if not invoice_ids:
        return {}
    found: dict = {}
    for inv, method in db.execute(text("""select a.invoice_id, p.payment_method::text from payment_allocations a join payments p on p.id = a.payment_id
                                           where p.status = 'CONFIRMED' and a.invoice_id = any(:ids)
                                          union select p.context_invoice_id, p.payment_method::text from payments p where p.status = 'PENDING' and p.context_invoice_id = any(:ids)
                                          order by 2"""), {"ids": list(invoice_ids)}).all():
        found.setdefault(inv, []).append(_MODE_WORDS.get(method, method))
    return {k: " + ".join(v) for k, v in found.items()}


def _shape(row: dict, principal: Principal) -> dict:
    d = dict(row)
    if principal.role == "CUSTOMER":                      # a customer sees what they paid, never who handled it or how it was reviewed
        for k in _STAFF_ONLY:
            d.pop(k, None)
        d.pop("stage", None)
    elif principal.role == "SALESMAN":                    # a salesman sees his own collections, including why one was flagged or rejected
        for k in ("verifier_id", "verifier_name", "reversed_by_name", "open_reversal_id", "open_reversal_reason", "rejected_by_name"):
            d.pop(k, None)
    return d


def _call(db: Session, principal: Principal, sql: str, params: dict, *, action: str, detail: dict | None = None, entity_id: UUID | None = None):
    try:
        result = db.execute(text(sql), params).scalar()
        audit(db, actor_id=principal.user_id, action=action, entity_type="payment", entity_id=entity_id or params.get("p") or (result if isinstance(result, UUID) else None), detail=detail or {})
        db.commit()
        return result
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e


def list_payments(db: Session, principal: Principal, *, status: str | None, stage: str | None, customer_id: UUID | None, invoice_id: UUID | None, search: str | None,
                  limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("p.status = :st"); p["st"] = status
    if stage == "awaiting":
        where.append("p.status = 'PENDING' and p.submitted_at is not null")
    elif stage == "open":
        where.append("p.status = 'PENDING' and p.submitted_at is null")
    if customer_id:
        where.append("p.customer_id = :c"); p["c"] = customer_id
    if invoice_id:
        where.append("p.context_invoice_id = :i"); p["i"] = invoice_id
    if search and search.strip():
        where.append("(p.payment_reference ilike :q or p.transaction_reference ilike :q or c.shop_name ilike :q or i.invoice_number ilike :q)")
        p["q"] = f"%{search.strip()}%"
    w = " where " + " and ".join(where)
    total = db.execute(text(f"select count(*) from payments p join customers c on c.id = p.customer_id left join invoices i on i.id = p.context_invoice_id{w}"), p).scalar_one()
    rows = [_shape(r, principal) for r in db.execute(text(f"{_HEAD}{w} order by p.received_at desc, p.id limit :lim offset :off"), p).mappings()]
    return {"items": rows, "total": total}


def get_payment(db: Session, principal: Principal, payment_id: UUID) -> dict:
    row = db.execute(text(f"{_HEAD} where p.id = :i"), {"i": payment_id}).mappings().first()
    if not row:
        raise not_found("Payment")
    d = _shape(row, principal)
    d["allocations"] = [dict(r) for r in db.execute(text("""select a.invoice_id, i.invoice_number, a.allocated_amount as amount from payment_allocations a join invoices i on i.id = a.invoice_id
                                                           where a.payment_id = :p order by i.issued_at, i.id"""), {"p": payment_id}).mappings()]
    if principal.role == "CUSTOMER":
        return d
    d["events"] = [dict(r) for r in db.execute(text("""select e.event, e.note, e.created_at, u.full_name as actor_name from payment_events e left join users u on u.id = e.actor_id
                                                      where e.payment_id = :p order by e.created_at, e.id"""), {"p": payment_id}).mappings()]
    if principal.is_staff:
        d["reversals"] = [dict(r) for r in db.execute(text("""select r.id, r.status, r.reason, r.requested_at, r.decided_at, r.decision_note, ru.full_name as requested_by_name, du.full_name as decided_by_name
                                                            from payment_reversals r left join users ru on ru.id = r.requested_by left join users du on du.id = r.decided_by
                                                            where r.payment_id = :p order by r.requested_at"""), {"p": payment_id}).mappings()]
    return d


def counts(db: Session, principal: Principal) -> dict:
    row = db.execute(text("""select count(*) filter (where status = 'PENDING' and submitted_at is not null) as awaiting_verification,
                                    count(*) filter (where status = 'PENDING' and submitted_at is null) as not_submitted,
                                    count(*) filter (where status = 'PENDING' and flag_reason is not null and submitted_at is null) as flagged
                             from payments""")).mappings().one()
    out = dict(row)
    out["open_reversal_requests"] = db.execute(text("select count(*) from payment_reversals where status = 'REQUESTED'")).scalar_one() if principal.is_staff else 0
    return out


def list_reversals(db: Session, principal: Principal, *, status: str | None, limit: int, offset: int) -> dict:
    where, p = ["true"], {"lim": limit, "off": offset}
    if status:
        where.append("r.status = :st"); p["st"] = status
    w = " where " + " and ".join(where)
    total = db.execute(text(f"select count(*) from payment_reversals r{w}"), p).scalar_one()
    rows = [dict(r) for r in db.execute(text(f"""select r.id, r.payment_id, r.status, r.reason, r.requested_at, r.decided_at, r.decision_note, ru.full_name as requested_by_name, du.full_name as decided_by_name,
                       p.payment_reference, p.amount, p.payment_method as method, p.status as payment_status, c.shop_name, i.invoice_number
                from payment_reversals r join payments p on p.id = r.payment_id join customers c on c.id = p.customer_id left join invoices i on i.id = p.context_invoice_id
                left join users ru on ru.id = r.requested_by left join users du on du.id = r.decided_by{w} order by r.requested_at desc limit :lim offset :off"""), p).mappings()]
    return {"items": rows, "total": total}


def record_collection(db: Session, principal: Principal, invoice_id: UUID, req, key: str | None) -> dict:
    pid = _call(db, principal, "select payment_record(:i, :a, :m, :r, :k, true)", {"i": invoice_id, "a": req.amount, "m": req.method, "r": req.reference, "k": key},
                action="payment.collection_recorded", detail={"amount": str(req.amount), "method": req.method})
    events.payment_waiting(db, principal.user_id, pid)
    return get_payment(db, principal, pid)


def submit(db: Session, principal: Principal, payment_id: UUID) -> dict:
    _call(db, principal, "select payment_submit(:p)", {"p": payment_id}, action="payment.collection_submitted")
    events.payment_waiting(db, principal.user_id, payment_id)
    return get_payment(db, principal, payment_id)


def cancel(db: Session, principal: Principal, payment_id: UUID, reason: str | None) -> dict:
    _call(db, principal, "select payment_cancel(:p, :r)", {"p": payment_id, "r": reason}, action="payment.collection_cancelled", detail={"reason": reason} if reason else {})
    return get_payment(db, principal, payment_id)


def update_reference(db: Session, principal: Principal, payment_id: UUID, reference: str) -> dict:
    _call(db, principal, "select payment_update_reference(:p, :r)", {"p": payment_id, "r": reference}, action="payment.reference_updated")
    return get_payment(db, principal, payment_id)


def verify(db: Session, principal: Principal, payment_id: UUID) -> dict:
    _call(db, principal, "select payment_verify(:p)", {"p": payment_id}, action="payment.verified")
    events.payment_decided(db, principal.user_id, payment_id, True)
    return get_payment(db, principal, payment_id)


def reject(db: Session, principal: Principal, payment_id: UUID, reason: str) -> dict:
    _call(db, principal, "select payment_reject(:p, :r)", {"p": payment_id, "r": reason}, action="payment.rejected", detail={"reason": reason})
    events.payment_decided(db, principal.user_id, payment_id, False)
    return get_payment(db, principal, payment_id)


def flag(db: Session, principal: Principal, payment_id: UUID, reason: str) -> dict:
    _call(db, principal, "select payment_flag(:p, :r)", {"p": payment_id, "r": reason}, action="payment.flagged", detail={"reason": reason})
    return get_payment(db, principal, payment_id)


def request_reversal(db: Session, principal: Principal, payment_id: UUID, reason: str) -> dict:
    _call(db, principal, "select payment_reversal_request(:p, :r)", {"p": payment_id, "r": reason}, action="payment.reversal_requested", detail={"reason": reason})
    return get_payment(db, principal, payment_id)


def reverse(db: Session, principal: Principal, payment_id: UUID, reason: str) -> dict:
    _call(db, principal, "select payment_reverse(:p, :r)", {"p": payment_id, "r": reason}, action="payment.reversed", detail={"reason": reason})
    return get_payment(db, principal, payment_id)


def decline_reversal(db: Session, principal: Principal, request_id: UUID, note: str) -> dict:
    pid = db.execute(text("select payment_id from payment_reversals where id = :r"), {"r": request_id}).scalar()
    if pid is None:
        raise not_found("Reversal request")
    _call(db, principal, "select payment_reversal_decline(:r, :n)", {"r": request_id, "n": note}, action="payment.reversal_declined", detail={"note": note}, entity_id=pid)
    return get_payment(db, principal, pid)


def rules(db: Session) -> dict:
    """The two Settings switches the payment screens need (salesmen cannot read Settings itself)."""
    r = db.execute(text("select payment_rule('payments.upi_reference_required', false), payment_rule('payments.office_verification_required', true)")).one()
    return {"upi_reference_required": r[0], "office_verification_required": r[1]}


def daily_report(db: Session, principal: Principal, day) -> dict:
    """One day's money (India date it was received), per collector and method. A salesman sees only his own. Waiting = not yet checked by the office."""
    mine = principal.role == "SALESMAN"
    rows = [dict(r) for r in db.execute(text(f"""select p.id, p.received_by, u.full_name as collected_by_name, c.shop_name, i.invoice_number, p.payment_method::text as method, p.amount,
                   p.transaction_reference as reference, p.status, p.received_at, x.older as extra_older, x.wallet as extra_wallet
              from payments p left join lateral payment_extra(p.id) x on true join users u on u.id = p.received_by join customers c on c.id = p.customer_id left join invoices i on i.id = p.context_invoice_id
             where p.status in ('PENDING', 'CONFIRMED') and p.payment_method::text <> 'RETURN_CREDIT' and (p.received_at at time zone 'Asia/Kolkata')::date = coalesce(cast(:d as date), (now() at time zone 'Asia/Kolkata')::date)
               {"and p.received_by = :me" if mine else ""} order by u.full_name, p.received_at, p.id"""), {"d": day, **({"me": principal.user_id} if mine else {})}).mappings()]
    def sums(items):
        t = {k: sum((r["amount"] for r in items if r["method"] == m), 0) for k, m in (("cash", "CASH"), ("upi", "UPI"))}
        t["total"] = sum((r["amount"] for r in items), 0)
        t["other"] = t["total"] - t["cash"] - t["upi"]
        t["waiting"] = sum((r["amount"] for r in items if r["status"] == "PENDING"), 0)
        t["extra_older"] = sum((r["extra_older"] or 0 for r in items), 0)
        t["extra_wallet"] = sum((r["extra_wallet"] or 0 for r in items), 0)
        return {k: f"{v:.2f}" for k, v in t.items()}
    for r in rows:
        r["extra_older"], r["extra_wallet"] = f"{r['extra_older'] or 0:.2f}", f"{r['extra_wallet'] or 0:.2f}"
    people: dict = {}
    for r in rows:
        people.setdefault(r.pop("received_by"), []).append(r)
    def money_rows(items):
        return [r | {"extra_older": Decimal(r["extra_older"]), "extra_wallet": Decimal(r["extra_wallet"])} for r in items]
    return {"date": str(day or db.execute(text("select (now() at time zone 'Asia/Kolkata')::date")).scalar()), "totals": sums(money_rows(rows)),
            "collectors": [{"name": items[0]["collected_by_name"], "totals": sums(money_rows(items)), "payments": items} for items in people.values()]}


_DAY_SHEET = """
with bills as (
  select i.customer_id, i.invoice_number, v.grand_total as amount, (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date as day
    from invoices i join invoice_versions v on v.id = i.current_version_id where i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED')),
money as (
  select customer_id, amount, payment_method::text as method, status, (received_at at time zone 'Asia/Kolkata')::date as day
    from payments where status in ('PENDING','CONFIRMED')),   -- RETURN_CREDIT lowers the balance but is not money received
b as (select customer_id, coalesce(sum(amount) filter (where day = :d), 0) as today, coalesce(sum(amount), 0) as upto,
             string_agg(invoice_number, ', ' order by invoice_number) filter (where day = :d) as numbers from bills where day <= :d group by customer_id),
m as (select customer_id, coalesce(sum(amount) filter (where day = :d and method = 'CASH'), 0) as cash, coalesce(sum(amount) filter (where day = :d and method = 'UPI'), 0) as upi,
             coalesce(sum(amount) filter (where day = :d and method not in ('CASH','UPI','RETURN_CREDIT')), 0) as other, coalesce(sum(amount) filter (where day = :d and method <> 'RETURN_CREDIT'), 0) as received,
             coalesce(sum(amount) filter (where day = :d and status = 'PENDING'), 0) as waiting, coalesce(sum(amount), 0) as upto from money where day <= :d group by customer_id),
x as (select p.customer_id, coalesce(sum(e.older), 0) as older, coalesce(sum(e.wallet), 0) as wallet from payments p cross join lateral payment_extra(p.id) e
       where p.status in ('PENDING','CONFIRMED') and p.payment_method::text <> 'RETURN_CREDIT' and (p.received_at at time zone 'Asia/Kolkata')::date = :d group by p.customer_id)
select c.id as customer_id, c.shop_name, b.numbers, coalesce(b.today, 0) as bill, coalesce(m.cash, 0) as cash, coalesce(m.upi, 0) as upi, coalesce(m.other, 0) as other,
       coalesce(m.received, 0) as received, coalesce(m.waiting, 0) as waiting, coalesce(b.upto, 0) - coalesce(m.upto, 0) as balance,
       coalesce(x.older, 0) as extra_older, coalesce(x.wallet, 0) as extra_wallet
  from customers c left join b on b.customer_id = c.id left join m on m.customer_id = c.id left join x on x.customer_id = c.id
 where coalesce(b.today, 0) > 0 or coalesce(m.received, 0) > 0 order by c.shop_name
"""

_NOT_SENT = """
select i.invoice_number, c.shop_name, v.grand_total as amount, (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date as day
  from invoices i join invoice_versions v on v.id = i.current_version_id join customers c on c.id = i.customer_id left join orders o on o.id = i.order_id
 where i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date <= :d
   and coalesce(o.status::text, '') <> 'DELIVERED'
   and not exists (select 1 from route_dispatch_invoices di join route_dispatches rd on rd.id = di.dispatch_id where di.invoice_id = i.id and rd.status <> 'CANCELLED')
   and not exists (select 1 from deliveries x where x.invoice_id = i.id and x.status = 'DELIVERED')
 order by day, c.shop_name
"""


_DAY_BILLS = """
select c.shop_name, i.customer_id, i.invoice_number as number, v.grand_total as amount,
       coalesce((select sum(a.allocated_amount) from payment_allocations a join payments p on p.id = a.payment_id
                  where a.invoice_id = i.id and p.status = 'CONFIRMED' and (p.received_at at time zone 'Asia/Kolkata')::date <= :d), 0)
     + coalesce((select sum(p.amount) from payments p where p.context_invoice_id = i.id and p.status = 'PENDING' and (p.received_at at time zone 'Asia/Kolkata')::date <= :d), 0) as paid
  from invoices i join invoice_versions v on v.id = i.current_version_id join customers c on c.id = i.customer_id
 where i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and (coalesce(i.issued_at, i.created_at) at time zone 'Asia/Kolkata')::date = :d
 order by i.invoice_number
"""


def day_sheet(db: Session, day) -> dict:
    """One line per shop that was billed or paid on the day: previous outstanding + bills of the day - received = balance. Also the bills not yet sent on a vehicle."""
    d = day or db.execute(text("select (now() at time zone 'Asia/Kolkata')::date")).scalar()
    rows = [dict(r) for r in db.execute(text(_DAY_SHEET), {"d": d}).mappings()]
    keys = ("previous", "bill", "cash", "upi", "other", "received", "waiting", "balance", "extra_older", "extra_wallet")
    for r in rows:
        r["previous"] = r["balance"] + r["received"] - r["bill"]
    totals = {k: f"{sum((r[k] for r in rows), 0):.2f}" for k in keys}
    bills: dict = {}
    for b in db.execute(text(_DAY_BILLS), {"d": d}).mappings():
        due = max(b["amount"] - b["paid"], 0)
        bills.setdefault(b["customer_id"], []).append({"number": b["number"], "amount": f"{b['amount']:.2f}", "paid": f"{b['paid']:.2f}", "due": f"{due:.2f}"})
    shops = [{"shop_name": r["shop_name"], "invoice_numbers": r["numbers"], "bills": bills.get(r["customer_id"], [])} | {k: f"{r[k]:.2f}" for k in keys} for r in rows]
    not_sent = [{"invoice_number": r["invoice_number"], "shop_name": r["shop_name"], "amount": f"{r['amount']:.2f}", "date": str(r["day"])}
                for r in db.execute(text(_NOT_SENT), {"d": d}).mappings()]
    return {"date": str(d), "shops": shops, "totals": totals, "not_sent": not_sent}


def payable(db: Session, principal: Principal, invoice_id: UUID) -> dict:
    """What can still be taken for this bill's shop: this bill and older bills, less money already waiting for the office.
    UPI may not be more than `payable`; cash may (the extra stays in the shop's wallet). Staff and the shop's salesman only."""
    try:
        pos = db.execute(text("select collection_position(:i)"), {"i": invoice_id}).scalar()
    except DBAPIError as e:
        db.rollback()
        raise translate(e) from e
    if not pos:
        raise not_found("INVOICE_NOT_FOUND", "Invoice not found")
    due, older, waiting = (Decimal(str(pos[k])) for k in ("thisBillDue", "olderDue", "awaitingOffice"))
    return {"this_due": f"{due:.2f}", "older_due": f"{older:.2f}", "awaiting_office": f"{waiting:.2f}", "payable": f"{max(due + older - waiting, Decimal(0)):.2f}"}
