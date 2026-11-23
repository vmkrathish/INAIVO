from fastapi import APIRouter, Depends, Response
from sqlalchemy.orm import Session

from app.api.deps import get_principal, require
from app.core.db import get_db
from app.core.ratelimit import rate_limit
from app.schemas.agency import SetLogoRequest as SetPhotoRequest   # same shape: {fileId}
from app.storage.supabase import SupabaseStorage, get_storage
from app.schemas.auth import ChangePasswordRequest, MyProfileUpdate, LoginRequest, PasswordResetCompleteIn, PasswordResetRequestIn, PasswordResetSubmitted, LoginResponse, RefreshRequest, RegisterDeviceRequest, UserOut
from app.security.permissions import ROLE_PERMISSIONS, Role
from app.security.principal import Principal
from app.services import auth as svc
from app.services import password_reset as reset

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post("/login", response_model=LoginResponse, dependencies=[Depends(rate_limit("login", 10))])
def login(body: LoginRequest, db: Session = Depends(get_db)):
    return svc.login(db, body.identifier, body.password, body.device_label)


@router.post("/password-reset-requests", response_model=PasswordResetSubmitted, status_code=202, dependencies=[Depends(rate_limit("reset-request", 5, 900))])
def request_password_reset(body: PasswordResetRequestIn, db: Session = Depends(get_db)):
    """Public. Always the same generic answer: it never says whether an account exists, and it can not change any password."""
    reset.submit_request(db, body.phone, body.email)
    return {"message": reset.GENERIC_SUBMITTED}


@router.post("/password-reset/complete", status_code=204, dependencies=[Depends(rate_limit("reset-complete", 10, 900))])
def complete_password_reset(body: PasswordResetCompleteIn, db: Session = Depends(get_db)):
    """Public, but useless without the one-time code an administrator issued to this person after approving their request."""
    reset.complete(db, body.identifier, body.code, body.new_password)
    return Response(status_code=204)


@router.post("/refresh", response_model=LoginResponse, dependencies=[Depends(rate_limit("refresh", 30))])
def refresh(body: RefreshRequest, db: Session = Depends(get_db)):
    return svc.refresh(db, body.refresh_token)


@router.post("/change-password", status_code=204, dependencies=[Depends(rate_limit("change-password", 10))])
def change_password(body: ChangePasswordRequest, principal: Principal = Depends(require(allow_pending_password_change=True)), db: Session = Depends(get_db)):
    svc.change_password(db, principal, body.current_password, body.new_password)
    return Response(status_code=204)


@router.post("/logout", status_code=204)
def logout(principal: Principal = Depends(get_principal), db: Session = Depends(get_db)):
    svc.logout(db, principal)
    return Response(status_code=204)


@router.get("/me", response_model=UserOut)
def me(principal: Principal = Depends(require(allow_pending_password_change=True)), db: Session = Depends(get_db)):
    from app.models import Users

    u = db.get(Users, principal.user_id)
    return svc.user_payload(u)


@router.patch("/me", response_model=UserOut, dependencies=[Depends(rate_limit("my-profile", 20))])
def update_me(body: MyProfileUpdate, principal: Principal = Depends(require()), db: Session = Depends(get_db)):
    """Edit your own name, phone and email. The account is the signed-in one; it cannot be chosen by the caller."""
    return svc.update_my_profile(db, principal, body.full_name, body.phone, body.email, body.current_password)


@router.put("/me/photo", response_model=UserOut, dependencies=[Depends(rate_limit("my-photo", 20))])
def set_my_photo(body: SetPhotoRequest, principal: Principal = Depends(require()), db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    """The signed-in person's own profile photo (upload it first through /files/upload-url with purpose user_avatar, then /files/{id}/confirm)."""
    return svc.set_my_photo(db, principal, body.file_id, storage)


@router.delete("/me/photo", response_model=UserOut)
def remove_my_photo(principal: Principal = Depends(require()), db: Session = Depends(get_db), storage: SupabaseStorage = Depends(get_storage)):
    return svc.remove_my_photo(db, principal, storage)


@router.post("/devices", status_code=204)
def register_device(body: RegisterDeviceRequest, principal: Principal = Depends(get_principal), db: Session = Depends(get_db)):
    svc.register_device(db, principal, body.token, body.platform)
    return Response(status_code=204)


@router.delete("/devices", status_code=204)
def unregister_device(body: RegisterDeviceRequest, principal: Principal = Depends(get_principal), db: Session = Depends(get_db)):
    svc.unregister_device(db, principal, body.token)
    return Response(status_code=204)
