from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require
from app.api.v1.invoices import optional_storage
from app.core.db import get_db
from app.schemas.common import to_camel_dict
from app.schemas.dispatch import DispatchCancelIn, DispatchCreate, PreviewIn
from app.security.principal import Principal
from app.services import dispatch as svc
from app.services import invoices as invoice_svc
from app.services.dispatch_pdf import render_dispatch_sheet
from app.storage.supabase import SupabaseStorage

router = APIRouter(prefix="/dispatches", tags=["dispatches"])
_KEY = Header(default=None, alias="Idempotency-Key", min_length=8, max_length=100, description="A retry with the same value returns the same dispatch and queues no second notification")
_READ, _MANAGE, _CANCEL = require("dispatch:read"), require("dispatch:manage"), require("dispatch:cancel")


def out(v):
    return to_camel_dict(v)


@router.get("/eligible-invoices")
def eligible(route_ids: list[UUID] = Query(default=[], alias="routeIds"), all_routes: bool = Query(default=False, alias="allRoutes"), date_from: date | None = Query(default=None, alias="dateFrom"),
             date_to: date | None = Query(default=None, alias="dateTo"), search: str | None = Query(default=None, max_length=100), limit: int = Query(default=100, ge=1, le=200),
             principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.eligible_invoices(db, principal, route_ids=route_ids, all_routes=all_routes, date_from=date_from, date_to=date_to, search=search, limit=limit))


@router.get("/vehicles")
def vehicles(principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return out(svc.vehicle_options(db))


@router.post("/preview")
def preview(body: PreviewIn, principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.preview(db, body.invoice_ids))


@router.post("", status_code=201)
def create(body: DispatchCreate, response: Response, key: str | None = _KEY, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    d, created = svc.create_dispatch(db, principal, body, key)
    response.status_code = 201 if created else 200
    return out(d)


@router.get("")
def list_(status: str | None = Query(default=None, pattern="^(OUT_FOR_DELIVERY|COMPLETED|CANCELLED)$"), date_from: date | None = Query(default=None, alias="dateFrom"),
          date_to: date | None = Query(default=None, alias="dateTo"), search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200),
          offset: int = Query(default=0, ge=0), principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.list_dispatches(db, principal, status=status, date_from=date_from, date_to=date_to, search=search, limit=limit, offset=offset))


@router.get("/{dispatch_id}")
def get(dispatch_id: UUID, principal: Principal = Depends(_READ), db: Session = Depends(get_db)):
    return out(svc.get_dispatch(db, principal, dispatch_id))


@router.get("/{dispatch_id}/sheet")
def sheet(dispatch_id: UUID, download: bool = Query(default=False), principal: Principal = Depends(_READ), db: Session = Depends(get_db),
          storage: SupabaseStorage | None = Depends(optional_storage)):
    d = svc.get_dispatch(db, principal, dispatch_id)
    name = f"{d['dispatch_number']}.pdf"
    return Response(content=render_dispatch_sheet(d, *svc_agency(db, storage)), media_type="application/pdf",
                    headers={"Content-Disposition": f'{"attachment" if download else "inline"}; filename="{name}"', "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff"})


@router.post("/{dispatch_id}/complete")
def complete(dispatch_id: UUID, principal: Principal = Depends(_MANAGE), db: Session = Depends(get_db)):
    return out(svc.complete_dispatch(db, principal, dispatch_id))


@router.post("/{dispatch_id}/cancel")
def cancel(dispatch_id: UUID, body: DispatchCancelIn, principal: Principal = Depends(_CANCEL), db: Session = Depends(get_db)):
    return out(svc.cancel_dispatch(db, principal, dispatch_id, body.reason))


def svc_agency(db: Session, storage: SupabaseStorage | None) -> tuple[str, bytes | None]:
    """The agency name and logo from the saved Agency Profile; the sheet prints without a logo when none is saved or storage is unavailable."""
    from sqlalchemy import text
    row = db.execute(text("select display_name, logo_file_id from agency_profile limit 1")).first()
    return (row[0] or "Agency", invoice_svc._fetch_logo(db, storage, row[1])) if row else ("Agency", None)
