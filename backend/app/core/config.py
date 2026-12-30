from functools import lru_cache
from urllib.parse import unquote, urlsplit

from pydantic import SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

OWNER_LIKE_ROLES = {"postgres", "supabase_admin", "service_role", "inaivo_owner"}


def normalise_db_url(url: str) -> str:
    """Accept the plain postgresql:// string Supabase shows and turn it into the psycopg 3 driver URL SQLAlchemy needs."""
    u = url.strip()
    for old in ("postgres://", "postgresql://"):
        if u.startswith(old):
            return "postgresql+psycopg://" + u[len(old):]
    return u


def db_role(url: str) -> str:
    """The database role in a URL. Supabase poolers append the project reference ("inaivo_app.<ref>"), which is dropped."""
    return unquote(urlsplit(url).username or "").split(".", 1)[0]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    env: str = "development"

    # Runtime connection: the restricted `inaivo_app` role, through Supabase's pooler.
    database_url: str
    # Migrations and the one-time admin bootstrap: the owner role, through the session pooler or a direct connection.
    migration_database_url: str | None = None
    db_pool_size: int = 8
    db_max_overflow: int = 6
    db_pool_timeout: int = 10
    db_connect_timeout: int = 10
    db_statement_timeout_ms: int = 15000

    # Server-side only. The service-role key is used for Storage signed URLs and never leaves the backend.
    supabase_url: str | None = None
    fcm_credentials_path: str = "/etc/secrets/firebase-service-account.json"   # push is off while this file is missing
    supabase_service_role_key: SecretStr | None = None
    # Customer dispatch notifications: no SMS / WhatsApp provider is integrated yet. While this is empty, messages are stored as NOT_CONFIGURED and never reported as sent.
    notify_provider: str | None = None
    signed_download_seconds: int = 300
    signed_image_seconds: int = 3600   # pictures and the logo: one link is reused (and cached by the app) for an hour

    # Signed database identity (ID1/ID2). With a key the backend sends ONE signed context per transaction; without one it still sends the old settings, which the database
    # honours only until phase B. 32 random bytes as 64 hex characters, from the host's secret store; never logged or returned.
    identity_signing_key: SecretStr | None = None
    identity_key_id: int = 1
    identity_ttl_seconds: int = 20

    jwt_secret: str
    jwt_issuer: str = "inaivo"
    jwt_audience: str = "inaivo-clients"
    access_ttl_minutes: int = 15
    refresh_ttl_days: int = 365


    cors_origins: str = "http://localhost:5173,http://localhost:5174"  # web app (Vite) and Flutter web (flutter run --web-port 5174)
    # Per-IP request limits (login, refresh, password reset, scheduler token...). ON unless explicitly set to false; it is read once at start-up (create_app).
    rate_limit_enabled: bool = True
    # A ceiling for everything under /api from one address (a whole office shares one address, so it is generous). Sign-in and reset keep their own much lower limits.
    api_rate_limit_per_minute: int = 1200
    busy_wait_seconds: int = 25       # how long a request may queue in a burst before being told to try again
    max_request_bytes: int = 2_000_000   # no endpoint takes files: pictures go straight to storage through signed links
    # Direct Route Sales (a salesman posts a sale straight from his vehicle, bypassing order approval). OFF by default: the salesman's normal Create Bill submits an ORDER.
    # Switching it on grants the separate permission `sale:direct` to salesmen; it is a deliberate, owner-approved decision, never a default.
    direct_route_sales_enabled: bool = False
    # Comma-separated IP addresses / CIDR ranges of the reverse proxies whose X-Forwarded-For header may be believed (Render's edge, for example). Empty (the default)
    # means no header is ever trusted and the TCP peer address is the client. The header is only read when the TCP peer itself is inside one of these ranges.
    trusted_proxy_cidrs: str = ""
    login_max_failures: int = 5
    login_lock_minutes: int = 15

    # Shared secret for the scheduled reminder call (POST /api/v1/internal/reminders/run). Unset = the endpoint does not exist (404). Never sent to any app; set it only on the server and in the scheduler.
    scheduler_secret: SecretStr | None = None

    # Development only: a folder OUTSIDE the repository holding images exported by hand from the authorised Supabase environment, laid out as <bucket>/<object path>. Unset = no local image source. Refused when ENV=production.
    local_image_dir: str | None = None
    # Development only: serve the EXISTING Supabase images on localhost through the normal signed-link pipeline, read-only. The Supabase URL and service key must come from the shell
    # that starts the local API (never from a file). Only signed download links can be created; uploads, deletes and bucket changes are refused. Refused when ENV=production.
    local_storage_readonly: bool = False

    @field_validator("local_image_dir", mode="before")
    @classmethod
    def _local_image_dir(cls, v):
        if v is None or (isinstance(v, str) and not v.strip()):
            return None
        from pathlib import Path

        p = Path(str(v).strip()).expanduser()
        if not p.is_absolute():
            raise ValueError("LOCAL_IMAGE_DIR must be an absolute path")
        for parent in [p, *p.parents]:
            if (parent / ".git").exists():
                raise ValueError("LOCAL_IMAGE_DIR must be outside any Git repository")
        return str(p)

    @model_validator(mode="after")
    def _no_local_images_in_production(self):
        if self.local_image_dir and self.env.lower() == "production":
            raise ValueError("LOCAL_IMAGE_DIR is a development-only setting and is refused when ENV=production")
        if self.local_storage_readonly and self.env.lower() == "production":
            raise ValueError("LOCAL_STORAGE_READONLY is a development-only setting and is refused when ENV=production")
        return self

    @field_validator("scheduler_secret", mode="before")
    @classmethod
    def _scheduler_secret(cls, v):
        if v is None or (isinstance(v, str) and not v.strip()):
            return None
        raw = v.get_secret_value() if isinstance(v, SecretStr) else str(v)
        if len(raw.strip()) < 32 or raw.lower().startswith(("replace", "change", "secret")):
            raise ValueError("SCHEDULER_SECRET must be a random string of at least 32 characters (or left empty to disable the scheduled endpoint)")
        return raw.strip()

    @field_validator("database_url", "migration_database_url", mode="before")
    @classmethod
    def _driver_url(cls, v):
        return normalise_db_url(v) if isinstance(v, str) and v.strip() else None

    @field_validator("supabase_url")
    @classmethod
    def _https_url(cls, v):
        if not v:
            return None
        v = v.strip().rstrip("/")
        if not (v.startswith("https://") or v.startswith("http://localhost") or v.startswith("http://127.0.0.1")):
            raise ValueError("SUPABASE_URL must be the https project URL, for example https://<project-ref>.supabase.co")
        return v

    @model_validator(mode="after")
    def _separate_runtime_and_owner(self):
        if db_role(self.database_url) in OWNER_LIKE_ROLES:
            raise ValueError("DATABASE_URL must use the restricted runtime role inaivo_app, never an owner or superuser role")
        if self.migration_database_url:
            if db_role(self.migration_database_url) == "inaivo_app":
                raise ValueError("MIGRATION_DATABASE_URL must be the owner role (postgres on Supabase), never inaivo_app")
            if self.migration_database_url == self.database_url:
                raise ValueError("MIGRATION_DATABASE_URL and DATABASE_URL must be different connections")
        return self

    @field_validator("identity_signing_key")
    @classmethod
    def _identity_key(cls, v: SecretStr | None) -> SecretStr | None:
        if v is not None and v.get_secret_value().strip() == "":
            return None
        if v is not None:
            from app.security.identity import parse_key   # raises a message that never contains the key
            parse_key(v.get_secret_value(), 1, 20)
        return v

    @field_validator("jwt_secret")
    @classmethod
    def _strong_secret(cls, v: str) -> str:
        if len(v) < 32 or v.lower().startswith(("replace", "change", "secret")):
            raise ValueError("JWT_SECRET must be a random string of at least 32 characters")
        return v

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip() and o.strip() != "*"]

    @property
    def is_production(self) -> bool:
        return self.env.lower() == "production"


@lru_cache
def get_settings() -> Settings:
    return Settings()  # type: ignore[call-arg]
