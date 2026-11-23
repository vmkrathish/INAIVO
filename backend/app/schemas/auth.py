import re
from datetime import datetime
from uuid import UUID

from pydantic import EmailStr, Field, field_validator, model_validator

from app.security.passwords import MAX_PASSWORD_LENGTH, MIN_PASSWORD_LENGTH

from .common import CamelModel
from .validators import blank_to_none, optional_phone10, phone10, required_text

_EMAIL = re.compile(r"[^\s@]+@[^\s@]+\.[^\s@]{2,}")


class LoginRequest(CamelModel):
    identifier: str = Field(min_length=3, max_length=255, description="Phone number or email")
    password: str = Field(min_length=1, max_length=128)
    device_label: str | None = Field(default=None, max_length=100)

    @field_validator("identifier", mode="before")
    @classmethod
    def _identifier(cls, v):
        """A sign-in name is either an email address or a phone number of exactly ten digits (no spaces, +91, letters or symbols). The server enforces it, not only the form."""
        if not isinstance(v, str):
            raise ValueError("Enter your phone number or email")
        v = v.strip()
        if "@" in v:
            if not _EMAIL.fullmatch(v):
                raise ValueError("Enter a valid email address")
            return v
        return phone10(v)


class PasswordResetRequestIn(CamelModel):
    """A request to the administrator. Either field alone, or both (which must belong to the same account). Malformed values are rejected here."""
    phone: str | None = Field(default=None, max_length=20)
    email: str | None = Field(default=None, max_length=255)

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        return optional_phone10(v)

    @field_validator("email", mode="before")
    @classmethod
    def _email(cls, v):
        v = blank_to_none(v)
        if v is None:
            return None
        if not isinstance(v, str) or not _EMAIL.fullmatch(v):
            raise ValueError("Enter a valid email address")
        return v.lower()

    @model_validator(mode="after")
    def _one_of(self):
        if self.phone is None and self.email is None:
            raise ValueError("Enter your registered phone number or email address")
        return self


class PasswordResetCompleteIn(CamelModel):
    identifier: str = Field(min_length=3, max_length=255, description="Phone number or email")
    code: str = Field(min_length=6, max_length=20)
    new_password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH)

    @field_validator("identifier", mode="before")
    @classmethod
    def _identifier(cls, v):
        return LoginRequest._identifier(v)


class PasswordResetSubmitted(CamelModel):
    message: str


class PasswordResetRequestOut(CamelModel):
    id: UUID
    status: str
    requested_at: datetime
    reviewed_at: datetime | None = None
    completed_at: datetime | None = None
    admin_notes: str | None = None
    requested_phone: str | None = None
    requested_email: str | None = None
    user_id: UUID
    full_name: str
    role: str
    phone: str
    email: str | None = None
    reviewed_by_name: str | None = None
    code_active: bool = False
    code_expires_at: datetime | None = None


class PasswordResetCount(CamelModel):
    pending: int


class PasswordResetDecision(CamelModel):
    admin_notes: str | None = Field(default=None, max_length=500)

    @field_validator("admin_notes", mode="before")
    @classmethod
    def _notes(cls, v):
        return blank_to_none(v)


class PasswordResetApproved(CamelModel):
    request_id: UUID
    code: str
    expires_at: datetime
    valid_minutes: int


class RefreshRequest(CamelModel):
    refresh_token: str = Field(min_length=20, max_length=200)


class UserOut(CamelModel):
    id: UUID
    full_name: str
    email: str | None
    phone: str
    role: str
    permissions: list[str] = []
    must_change_password: bool = False
    avatar_file_id: UUID | None = None


class LoginResponse(CamelModel):
    access_token: str
    refresh_token: str
    user: UserOut


class RegisterDeviceRequest(CamelModel):
    token: str = Field(min_length=10, max_length=400)
    platform: str = Field(pattern="^(android|ios|web)$")


class ChangePasswordRequest(CamelModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH)


class MyProfileUpdate(CamelModel):
    """What a signed-in person may change about their OWN account. Role, status, permissions and password are not here, and unknown fields are refused."""
    full_name: str = Field(min_length=1, max_length=150)
    phone: str = Field(min_length=1, max_length=20)
    email: EmailStr | None = None
    current_password: str | None = Field(default=None, max_length=128, description="Required when the phone number or email address is being changed")

    @field_validator("full_name", mode="before")
    @classmethod
    def _name(cls, v):
        return required_text(v, "Full name")

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        return phone10(v)

    @field_validator("email", mode="before")
    @classmethod
    def _email(cls, v):
        return blank_to_none(v)
