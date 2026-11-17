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
    supabase_service_role_key: SecretStr | None = None
    # Customer dispatch notifications: no SMS / WhatsApp provider is integrated yet. While this is empty, messages are stored as NOT_CONFIGURED and never reported as sent.
    notify_provider: str | None = None
    signed_download_seconds: int = 300
    signed_image_seconds: int = 3600   # pictures and the logo: one link is reused (and cached by the app) for an hour

    jwt_secret: str
    jwt_issuer: str = "inaivo"
    jwt_audience: str = "inaivo-clients"
    access_ttl_minutes: int = 15
    refresh_ttl_days: int = 30

    # Google sign-in (through Firebase Authentication). The project id is public, not a secret; no service-account key is needed to verify tokens.
    firebase_project_id: str | None = None

    cors_origins: str = "http://localhost:5173,http://localhost:5174"  # web app (Vite) and Flutter web (flutter run --web-port 5174)
    rate_limit_enabled: bool = True
    login_max_failures: int = 5
    login_lock_minutes: int = 15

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
