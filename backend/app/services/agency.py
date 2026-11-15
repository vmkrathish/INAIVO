from sqlalchemy import text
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


_EXTRA = ("locality", "district")  # village / locality and district: columns added by the proposed migration 0011


def extra_columns_supported(db: Session) -> bool:
    """True once migration 0011 is applied. Until then the two fields are simply not stored (reads give null, a non-empty write is refused)."""
    return bool(db.execute(text("select count(*) = 2 from information_schema.columns where table_schema = 'public' and table_name = 'agency_profile' "
                                "and column_name in ('locality', 'district')")).scalar())


def profile_payload(db: Session, p: AgencyProfile) -> dict:
    out = {k: getattr(p, k, None) for k in AgencyProfileOut.model_fields if k not in _EXTRA}
    extra = {"locality": None, "district": None}
    if extra_columns_supported(db):
        row = db.execute(text("select locality, district from agency_profile where id = 1")).first()
        if row is not None:
            extra = {"locality": row[0], "district": row[1]}
    return {**out, **extra}


def upsert_profile(db: Session, principal: Principal, req) -> AgencyProfile:
    p = db.get(AgencyProfile, 1)
    data = req.model_dump()
    extra = {k: data.pop(k) for k in _EXTRA}
    supported = extra_columns_supported(db)
    if not supported and any(v for k, v in extra.items() if k in req.model_fields_set):
        raise bad_request("ADDRESS_DETAIL_NOT_AVAILABLE", "Village / locality and district cannot be saved yet: the database update that adds them has not been applied")
    if "city" not in req.model_fields_set:
        data.pop("city")  # the apps no longer edit City: omitted means "leave as it is"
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
    if supported:
        db.flush()
        for k in _EXTRA:
            if k in req.model_fields_set:
                db.execute(text(f"update agency_profile set {k} = :v where id = 1"), {"v": extra[k]})  # column name is from the fixed tuple above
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


_COUNTRIES = {"IN": "India"}


def _clean(v) -> str | None:
    v = (v or "").strip() if isinstance(v, str) else v
    return v or None


def card_payload(db: Session, p: AgencyProfile) -> dict:
    """The read-only business-identity card, built from the stored profile (nothing hardcoded)."""
    full = profile_payload(db, p)
    pin = _clean(full.get("postal_code"))
    state = _clean(full.get("state"))
    last = " - ".join(x for x in (state, pin) if x) or None
    cc = _clean(full.get("country_code"))
    parts = [_clean(full.get("address_line1")), _clean(full.get("address_line2")), _clean(full.get("locality")), _clean(full.get("district")), last,
             _COUNTRIES.get((cc or "").upper(), cc)]
    return {"display_name": full["display_name"], "legal_name": _clean(full.get("legal_name")), "owner_name": _clean(full.get("owner_name")), "gstin": _clean(full.get("gstin")),
            "phone": _clean(full.get("phone")), "email": _clean(full.get("email")), "address_block": ", ".join(x for x in parts if x) or None, "logo_file_id": full.get("logo_file_id")}
