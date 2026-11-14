from datetime import datetime
from decimal import Decimal
from uuid import UUID

from pydantic import EmailStr, Field, field_validator, model_validator

from .common import CamelModel

GSTIN = r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$"
ROLES = "^(ADMIN|OFFICE_STAFF|SALESMAN|CUSTOMER)$"


class CreateUserRequest(CamelModel):
    full_name: str = Field(min_length=1, max_length=150)
    phone: str = Field(pattern=r"^[0-9+]{8,20}$")
    email: EmailStr | None = None
    password: str = Field(min_length=10, max_length=128, description="A temporary password: the person must change it at first sign-in")
    role: str = Field(pattern=ROLES)
    # customers
    shop_name: str | None = Field(default=None, max_length=200)
    owner_name: str | None = Field(default=None, max_length=150)
    address: str | None = None
    city: str | None = Field(default=None, max_length=100)
    postal_code: str | None = Field(default=None, max_length=15)
    gstin: str | None = Field(default=None, pattern=GSTIN)
    credit_limit: Decimal = Field(default=Decimal("0"), ge=0, max_digits=14, decimal_places=2)
    route_id: UUID | None = None            # customers: their route; salesmen: the route they cover
    vehicle_id: UUID | None = None          # salesmen only

    @field_validator("email", mode="before")
    @classmethod
    def _blank_email(cls, v):
        return None if v in ("", None) else v

    @model_validator(mode="after")
    def _role_fields(self):
        if self.role == "CUSTOMER" and not all([self.shop_name, self.owner_name, self.address, self.city, self.postal_code]):
            raise ValueError("A customer needs shopName, ownerName, address, city and postalCode")
        if self.role != "SALESMAN" and self.vehicle_id:
            raise ValueError("Only a salesman can be assigned a vehicle")
        if self.role in ("ADMIN", "OFFICE_STAFF") and self.route_id:
            raise ValueError("Routes are assigned to salesmen and customers only")
        return self


class UpdateUserRequest(CamelModel):
    """Every field is optional; only what is sent changes. The role of an account never changes."""
    full_name: str | None = Field(default=None, min_length=1, max_length=150)
    phone: str | None = Field(default=None, pattern=r"^[0-9+]{8,20}$")
    email: EmailStr | None = None
    clear_email: bool = False
    status: str | None = Field(default=None, pattern="^(ACTIVE|INACTIVE|SUSPENDED)$")
    shop_name: str | None = Field(default=None, min_length=1, max_length=200)
    owner_name: str | None = Field(default=None, min_length=1, max_length=150)
    address: str | None = Field(default=None, min_length=1)
    city: str | None = Field(default=None, min_length=1, max_length=100)
    postal_code: str | None = Field(default=None, min_length=1, max_length=15)
    gstin: str | None = Field(default=None, pattern=GSTIN)
    credit_limit: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=2)
    route_id: UUID | None = None
    vehicle_id: UUID | None = None
    clear_route: bool = False
    clear_vehicle: bool = False


class ResetPasswordRequest(CamelModel):
    new_password: str = Field(min_length=10, max_length=128)


class UserListItem(CamelModel):
    id: UUID
    full_name: str
    phone: str
    email: str | None
    role: str
    status: str
    last_login_at: datetime | None
    created_at: datetime
    must_change_password: bool
    shop_name: str | None = None
    route_name: str | None = None


class UserPage(CamelModel):
    items: list[UserListItem]
    total: int
    limit: int
    offset: int
    counts_by_role: dict[str, int]


class CustomerProfileOut(CamelModel):
    shop_name: str
    owner_name: str
    gstin: str | None
    address: str
    city: str
    postal_code: str
    phone: str
    route_id: UUID | None
    route_name: str | None
    credit_limit: Decimal
    status: str


class SalesmanAssignmentOut(CamelModel):
    route_id: UUID | None
    route_name: str | None
    vehicle_id: UUID | None
    vehicle_registration: str | None
    vehicle_name: str | None


class UserDetail(UserListItem):
    password_changed_at: datetime | None = None
    customer: CustomerProfileOut | None = None
    salesman: SalesmanAssignmentOut | None = None
