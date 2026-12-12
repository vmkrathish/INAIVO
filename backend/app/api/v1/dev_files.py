"""Development-only route that serves images from the local image folder (see app/storage/local_files.py).
It is added to the API only when LOCAL_IMAGE_DIR is set and ENV is not production, answers only the loopback
address, and only for links this API signed a moment ago. It is not a proxy to Supabase."""
from fastapi import APIRouter, Request, Response

from app.core.errors import AppError
from app.storage.local_files import resolve, verify
from app.storage.supabase import sniff_image

router = APIRouter(tags=["dev-files"])
LOOPBACK = {"127.0.0.1", "::1"}


@router.get("/dev-files/{bucket}/{path:path}", include_in_schema=False)
def dev_file(bucket: str, path: str, request: Request, exp: int = 0, sig: str = "") -> Response:
    if (request.client.host if request.client else "") not in LOOPBACK:
        raise AppError(404, "NOT_FOUND", "Not found")
    if not verify(bucket, path, exp, sig):
        raise AppError(403, "LINK_EXPIRED", "This image link is not valid or has expired")
    f = resolve(bucket, path)
    if f is None:
        raise AppError(404, "FILE_NOT_FOUND", "This image is not in the local image folder")
    data = f.read_bytes()
    mime = sniff_image(data)
    if mime is None:  # only real images are ever served, whatever the file is called
        raise AppError(415, "NOT_AN_IMAGE", "Only PNG, JPEG or WebP images are served")
    return Response(data, media_type=mime, headers={"Cache-Control": "private, max-age=300", "X-Content-Type-Options": "nosniff"})
