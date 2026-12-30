from sqlalchemy import text
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, bad_request, not_found
from app.models import AgencyProfile, FileAssets
from app.schemas.agency import AgencyProfileOut
from app.security.principal import Principal
from app.services.files import discard_file
from app.storage.supabase import SupabaseStorage


def get_profile(db: Session) -> AgencyProfile:
    p = db.get(AgencyProfile, 1)  # the single agency row
    if p is None:
        raise AppError(404, "PROFILE_NOT_CONFIGURED", "The agency profile has not been set up yet")
    return p


_EXTRA = ("locality", "district", "upi_id", "upi_payee_name", "fssai_number", "invoice_declaration", "bank_name", "bank_account_number", "bank_ifsc")  # optional columns added by the proposed migrations 0011, 0015 and 0017


def extra_columns_present(db: Session) -> set[str]:
    """Which of the optional columns exist yet. Until a migration is applied its fields are not stored (reads give null, a non-empty write is refused)."""
    rows = db.execute(text("select column_name from information_schema.columns where table_schema = 'public' and table_name = 'agency_profile' "
                           "and column_name = any(:c)"), {"c": list(_EXTRA)}).all()
    return {r[0] for r in rows}


def profile_payload(db: Session, p: AgencyProfile) -> dict:
    out = {k: getattr(p, k, None) for k in AgencyProfileOut.model_fields if k not in _EXTRA}
    extra = {k: None for k in _EXTRA}
    present = [c for c in _EXTRA if c in extra_columns_present(db)]
    if present:
        row = db.execute(text(f"select {', '.join(present)} from agency_profile where id = 1")).mappings().first()  # names come from the fixed tuple above
        if row is not None:
            extra.update({k: row[k] for k in present})
    return {**out, **extra}


def upsert_profile(db: Session, principal: Principal, req) -> AgencyProfile:
    p = db.get(AgencyProfile, 1)
    data = req.model_dump()
    extra = {k: data.pop(k) for k in _EXTRA}
    present = extra_columns_present(db)
    missing = [k for k, v in extra.items() if k in req.model_fields_set and v and k not in present]
    if missing:
        raise bad_request("ADDRESS_DETAIL_NOT_AVAILABLE", "These details cannot be saved yet: the database update that adds them has not been applied (" + ", ".join(missing) + ")")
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
    db.flush()
    for k in _EXTRA:
        if k in req.model_fields_set and k in present:
            db.execute(text(f"update agency_profile set {k} = :v where id = 1"), {"v": extra[k]})  # column name is from the fixed tuple above
    audit(db, actor_id=principal.user_id, action="agency.profile_saved", entity_type="agency_profile", detail={"fields": sorted(data)})
    db.commit()
    return p


def set_logo(db: Session, principal: Principal, file_id, storage: SupabaseStorage) -> AgencyProfile:
    p = get_profile(db)
    f = db.get(FileAssets, file_id)
    if f is None or f.bucket_name != "agency-assets" or f.upload_status != "UPLOADED" or f.owner_user_id != principal.user_id:
        raise bad_request("INVALID_LOGO", "Upload the logo first and use the file you uploaded")
    old_id = p.logo_file_id
    p.logo_file_id, p.updated_by = f.id, principal.user_id
    f.entity_type = "agency_profile"
    audit(db, actor_id=principal.user_id, action="agency.logo_set", entity_type="agency_profile", detail={"file": str(f.id)})
    db.commit()
    # Only now that the new logo is saved is the previous one removed (best effort: a cleanup failure never undoes the change).
    if old_id and old_id != f.id:
        old = db.get(FileAssets, old_id)
        if old is not None and old.bucket_name == "agency-assets":
            discard_file(db, storage, old_id)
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
    return {"display_name": full["display_name"], "legal_name": _clean(full.get("legal_name")), "owner_name": _clean(full.get("owner_name")), "gstin": _clean(full.get("gstin")), "upi_id": _clean(full.get("upi_id")), "upi_payee_name": _clean(full.get("upi_payee_name")),
            "phone": _clean(full.get("phone")), "email": _clean(full.get("email")), "address_block": ", ".join(x for x in parts if x) or None, "logo_file_id": full.get("logo_file_id"),
            **{k: _clean(full.get(k)) for k in ("address_line1", "address_line2", "locality", "city", "district", "state", "fssai_number", "bank_name", "bank_account_number", "bank_ifsc")}, "postal_code": pin}
