from uuid import UUID

from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require, require_any
from app.core.db import get_db
from app.core.errors import forbidden, not_found
from app.schemas.auth import UserOut
from app.schemas.users import CreateUserRequest, ResetPasswordRequest, UpdateUserRequest, UserDetail, UserPage
from app.security.principal import Principal
from app.services import auth as auth_svc
from app.services import users as svc

router = APIRouter(prefix="/users", tags=["users"])


@router.post("", response_model=UserOut, status_code=201)
def create_user(body: CreateUserRequest, principal: Principal = Depends(require_any("user:create:staff", "user:create:customer")), db: Session = Depends(get_db)):
    return auth_svc.user_payload(svc.create_user(db, principal, body))


@router.get("", response_model=UserPage)
def list_users(role: str | None = Query(default=None, pattern="^(ADMIN|OFFICE_STAFF|SALESMAN|CUSTOMER)$"), status: str | None = Query(default=None, pattern="^(ACTIVE|INACTIVE|SUSPENDED)$"),
               search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
               principal: Principal = Depends(require("user:read:customer")), db: Session = Depends(get_db)):
    if not principal.has("user:read"):   # office staff and salesmen see customers only, whatever the query asks for
        if role not in (None, "CUSTOMER"):
            raise forbidden("You can only view customers")
        role = "CUSTOMER"
    page = svc.list_users(db, role=role, status=status, search=search, limit=limit, offset=offset)
    if not principal.has("user:read"):   # no head-count of staff accounts for office staff or salesmen
        page["counts_by_role"] = {k: (v if k == "CUSTOMER" else 0) for k, v in page["counts_by_role"].items()}
        page["items"] = [{**i, "avatar_file_id": None} for i in page["items"]]   # profile photos stay with those who can already read every account
    return page


@router.get("/{user_id}", response_model=UserDetail)
def get_user(user_id: UUID, principal: Principal = Depends(require("user:read:customer")), db: Session = Depends(get_db)):
    detail = svc.get_user_detail(db, user_id)
    if not principal.has("user:read") and detail["role"] != "CUSTOMER":
        raise not_found("User")   # a non-customer looks like nothing at all to office staff and salesmen
    return detail


@router.get("/{user_id}/history")
def user_history(user_id: UUID, principal: Principal = Depends(require("user:create:staff")), db: Session = Depends(get_db)):
    """Administrator only. Application events about this account: kind, time, who did it and the NAMES of the fields that changed."""
    from app.schemas.common import to_camel_dict
    return to_camel_dict({"items": svc.get_user_history(db, user_id)})


@router.patch("/{user_id}", response_model=UserDetail)
def update_user(user_id: UUID, body: UpdateUserRequest, principal: Principal = Depends(require_any("user:update", "user:update:customer")), db: Session = Depends(get_db)):
    svc.update_user(db, principal, user_id, body)
    return svc.get_user_detail(db, user_id)


@router.post("/{user_id}/reset-password", status_code=204)
def reset_password(user_id: UUID, body: ResetPasswordRequest, principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    svc.reset_password(db, principal, user_id, body.new_password)
    return Response(status_code=204)
