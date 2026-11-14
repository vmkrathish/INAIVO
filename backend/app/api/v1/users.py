from uuid import UUID

from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy.orm import Session

from app.api.deps import require
from app.core.db import get_db
from app.schemas.auth import UserOut
from app.schemas.users import CreateUserRequest, ResetPasswordRequest, UpdateUserRequest, UserDetail, UserPage
from app.security.principal import Principal
from app.services import auth as auth_svc
from app.services import users as svc

router = APIRouter(prefix="/users", tags=["users"])


@router.post("", response_model=UserOut, status_code=201)
def create_user(body: CreateUserRequest, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    return auth_svc.user_payload(svc.create_user(db, principal, body))


@router.get("", response_model=UserPage)
def list_users(role: str | None = Query(default=None, pattern="^(ADMIN|OFFICE_STAFF|SALESMAN|CUSTOMER)$"), status: str | None = Query(default=None, pattern="^(ACTIVE|INACTIVE|SUSPENDED)$"),
               search: str | None = Query(default=None, max_length=100), limit: int = Query(default=50, ge=1, le=200), offset: int = Query(default=0, ge=0),
               principal: Principal = Depends(require("user:read")), db: Session = Depends(get_db)):
    return svc.list_users(db, role=role, status=status, search=search, limit=limit, offset=offset)


@router.get("/{user_id}", response_model=UserDetail)
def get_user(user_id: UUID, principal: Principal = Depends(require("user:read")), db: Session = Depends(get_db)):
    return svc.get_user_detail(db, user_id)


@router.patch("/{user_id}", response_model=UserDetail)
def update_user(user_id: UUID, body: UpdateUserRequest, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    svc.update_user(db, principal, user_id, body)
    return svc.get_user_detail(db, user_id)


@router.post("/{user_id}/reset-password", status_code=204)
def reset_password(user_id: UUID, body: ResetPasswordRequest, principal: Principal = Depends(require("user:reset-password")), db: Session = Depends(get_db)):
    svc.reset_password(db, principal, user_id, body.new_password)
    return Response(status_code=204)
