import re
import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select, text, update
from sqlalchemy.orm import Session

from app.audit.service import audit
from app.core.config import get_settings
from app.core.db import set_context
from app.core.errors import AppError, bad_request, unauthorized
from app.models import DeviceTokens, RefreshTokens, Users
from app.security.passwords import DUMMY_HASH, hash_password, needs_rehash, verify_password
from app.security.permissions import ROLE_PERMISSIONS, Role
from app.security.principal import Principal
from app.security.tokens import create_access_token, hash_token, new_refresh_token

BAD_LOGIN = "Invalid phone/email or password"


def _now() -> datetime:
    return datetime.now(timezone.utc)


def normalise_identifier(identifier: str) -> tuple[str, str]:
    v = identifier.strip()
    if "@" in v:
        return "email", v.lower()
    return "phone", re.sub(r"[\s-]", "", v)


def user_payload(u: Users) -> dict:
    role = getattr(u.role, "value", u.role)
    return {"id": u.id, "full_name": u.full_name, "email": u.email, "phone": u.phone, "role": role, "permissions": sorted(ROLE_PERMISSIONS[Role(role)]),
            "must_change_password": bool(u.must_change_password)}


def _issue(db: Session, user: Users, family_id: uuid.UUID, device_info: dict | None) -> dict:
    s = get_settings()
    plain, hashed = new_refresh_token()
    row = RefreshTokens(user_id=user.id, token_hash=hashed, family_id=family_id, expires_at=_now() + timedelta(days=s.refresh_ttl_days),
                        device_info=device_info)
    db.add(row)
    db.flush()
    return {"access_token": create_access_token(user.id, family_id), "refresh_token": plain, "user": user_payload(user), "_row": row}


def login(db: Session, identifier: str, password: str, device_label: str | None) -> dict:
    s = get_settings()
    set_context(db, auth=True)
    kind, value = normalise_identifier(identifier)
    user = db.scalar(select(Users).where(Users.email == value if kind == "email" else Users.phone == value))
    if user is None:
        verify_password(DUMMY_HASH, password)  # same work whether or not the account exists
        audit(db, actor_id=None, action="auth.login_failed", entity_type="user", detail={"reason": "unknown_user"})
        db.commit()
        raise unauthorized(BAD_LOGIN)
    now = _now()
    if user.locked_until and user.locked_until > now:
        audit(db, actor_id=user.id, action="auth.login_blocked", entity_type="user", entity_id=user.id)
        db.commit()
        raise AppError(429, "ACCOUNT_LOCKED", "Too many failed attempts. Try again later.")
    if user.status.value != "ACTIVE" or not verify_password(user.password_hash, password):
        user.failed_login_count += 1
        if user.failed_login_count >= s.login_max_failures:
            user.failed_login_count, user.locked_until = 0, now + timedelta(minutes=s.login_lock_minutes)
            audit(db, actor_id=user.id, action="auth.account_locked", entity_type="user", entity_id=user.id)
        audit(db, actor_id=user.id, action="auth.login_failed", entity_type="user", entity_id=user.id, detail={"reason": "bad_password_or_inactive"})
        db.commit()
        raise unauthorized(BAD_LOGIN)
    user.failed_login_count, user.locked_until, user.last_login_at = 0, None, now
    if needs_rehash(user.password_hash):
        user.password_hash = hash_password(password)
    out = _issue(db, user, uuid.uuid4(), {"label": device_label} if device_label else None)
    audit(db, actor_id=user.id, action="auth.login", entity_type="user", entity_id=user.id)
    db.commit()
    out.pop("_row")
    return out


def refresh(db: Session, token: str) -> dict:
    set_context(db, auth=True)
    row = db.scalar(select(RefreshTokens).where(RefreshTokens.token_hash == hash_token(token)).with_for_update())
    if row is None:
        raise unauthorized("Invalid refresh token")
    user = db.get(Users, row.user_id)
    now = _now()
    if row.revoked_at is not None:
        if row.replaced_by is not None:  # a rotated token was presented again: assume theft and end the whole session family
            db.execute(update(RefreshTokens).where(RefreshTokens.family_id == row.family_id, RefreshTokens.revoked_at.is_(None)).values(revoked_at=now))
            audit(db, actor_id=row.user_id, action="auth.refresh_reuse_detected", entity_type="user", entity_id=row.user_id)
            db.commit()
        raise unauthorized("Invalid refresh token")
    if row.expires_at <= now or user is None or user.status.value != "ACTIVE":
        db.rollback()
        raise unauthorized("Invalid refresh token")
    out = _issue(db, user, row.family_id, row.device_info)
    row.revoked_at, row.replaced_by = now, out.pop("_row").id
    db.commit()
    return out


def logout(db: Session, principal: Principal) -> None:
    db.execute(update(RefreshTokens).where(RefreshTokens.family_id == principal.family_id, RefreshTokens.revoked_at.is_(None)).values(revoked_at=_now()))
    db.execute(text("delete from device_tokens where family_id = :f"), {"f": principal.family_id})
    audit(db, actor_id=principal.user_id, action="auth.logout", entity_type="user", entity_id=principal.user_id)
    db.commit()


def register_device(db: Session, principal: Principal, token: str, platform: str) -> None:
    """One push token belongs to one signed-in account. Registering it again (account switch) moves it, through a controlled database function."""
    db.execute(text("select claim_device_token(:t, :p, :f)"), {"t": token, "p": platform, "f": principal.family_id})
    db.commit()


def unregister_device(db: Session, principal: Principal, token: str) -> None:
    db.execute(text("delete from device_tokens where fcm_token = :t and user_id = :u"), {"t": token, "u": principal.user_id})
    db.commit()


def validate_new_password(new: str, current: str, user: Users) -> None:
    """Rules for a password a person chooses (the application never sets one for them except as a temporary, must-change value)."""
    if new == current:
        raise bad_request("PASSWORD_UNCHANGED", "Choose a password different from the current one")
    if len(set(new)) < 5:
        raise bad_request("PASSWORD_TOO_SIMPLE", "Choose a password with more variety")
    low = new.lower()
    if user.phone in low or (user.email and user.email.split("@")[0].lower() in low and len(user.email.split("@")[0]) >= 4):
        raise bad_request("PASSWORD_PERSONAL", "The password must not contain your phone number or email")


def change_password(db: Session, principal, current: str, new: str) -> None:
    user = db.get(Users, principal.user_id)
    if not verify_password(user.password_hash, current):
        raise bad_request("WRONG_PASSWORD", "The current password is not correct")  # 400, not 401: the session itself is fine
    validate_new_password(new, current, user)
    user.password_hash = hash_password(new)
    user.must_change_password = False
    user.password_changed_at = _now()
    db.flush()
    db.execute(text("select revoke_user_sessions(:u, :f)"), {"u": principal.user_id, "f": principal.family_id})  # every other device must sign in again
    audit(db, actor_id=principal.user_id, action="auth.password_changed", entity_type="user", entity_id=principal.user_id)
    db.commit()
