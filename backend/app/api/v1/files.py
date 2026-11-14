from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.catalogue import DownloadUrlResponse, FileOut, UploadUrlRequest, UploadUrlResponse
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


@router.get("/{file_id}/download-url", response_model=DownloadUrlResponse)
def download_url(file_id: UUID, principal: Principal = Depends(require()), db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    return svc.download_url(db, storage, file_id)
