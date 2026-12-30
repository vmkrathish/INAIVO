from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.api.v1.orders import _KEY, out
from app.core.db import get_db
from app.schemas.line_sales import LineSaleCancel, LineSaleCreate, LineSaleQuote
from app.security.principal import Principal
from app.services import line_sales as svc

router = APIRouter(tags=["line sales"])


@router.get("/line-sales/setup")
def line_sale_setup(vehicle_id: UUID = Query(alias="vehicleId"), _: Principal = Depends(require("sale:line")), db: Session = Depends(get_db)):
    return svc.setup(db, vehicle_id)


@router.post("/line-sales/quote")
def line_sale_quote(body: LineSaleQuote, _: Principal = Depends(require("sale:line")), db: Session = Depends(get_db)):
    return svc.quote(db, body)


@router.post("/line-sales", status_code=201)
def line_sale_create(body: LineSaleCreate, key: str = _KEY, principal: Principal = Depends(require("sale:line")), db: Session = Depends(get_db)):
    """One bill per Idempotency-Key: a double tap or a retry returns the same bill."""
    return svc.create(db, principal, body, key)


@router.get("/line-sales")
def line_sale_day(on: date | None = Query(default=None, alias="date"), vehicle_id: UUID | None = Query(default=None, alias="vehicleId"),
                  _: Principal = Depends(require_any("sale:line", "closing:review")), db: Session = Depends(get_db)):
    return svc.day(db, on, vehicle_id)


@router.get("/line-sales/{sale_id}")
def line_sale_get(sale_id: UUID, _: Principal = Depends(require_any("sale:line", "closing:review")), db: Session = Depends(get_db)):
    return svc.get(db, sale_id)


@router.post("/line-sales/{sale_id}/cancel")
def line_sale_cancel(sale_id: UUID, body: LineSaleCancel, principal: Principal = Depends(require("sale:line")), db: Session = Depends(get_db)):
    return svc.cancel(db, principal, sale_id, body.reason)
