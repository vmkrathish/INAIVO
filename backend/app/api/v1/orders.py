from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.common import to_camel_dict
from app.schemas.orders import CancelIn, ClosingCreate, ClosingReview, ConfirmIn, FulfilIn, OrderCreate, ReturnCreate, ReturnResolve
from app.security.principal import Principal
from app.services import customer_dashboard as cust_dash
from app.services import orders as svc
from app.services import returns as rsvc

router = APIRouter(tags=["orders"])
_KEY = Header(alias="Idempotency-Key", min_length=8, max_length=100, description="One value per intended action; a retry with the same value never repeats it")


def out(value):
    return to_camel_dict(value)


# ---- catalogue for ordering (customer) and selling (salesman) ------------------------------------------------------------------------------------------------
@router.get("/orders/catalogue")
def order_catalogue(search: str | None = Query(default=None, max_length=100), in_stock_only: bool = Query(default=True, alias="inStockOnly"), limit: int = Query(default=200, ge=1, le=500),
                    principal: Principal = Depends(require("catalogue:read")), db: Session = Depends(get_db)):
    return out(svc.order_catalogue(db, principal, search=search, in_stock_only=in_stock_only, limit=limit))


@router.get("/customer/dashboard")
def customer_dashboard(period: str = Query(default="4w", pattern="^(7d|4w|2m)$"), principal: Principal = Depends(require("order:place")), db: Session = Depends(get_db)):
    """The signed-in customer's own outstanding balance and purchase analytics (never another customer's)."""
    return out(cust_dash.build(db, principal, period))


# ---- orders ------------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/orders")
def list_orders(status: str | None = Query(default=None, pattern="^(SUBMITTED|CONFIRMED|INVOICED|PARTIALLY_DELIVERED|DELIVERED|CANCELLED)$"),
                order_type: str | None = Query(default=None, alias="orderType", pattern="^(CUSTOMER_ORDER|FIELD_SALE)$"), search: str | None = Query(default=None, max_length=100),
                customer_id: UUID | None = Query(default=None, alias="customerId"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                _: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    return out(svc.list_orders(db, status=status, order_type=order_type, search=search, customer_id=customer_id, limit=limit, offset=offset))


@router.post("/orders", status_code=201)
def place_order(body: OrderCreate, response: Response, key: str = _KEY, principal: Principal = Depends(require("order:place")), db: Session = Depends(get_db)):
    order, replayed = svc.place_order(db, principal, body, key)
    if replayed:
        response.status_code = 200
    return out({**order, "replayed": replayed})


@router.get("/orders/reservations")
def reservations(status: str | None = Query(default=None, pattern="^(ACTIVE|CONSUMED|RELEASED)$"), product_id: UUID | None = Query(default=None, alias="productId"),
                 order_id: UUID | None = Query(default=None, alias="orderId"), limit: int = Query(default=100, ge=1, le=300), offset: int = Query(default=0, ge=0),
                 _: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(svc.list_reservations(db, status=status, product_id=product_id, order_id=order_id, limit=limit, offset=offset))


@router.get("/orders/{order_id}")
def get_order(order_id: UUID, principal: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    return out(svc.get_order(db, principal, order_id))


@router.post("/orders/{order_id}/cancel")
def cancel_order(order_id: UUID, body: CancelIn, principal: Principal = Depends(require("order:read")), db: Session = Depends(get_db)):
    return out(svc.cancel_order(db, principal, order_id, body.reason))


@router.post("/orders/{order_id}/confirm")
def confirm_order(order_id: UUID, body: ConfirmIn, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(svc.confirm_order(db, principal, order_id, body.godown_id))


@router.post("/orders/{order_id}/invoice")
def invoice_order(order_id: UUID, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    return out(svc.invoice_order(db, principal, order_id))


@router.post("/orders/{order_id}/fulfil")
def fulfil_order(order_id: UUID, body: FulfilIn, key: str = _KEY, principal: Principal = Depends(require("order:manage")), db: Session = Depends(get_db)):
    order, replayed = svc.fulfil_order(db, principal, order_id, body, key)
    return out({**order, "replayed": replayed})


# ---- salesman sales ------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/sales/dashboard")
def sales_dashboard(principal: Principal = Depends(require("request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.sales_dashboard(db, principal))


@router.get("/sales/customers")
def sale_customers(search: str | None = Query(default=None, max_length=100), _: Principal = Depends(require("request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.sale_customers(db, search))


@router.get("/sales")
def list_sales(search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
               _: Principal = Depends(require("sale:read")), db: Session = Depends(get_db)):
    return out(svc.list_orders(db, status=None, order_type="FIELD_SALE", search=search, customer_id=None, limit=limit, offset=offset))


# ---- returns ----------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/returns/eligible")
def eligible(order_id: UUID = Query(alias="orderId"), _: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.eligible_items(db, order_id))


@router.get("/returns")
def list_returns(status: str | None = Query(default=None, pattern="^(REQUESTED|APPROVED|REJECTED|COMPLETED)$"), search: str | None = Query(default=None, max_length=100),
                 limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0), _: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.list_returns(db, status=status, search=search, limit=limit, offset=offset))


@router.post("/returns", status_code=201)
def create_return(body: ReturnCreate, principal: Principal = Depends(require("return:request")), db: Session = Depends(get_db)):
    return out(rsvc.create_return(db, principal, body))


@router.get("/returns/{return_id}")
def get_return(return_id: UUID, principal: Principal = Depends(require("return:read")), db: Session = Depends(get_db)):
    return out(rsvc.get_return(db, principal, return_id))


@router.post("/returns/{return_id}/resolve")
def resolve_return(return_id: UUID, body: ReturnResolve, principal: Principal = Depends(require("return:manage")), db: Session = Depends(get_db)):
    return out(rsvc.resolve_return(db, principal, return_id, body))


# ---- daily vehicle closing ------------------------------------------------------------------------------------------------------------------------------------
@router.get("/closings/preview")
def closing_preview(principal: Principal = Depends(require("closing:submit")), db: Session = Depends(get_db)):
    return out(rsvc.closing_preview(db, principal))


@router.get("/closings")
def list_closings(status: str | None = Query(default=None, pattern="^(SUBMITTED|REVIEWED|REJECTED)$"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                  _: Principal = Depends(require("closing:read")), db: Session = Depends(get_db)):
    return out(rsvc.list_closings(db, status=status, limit=limit, offset=offset))


@router.post("/closings", status_code=201)
def submit_closing(body: ClosingCreate, principal: Principal = Depends(require("closing:submit")), db: Session = Depends(get_db)):
    return out(rsvc.submit_closing(db, principal, body))


@router.get("/closings/{closing_id}")
def get_closing(closing_id: UUID, _: Principal = Depends(require("closing:read")), db: Session = Depends(get_db)):
    return out(rsvc.get_closing(db, closing_id))


@router.post("/closings/{closing_id}/review")
def review_closing(closing_id: UUID, body: ClosingReview, principal: Principal = Depends(require("closing:review")), db: Session = Depends(get_db)):
    return out(rsvc.review_closing(db, principal, closing_id, body.approve, body.note))
