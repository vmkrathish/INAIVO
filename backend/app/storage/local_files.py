"""Development-only image source for localhost.

Images exported by hand from the authorised Supabase environment sit in a folder OUTSIDE the repository, laid out as
<LOCAL_IMAGE_DIR>/<bucket>/<object path> (the same bucket and object path the production file_assets row names).
This class answers the same download-link questions as SupabaseStorage, but with short-lived, signed links to the
dev-files route of this same API. It reads files only (never writes), refuses ENV=production, and serves nothing
unless LOCAL_IMAGE_DIR is set. It never talks to Supabase and holds no production credential."""
import hashlib
import hmac
import time
from pathlib import Path
from urllib.parse import quote

from app.core.config import get_settings
from app.core.errors import AppError

ROUTE = "/api/v1/dev-files"


def _secret() -> bytes:
    return get_settings().jwt_secret.encode()


def sign(bucket: str, path: str, expires: int) -> str:
    return hmac.new(_secret(), f"{bucket}/{path}|{expires}".encode(), hashlib.sha256).hexdigest()


def verify(bucket: str, path: str, expires: int, signature: str) -> bool:
    return expires >= int(time.time()) and hmac.compare_digest(sign(bucket, path, expires), signature or "")


def enabled() -> bool:
    s = get_settings()
    return bool(s.local_image_dir) and not s.is_production


def resolve(bucket: str, path: str) -> Path | None:
    """The file for a bucket and object path, or None. Nothing outside <dir>/<bucket> can ever be reached."""
    s = get_settings()
    from app.storage.supabase import BUCKETS

    if not enabled() or bucket not in BUCKETS:  # only the six known bucket folders, never a name that points elsewhere
        return None
    base = (Path(s.local_image_dir or "") / bucket).resolve()
    target = (base / path).resolve()
    if base != target and base not in target.parents:
        return None
    return target if target.is_file() else None


class LocalFileStorage:
    """Stands in for SupabaseStorage when LOCAL_IMAGE_DIR is set. Downloads only."""

    def __init__(self) -> None:
        if not enabled():
            raise AppError(503, "LOCAL_IMAGES_OFF", "The local image source is not enabled")
        s = get_settings()
        self.download_seconds = s.signed_download_seconds
        self.image_seconds = s.signed_image_seconds

    def _link(self, bucket: str, path: str, seconds: int) -> str:
        exp = int(time.time()) + seconds
        return f"{ROUTE}/{quote(bucket)}/{quote(path)}?exp={exp}&sig={sign(bucket, path, exp)}"

    def signed_download_urls(self, bucket: str, paths: list[str], seconds: int) -> dict[str, str | None]:
        return {p: (self._link(bucket, p, seconds) if resolve(bucket, p) else None) for p in paths}

    def signed_download_url(self, bucket: str, path: str) -> str:
        if not resolve(bucket, path):
            raise AppError(404, "FILE_NOT_FOUND", "This image is not in the local image folder")
        return self._link(bucket, path, self.download_seconds)

    def get_signed(self, url: str, headers: dict | None = None):
        """What the invoice PDF uses to embed the agency logo: it fetches a signed link. Here the link points back at this API's own dev-files route, so the same checks apply
        (our own signature, not expired, a real file inside the bucket folder) and the bytes are read straight from the folder instead of over the network."""
        import httpx
        from urllib.parse import parse_qs, unquote, urlsplit

        u = urlsplit(url)
        if not u.path.startswith(ROUTE + "/"):
            return httpx.Response(404)
        rest = unquote(u.path[len(ROUTE) + 1:])
        bucket, _, path = rest.partition("/")
        q = parse_qs(u.query)
        try:
            ok = verify(bucket, path, int(q.get("exp", ["0"])[0]), q.get("sig", [""])[0])
        except ValueError:
            ok = False
        f = resolve(bucket, path) if ok else None
        return httpx.Response(200, content=f.read_bytes()) if f else httpx.Response(404)

    def __getattr__(self, name: str):
        # Uploads, deletes, bucket management and signed uploads are not available from the local image source.
        def _refuse(*_a, **_k):
            raise AppError(503, "LOCAL_IMAGES_READ_ONLY", "The local image source only serves downloads")
        return _refuse
