from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, bad_request, not_found
from app.models import AgencyProfile, FileAssets
from app.schemas.agency import AgencyProfileOut
from app.security.principal import Principal


def get_profile(db: Session) -> AgencyProfile:
    p = db.get(AgencyProfile, 1)  # the single agency row
    if p is None:
        raise AppError(404, "PROFILE_NOT_CONFIGURED", "The agency profile has not been set up yet")
    return p


def profile_payload(db: Session, p: AgencyProfile) -> dict:
    return {k: getattr(p, k) for k in AgencyProfileOut.model_fields}


def upsert_profile(db: Session, principal: Principal, req) -> AgencyProfile:
    p = db.get(AgencyProfile, 1)
    data = req.model_dump()
    if "owner_name" not in req.model_fields_set:
        data.pop("owner_name")  # omitted means "leave as it is", not "erase"
    elif data["owner_name"] is not None:
        data["owner_name"] = data["owner_name"].strip()
    if p is None:
        p = AgencyProfile(id=1, **data, updated_by=principal.user_id)
        db.add(p)
    else:
        for k, v in data.items():
            setattr(p, k, v)
        p.updated_by = principal.user_id
    audit(db, actor_id=principal.user_id, action="agency.profile_saved", entity_type="agency_profile", detail={"fields": sorted(data)})
    db.commit()
    return p


def set_logo(db: Session, principal: Principal, file_id) -> AgencyProfile:
    p = get_profile(db)
    f = db.get(FileAssets, file_id)
    if f is None or f.bucket_name != "agency-assets" or f.upload_status != "UPLOADED" or f.owner_user_id != principal.user_id:
        raise bad_request("INVALID_LOGO", "Upload the logo first and use the file you uploaded")
    p.logo_file_id, p.updated_by = f.id, principal.user_id
    f.entity_type = "agency_profile"
    audit(db, actor_id=principal.user_id, action="agency.logo_set", entity_type="agency_profile", detail={"file": str(f.id)})
    db.commit()
    return p
