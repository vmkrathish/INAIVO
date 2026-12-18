from uuid import UUID

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.core.db import get_db
from app.schemas.common import to_camel_dict
from app.schemas.requests import CustomerRequestCreate, RequestApprove, RequestReject
from app.security.principal import Principal
from app.services import requests as svc

router = APIRouter(tags=["requests"])


def out(value):
    return to_camel_dict(value)


# ---- customer requests: salesman submits, office / administrator reviews -------------------------------------------------------------------------------------------
@router.get("/customer-requests")
def list_customer_requests(status: str | None = Query(default=None, pattern="^(PENDING|APPROVED|REJECTED)$"), request_type: str | None = Query(default=None, alias="requestType", pattern="^(NEW_CUSTOMER|LOCATION_UPDATE)$"),
                           search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                           principal: Principal = Depends(require_any("request:review", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.list_customer_requests(db, principal, status=status, request_type=request_type, search=search, limit=limit, offset=offset))


@router.post("/customer-requests", status_code=201)
def create_customer_request(body: CustomerRequestCreate, principal: Principal = Depends(require("request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.create_customer_request(db, principal, body))


@router.get("/customer-requests/{request_id}")
def get_customer_request(request_id: UUID, principal: Principal = Depends(require_any("request:review", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.get_customer_request(db, principal, request_id))


@router.post("/customer-requests/{request_id}/approve")
def approve_customer_request(request_id: UUID, body: RequestApprove, principal: Principal = Depends(require("request:review")), db: Session = Depends(get_db)):
    return out(svc.approve_customer_request(db, principal, request_id, body))


@router.post("/customer-requests/{request_id}/reject")
def reject_customer_request(request_id: UUID, body: RequestReject, principal: Principal = Depends(require("request:review")), db: Session = Depends(get_db)):
    return out(svc.reject_customer_request(db, principal, request_id, body.reason))


@router.get("/requests/counts")
def request_counts(principal: Principal = Depends(require_any("request:review", "request:customer:create")), db: Session = Depends(get_db)):
    return out(svc.request_counts(db, principal))
