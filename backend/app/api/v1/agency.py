from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.agency import AgencyCardOut, AgencyProfileIn, AgencyProfileOut, SetLogoRequest
from app.security.principal import Principal
from app.services import agency as svc
from app.storage.supabase import SupabaseStorage, get_storage

router = APIRouter(prefix="/agency", tags=["agency"])


@router.get("/profile", response_model=AgencyProfileOut | AgencyCardOut)
def get_profile(principal: Principal = Depends(require("agency:read")), db: Session = Depends(get_db)):
    """The administrator gets the full, editable profile. Everyone else gets the read-only identity card: no invoice or tax configuration leaves the server."""
    profile = svc.get_profile(db)
    if principal.has("agency:write"):
        return svc.profile_payload(db, profile)
    card = svc.card_payload(db, profile)
    if principal.role in ("SALESMAN", "CUSTOMER"):   # they have no Agency Profile screen: the name and logo shown in the app header plus the public UPI payment details.
        # A salesman also prints the customer's receipt, so he gets the address, phone and GSTIN that go on it.
        # (the UPI id and payee name stay: salesmen collect and customers pay with them, and they are public payment details)
        printed = ("phone", "gstin", "address_line1", "address_line2", "locality", "city", "postal_code") if principal.role == "SALESMAN" else ()
        return {k: card[k] for k in ("display_name", "logo_file_id", "upi_id", "upi_payee_name") + printed}
    return card


@router.put("/profile", response_model=AgencyProfileOut)
def save_profile(body: AgencyProfileIn, principal: Principal = Depends(require("agency:write")), db: Session = Depends(get_db)):
    return svc.profile_payload(db, svc.upsert_profile(db, principal, body))


@router.put("/logo", response_model=AgencyProfileOut)
def set_logo(body: SetLogoRequest, principal: Principal = Depends(require("agency:write")), db: Session = Depends(get_db),
             storage: SupabaseStorage = Depends(get_storage)):
    return svc.profile_payload(db, svc.set_logo(db, principal, body.file_id, storage))
