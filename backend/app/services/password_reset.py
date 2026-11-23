"""Admin-managed password reset requests.

Flow: a person who cannot sign in submits a request (public, generic answer) -> an administrator verifies them and approves or rejects ->
on approval the server issues a one-time, short-lived reset code (shown to the administrator once, stored only as a keyed hash) -> the person
enters the code and chooses their OWN new password -> only then is the request COMPLETED. No password is ever shown, stored, logged or sent, and
there is no default password in this flow.
"""
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone
from uuid import UUID

from sqlalchemy import select, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.config import get_settings
from app.core.db import set_context
from app.core.errors import AppError, bad_request, conflict, not_found
from app.models import Users
from app.security.passwords import hash_password
from app.security.principal import Principal
from app.services.auth import normalise_identifier, validate_new_password

CODE_TTL_MINUTES = 30
CODE_MAX_ATTEMPTS = 5
_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"   # no I, L, O, 0, 1: easy to read out over the phone
GENERIC_SUBMITTED = "Your password reset request has been submitted successfully. Please contact your Admin if you need further assistance."
BAD_CODE = "That reset code is not valid or has expired. Ask your Admin for a new one."


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _require_admin(principal: Principal) -> None:
    if not principal.has("user:reset-password"):
        raise AppError(403, "FORBIDDEN", "You do not have permission to do this")


def _code_hash(request_id: UUID, code: str) -> str:
    key = get_settings().jwt_secret.encode()
    return hmac.new(key, f"{request_id}:{code}".encode(), hashlib.sha256).hexdigest()


def _clean_code(code: str) -> str:
    return "".join(ch for ch in code.upper() if ch.isalnum())


def _new_code() -> str:
    raw = "".join(secrets.choice(_ALPHABET) for _ in range(8))
    return raw


def display_code(raw: str) -> str:
    return f"{raw[:4]}-{raw[4:]}"


# ---- public: submit a request -------------------------------------------------------------------------------------------------------------------------

def submit_request(db: Session, phone: str | None, email: str | None) -> None:
    """Records a PENDING request when the supplied phone and/or email identify one ACTIVE account. In every other case (unknown account, the two values
    belonging to different accounts, an inactive account, an already active request) nothing is created and nothing differs for the caller: the answer
    is always the same generic success, so the endpoint cannot be used to find out who has an account."""
    set_context(db, auth=True)
    by_phone = db.scalar(select(Users).where(Users.phone == phone)) if phone else None
    by_email = db.scalar(select(Users).where(Users.email == email)) if email else None
    if phone and email:
        user = by_phone if (by_phone is not None and by_email is not None and by_phone.id == by_email.id) else None
    else:
        user = by_phone or by_email
    if user is None or user.status.value != "ACTIVE":
        audit(db, actor_id=None, action="auth.reset_request_ignored", entity_type="user", detail={"reason": "no_matching_active_account"})
        db.commit()
        return
    try:
        db.execute(text("insert into password_reset_requests (user_id, requested_phone, requested_email) values (:u, :p, :e)"),
                   {"u": user.id, "p": phone, "e": email})
        audit(db, actor_id=user.id, action="auth.reset_requested", entity_type="user", entity_id=user.id)
        db.commit()
    except IntegrityError:   # an active request already exists (uq_prr_one_active): keep it, make no second one
        db.rollback()


# ---- admin: list, count, decide -----------------------------------------------------------------------------------------------------------------------

_ROW = ("select r.id, r.status, r.requested_at, r.reviewed_at, r.admin_notes, r.completed_at, r.requested_phone, r.requested_email, "
        "u.id as user_id, u.full_name, u.role::text as role, u.phone, u.email, rv.full_name as reviewed_by_name, "
        "(select c.expires_at from password_reset_codes c where c.request_id = r.id and c.used_at is null order by c.created_at desc limit 1) as code_expires_at "
        "from password_reset_requests r join users u on u.id = r.user_id left join users rv on rv.id = r.reviewed_by ")


def _out(r) -> dict:
    d = dict(r)
    exp = d.pop("code_expires_at")
    d["code_active"] = bool(exp and exp > _now() and d["status"] == "APPROVED")
    d["code_expires_at"] = exp if d["code_active"] else None
    return d


def list_requests(db: Session, principal: Principal, status: str | None) -> list[dict]:
    _require_admin(principal)
    if status and status not in ("PENDING", "APPROVED", "REJECTED", "COMPLETED"):
        raise bad_request("INVALID_STATUS", "Unknown status")
    sql = _ROW + ("where r.status = :s " if status else "") + "order by (r.status = 'PENDING') desc, r.requested_at desc limit 200"
    return [_out(r) for r in db.execute(text(sql), {"s": status} if status else {}).mappings()]


def pending_count(db: Session, principal: Principal) -> int:
    _require_admin(principal)
    return db.execute(text("select count(*) from password_reset_requests where status = 'PENDING'")).scalar_one()


def _load_for_decision(db: Session, principal: Principal, request_id: UUID) -> dict:
    _require_admin(principal)
    r = db.execute(text("select id, user_id, status from password_reset_requests where id = :i for update"), {"i": request_id}).mappings().first()
    if r is None:
        raise not_found("Reset request")
    if r["user_id"] == principal.user_id:
        raise bad_request("OWN_REQUEST", "Another administrator must handle your own reset request")
    return dict(r)


def approve(db: Session, principal: Principal, request_id: UUID, notes: str | None) -> dict:
    """Marks the request APPROVED and issues a one-time code. Approving does NOT change the password. Calling it again for an APPROVED request issues a
    fresh code and invalidates the earlier one (for example when the first code expired). The code is returned this once and cannot be read back."""
    r = _load_for_decision(db, principal, request_id)
    if r["status"] not in ("PENDING", "APPROVED"):
        raise conflict("REQUEST_CLOSED", "This request has already been closed")
    user = db.get(Users, r["user_id"])
    if user is None or user.status.value != "ACTIVE":
        raise conflict("ACCOUNT_INACTIVE", "This account is not active")
    now = _now()
    raw = _new_code()
    db.execute(text("update password_reset_codes set used_at = :n where request_id = :r and used_at is null"), {"n": now, "r": request_id})
    db.execute(text("update password_reset_requests set status = 'APPROVED', reviewed_at = :n, reviewed_by = :b, admin_notes = coalesce(:t, admin_notes) where id = :i"),
               {"n": now, "b": principal.user_id, "t": notes, "i": request_id})
    expires = now + timedelta(minutes=CODE_TTL_MINUTES)
    db.execute(text("insert into password_reset_codes (request_id, code_hash, expires_at, created_by) values (:r, :h, :e, :b)"),
               {"r": request_id, "h": _code_hash(request_id, raw), "e": expires, "b": principal.user_id})
    audit(db, actor_id=principal.user_id, action="auth.reset_approved", entity_type="user", entity_id=r["user_id"], detail={"request": str(request_id)})
    db.commit()
    return {"request_id": request_id, "code": display_code(raw), "expires_at": expires, "valid_minutes": CODE_TTL_MINUTES}


def reject(db: Session, principal: Principal, request_id: UUID, notes: str | None) -> None:
    r = _load_for_decision(db, principal, request_id)
    if r["status"] not in ("PENDING", "APPROVED"):
        raise conflict("REQUEST_CLOSED", "This request has already been closed")
    now = _now()
    db.execute(text("update password_reset_codes set used_at = :n where request_id = :r and used_at is null"), {"n": now, "r": request_id})
    db.execute(text("update password_reset_requests set status = 'REJECTED', reviewed_at = :n, reviewed_by = :b, admin_notes = coalesce(:t, admin_notes) where id = :i"),
               {"n": now, "b": principal.user_id, "t": notes, "i": request_id})
    audit(db, actor_id=principal.user_id, action="auth.reset_rejected", entity_type="user", entity_id=r["user_id"], detail={"request": str(request_id)})
    db.commit()


# ---- public: redeem the code and choose a new password --------------------------------------------------------------------------------------------------

def complete(db: Session, identifier: str, code: str, new_password: str) -> None:
    """The person enters the code the administrator gave them and chooses their own password. Every failure gives the same answer. The code works once,
    for 30 minutes, for five tries; the password changes, sessions end and the request becomes COMPLETED only if all of that succeeds."""
    set_context(db, auth=True)
    kind, value = normalise_identifier(identifier)
    user = db.scalar(select(Users).where(Users.email == value if kind == "email" else Users.phone == value))
    cand = _clean_code(code)
    row = None
    if user is not None and user.status.value == "ACTIVE":
        row = db.execute(text(
            "select c.id as code_id, c.code_hash, c.expires_at, c.attempts, r.id as request_id from password_reset_requests r "
            "join password_reset_codes c on c.request_id = r.id where r.user_id = :u and r.status = 'APPROVED' and c.used_at is null "
            "order by c.created_at desc limit 1 for update of c"), {"u": user.id}).mappings().first()
    if row is None:
        db.rollback()
        raise bad_request("INVALID_RESET_CODE", BAD_CODE)
    if row["expires_at"] <= _now() or row["attempts"] >= CODE_MAX_ATTEMPTS:
        db.rollback()
        raise bad_request("INVALID_RESET_CODE", BAD_CODE)
    if not hmac.compare_digest(row["code_hash"], _code_hash(row["request_id"], cand)):
        db.execute(text("update password_reset_codes set attempts = attempts + 1 where id = :c"), {"c": row["code_id"]})
        audit(db, actor_id=user.id, action="auth.reset_code_failed", entity_type="user", entity_id=user.id)
        db.commit()
        raise bad_request("INVALID_RESET_CODE", BAD_CODE)
    validate_new_password(new_password, "", user)
    now = _now()
    user.password_hash = hash_password(new_password)
    user.must_change_password = False
    user.password_changed_at = now
    user.failed_login_count, user.locked_until = 0, None
    db.flush()
    db.execute(text("update refresh_tokens set revoked_at = :n where user_id = :u and revoked_at is null"), {"n": now, "u": user.id})   # every device signs in again with the new password
    db.execute(text("update password_reset_codes set used_at = :n where id = :c"), {"n": now, "c": row["code_id"]})
    db.execute(text("update password_reset_requests set status = 'COMPLETED', completed_at = :n where id = :r"), {"n": now, "r": row["request_id"]})
    audit(db, actor_id=user.id, action="auth.reset_completed", entity_type="user", entity_id=user.id, detail={"request": str(row["request_id"])})
    db.commit()
