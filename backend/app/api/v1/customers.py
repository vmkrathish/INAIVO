from datetime import date
from uuid import UUID

from decimal import Decimal

from fastapi import APIRouter, Depends, Query
from pydantic import Field
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.api.v1.invoices import out
from app.core.db import get_db
from app.core.errors import bad_request
from app.schemas.common import CamelModel
from app.schemas.users import UpdateUserRequest
from app.security.principal import Principal
from app.services import customers as svc
from app.services import users as users_svc

router = APIRouter(prefix="/customers", tags=["customers"])
READ = "user:read:customer"      # administrators, office staff and salesmen. Customer accounts do not hold it, and the service refuses them again by role.


def _blank(v: str | None) -> str | None:
    """An empty or whitespace-only filter means "no filter", never a literal empty-string match (a form field cleared by the person must not hide every customer)."""
    v = (v or "").strip()
    return v or None


def _day(v: str | None, name: str) -> date | None:
    v = _blank(v)
    if v is None:
        return None
    try:
        return date.fromisoformat(v)
    except ValueError:
        raise bad_request("BAD_DATE", f"'{name}' must be a date written YYYY-MM-DD") from None



@router.get("")
def list_customers(search: str | None = Query(default=None, max_length=100), route_id: str | None = Query(default=None, alias="routeId", max_length=40),
                   status: str | None = Query(default=None, max_length=12), balance: str | None = Query(default=None, max_length=12), sort: str = Query(default="shop", max_length=12),
                   limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0), principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.list_customers(db, principal, search=_blank(search), route_id=_blank(route_id), status=_blank(status), balance=_blank(balance), sort=_blank(sort) or "shop", limit=limit, offset=offset))


@router.get("/name-check")
def name_check(shop_name: str | None = Query(default=None, alias="shopName", max_length=200), phone: str | None = Query(default=None, max_length=10),
               user_id: UUID | None = Query(default=None, alias="userId"), request_id: UUID | None = Query(default=None, alias="requestId"),
               principal: Principal = Depends(require_any("request:customer:create", "user:create:customer", "user:update:customer")), db: Session = Depends(get_db)):
    """While typing: is this shop name or phone already used? Names, cities and yes/no only."""
    return svc.name_check(db, _blank(shop_name), _blank(phone), user_id, request_id)


@router.get("/{customer_id}")
def get_customer(customer_id: UUID, principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.get_customer(db, principal, customer_id))


@router.get("/{customer_id}/financial-summary")
def financial_summary(customer_id: UUID, principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.financial_summary(db, principal, customer_id))


@router.get("/{customer_id}/invoices")
def invoices(customer_id: UUID, status: str | None = Query(default=None, max_length=20), outstanding: bool = False, paid: bool = False, search: str | None = Query(default=None, max_length=60),
             date_from: str | None = Query(default=None, alias="from", max_length=10), date_to: str | None = Query(default=None, alias="to", max_length=10),
             limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0), principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.list_invoices(db, principal, customer_id, status=_blank(status), outstanding=outstanding, paid=paid, search=_blank(search), frm=_day(date_from, "from"), to=_day(date_to, "to"), limit=limit, offset=offset))


@router.get("/{customer_id}/payments")
def payments(customer_id: UUID, status: str | None = Query(default=None, max_length=20), date_from: str | None = Query(default=None, alias="from", max_length=10), date_to: str | None = Query(default=None, alias="to", max_length=10),
             limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0), principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    """A read-only history. Payments is paused for field staff, and nothing here records, verifies or changes a payment."""
    return out(svc.list_payments(db, principal, customer_id, status=_blank(status), frm=_day(date_from, "from"), to=_day(date_to, "to"), limit=limit, offset=offset))


@router.get("/{customer_id}/orders")
def orders(customer_id: UUID, status: str | None = Query(default=None, max_length=20), search: str | None = Query(default=None, max_length=60),
           date_from: str | None = Query(default=None, alias="from", max_length=10), date_to: str | None = Query(default=None, alias="to", max_length=10),
           limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0), principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.list_orders(db, principal, customer_id, status=_blank(status), search=_blank(search), frm=_day(date_from, "from"), to=_day(date_to, "to"), limit=limit, offset=offset))


@router.get("/{customer_id}/activity")
def activity(customer_id: UUID, limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0), principal: Principal = Depends(require(READ)), db: Session = Depends(get_db)):
    return out(svc.list_activity(db, principal, customer_id, limit=limit, offset=offset))


@router.patch("/{customer_id}")
def update_customer(customer_id: UUID, body: UpdateUserRequest, principal: Principal = Depends(require_any("user:update", "user:update:customer")), db: Session = Depends(get_db)):
    """Profile editing goes through the SAME service as Users (validation, route-assignment history, session revocation on deactivation and the audit trail), so the two screens can never
    disagree. Administrators and office staff only; a salesman holds neither permission and cannot change a customer."""
    row = svc.customer_exists(db, customer_id)
    users_svc.update_user(db, principal, row["user_id"], body)
    return out(svc.get_customer(db, principal, customer_id))


class DefaultDiscountIn(CamelModel):
    type: str = Field(pattern="^(PERCENT|FIXED|NONE)$")
    value: Decimal = Field(default=Decimal("0"), ge=0, le=100_000_000, max_digits=14, decimal_places=2)


@router.put("/{customer_id}/default-discount")
def set_default_discount(customer_id: UUID, body: DefaultDiscountIn, principal: Principal = Depends(require("discount:configure")), db: Session = Depends(get_db)):
    """Administrator only. Applies to orders created after the change; existing orders keep the default they were created with."""
    return out(svc.set_default_discount(db, principal, customer_id, body.type, body.value))
