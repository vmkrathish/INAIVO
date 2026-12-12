from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.settings import SettingsUpdate
from app.security.principal import Principal
from app.services import settings as svc

router = APIRouter(prefix="/settings", tags=["settings"])


@router.get("")
def read_settings(principal: Principal = Depends(require("settings:read")), db: Session = Depends(get_db)):
    """Admin and office staff. Customers and salesmen have no settings screen and no access."""
    out = svc.list_settings(db)
    out["canEdit"] = principal.has("settings:write")
    return out


@router.put("")
def save_settings(body: SettingsUpdate, principal: Principal = Depends(require("settings:write")), db: Session = Depends(get_db)):
    out = svc.update_settings(db, principal, body.values, body.reason)
    out["canEdit"] = True
    return out
