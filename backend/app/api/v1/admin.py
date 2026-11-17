from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.catalogue import ApprovalsOut, LookupOut, MasterIn, MasterOut
from app.security.principal import Principal
from app.services import approvals, dashboard, masters

router = APIRouter(tags=["admin"])


@router.get("/dashboard")
def get_dashboard(principal: Principal = Depends(require("dashboard:read")), db: Session = Depends(get_db)):
    from app.schemas.common import to_camel_dict

    return to_camel_dict(dashboard.build(db, principal))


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
