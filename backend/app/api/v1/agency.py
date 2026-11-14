from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.agency import AgencyProfileIn, AgencyProfileOut, SetLogoRequest
from app.security.principal import Principal
from app.services import agency as svc

router = APIRouter(prefix="/agency", tags=["agency"])


@router.get("/profile", response_model=AgencyProfileOut)
def get_profile(principal: Principal = Depends(require("agency:read")), db: Session = Depends(get_db)):
    return svc.profile_payload(db, svc.get_profile(db))


@router.put("/profile", response_model=AgencyProfileOut)
def save_profile(body: AgencyProfileIn, principal: Principal = Depends(require("agency:write")), db: Session = Depends(get_db)):
    return svc.profile_payload(db, svc.upsert_profile(db, principal, body))


@router.put("/logo", response_model=AgencyProfileOut)
def set_logo(body: SetLogoRequest, principal: Principal = Depends(require("agency:write")), db: Session = Depends(get_db)):
    return svc.profile_payload(db, svc.set_logo(db, principal, body.file_id))
