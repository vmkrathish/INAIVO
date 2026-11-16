import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.errors import AppError, forbidden, not_found
from app.models import FileAssets, Invoices, Returns
from app.security.principal import Principal
from app.storage.supabase import SupabaseStorage, safe_name, sniff_kind, validate_upload

ENTITY_MODELS = {"invoice": Invoices, "return": Returns}


def request_upload(db: Session, storage: SupabaseStorage, principal: Principal, req) -> dict:
    rule, ext = validate_upload(req.purpose, req.filename, req.mime_type, req.size_bytes)
    if not principal.has(rule.permission):
        raise forbidden()
    if req.entity_type or req.entity_id:
        model = ENTITY_MODELS.get(req.entity_type or "")
        if model is None or req.entity_id is None or db.get(model, req.entity_id) is None:  # row-level security hides records the user may not see
            raise not_found("Related record")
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
    stale = db.scalars(select(FileAssets).where(FileAssets.owner_user_id == principal.user_id,                                                 FileAssets.upload_status == "PENDING", FileAssets.created_at < cutoff)).all()
    for a in stale:
        try:
            storage.delete(a.bucket_name, a.object_path)
        except Exception:  # noqa: BLE001
            pass
        db.delete(a)
    if stale:
        db.flush()


def _verify_content(db: Session, storage: SupabaseStorage, asset: FileAssets) -> None:
    """The file's own first bytes must be a real picture (or PDF where a PDF is allowed) of the declared type. A name or a declared type can be wrong or forged."""
    r = storage.get_signed(storage.signed_download_url(asset.bucket_name, asset.object_path), headers={"Range": "bytes=0-31"})
    if r.status_code not in (200, 206):
        raise AppError(502, "STORAGE_ERROR", "The uploaded file could not be read back from storage. Please try again.")
    if sniff_kind(r.content[:32]) != asset.mime_type:
        try:
            storage.delete(asset.bucket_name, asset.object_path)
        finally:
            db.delete(asset)
            db.commit()
        raise AppError(422, "INVALID_IMAGE", "That file is not a valid PNG, JPEG or WebP image. Choose a different picture.")


def discard_file(db: Session, storage: SupabaseStorage, file_id) -> None:
    """Removes a replaced file from storage and the database. Best effort and only when nothing still points at it: a failure here never undoes the change that replaced it."""
    try:
        a = db.get(FileAssets, file_id)
        if a is None:
            return
        storage.delete(a.bucket_name, a.object_path)
        db.delete(a)
        db.commit()
    except Exception:  # noqa: BLE001
        db.rollback()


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
    _verify_content(db, storage, asset)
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


MAX_BATCH = 100


def download_urls(db: Session, storage: SupabaseStorage, ids: list[uuid.UUID]) -> dict:
    """Download links for many files in one request: one database read, then one storage call per bucket.
    Row-level security decides which files this user may see; files that are not visible or not uploaded are listed as missing."""
    ids = list(dict.fromkeys(ids))[:MAX_BATCH]
    rows = db.execute(select(FileAssets.id, FileAssets.bucket_name, FileAssets.object_path).where(FileAssets.id.in_(ids), FileAssets.upload_status == "UPLOADED")).all()
    db.rollback()                                   # the connection goes back to the pool before the storage call, not after it
    by_bucket: dict[str, list] = {}
    for r in rows:
        by_bucket.setdefault(r.bucket_name, []).append(r)
    items, found = [], set()
    for bucket, group in by_bucket.items():
        signed = storage.signed_download_urls(bucket, [g.object_path for g in group], storage.image_seconds)
        for g in group:
            url = signed.get(g.object_path)
            if url:
                items.append({"file_id": g.id, "url": url, "expires_in_seconds": storage.image_seconds})
                found.add(g.id)
    return {"items": items, "missing": [i for i in ids if i not in found]}
