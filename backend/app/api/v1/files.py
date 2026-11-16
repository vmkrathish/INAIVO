from uuid import UUID

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.errors import AppError
from app.core.db import get_db
from app.schemas.catalogue import DownloadUrlResponse, DownloadUrlsResponse, FileOut, UploadUrlRequest, UploadUrlResponse
from app.security.principal import Principal
from app.services import files as svc
from app.storage.supabase import SupabaseStorage, get_storage

router = APIRouter(prefix="/files", tags=["files"])


@router.post("/upload-url", response_model=UploadUrlResponse, status_code=201)
def upload_url(body: UploadUrlRequest, principal: Principal = Depends(require()), db: Session = Depends(get_db),
               storage: SupabaseStorage = Depends(get_storage)):
    return svc.request_upload(db, storage, principal, body)


@router.post("/{file_id}/confirm", response_model=FileOut)
def confirm(file_id: UUID, principal: Principal = Depends(require()), db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    return svc.confirm_upload(db, storage, principal, file_id)


@router.get("/download-urls", response_model=DownloadUrlsResponse)
def download_urls(ids: str = Query(..., description="Comma-separated file ids, at most 100"), principal: Principal = Depends(require()),
                  db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    """All the pictures a screen needs in one request."""
    try:
        parsed = [UUID(x) for x in ids.split(",") if x.strip()]
    except ValueError:
        raise AppError(422, "VALIDATION_ERROR", "ids must be a comma-separated list of file ids") from None
    if not parsed or len(parsed) > svc.MAX_BATCH:
        raise AppError(422, "VALIDATION_ERROR", f"Send between 1 and {svc.MAX_BATCH} file ids")
    return svc.download_urls(db, storage, parsed)


@router.get("/{file_id}/download-url", response_model=DownloadUrlResponse)
def download_url(file_id: UUID, principal: Principal = Depends(require()), db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    return svc.download_url(db, storage, file_id)
