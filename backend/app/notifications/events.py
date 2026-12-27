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
