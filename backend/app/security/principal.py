import uuid
from dataclasses import dataclass, field

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.core.db import apply_context
from app.core.errors import unauthorized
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
    apply_context(db, auth=True)
    row = db.execute(text("""select u.id, u.role::text as role, u.status::text as status, u.full_name, u.must_change_password,
                                    exists(select 1 from refresh_tokens r where r.family_id = :f and r.user_id = u.id and r.revoked_at is null and r.expires_at > now()) as live
                             from users u where u.id = :u"""), {"f": fid, "u": uid}).mappings().first()
    if row is None or row["status"] != "ACTIVE" or not row["live"]:
        db.rollback()
        raise unauthorized("Session is no longer valid")
    role = row["role"]
    principal = Principal(row["id"], role, fid, row["full_name"], frozenset(ROLE_PERMISSIONS[Role(role)]), bool(row["must_change_password"]))
    apply_context(db, user_id=row["id"], role=role)
    return principal
