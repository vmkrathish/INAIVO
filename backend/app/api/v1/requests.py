from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.core.db import get_db
from app.schemas.common import to_camel_dict
from app.schemas.requests import BillRequestCancel, BillRequestCreate, BillRequestUpdate, CustomerRequestCreate, CustomerRequestEdit, RequestApprove, RequestReject
from app.security.principal import Principal
from app.services import requests as svc

router = APIRouter(tags=["requests"])
_OPT_KEY = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100)


def out(value):
    return to_camel_dict(value)


# ---- customer requests: salesman submits, office / administrator reviews -------------------------------------------------------------------------------------------
@router.get("/customer-requests")
def list_customer_requests(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED|RETURNED)$"), request_type: str | None = Query(default=None, alias="requestType", pattern="^(NEW_CUSTOMER|LOCATION_UPDATE)$"),
                           search: str | None = Query(default=None, max_length=100), route_id: UUID | None = Query(default=None, alias="routeId"), requested_by: UUID | None = Query(default=None, alias="requestedBy"),
                           date_from: date | None = Query(default=None, alias="dateFrom"), date_to: date | None = Query(default=None, alias="dateTo"),
                           limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                           principal: Principal = Depends(require_any("request:review", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.list_customer_requests(db, principal, status=status, request_type=request_type, search=search, limit=limit, offset=offset,
                                          route_id=route_id, requested_by=requested_by, date_from=date_from, date_to=date_to))


@router.post("/customer-requests", status_code=201)
def create_customer_request(body: CustomerRequestCreate, principal: Principal = Depends(require("request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.create_customer_request(db, principal, body))


@router.get("/customer-requests/{request_id}")
def get_customer_request(request_id: UUID, principal: Principal = Depends(require_any("request:review", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.get_customer_request(db, principal, request_id))


@router.put("/customer-requests/{request_id}")
def update_customer_request(request_id: UUID, body: CustomerRequestEdit, principal: Principal = Depends(require("request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.update_customer_request(db, principal, request_id, body))


@router.post("/customer-requests/{request_id}/approve")
def approve_customer_request(request_id: UUID, body: RequestApprove, principal: Principal = Depends(require("request:customer:approve")), db: Session = Depends(get_db)):
    return out(svc.approve_customer_request(db, principal, request_id, body))


@router.post("/customer-requests/{request_id}/reject")
def reject_customer_request(request_id: UUID, body: RequestReject, principal: Principal = Depends(require("request:customer:approve")), db: Session = Depends(get_db)):
    return out(svc.reject_customer_request(db, principal, request_id, body.reason))


@router.post("/customer-requests/{request_id}/return")
def return_customer_request(request_id: UUID, body: RequestReject, principal: Principal = Depends(require("request:customer:approve")), db: Session = Depends(get_db)):
    return out(svc.return_customer_request(db, principal, request_id, body.reason))


# ---- bill requests -------------------------------------------------------------------------------------------------------------------------------------------------
@router.get("/bill-requests")
def list_bill_requests(status: str | None = Query(default=None, pattern="^(DRAFT|SUBMITTED|APPROVED|REJECTED|CANCELLED|FULFILLED)$"), search: str | None = Query(default=None, max_length=100),
                       salesman_id: UUID | None = Query(default=None, alias="salesmanId"), date_from: date | None = Query(default=None, alias="dateFrom"), date_to: date | None = Query(default=None, alias="dateTo"),
                       limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                       principal: Principal = Depends(require_any("request:review", "request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.list_bill_requests(db, principal, status=status, search=search, salesman_id=salesman_id, limit=limit, offset=offset, date_from=date_from, date_to=date_to))


@router.post("/bill-requests", status_code=201)
def create_bill_request(body: BillRequestCreate, response: Response, key: str | None = _OPT_KEY, principal: Principal = Depends(require("request:bill:create")), db: Session = Depends(get_db)):
    req, replayed = svc.create_bill_request(db, principal, body, key)
    if replayed:
        response.status_code = 200
    return out({**req, "replayed": replayed})


@router.get("/bill-requests/{request_id}")
def get_bill_request(request_id: UUID, principal: Principal = Depends(require_any("request:review", "request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.get_bill_request(db, principal, request_id))


@router.put("/bill-requests/{request_id}")
def update_bill_request(request_id: UUID, body: BillRequestUpdate, principal: Principal = Depends(require("request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.update_bill_request(db, principal, request_id, body))


@router.post("/bill-requests/{request_id}/submit")
def submit_bill_request(request_id: UUID, principal: Principal = Depends(require("request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.submit_bill_request(db, principal, request_id))


@router.post("/bill-requests/{request_id}/cancel")
def cancel_bill_request(request_id: UUID, body: BillRequestCancel, principal: Principal = Depends(require_any("request:review", "request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.cancel_bill_request(db, principal, request_id, body.reason))


@router.post("/bill-requests/{request_id}/approve")
def approve_bill_request(request_id: UUID, body: BillRequestCancel, principal: Principal = Depends(require("request:review")), db: Session = Depends(get_db)):
    return out(svc.approve_bill_request(db, principal, request_id, body.reason))


@router.post("/bill-requests/{request_id}/reject")
def reject_bill_request(request_id: UUID, body: RequestReject, principal: Principal = Depends(require("request:review")), db: Session = Depends(get_db)):
    return out(svc.reject_bill_request(db, principal, request_id, body.reason))


@router.post("/bill-requests/{request_id}/post")
def post_bill_request(request_id: UUID, principal: Principal = Depends(require("request:review")), db: Session = Depends(get_db)):
    """Staff only: posts an APPROVED request as a delivered field sale. This is the single point at which a bill request moves stock."""
    return out(svc.fulfil_bill_request(db, principal, request_id))


@router.get("/requests/counts")
def request_counts(principal: Principal = Depends(require_any("request:review", "request:bill:create", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.request_counts(db, principal))


@router.get("/requests/salesmen")
def request_salesmen(principal: Principal = Depends(require_any("request:review", "request:bill:create")), db: Session = Depends(get_db)):
    return out(svc.salesman_options(db, principal))
