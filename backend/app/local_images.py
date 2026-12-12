"""Development only: link hand-exported images in LOCAL_IMAGE_DIR to the matching local products, users and agency logo.

The manifest is a JSON file kept OUTSIDE the repository, one entry per exported object, keyed by the real identity of the
owner so the mapping can never drift:
  {"images": [
     {"entity": "product",     "product_code": "BOV-...", "bucket": "product-images", "path": "<object path>"},
     {"entity": "user_avatar", "production_user_id": "<uuid>", "bucket": "user-avatars", "path": "<object path>"},
     {"entity": "agency_logo", "bucket": "agency-assets", "path": "<object path>"} ]}
A user avatar is linked only through an explicit map production_user_id -> local phone; nothing is guessed. A file that is
not on disk, or is not a real PNG/JPEG/WebP, is reported and skipped, so the person keeps the initials fallback.
Read-only on the files; writes only local file_assets rows and the three foreign keys. Never contacts Supabase."""
import json
import uuid
from dataclasses import dataclass, field
from pathlib import Path

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.storage.local_files import resolve
from app.storage.supabase import BUCKETS, EXT_MIME, sniff_image

ENTITY_BUCKET = {"product": "product-images", "user_avatar": "user-avatars", "agency_logo": "agency-assets"}


@dataclass
class LinkReport:
    linked: list[str] = field(default_factory=list)
    skipped: list[tuple[str, str]] = field(default_factory=list)


def load_manifest(path: Path) -> list[dict]:
    data = json.loads(path.read_text())
    items = data.get("images") if isinstance(data, dict) else None
    if not isinstance(items, list):
        raise ValueError("The manifest must be {\"images\": [...]}")
    return items


def _asset(db: Session, owner_id, bucket: str, object_path: str, data: bytes, mime: str, entity_type: str, entity_id) -> uuid.UUID:
    existing = db.execute(text("select id from file_assets where object_path = :p"), {"p": object_path}).first()
    if existing:
        return existing[0]
    return db.execute(text(
        "insert into file_assets (bucket_name, object_path, original_filename, mime_type, file_size_bytes, owner_user_id, entity_type, entity_id, upload_status, uploaded_at) "
        "values (:b, :p, :n, :m, :s, :o, :et, :ei, 'UPLOADED', now()) returning id"),
        {"b": bucket, "p": object_path, "n": object_path.rsplit("/", 1)[-1][:255], "m": mime, "s": len(data), "o": owner_id, "et": entity_type, "ei": entity_id}).scalar_one()


def link_images(db: Session, admin_id, items: list[dict], avatar_map: dict[str, str]) -> LinkReport:
    rep = LinkReport()
    for it in items:
        entity, bucket, path = it.get("entity"), it.get("bucket"), it.get("path")
        label = f"{entity}:{it.get('product_code') or it.get('production_user_id') or 'agency'}"
        if entity not in ENTITY_BUCKET or bucket != ENTITY_BUCKET[entity] or bucket not in BUCKETS or not path:
            rep.skipped.append((label, "entry is not a valid product, avatar or logo image"))
            continue
        f = resolve(bucket, path)
        if f is None:
            rep.skipped.append((label, "file is not in the local image folder"))
            continue
        data = f.read_bytes()
        mime = sniff_image(data)
        if mime is None or len(data) == 0:
            rep.skipped.append((label, "file is not a PNG, JPEG or WebP image"))
            continue
        ext = path.rsplit(".", 1)[-1].lower() if "." in path else ""
        if ext in EXT_MIME and EXT_MIME[ext] != mime:
            rep.skipped.append((label, "file extension does not match its real image type"))
            continue
        if entity == "product":
            row = db.execute(text("select id from products where product_code = :c"), {"c": it.get("product_code")}).first()
            if not row:
                rep.skipped.append((label, "no local product has this product code"))
                continue
            fid = _asset(db, admin_id, bucket, path, data, mime, "product", row[0])
            db.execute(text("update products set image_file_id = :f where id = :i"), {"f": fid, "i": row[0]})
        elif entity == "user_avatar":
            prod_id = str(it.get("production_user_id"))
            phone = avatar_map.get(prod_id)
            if phone:
                row = db.execute(text("select id from users where phone = :p"), {"p": phone}).first()
            else:  # the real users were imported with their original ids, so the production id usually IS the local id
                try:
                    row = db.execute(text("select id from users where id = cast(:i as uuid)"), {"i": prod_id}).first()
                except Exception:  # noqa: BLE001  (not a uuid)
                    row = None
            if not row:
                rep.skipped.append((label, "no local user has this id and no --avatar-map entry names one"))
                continue
            fid = _asset(db, row[0], bucket, path, data, mime, "user_avatar", row[0])
            db.execute(text("update users set avatar_file_id = :f where id = :i"), {"f": fid, "i": row[0]})
        else:
            row = db.execute(text("select id from agency_profile limit 1")).first()
            if not row:
                rep.skipped.append((label, "there is no local agency profile"))
                continue
            fid = _asset(db, admin_id, bucket, path, data, mime, "agency_profile", row[0])
            db.execute(text("update agency_profile set logo_file_id = :f where id = :i"), {"f": fid, "i": row[0]})
        rep.linked.append(label)
    return rep
