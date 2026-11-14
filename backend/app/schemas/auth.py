from uuid import UUID

from pydantic import Field

from .common import CamelModel


class LoginRequest(CamelModel):
    identifier: str = Field(min_length=3, max_length=255, description="Phone number or email")
    password: str = Field(min_length=1, max_length=128)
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


class LoginResponse(CamelModel):
    access_token: str
    refresh_token: str
    user: UserOut


class RegisterDeviceRequest(CamelModel):
    token: str = Field(min_length=10, max_length=400)
    platform: str = Field(pattern="^(android|ios|web)$")


class ChangePasswordRequest(CamelModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=12, max_length=128)
