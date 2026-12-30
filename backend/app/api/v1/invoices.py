from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Request, Response
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.core.db import get_db
from app.core.errors import AppError
from app.core.ratelimit import rate_limit
from app.schemas.common import to_camel_dict
from app.schemas.invoices import InvoiceCancelIn, InvoiceDraftCreate, InvoiceDraftSave, InvoicePaymentIn, InvoiceShareIn
from app.security.principal import Principal
from app.services import invoices as svc
from app.services import payments as payment_svc
from app.storage.supabase import SupabaseStorage, get_storage

router = APIRouter(tags=["invoices"])
_KEY = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100, description="Optional: a retry with the same value returns the same draft")
STATUSES = "^(DRAFT|ISSUED|PARTIALLY_PAID|PAID|CANCELLED)$"


def out(value):
    return to_camel_dict(value)


def optional_storage(request: Request) -> SupabaseStorage | None:
    """Storage may be unconfigured or down: invoices still work, the PDF is simply rendered on demand and not stored."""
    factory = request.app.dependency_overrides.get(get_storage, get_storage)
    try:
        return factory()
    except AppError:
        return None


def _pdf_response(data: bytes, name: str, inline: bool) -> Response:
    disp = "inline" if inline else "attachment"
    return Response(content=data, media_type="application/pdf",
                    headers={"Content-Disposition": f'{disp}; filename="{name}"', "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff"})


@router.get("/invoices")
def list_invoices(status: str | None = Query(default=None, pattern=STATUSES), customer_id: UUID | None = Query(default=None, alias="customerId"),
                  search: str | None = Query(default=None, max_length=100), date_from: date | None = Query(default=None, alias="dateFrom"),
                  date_to: date | None = Query(default=None, alias="dateTo"), source: str | None = Query(default=None, pattern="^(ORDER|MANUAL)$"),
                  kind: str | None = Query(default=None, pattern="^(LINE|DIRECT)$"),
                  limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
                  principal: Principal = Depends(require("invoice:read")), db: Session = Depends(get_db)):
    return out(svc.list_invoices(db, principal, status=status, customer_id=customer_id, search=search, date_from=date_from, date_to=date_to, source=source, limit=limit, offset=offset, kind=kind))


@router.post("/invoices", status_code=201)
def create_draft(body: InvoiceDraftCreate, response: Response, key: str | None = _KEY, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    invoice, replayed = svc.create_draft(db, principal, body, key)
    if replayed:
        response.status_code = 200
        response.headers["Idempotent-Replay"] = "true"
    return out(invoice)


@router.get("/invoices/lookup/products")
def lookup_products(search: str | None = Query(default=None, max_length=100), all_products: bool = Query(default=False, alias="all"), principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    """all=true returns the whole billable catalogue (approved products with a case size); otherwise the first 40 matches."""
    return out(svc.lookup_products(db, search, limit=None if all_products else 40))


@router.get("/invoices/lookup/customers")
def lookup_customers(search: str | None = Query(default=None, max_length=100), route_id: UUID | None = Query(default=None, alias="routeId"),
                     principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return out(svc.lookup_customers(db, search, route_id=route_id))


@router.get("/invoices/{invoice_id}")
def get_invoice(invoice_id: UUID, principal: Principal = Depends(require("invoice:read")), db: Session = Depends(get_db)):
    return out(svc.get_invoice(db, principal, invoice_id))


@router.put("/invoices/{invoice_id}")
def save_draft(invoice_id: UUID, body: InvoiceDraftSave, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return out(svc.save_draft(db, principal, invoice_id, body))


@router.post("/invoices/{invoice_id}/issue")
def issue(invoice_id: UUID, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db), storage: SupabaseStorage | None = Depends(optional_storage)):
    return out(svc.issue_invoice(db, principal, storage, invoice_id))


@router.post("/invoices/{invoice_id}/cancel")
def cancel(invoice_id: UUID, body: InvoiceCancelIn, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db),
           storage: SupabaseStorage | None = Depends(optional_storage)):
    return out(svc.cancel_invoice(db, principal, storage, invoice_id, body.reason))   # the database lets only the administrator cancel an issued invoice


@router.post("/invoices/{invoice_id}/reissue", status_code=201)
def reissue(invoice_id: UUID, key: str | None = _KEY, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return out(svc.reissue_invoice(db, principal, invoice_id, key))


@router.post("/invoices/{invoice_id}/payments", status_code=201)
def record_payment(invoice_id: UUID, body: InvoicePaymentIn, key: str | None = _KEY, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return out(svc.record_payment(db, principal, invoice_id, body, key))


@router.get("/invoices/{invoice_id}/payable")
def payable(invoice_id: UUID, principal: Principal = Depends(require_any("invoice:manage", "payment:collect")), db: Session = Depends(get_db)):
    return out(payment_svc.payable(db, principal, invoice_id))


@router.get("/invoices/{invoice_id}/pdf")
def pdf(invoice_id: UUID, download: bool = Query(default=False), principal: Principal = Depends(require("invoice:read")), db: Session = Depends(get_db),
        storage: SupabaseStorage | None = Depends(optional_storage)):
    data, name, _ = svc.ensure_pdf(db, storage, principal, invoice_id)
    return _pdf_response(data, name, inline=not download)


@router.post("/invoices/{invoice_id}/share", status_code=201)
def share(invoice_id: UUID, body: InvoiceShareIn, request: Request, principal: Principal = Depends(require("invoice:share")), db: Session = Depends(get_db),
          storage: SupabaseStorage | None = Depends(optional_storage)):
    return out(svc.create_share(db, principal, storage, invoice_id, body.hours, str(request.base_url)))


@router.delete("/invoices/{invoice_id}/share")
def revoke_share(invoice_id: UUID, principal: Principal = Depends(require("invoice:manage")), db: Session = Depends(get_db)):
    return {"revoked": svc.revoke_shares(db, principal, invoice_id)}


# No sign-in: the unguessable link token is the credential (SHA-256 only is stored; expires; revocable; cancelled invoices stop resolving).
@router.get("/public/invoices/{token}/pdf", dependencies=[Depends(rate_limit("share-pdf", 30))])
def public_pdf(token: str, db: Session = Depends(get_db), storage: SupabaseStorage | None = Depends(optional_storage)):
    data, name = svc.public_pdf(db, storage, token)
    return _pdf_response(data, name, inline=True)
