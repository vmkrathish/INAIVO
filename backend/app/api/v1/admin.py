from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.core.errors import not_found
from app.schemas.auth import PasswordResetApproved, PasswordResetCount, PasswordResetDecision, PasswordResetRequestOut
from app.schemas.catalogue import ApprovalsOut, LookupOut, MasterIn, MasterOut
from app.security.principal import Principal
from app.services import approvals, dashboard, masters
from app.services import password_reset as reset

router = APIRouter(tags=["admin"])


@router.get("/dashboard")
def get_dashboard(route_id: UUID | None = Query(default=None, alias="routeId"), principal: Principal = Depends(require("dashboard:read")), db: Session = Depends(get_db)):
    """Optional routeId narrows the customer and sales figures to the shops on that route; an unknown route is a 404."""
    from app.schemas.common import to_camel_dict

    if route_id is not None and db.execute(text("select 1 from routes where id = :r"), {"r": route_id}).first() is None:
        raise not_found("Route")
    return to_camel_dict(dashboard.build(db, principal, route_id))


@router.get("/approvals", response_model=ApprovalsOut)
def get_approvals(principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    return approvals.pending(db, cost_visible=principal.has("product:approve"))


def _kind(kind: str) -> str:
    if kind not in masters.KINDS:
        raise HTTPException(404, "Unknown list")
    return kind


@router.get("/masters/{kind}", response_model=list[MasterOut])
def list_masters(kind: str, principal: Principal = Depends(require("product:write")), db: Session = Depends(get_db)):
    return masters.list_masters(db, _kind(kind))


@router.post("/masters/{kind}", response_model=MasterOut, status_code=201)
def create_master(kind: str, body: MasterIn, principal: Principal = Depends(require("master:write")), db: Session = Depends(get_db)):
    return masters.create_master(db, principal, _kind(kind), body)


@router.put("/masters/{kind}/{item_id}", response_model=MasterOut)
def update_master(kind: str, item_id: UUID, body: MasterIn, principal: Principal = Depends(require("master:write")), db: Session = Depends(get_db)):
    return masters.update_master(db, principal, _kind(kind), item_id, body)


@router.get("/lookups/routes", response_model=list[LookupOut])
def routes(principal: Principal = Depends(require("user:read")), db: Session = Depends(get_db)):
    return masters.routes(db)


@router.get("/lookups/vehicles", response_model=list[LookupOut])
def vehicles(principal: Principal = Depends(require("user:read")), db: Session = Depends(get_db)):
    return masters.vehicles(db)


@router.get("/password-reset-requests", response_model=list[PasswordResetRequestOut])
def list_password_resets(status: str | None = None, principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    return reset.list_requests(db, principal, status)


@router.get("/password-reset-requests/count", response_model=PasswordResetCount)
def password_reset_count(principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    return {"pending": reset.pending_count(db, principal)}


@router.post("/password-reset-requests/{request_id}/approve", response_model=PasswordResetApproved)
def approve_password_reset(request_id: UUID, body: PasswordResetDecision, principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    """Approves the request and returns a one-time reset code, this once. It does not change anyone's password."""
    return reset.approve(db, principal, request_id, body.admin_notes)


@router.post("/password-reset-requests/{request_id}/reject", status_code=204)
def reject_password_reset(request_id: UUID, body: PasswordResetDecision, principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    from fastapi import Response

    reset.reject(db, principal, request_id, body.admin_notes)
    return Response(status_code=204)
