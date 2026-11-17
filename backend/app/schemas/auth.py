import re
from uuid import UUID

from pydantic import EmailStr, Field, field_validator

from app.security.passwords import MAX_PASSWORD_LENGTH, MIN_PASSWORD_LENGTH

from .common import CamelModel
from .validators import blank_to_none, phone10, required_text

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


class GoogleLoginRequest(CamelModel):
    id_token: str = Field(min_length=100, max_length=6000, description="Firebase ID token from a Google sign-in")
    device_label: str | None = Field(default=None, max_length=100)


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
