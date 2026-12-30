from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Request
from sqlalchemy.orm import Session

from app.api.deps import get_principal, require, require_any
from app.core.db import get_db
from app.core.errors import AppError
from app.schemas.common import to_camel_dict
from app.schemas.payments import CancelIn, CollectionIn, ReasonIn, ReferenceIn
from app.security.principal import Principal
from app.services import payments as svc

# Payments is deliberately PAUSED (it stays visible in the apps but does nothing). While it is paused:
#   * the field role (Salesman) has no access to ANY payment endpoint, and
#   * NO role can change anything through the payments API: every mutation (collection, submit, cancel, reference, verify, reject, flag, reversal
#     request, reversal, decline) is refused for everybody, so the paused feature cannot be driven through the API even by an administrator.
# Admin and Office Staff keep GET access as a read-only audit view (customers keep reading their own payments). The guard sits on the whole router,
# so a new endpoint is covered automatically and the refusal comes before any validation or lookup.
# Flip PAYMENTS_PAUSED to False when the feature is released.
PAYMENTS_PAUSED = False
_READ_ONLY_METHODS = ("GET", "HEAD", "OPTIONS")


def _paused_for_field_staff(request: Request, principal: Principal = Depends(get_principal)) -> None:
    if PAYMENTS_PAUSED and (principal.role == "SALESMAN" or request.method not in _READ_ONLY_METHODS):
        raise AppError(403, "PAYMENTS_PAUSED", "Payments is paused")


router = APIRouter(tags=["payments"], dependencies=[Depends(_paused_for_field_staff)])
_KEY = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100, description="A retry with the same value returns the original collection instead of recording a second one")
STATUSES = "^(PENDING|CONFIRMED|REJECTED|REVERSED|CANCELLED|FAILED)$"
_READ = require("payment:read")


def out(v):
    return to_camel_dict(v)


@router.get("/payments")
def list_payments(status: str | None = Query(default=None, pattern=STATUSES), stage: str | None = Query(default=None, pattern="^(awaiting|open)$"),
                  customer_id: UUID | None = Query(default=None, alias="customerId"), invoice_id: UUID | None = Query(default=None, alias="invoiceId"),
                  search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                  principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_payments(db, principal, status=status, stage=stage, customer_id=customer_id, invoice_id=invoice_id, search=search, limit=limit, offset=offset))


@router.get("/payments/counts")
def counts(principal: Principal = Depends(require_any("payment:verify", "payment:collect")), db: Session = Depends(get_db)):
    return out(svc.counts(db, principal))


@router.get("/payments/daily")
def daily(day: date | None = Query(default=None, alias="date"), principal: Principal = Depends(require_any("payment:verify", "payment:collect")), db: Session = Depends(get_db)):
    return out(svc.daily_report(db, principal, day))


@router.get("/payments/day-sheet")
def day_sheet(day: date | None = Query(default=None, alias="date"), principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    return out(svc.day_sheet(db, day))


@router.get("/payments/rules")
def rules(principal: Principal = Depends(require_any("payment:read", "payment:verify", "payment:collect")), db: Session = Depends(get_db)):
    return out(svc.rules(db))


@router.get("/payments/reversals")
def reversals(status: str | None = Query(default=None, pattern="^(REQUESTED|EXECUTED|DECLINED)$"), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
              principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    return out(svc.list_reversals(db, principal, status=status, limit=limit, offset=offset))


@router.get("/payments/{payment_id}")
def get_payment(payment_id: UUID, principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.get_payment(db, principal, payment_id))


@router.post("/invoices/{invoice_id}/collections", status_code=201)
def record_collection(invoice_id: UUID, body: CollectionIn, key: str | None = _KEY, principal: Principal = Depends(require("payment:collect")), db: Session = Depends(get_db)):
    return out(svc.record_collection(db, principal, invoice_id, body, key))


@router.post("/payments/{payment_id}/submit")
def submit(payment_id: UUID, principal: Principal = Depends(require("payment:collect")), db: Session = Depends(get_db)):
    return out(svc.submit(db, principal, payment_id))


@router.post("/payments/{payment_id}/cancel")
def cancel(payment_id: UUID, body: CancelIn | None = None, principal: Principal = Depends(require("payment:collect")), db: Session = Depends(get_db)):
    return out(svc.cancel(db, principal, payment_id, body.reason if body else None))


@router.patch("/payments/{payment_id}/reference")
def update_reference(payment_id: UUID, body: ReferenceIn, principal: Principal = Depends(require("payment:collect")), db: Session = Depends(get_db)):
    return out(svc.update_reference(db, principal, payment_id, body.reference))


@router.post("/payments/{payment_id}/verify")
def verify(payment_id: UUID, principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    return out(svc.verify(db, principal, payment_id))


@router.post("/payments/{payment_id}/reject")
def reject(payment_id: UUID, body: ReasonIn, principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    return out(svc.reject(db, principal, payment_id, body.reason))


@router.post("/payments/{payment_id}/flag")
def flag(payment_id: UUID, body: ReasonIn, principal: Principal = Depends(require("payment:verify")), db: Session = Depends(get_db)):
    return out(svc.flag(db, principal, payment_id, body.reason))


@router.post("/payments/{payment_id}/reversal-request")
def request_reversal(payment_id: UUID, body: ReasonIn, principal: Principal = Depends(require("payment:reversal:request")), db: Session = Depends(get_db)):
    return out(svc.request_reversal(db, principal, payment_id, body.reason))


@router.post("/payments/{payment_id}/reverse")
def reverse(payment_id: UUID, body: ReasonIn, principal: Principal = Depends(require("payment:reverse")), db: Session = Depends(get_db)):
    return out(svc.reverse(db, principal, payment_id, body.reason))


@router.post("/payments/reversals/{request_id}/decline")
def decline(request_id: UUID, body: ReasonIn, principal: Principal = Depends(require("payment:reverse")), db: Session = Depends(get_db)):
    return out(svc.decline_reversal(db, principal, request_id, body.reason))
