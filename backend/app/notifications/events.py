"""Alerts for order and payment steps. Called AFTER the business change is committed, on a separate session: the person doing the action may not be allowed to
write notifications for others, and a failed alert must never fail or undo the action."""
import logging
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.db import session_factory, set_context
from app.services.notifications import notify

log = logging.getLogger("inaivo.push")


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
    return db.execute(text("select o.order_number, o.created_by, c.shop_name from orders o left join customers c on c.id = o.customer_id where o.id = :o"), {"o": order_id}).first()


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
        _send([o.created_by], False, actor, title=f"Order {word}", body=f"{o.order_number} for {o.shop_name or 'your shop'} was {word}.", kind=f"ORDER_{word.upper()}",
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
