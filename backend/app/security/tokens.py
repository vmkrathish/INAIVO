import hashlib
import secrets
import uuid
from datetime import datetime, timedelta, timezone

import jwt

from app.core.config import get_settings
from app.core.errors import unauthorized


def create_access_token(user_id: uuid.UUID, family_id: uuid.UUID) -> str:
    s = get_settings()
    now = datetime.now(timezone.utc)
    # Only identity and session family: role and status are always read from the database.
    claims = {"sub": str(user_id), "fid": str(family_id), "jti": uuid.uuid4().hex, "iat": now,
              "exp": now + timedelta(minutes=s.access_ttl_minutes), "iss": s.jwt_issuer, "aud": s.jwt_audience}
    return jwt.encode(claims, s.jwt_secret, algorithm="HS256")


def decode_access_token(token: str) -> dict:
    s = get_settings()
    try:
        return jwt.decode(token, s.jwt_secret, algorithms=["HS256"], issuer=s.jwt_issuer, audience=s.jwt_audience,
                          options={"require": ["exp", "sub", "fid", "iss", "aud"]})
    except jwt.PyJWTError:
        raise unauthorized("Invalid or expired token") from None


def new_refresh_token() -> tuple[str, str]:
    plain = secrets.token_urlsafe(48)
    return plain, hash_token(plain)


def hash_token(plain: str) -> str:
    return hashlib.sha256(plain.encode()).hexdigest()
