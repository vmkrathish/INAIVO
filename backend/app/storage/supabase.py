"""Supabase Storage access. Server-side only: the service-role key never reaches a client.
Request shapes follow the Supabase Storage REST API; they are exercised in tests with a mock transport and by
`python -m app.cli check-connection` against the real project (not run by the author: no key was available)."""
import re
from dataclasses import dataclass

import httpx

from app.core.config import get_settings
from app.core.errors import AppError

EXT_MIME = {"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "pdf": "application/pdf"}


@dataclass(frozen=True)
class BucketRule:
    bucket: str
    prefix: str
    permission: str
    max_bytes: int
    mimes: frozenset[str]


IMAGES = frozenset({"image/png", "image/jpeg", "image/webp"})
PURPOSES: dict[str, BucketRule] = {
    "agency_logo": BucketRule("agency-assets", "logo", "file:upload:agency", 2 * 1024 * 1024, IMAGES),
    "product_image": BucketRule("product-images", "product", "file:upload:product", 3 * 1024 * 1024, IMAGES),
    "query_photo": BucketRule("return-evidence", "query", "file:upload:evidence", 5 * 1024 * 1024, IMAGES),
    "return_evidence": BucketRule("return-evidence", "return", "file:upload:evidence", 5 * 1024 * 1024, IMAGES),
    "user_avatar": BucketRule("user-avatars", "avatar", "file:upload:avatar", 1 * 1024 * 1024, IMAGES),
    "announcement_asset": BucketRule("announcement-assets", "announcement", "file:upload:announcement", 5 * 1024 * 1024, IMAGES | {"application/pdf"}),
}
BUCKETS = {r.bucket: r for r in PURPOSES.values()}


def sniff_image(data: bytes) -> str | None:
    """The real image type from the file's own first bytes (never from its name or declared type). None when it is not PNG, JPEG or WebP."""
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return None


def sniff_kind(data: bytes) -> str | None:
    """Like sniff_image, and also recognises a PDF (only the announcement bucket accepts one)."""
    return sniff_image(data) or ("application/pdf" if data[:5] == b"%PDF-" else None)


def validate_upload(purpose: str, filename: str, mime: str, size: int) -> tuple[BucketRule, str]:
    rule = PURPOSES.get(purpose)
    if rule is None:
        raise AppError(422, "UNKNOWN_PURPOSE", "Unknown upload purpose")
    ext = filename.rsplit(".", 1)[-1].lower() if "." in filename else ""
    if ext not in EXT_MIME or EXT_MIME[ext] != mime.lower() or mime.lower() not in rule.mimes:
        raise AppError(415, "UNSUPPORTED_FILE", "File type is not allowed for this upload")
    if size <= 0 or size > rule.max_bytes:
        raise AppError(413, "FILE_TOO_LARGE", f"File must be between 1 byte and {rule.max_bytes // (1024 * 1024)} MB")
    return rule, ext


def safe_name(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9._ -]", "_", name)[:255]


_shared_client: httpx.Client | None = None


def shared_client() -> httpx.Client:
    """One connection pool for every storage call: a new client per request paid a fresh TLS handshake across the ocean each time."""
    global _shared_client
    if _shared_client is None:
        _shared_client = httpx.Client(timeout=10.0, limits=httpx.Limits(max_connections=20, max_keepalive_connections=10, keepalive_expiry=60))
    return _shared_client


class SupabaseStorage:
    def __init__(self, client: httpx.Client | None = None) -> None:
        s = get_settings()
        if not s.supabase_url or s.supabase_service_role_key is None:
            raise AppError(503, "STORAGE_NOT_CONFIGURED", "File storage is not set up on the INAIVO server yet. Ask the administrator to add the Supabase storage settings.")
        self.base = s.supabase_url.rstrip("/") + "/storage/v1"
        key = s.supabase_service_role_key.get_secret_value()
        # New-format keys (sb_secret_...) are not JWTs and must go ONLY in the apikey header: a Bearer value is parsed as a JWT and rejected.
        # Legacy service_role keys are JWTs and are sent in both headers.
        self._headers = {"apikey": key} if key.startswith("sb_") else {"apikey": key, "Authorization": f"Bearer {key}"}
        self.client = client or shared_client()
        self.download_seconds = s.signed_download_seconds
        self.image_seconds = s.signed_image_seconds

    def _req(self, method: str, path: str, **kw) -> httpx.Response:
        try:
            r = self.client.request(method, self.base + path, headers=self._headers, **kw)
        except httpx.HTTPError:
            raise AppError(502, "STORAGE_UNREACHABLE", "File storage is temporarily unavailable") from None
        return r

    def signed_upload_url(self, bucket: str, path: str) -> dict:
        r = self._req("POST", f"/object/upload/sign/{bucket}/{path}")
        if r.status_code >= 400:
            raise AppError(502, "STORAGE_ERROR", "Could not create an upload URL")
        data = r.json()
        url = data.get("url", "")
        token = data.get("token") or (url.split("token=", 1)[1] if "token=" in url else "")
        return {"upload_url": url if url.startswith("http") else self.base + url, "token": token}

    def signed_download_urls(self, bucket: str, paths: list[str], seconds: int) -> dict[str, str | None]:
        """Many download links in one call. A path that does not exist maps to None."""
        r = self._req("POST", f"/object/sign/{bucket}", json={"expiresIn": seconds, "paths": paths})
        if r.status_code >= 400:
            raise AppError(502, "STORAGE_ERROR", "Could not create download URLs")
        out: dict[str, str | None] = {}
        for item in r.json():
            url = item.get("signedURL") or item.get("signedUrl")
            out[item.get("path", "")] = None if item.get("error") or not url else (url if url.startswith("http") else self.base + url)
        return out

    def signed_download_url(self, bucket: str, path: str) -> str:
        r = self._req("POST", f"/object/sign/{bucket}/{path}", json={"expiresIn": self.download_seconds})
        if r.status_code >= 400:
            raise AppError(502, "STORAGE_ERROR", "Could not create a download URL")
        url = r.json().get("signedURL") or r.json().get("signedUrl", "")
        return url if url.startswith("http") else self.base + url

    def object_info(self, bucket: str, path: str) -> dict | None:
        """Size and content type of an uploaded object, read through the documented list endpoint (returns None if absent)."""
        folder, _, name = path.rpartition("/")
        r = self._req("POST", f"/object/list/{bucket}", json={"prefix": folder, "search": name, "limit": 10})
        if r.status_code >= 400:
            raise AppError(502, "STORAGE_ERROR", "Could not read file information")
        for item in r.json():
            if item.get("name") == name or item.get("name") == path:
                meta = item.get("metadata") or {}
                return {"size": meta.get("size"), "content_type": meta.get("mimetype") or meta.get("contentType"), "metadata": meta}
        return None

    def put_signed(self, upload_url: str, data: bytes, content_type: str) -> int:
        """Send bytes to a signed upload URL (what a browser or phone does). The signed token is the credential, so no API key is sent."""
        try:
            return self.client.put(upload_url, content=data, headers={"Content-Type": content_type}).status_code
        except httpx.HTTPError:
            raise AppError(502, "STORAGE_UNREACHABLE", "File storage is temporarily unavailable") from None

    def get_signed(self, url: str, headers: dict | None = None) -> httpx.Response:
        try:
            return self.client.get(url, headers=headers)
        except httpx.HTTPError:
            raise AppError(502, "STORAGE_UNREACHABLE", "File storage is temporarily unavailable") from None

    def delete(self, bucket: str, path: str) -> None:
        self._req("DELETE", f"/object/{bucket}", json={"prefixes": [path]})

    def list_buckets(self) -> list[dict]:
        r = self._req("GET", "/bucket")
        if r.status_code >= 400:
            raise AppError(502, "STORAGE_ERROR", "Could not list buckets")
        return r.json()

    def ensure_bucket(self, rule: BucketRule) -> str:
        existing = {b["id"]: b for b in self.list_buckets()}
        if rule.bucket in existing:
            return "exists-public" if existing[rule.bucket].get("public") else "exists"
        r = self._req("POST", "/bucket", json={"id": rule.bucket, "name": rule.bucket, "public": False, "file_size_limit": rule.max_bytes,
                                              "allowed_mime_types": sorted(rule.mimes)})
        return "created" if r.status_code < 300 else f"error-{r.status_code}"


class ReadOnlySupabaseStorage:
    """Development only (LOCAL_STORAGE_READONLY). The real Supabase storage client behind a short allow-list: it can create signed DOWNLOAD links and fetch a signed link, nothing else.
    Every other operation (signed uploads, uploads, deletes, bucket creation, object listing) is refused here, so running the local app against the real project can never change it."""

    _ALLOWED = ("signed_download_url", "signed_download_urls", "get_signed", "download_seconds", "image_seconds")

    def __init__(self) -> None:
        self._inner = SupabaseStorage()

    def __getattr__(self, name: str):
        if name in self._ALLOWED:
            return getattr(self._inner, name)

        def _refuse(*_a, **_k):
            raise AppError(503, "LOCAL_STORAGE_READ_ONLY", "The local app reads the real storage but never writes to it")
        return _refuse


def get_storage() -> SupabaseStorage:
    from app.storage.local_files import LocalFileStorage, enabled

    if get_settings().local_storage_readonly and not get_settings().is_production:
        return ReadOnlySupabaseStorage()  # type: ignore[return-value]

    if enabled():  # development only: images come from LOCAL_IMAGE_DIR, never from Supabase
        return LocalFileStorage()  # type: ignore[return-value]
    return SupabaseStorage()
