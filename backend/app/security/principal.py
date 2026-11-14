import uuid
from dataclasses import dataclass, field

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.db import set_context
from app.core.errors import unauthorized
from app.models import Users
from app.security.permissions import ROLE_PERMISSIONS, Role
from app.security.tokens import decode_access_token


@dataclass(frozen=True)
class Principal:
    user_id: uuid.UUID
    role: str
    family_id: uuid.UUID
    full_name: str
    permissions: frozenset[str] = field(default_factory=frozenset)
    must_change_password: bool = False

    def has(self, *perms: str) -> bool:
        return all(p in self.permissions for p in perms)

    @property
    def is_staff(self) -> bool:
        return self.role in (Role.ADMIN, Role.OFFICE_STAFF)


def load_principal(db: Session, token: str) -> Principal:
    """Identity comes from the database on every request: a revoked session or suspended user stops working at once."""
    claims = decode_access_token(token)
    try:
        uid, fid = uuid.UUID(claims["sub"]), uuid.UUID(claims["fid"])
    except ValueError:
        raise unauthorized("Invalid or expired token") from None
    set_context(db, auth=True)
    user = db.get(Users, uid)
    live = db.execute(text("select 1 from refresh_tokens where family_id = :f and user_id = :u and revoked_at is null and expires_at > now() limit 1"),
                      {"f": fid, "u": uid}).first()
    if user is None or user.status.value != "ACTIVE" or live is None:
        db.rollback()
        raise unauthorized("Session is no longer valid")
    role = user.role.value
    principal = Principal(user.id, role, fid, user.full_name, frozenset(ROLE_PERMISSIONS[Role(role)]), bool(user.must_change_password))
    set_context(db, user_id=user.id, role=role)
    return principal
