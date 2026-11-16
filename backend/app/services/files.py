import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, forbidden, not_found
from app.models import FileAssets, Invoices, Returns
from app.security.principal import Principal
from app.storage.supabase import SupabaseStorage, safe_name, validate_upload

ENTITY_MODELS = {"invoice": Invoices, "return": Returns}


def request_upload(db: Session, storage: SupabaseStorage, principal: Principal, req) -> dict:
    rule, ext = validate_upload(req.purpose, req.filename, req.mime_type, req.size_bytes)
    if not principal.has(rule.permission):
        raise forbidden()
    if req.entity_type or req.entity_id:
        model = ENTITY_MODELS.get(req.entity_type or "")
        if model is None or req.entity_id is None or db.get(model, req.entity_id) is None:  # row-level security hides records the user may not see
            raise not_found("Related record")
    if req.purpose == "agency_logo":
        _drop_stale_pending(db, storage, principal)
    path = f"{rule.prefix}/{uuid.uuid4()}.{ext}"  # the client's file name is never used in the path
    asset = FileAssets(bucket_name=rule.bucket, object_path=path, original_filename=safe_name(req.filename), mime_type=req.mime_type.lower(),
                       file_size_bytes=req.size_bytes, owner_user_id=principal.user_id, entity_type=req.entity_type, entity_id=req.entity_id)
    db.add(asset)
    db.flush()
    signed = storage.signed_upload_url(rule.bucket, path)
    audit(db, actor_id=principal.user_id, action="file.upload_requested", entity_type="file", entity_id=asset.id, detail={"bucket": rule.bucket})
    db.commit()
    return {"file_id": asset.id, "bucket": rule.bucket, "path": path, **signed, "method": "PUT", "headers": {"Content-Type": asset.mime_type}}


def _drop_stale_pending(db: Session, storage: SupabaseStorage, principal: Principal) -> None:
    """Uploads that were requested but never confirmed (an abandoned or failed attempt) are removed after an hour, so they do not pile up in the free storage."""
    cutoff = datetime.now(timezone.utc) - timedelta(hours=1)
    stale = db.scalars(select(FileAssets).where(FileAssets.owner_user_id == principal.user_id, FileAssets.bucket_name == "agency-assets",
                                                FileAssets.upload_status == "PENDING", FileAssets.created_at < cutoff)).all()
    for a in stale:
        try:
            storage.delete(a.bucket_name, a.object_path)
        except Exception:  # noqa: BLE001
            pass
        db.delete(a)
    if stale:
        db.flush()


def confirm_upload(db: Session, storage: SupabaseStorage, principal: Principal, file_id: uuid.UUID) -> FileAssets:
    asset = db.scalar(select(FileAssets).where(FileAssets.id == file_id, FileAssets.owner_user_id == principal.user_id))
    if asset is None:
        raise not_found("File")
    if asset.upload_status == "UPLOADED":
        return asset
    info = storage.object_info(asset.bucket_name, asset.object_path)
    if info is None:
        raise AppError(409, "NOT_UPLOADED", "The file has not been uploaded yet")
    meta = info.get("metadata") or {}
    size = int(info.get("size") or meta.get("size") or 0)
    mime = str(info.get("content_type") or info.get("contentType") or meta.get("mimetype") or "").lower()
    if size != asset.file_size_bytes or mime != asset.mime_type:  # what arrived is not what was declared
        storage.delete(asset.bucket_name, asset.object_path)
        raise AppError(422, "FILE_MISMATCH", "The uploaded file does not match what was declared")
    asset.upload_status, asset.uploaded_at = "UPLOADED", datetime.now(timezone.utc)
    audit(db, actor_id=principal.user_id, action="file.uploaded", entity_type="file", entity_id=asset.id)
    db.commit()
    return asset


def download_url(db: Session, storage: SupabaseStorage, file_id: uuid.UUID) -> dict:
    asset = db.get(FileAssets, file_id)  # row-level security decides whether this user may see the file
    if asset is None or asset.upload_status != "UPLOADED":
        raise not_found("File")
    return {"file_id": asset.id, "url": storage.signed_download_url(asset.bucket_name, asset.object_path), "expires_in_seconds": storage.download_seconds,
            "filename": asset.original_filename, "mime_type": asset.mime_type}
