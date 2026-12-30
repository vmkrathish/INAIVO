import asyncio
import ipaddress
import logging
import re
import time
import uuid

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response
from sqlalchemy import text
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.api.v1.router import api_router
from app.core.bodylimit import BodyLimit
from app.core.config import get_settings
from app.core.context import client_ip_var, request_id_var
from app.core.db import engine
from app.core.errors import AppError
from app.core.logging import configure_logging
from app.core.ratelimit import client_ip, configure as configure_ratelimit, limiter
from app.notifications import push
from app.security.redact import redact_body
from app.security.passwords import MAX_PASSWORD_LENGTH, MIN_PASSWORD_LENGTH, PASSWORD_MIN_MESSAGE

log = logging.getLogger("inaivo.http")


def _valid_ip(value: str | None) -> str | None:
    """Only a real IP address may reach the inet audit column."""
    try:
        return str(ipaddress.ip_address(value)) if value else None
    except ValueError:
        return None

_RID = re.compile(r"^[A-Za-z0-9-]{8,64}$")


def _error(status: int, code: str, message: str, headers: dict | None = None) -> JSONResponse:
    return JSONResponse({"code": code, "message": message, "requestId": request_id_var.get()}, status_code=status, headers=headers)


LOCAL_ORIGIN_REGEX = r"^http://(localhost|127\.0\.0\.1):\d{2,5}$"


def create_app() -> FastAPI:
    settings = get_settings()
    configure_logging()
    configure_ratelimit(settings.rate_limit_enabled, settings.trusted_proxy_cidrs)   # RATE_LIMIT_ENABLED and TRUSTED_PROXY_CIDRS take effect here (they were never wired before)

    app = FastAPI(title="INAIVO API", version="0.4.0",
                  docs_url=None if settings.is_production else "/api/docs",
                  redoc_url=None, openapi_url=None if settings.is_production else "/api/openapi.json")

    # `flutter run -d chrome` serves the app on a random localhost port, so outside production any http://localhost:<port> or 127.0.0.1:<port> page may call the API
    # (the app sends a Bearer header, never cookies, so this exposes nothing a local page could not already do). Production keeps the explicit CORS_ORIGINS list only.
    app.add_middleware(BodyLimit, max_bytes=settings.max_request_bytes)   # added first = innermost, so its refusal still carries the CORS and security headers
    app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origin_list, allow_origin_regex=None if settings.is_production else LOCAL_ORIGIN_REGEX, allow_credentials=False,
                       allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
                       allow_headers=["Authorization", "Content-Type", "Idempotency-Key", "X-Request-ID"],
                       expose_headers=["X-Request-ID"], max_age=600)

    # Never have more API requests in progress than there are database connections. Without this, a burst deadlocks: requests holding a connection wait for a free worker
    # while every worker waits for a connection, and they all fail together. Extra requests wait here, holding nothing. Two connections stay free for health and alerts.
    gate = asyncio.Semaphore(max(1, settings.db_pool_size + settings.db_max_overflow - 2))

    @app.middleware("http")
    async def request_context(request: Request, call_next):
        incoming = request.headers.get("x-request-id", "")
        rid = incoming if _RID.match(incoming) else uuid.uuid4().hex
        request_id_var.set(rid)
        client_ip_var.set(_valid_ip(client_ip(request)))
        started = time.perf_counter()
        try:
            path = request.url.path
            if path.startswith("/api/") and not path.startswith("/api/v1/health") and request.method != "OPTIONS" and settings.api_rate_limit_per_minute > 0:
                limiter.check(f"api:{client_ip(request)}", settings.api_rate_limit_per_minute, 60)
            if path.startswith("/api/") and not path.startswith("/api/v1/health"):
                try:
                    await asyncio.wait_for(gate.acquire(), settings.busy_wait_seconds)
                except asyncio.TimeoutError:
                    response = _error(503, "SERVER_BUSY", "The server is busy. Please try again in a moment.", headers={"Retry-After": "5"})
                else:
                    try:
                        response = await call_next(request)
                    finally:
                        gate.release()
            else:
                response = await call_next(request)
        except AppError as busy:   # only the limit above raises here
            response = _error(busy.status_code, busy.detail["code"], busy.detail["message"], headers=busy.headers)
        except Exception:  # noqa: BLE001
            log.exception("unhandled error", extra={"fields": {"path": request.url.path}})
            response = _error(500, "INTERNAL_ERROR", "Something went wrong. Please try again.")
        p0 = getattr(request.state, "principal", None)
        if p0 is not None and p0.role == "SALESMAN" and 200 <= response.status_code < 300 and response.headers.get("content-type", "").startswith("application/json"):
            body = b"".join([chunk async for chunk in response.body_iterator])   # a salesman never receives price fields, whatever the endpoint returns
            headers = {k: v for k, v in response.headers.items() if k.lower() not in ("content-length", "content-type")}
            response = Response(redact_body(body, request.url.path), status_code=response.status_code, headers=headers, media_type="application/json")
        if request.method not in ("GET", "HEAD", "OPTIONS") and response.status_code < 300:
            push.wake()   # send any alert this change created
        response.headers["X-Request-ID"] = rid
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
        if not request.url.path.startswith("/api/docs"):
            response.headers["Content-Security-Policy"] = "default-src 'none'; frame-ancestors 'none'"
        if request.url.path.startswith("/api"):
            response.headers["Cache-Control"] = "no-store"
        if settings.is_production:
            response.headers["Strict-Transport-Security"] = "max-age=63072000; includeSubDomains"
        p = getattr(request.state, "principal", None)
        log.info("request", extra={"fields": {"method": request.method, "path": request.url.path, "status": response.status_code,
                                              "ms": round((time.perf_counter() - started) * 1000, 1),
                                              "user": str(p.user_id) if p else None}})
        return response

    @app.exception_handler(StarletteHTTPException)
    async def http_error(request: Request, exc: StarletteHTTPException):
        d = exc.detail
        if isinstance(d, dict) and "code" in d:
            return _error(exc.status_code, d["code"], d["message"], headers=exc.headers)
        return _error(exc.status_code, "HTTP_ERROR", str(d), headers=exc.headers)

    def _field_message(e: dict) -> str:
        """A sentence a person can act on, per field. Never includes the submitted value."""
        name = str(e["loc"][-1]) if e.get("loc") else ""
        kind = e.get("type", "")
        is_new = name in ("new_password", "newPassword") or (name == "password" and (e.get("ctx") or {}).get("min_length") == MIN_PASSWORD_LENGTH)  # the sign-in "password" (min 1) is not a new password
        if is_new and kind == "string_too_short":
            return PASSWORD_MIN_MESSAGE
        if is_new and kind == "string_too_long":
            return f"Password must be at most {MAX_PASSWORD_LENGTH} characters."
        if name in ("current_password", "currentPassword") and kind in ("string_too_short", "missing"):
            return "Enter your current password."
        return e["msg"].removeprefix("Value error, ")  # our own rules are written for people; strip pydantic's prefix

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, exc: RequestValidationError):
        fields = [{"field": ".".join(str(x) for x in e["loc"][1:]), "message": _field_message(e)} for e in exc.errors()]  # never echo input
        r = _error(422, "VALIDATION_ERROR", "Some fields are not valid")
        r.body = JSONResponse({"code": "VALIDATION_ERROR", "message": "Some fields are not valid", "fields": fields,
                               "requestId": request_id_var.get()}, status_code=422).body
        r.headers["content-length"] = str(len(r.body))
        return r

    def _environment() -> dict:
        """Which environment this API is. A label only: never a host, user, password or connection string."""
        from urllib.parse import urlparse
        s = get_settings()
        host = (urlparse(s.database_url.replace("postgresql+psycopg://", "postgresql://")).hostname or "").lower()
        local = host in ("localhost", "127.0.0.1", "::1", "") or host.endswith(".localhost")
        return {"env": s.env, "database": "local" if local else "remote"}

    @app.get("/api/v1/health", tags=["health"])
    def health():
        return {"status": "ok", "environment": _environment()}

    @app.get("/api/v1/health/ready", tags=["health"])
    def ready():
        """Readiness: the database answers and the INAIVO schema is installed. Detail is limited; no connection strings or errors are exposed."""
        checks = {"database": "fail", "schema": "fail"}
        try:
            with engine().connect() as c:
                c.execute(text("select 1"))
                checks["database"] = "ok"
                if c.execute(text("select to_regclass('public.users') is not null")).scalar():
                    checks["schema"] = "ok"
        except Exception:  # noqa: BLE001
            log.warning("readiness check failed", exc_info=False)
        s = get_settings()
        storage = "configured" if s.supabase_url and s.supabase_service_role_key is not None else "not_configured"  # a yes or no only; never the values
        if all(v == "ok" for v in checks.values()):
            return {"status": "ready", "checks": checks, "storage": storage, "environment": _environment()}
        return JSONResponse({"status": "not_ready", "checks": checks, "requestId": request_id_var.get()}, status_code=503)

    app.include_router(api_router)
    push.start()
    return app


app = create_app()
