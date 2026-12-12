from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.common import to_camel_dict
from app.schemas.deliveries import CompleteIn, RecordIn, ReviewIn
from app.security.principal import Principal
from app.services import deliveries as svc

router = APIRouter(prefix="/deliveries", tags=["deliveries"])
_KEY = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100, description="A retry with the same value returns the original attempt instead of recording a second one")
_READ, _RECORD, _REVIEW = require("delivery:read"), require("delivery:record"), require("delivery:review")


def out(v):
    return to_camel_dict(v)


@router.get("")
def list_deliveries(stage: str | None = Query(default=None, pattern="^(active|review|delivered|closed)$"),
                    status: str | None = Query(default=None, pattern="^(PENDING|SCHEDULED|OUT_FOR_DELIVERY|DELIVERED|PARTIALLY_DELIVERED|FAILED|CANCELLED)$"),
                    salesman_id: UUID | None = Query(default=None, alias="salesmanId"), search: str | None = Query(default=None, max_length=100),
                    limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0), principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_deliveries(db, principal, stage=stage, status=status, salesman_id=salesman_id, search=search, limit=limit, offset=offset))


@router.get("/counts")
def counts(principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.counts(db, principal))


@router.post("/reminders/run")
def run_reminders(principal: Principal = Depends(_REVIEW), db: Session = Depends(get_db)):
    return out(svc.run_reminders(db, principal))


@router.get("/order-reminders")
def order_reminders(principal: Principal = Depends(_REVIEW), db: Session = Depends(get_db)):
    return out(svc.list_order_reminders(db, principal))


@router.post("/order-reminders/{order_id}/acknowledge")
def acknowledge_order(order_id: UUID, principal: Principal = Depends(_REVIEW), db: Session = Depends(get_db)):
    return out(svc.acknowledge_order(db, principal, order_id))


@router.get("/{delivery_id}")
def get_delivery(delivery_id: UUID, principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.get_delivery(db, principal, delivery_id))


@router.post("/{delivery_id}/attempts", status_code=201)
def record(delivery_id: UUID, body: RecordIn, key: str | None = _KEY, principal: Principal = Depends(_RECORD), db: Session = Depends(get_db)):
    return out(svc.record(db, principal, delivery_id, body, key))


@router.post("/{delivery_id}/complete", status_code=201)
def complete(delivery_id: UUID, body: CompleteIn, key: str | None = _KEY, principal: Principal = Depends(_RECORD), db: Session = Depends(get_db)):
    return out(svc.complete(db, principal, delivery_id, body, key))


@router.post("/{delivery_id}/review")
def review(delivery_id: UUID, body: ReviewIn, principal: Principal = Depends(_REVIEW), db: Session = Depends(get_db)):
    return out(svc.review(db, principal, delivery_id, body))


@router.post("/{delivery_id}/reminders/acknowledge")
def acknowledge(delivery_id: UUID, principal: Principal = Depends(_REVIEW), db: Session = Depends(get_db)):
    return out(svc.acknowledge(db, principal, delivery_id))
