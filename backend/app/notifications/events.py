"""Alerts for order and payment steps. Called AFTER the business change is committed, on a separate session: the person doing the action may not be allowed to
write notifications for others, and a failed alert must never fail or undo the action."""
import logging
from datetime import datetime, timedelta, timezone
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.db import session_factory, set_context
from app.core.low_stock import low_stock_default_cases
from app.services.notifications import notify

log = logging.getLogger("inaivo.push")
IST = timezone(timedelta(hours=5, minutes=30))


def _send(user_ids, staff: bool, actor: UUID, **note) -> None:
    with session_factory()() as s:
        set_context(s, worker=True, auth=True)
        ids = set(user_ids)
        if staff:
            ids |= {r[0] for r in s.execute(text("select id from users where role in ('ADMIN', 'OFFICE_STAFF') and status = 'ACTIVE'"))}
        notify(s, ids - {actor, None}, **note)
        s.commit()


def _safely(db: Session, work) -> None:
    try:
        work()
    except Exception as e:  # noqa: BLE001
        log.warning("alert not created", extra={"fields": {"error": type(e).__name__}})
    finally:
        db.rollback()   # only ends the read this function started; the business change is already committed


def _order(db: Session, order_id: UUID):
    return db.execute(text("select o.order_number, o.created_by, o.status, c.shop_name, c.user_id as shop_user from orders o left join customers c on c.id = o.customer_id where o.id = :o"), {"o": order_id}).first()


def order_placed(db: Session, actor: UUID, order_id: UUID) -> None:
    def work():
        o = _order(db, order_id)
        _send([], True, actor, title="New order", body=f"{o.order_number} from {o.shop_name or 'a shop'} is waiting for approval.", kind="ORDER_PLACED",
              ref_type="order", ref_id=order_id, dedupe=f"order-placed:{order_id}")
    _safely(db, work)


def order_decided(db: Session, actor: UUID, order_id: UUID, approved: bool) -> None:
    def work():
        o = _order(db, order_id)
        word = "approved" if approved else "rejected"
        _send([o.created_by, o.shop_user], False, actor, title=f"Order {word}", body=f"{o.order_number} for {o.shop_name or 'your shop'} was {word}.", kind=f"ORDER_{word.upper()}",
              ref_type="order", ref_id=order_id, dedupe=f"order-{word}:{order_id}")
    _safely(db, work)


def _payment(db: Session, payment_id: UUID):
    return db.execute(text("""select p.payment_reference, p.amount, p.status, p.submitted_at, p.received_by, c.shop_name from payments p left join customers c on c.id = p.customer_id
                              where p.id = :p"""), {"p": payment_id}).first()


def payment_waiting(db: Session, actor: UUID, payment_id: UUID) -> None:
    def work():
        p = _payment(db, payment_id)
        if p.status == "PENDING" and p.submitted_at is not None:   # the office can act only once it is handed in
            _send([], True, actor, title="Money waiting for check", body=f"Rs {p.amount} from {p.shop_name or 'a shop'}.", kind="PAYMENT_WAITING",
                  ref_type="payment", ref_id=payment_id, dedupe=f"payment-waiting:{payment_id}")
    _safely(db, work)


def payment_decided(db: Session, actor: UUID, payment_id: UUID, verified: bool) -> None:
    def work():
        p = _payment(db, payment_id)
        word = "verified" if verified else "rejected"
        _send([p.received_by], False, actor, title=f"Payment {word}", body=f"Rs {p.amount} from {p.shop_name or 'a shop'} was {word}.", kind=f"PAYMENT_{word.upper()}",
              ref_type="payment", ref_id=payment_id, dedupe=f"payment-{word}:{payment_id}")
    _safely(db, work)


def _return(db: Session, return_id: UUID):
    return db.execute(text("""select r.return_number, r.status, c.shop_name, c.user_id as shop_user, o.order_number from returns r
                              left join customers c on c.id = r.customer_id left join orders o on o.id = r.order_id where r.id = :r"""), {"r": return_id}).first()


def return_asked(db: Session, actor: UUID, return_id: UUID) -> None:
    def work():
        r = _return(db, return_id)   # not "..._REQUESTED": that ending opens the Approvals screen
        _send([], True, actor, title="Return request", body=f"{r.return_number} from {r.shop_name or 'a shop'} for order {r.order_number} is waiting.", kind="RETURN_NEW",
              ref_type="return", ref_id=return_id, dedupe=f"return-new:{return_id}")
    _safely(db, work)


def return_assigned(db: Session, actor: UUID, return_id: UUID, user_id: UUID) -> None:
    def work():
        number = db.execute(text("select return_number from returns where id = :i"), {"i": return_id}).scalar_one_or_none()
        if number:
            _send([user_id], False, actor, title="Return to check", body=f"Please check {number} and reply.", kind="RETURN_ASSIGNED",
                  ref_type="return", ref_id=return_id, dedupe=f"return-assigned:{return_id}:{user_id}")
    _safely(db, work)


def return_inspected(db: Session, actor: UUID, return_id: UUID) -> None:
    def work():
        row = db.execute(text("select x ->> 'return_number', x ->> 'inspection_result' from jsonb_array_elements(return_inspection_list(:i)) x"), {"i": return_id}).first()
        if row:
            _send([], True, actor, title="Return checked", body=f"{row[0]}: goods are {str(row[1]).lower()}. Please decide.", kind="RETURN_CHECKED",
                  ref_type="return", ref_id=return_id, dedupe=f"return-checked:{return_id}:{row[1]}")
    _safely(db, work)


def return_decided(db: Session, actor: UUID, return_id: UUID) -> None:
    def work():
        r = _return(db, return_id)
        if r.status == "REQUESTED":
            return
        # APPROVED = goods still waiting for inspection, so nothing is accepted yet
        word, title, body = {"REJECTED": ("rejected", "Return rejected", "was rejected"), "APPROVED": ("checking", "Return being checked", "will be checked before a decision")}.get(
            r.status, ("accepted", "Return accepted", "was accepted"))
        _send([r.shop_user], False, actor, title=title, body=f"{r.return_number} {body}.", kind=f"RETURN_{word.upper()}",
              ref_type="return", ref_id=return_id, dedupe=f"return-{word}:{return_id}")
    _safely(db, work)


def order_cancelled(db: Session, actor: UUID, order_id: UUID) -> None:
    def work():
        o = _order(db, order_id)
        _send([o.created_by, o.shop_user], True, actor, title="Order cancelled", body=f"{o.order_number} for {o.shop_name or 'a shop'} was cancelled.", kind="ORDER_CANCELLED",
              ref_type="order", ref_id=order_id, dedupe=f"order-cancelled:{order_id}")
    _safely(db, work)


def order_delivered(db: Session, actor: UUID, order_id: UUID, key: str) -> None:
    """A delivery recorded straight on the order (not through a dispatch)."""
    def work():
        o = _order(db, order_id)
        whole = o.status in ("FULFILLED", "INVOICED", "COMPLETED", "DELIVERED")
        title = "Order delivered" if whole else "Part of the order delivered"
        _send([o.created_by, o.shop_user], True, actor, title=title, body=f"{o.order_number} for {o.shop_name or 'a shop'}.", kind="ORDER_DELIVERED",
              ref_type="order", ref_id=order_id, dedupe=f"order-delivered:{key}")
    _safely(db, work)


def out_for_delivery(db: Session, actor: UUID, dispatch_id: UUID) -> None:
    """Each shop on a dispatch is told its own bill is on the way."""
    def work():
        rows = db.execute(text("""select s.id, s.invoice_id, s.invoice_number, c.user_id as shop_user from route_dispatch_invoices s
                                  join customers c on c.id = s.customer_id where s.dispatch_id = :d and c.user_id is not null"""), {"d": dispatch_id}).all()
        for r in rows:
            _send([r.shop_user], False, actor, title="Out for delivery", body=f"Your bill {r.invoice_number} is on the way.", kind="OUT_FOR_DELIVERY",
                  ref_type="invoice", ref_id=r.invoice_id, dedupe=f"out-for-delivery:{r.id}")
    _safely(db, work)


def invoice_issued(db: Session, actor: UUID, invoice_id: UUID) -> None:
    def work():
        i = db.execute(text("""select i.invoice_number, c.user_id as shop_user from invoices i join customers c on c.id = i.customer_id
                               where i.id = :i and i.status = 'ISSUED'"""), {"i": invoice_id}).first()
        if i:
            _send([i.shop_user], False, actor, title="New bill", body=f"Bill {i.invoice_number} is ready.", kind="INVOICE_ISSUED",
                  ref_type="invoice", ref_id=invoice_id, dedupe=f"invoice-issued:{invoice_id}")
    _safely(db, work)


def sale_recorded(db: Session, actor: UUID, sale_id: UUID, *, number: str, customer_id: UUID | None, buyer: str | None, ref_type: str | None, ref_id: UUID | None) -> None:
    """A line sale or a van sale: the office and admin hear of it, and a registered shop that bought it."""
    def work():
        shop = db.execute(text("select shop_name, user_id from customers where id = :c"), {"c": customer_id}).first() if customer_id else None
        _send([], True, actor, title="New sale", body=f"{number} to {shop.shop_name if shop else (buyer or 'a buyer')}.", kind="SALE_RECORDED",
              ref_type=ref_type, ref_id=ref_id, dedupe=f"sale:{sale_id}")
        if shop and shop.user_id:
            _send([shop.user_id], False, actor, title="New purchase", body=f"{number} was recorded for your shop.", kind="SALE_RECORDED",
                  ref_type=ref_type, ref_id=ref_id, dedupe=f"sale-shop:{sale_id}")
    _safely(db, work)


def query_message(db: Session, actor: UUID, query_id: UUID, message_id: UUID, *, from_office: bool, first: bool) -> None:
    """Help Desk: the office and admin hear of a shop's query or reply; the shop hears of the office's answer."""
    def work():
        q = db.execute(text("""select c.complaint_number as number, c.subject, s.shop_name, s.user_id as shop_user from complaints c
                               left join customers s on s.id = c.customer_id where c.id = :i"""), {"i": query_id}).first()
        if not q:
            return
        if from_office:
            _send([q.shop_user], False, actor, title="Reply to your query", body=f"The office replied on {q.number} ({q.subject}).", kind="QUERY_ANSWERED",
                  ref_type="query", ref_id=query_id, dedupe=f"query:{message_id}")
        else:
            _send([], True, actor, title="New query" if first else "Query reply", body=f"{q.shop_name or 'A shop'}: {q.subject} ({q.number}).", kind="QUERY_NEW",
                  ref_type="query", ref_id=query_id, dedupe=f"query:{message_id}")
    _safely(db, work)


def stock_check(db: Session) -> None:
    """Admin and office are told when goods that just left the godown leave a product low or finished: once per product, level and day."""
    def work():
        with session_factory()() as s:
            set_context(s, worker=True, auth=True)
            admin = s.execute(text("select id from users where role = 'ADMIN' and status = 'ACTIVE' limit 1")).scalar()
            set_context(s, user_id=admin, role="ADMIN")     # stock is readable by staff only, and the person selling may be a salesman
            default_cases = low_stock_default_cases(s)
            rows = s.execute(text("""
                select p.id, p.name, p.low_stock_pieces as own_low,
                       (select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active limit 1) as ppc,
                       coalesce((select sum(b.quantity_pieces) from stock_balances b join stock_locations l on l.id = b.stock_location_id
                                 where b.product_id = p.id and l.location_type = 'GODOWN'), 0) as pieces
                from products p where p.status = 'APPROVED' and p.id in (
                    select m.product_id from stock_movements m join stock_locations l on l.id = m.stock_location_id
                    where l.location_type = 'GODOWN' and m.quantity_delta_pieces < 0 and m.created_at > now() - interval '2 minutes')
                order by p.name limit 50""")).all()
        day = datetime.now(IST).date()
        for r in rows:
            level = r.own_low if r.own_low is not None else (default_cases * r.ppc if r.ppc else None)
            if r.pieces <= 0:
                title, body, word = "No stock", f"{r.name} is finished in the godown.", "out"
            elif level is not None and r.pieces <= level:
                left = f"{r.pieces // r.ppc} case(s)" if r.ppc and r.pieces >= r.ppc else f"{r.pieces} piece(s)"
                title, body, word = "Low stock", f"{r.name}: only {left} left.", "low"
            else:
                continue
            _send([], True, None, title=title, body=body, kind=f"STOCK_{word.upper()}", ref_type="stock", ref_id=r.id, dedupe=f"stock-{word}:{r.id}:{day}")
    _safely(db, work)
