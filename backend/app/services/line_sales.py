"""Line sales: a salesman bills the extra stock on his vehicle on the spot. Every rule (price, discount, stock, money, cancel) is enforced by the database
functions in X1_line_sales; this module only passes the request on and turns a refusal into a clean API error."""
import json
from datetime import date
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app.notifications import events
from app.audit.service import audit
from app.core.errors import AppError, conflict
from app.security.principal import Principal
from app.services.inventory import _sqlstate, translate


def _fail(db: Session, e: DBAPIError) -> AppError:
    db.rollback()
    if _sqlstate(e) == "40001":
        return conflict("PRICE_CHANGED", "The price or discount changed. Check the new total and confirm again.")
    if _sqlstate(e) == "42883" or _sqlstate(e) == "42P01":
        return conflict("NOT_AVAILABLE", "Line sales are not switched on yet")
    return translate(e)


def installed(db: Session) -> bool:
    return db.execute(text("select to_regclass('public.line_sales') is not null")).scalar_one()


def _one(db: Session, sql: str, args: dict):
    try:
        return db.execute(text(sql), args).scalar_one()
    except DBAPIError as e:
        raise _fail(db, e) from e


def _lines(items) -> str:
    return json.dumps([{"productId": str(i.product_id), "pieces": i.pieces} for i in items])


def setup(db: Session, vehicle_id: UUID) -> dict:
    return _one(db, "select line_sale_setup(:v)", {"v": vehicle_id})


def quote(db: Session, req) -> dict:
    return _one(db, "select line_sale_price(:v, :c, cast(:l as jsonb))", {"v": req.vehicle_id, "c": req.customer_id, "l": _lines(req.items)})


def create(db: Session, principal: Principal, req, key: str) -> dict:
    sid = _one(db, "select line_sale_post(:k, :v, :c, :buyer, :mobile, cast(:l as jsonb), :paid, :method, :ref, :expected)",
               {"k": key, "v": req.vehicle_id, "c": req.customer_id, "buyer": req.buyer_name, "mobile": req.buyer_mobile, "l": _lines(req.items),
                "paid": req.paid, "method": req.method, "ref": req.reference, "expected": req.expected_total})
    audit(db, actor_id=principal.user_id, action="line_sale.recorded", entity_type="invoices", entity_id=None, detail={"line_sale_id": str(sid), "products": len(req.items)})
    db.commit()
    done = get(db, sid)
    events.sale_recorded(db, principal.user_id, sid, number=done.get("saleNumber") or "A line sale", customer_id=req.customer_id, buyer=req.buyer_name, ref_type=None, ref_id=None)
    events.stock_check(db)
    return done


def cancel(db: Session, principal: Principal, sale_id: UUID, reason: str) -> dict:
    _one(db, "select line_sale_cancel(:s, :r)", {"s": sale_id, "r": reason})
    audit(db, actor_id=principal.user_id, action="line_sale.cancelled", entity_type="invoices", entity_id=None, detail={"line_sale_id": str(sale_id), "reason": reason})
    db.commit()
    return get(db, sale_id)


def get(db: Session, sale_id: UUID) -> dict:
    out = _one(db, "select line_sale_get(:s)", {"s": sale_id})   # refuses a bill the caller may not see, so the lookup below is only for one they may
    pay = db.execute(text("select payment_id from line_sales where id = :s"), {"s": sale_id}).scalar_one_or_none()
    return {**out, "paymentId": str(pay) if pay else None}


def day(db: Session, on: date | None, vehicle_id: UUID | None) -> dict:
    return _one(db, "select line_sale_day(:d, :v)", {"d": on, "v": vehicle_id})
