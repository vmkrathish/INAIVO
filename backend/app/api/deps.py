from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.db import get_db
from app.core.errors import AppError, forbidden, unauthorized
from app.security.principal import Principal, load_principal

_bearer = HTTPBearer(auto_error=False)


def get_principal(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(_bearer), db: Session = Depends(get_db)) -> Principal:
    if creds is None or creds.scheme.lower() != "bearer":
        raise unauthorized()
    principal = load_principal(db, creds.credentials)
    request.state.principal = principal
    return principal


def require(*perms: str, allow_pending_password_change: bool = False):
    """Server-side permission check from the database identity. The database repeats it with row-level security.
    An account that must change its password can do nothing else until it has: only the endpoints marked allow_pending_password_change work."""

    def dep(principal: Principal = Depends(get_principal)) -> Principal:
        if principal.must_change_password and not allow_pending_password_change:
            raise AppError(403, "PASSWORD_CHANGE_REQUIRED", "You must change your password before continuing")
        if not principal.has(*perms):
            raise forbidden()
        return principal

    return dep


def require_any(*perms: str):
    """Allowed when the caller holds at least one of the permissions (for endpoints that serve reviewers and requesters differently)."""

    def dep(principal: Principal = Depends(get_principal)) -> Principal:
        if principal.must_change_password:
            raise AppError(403, "PASSWORD_CHANGE_REQUIRED", "You must change your password before continuing")
        if not any(p in principal.permissions for p in perms):
            raise forbidden()
        return principal

    return dep
