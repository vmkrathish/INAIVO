from datetime import datetime
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation
from uuid import UUID

from pydantic import EmailStr, Field, field_validator, model_validator

from app.security.passwords import MAX_PASSWORD_LENGTH, MIN_PASSWORD_LENGTH

from .common import CamelModel
from .validators import blank_to_none, optional_gstin, phone10, pin6, required_text

GSTIN = r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$"
ROLES = "^(ADMIN|OFFICE_STAFF|SALESMAN|CUSTOMER)$"
ROUTE_MODES = "^(ALL|SPECIFIC)$"
_SIX_PLACES = Decimal("0.000001")


def _six_places(v):
    """A coordinate is stored to six decimal places (about 0.1 m). More digits are rounded, never rejected; blank means not set."""
    if v is None or v == "":
        return None
    try:
        return Decimal(str(v)).quantize(_SIX_PLACES, rounding=ROUND_HALF_UP)
    except (InvalidOperation, ValueError):
        raise ValueError("Enter the coordinate as a number") from None


def _check_route_mode(route_mode, route_id) -> None:
    if route_mode == "ALL" and route_id:
        raise ValueError("All Routes cannot be combined with a single route")
    if route_mode == "SPECIFIC" and not route_id:
        raise ValueError("Choose the route this salesman is limited to")


def _check_location(latitude, longitude) -> None:
    if (latitude is None) != (longitude is None):
        raise ValueError("Latitude and longitude must be given together")


class CreateUserRequest(CamelModel):
    full_name: str = Field(min_length=1, max_length=150)
    phone: str = Field(min_length=1, max_length=20)
    email: EmailStr | None = None
    password: str | None = Field(default=None, min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH,
                                 description="Optional. Omit it and the account starts with the standard temporary password. Either way the person must change it at first sign-in")
    role: str = Field(pattern=ROLES)
    # customers
    shop_name: str | None = Field(default=None, max_length=200)
    owner_name: str | None = Field(default=None, max_length=150)
    address: str | None = None
    city: str | None = Field(default=None, max_length=100)
    postal_code: str | None = Field(default=None, max_length=15)
    state: str | None = Field(default=None, max_length=100, description="Customer state, used for the place of supply on invoices (needs migration 0015)")
    gstin: str | None = None
    credit_limit: Decimal = Field(default=Decimal("0"), ge=0, max_digits=14, decimal_places=2)
    latitude: Decimal | None = Field(default=None, ge=-90, le=90, description="Optional shop location (customers)")
    longitude: Decimal | None = Field(default=None, ge=-180, le=180)
    route_id: UUID | None = None            # customers: their route; salesmen: the single route they are limited to
    route_mode: str | None = Field(default=None, pattern=ROUTE_MODES, description="Salesmen: ALL = every active route, SPECIFIC = route_id only")
    vehicle_id: UUID | None = None          # salesmen only

    @field_validator("email", mode="before")
    @classmethod
    def _blank_email(cls, v):
        return blank_to_none(v)

    @field_validator("full_name", mode="before")
    @classmethod
    def _name(cls, v):
        return required_text(v, "The name")

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        return phone10(v)

    @field_validator("shop_name", "owner_name", "address", "city", mode="before")
    @classmethod
    def _customer_text(cls, v):
        return blank_to_none(v)

    @field_validator("postal_code", mode="before")
    @classmethod
    def _pin(cls, v):
        v = blank_to_none(v)
        return None if v is None else pin6(v)

    @field_validator("gstin", mode="before")
    @classmethod
    def _gstin(cls, v):
        return optional_gstin(v)

    @field_validator("latitude", "longitude", mode="before")
    @classmethod
    def _round_coordinate(cls, v):
        return _six_places(v)

    @model_validator(mode="after")
    def _role_fields(self):
        if self.role == "CUSTOMER" and not all([self.shop_name, self.owner_name, self.address, self.city, self.postal_code]):
            raise ValueError("A customer needs shopName, ownerName, address, city and postalCode")
        if self.role != "SALESMAN" and self.vehicle_id:
            raise ValueError("Only a salesman can be assigned a vehicle")
        if self.role in ("ADMIN", "OFFICE_STAFF") and self.route_id:
            raise ValueError("Routes are assigned to salesmen and customers only")
        if self.route_mode and self.role != "SALESMAN":
            raise ValueError("An assignment mode applies to salesmen only")
        if self.role == "SALESMAN":
            _check_route_mode(self.route_mode, self.route_id)
        _check_location(self.latitude, self.longitude)
        if self.latitude is not None and self.role != "CUSTOMER":
            raise ValueError("Only a customer has a shop location")
        return self


class UpdateUserRequest(CamelModel):
    """Every field is optional; only what is sent changes. The role of an account never changes."""
    full_name: str | None = Field(default=None, min_length=1, max_length=150)
    phone: str | None = Field(default=None, max_length=20)
    email: EmailStr | None = None
    clear_email: bool = False
    status: str | None = Field(default=None, pattern="^(ACTIVE|INACTIVE|SUSPENDED)$")
    shop_name: str | None = Field(default=None, min_length=1, max_length=200)
    owner_name: str | None = Field(default=None, min_length=1, max_length=150)
    address: str | None = Field(default=None, min_length=1)
    city: str | None = Field(default=None, min_length=1, max_length=100)
    postal_code: str | None = Field(default=None, min_length=1, max_length=15)
    state: str | None = Field(default=None, min_length=1, max_length=100)
    gstin: str | None = None
    credit_limit: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=2)
    latitude: Decimal | None = Field(default=None, ge=-90, le=90)
    longitude: Decimal | None = Field(default=None, ge=-180, le=180)
    clear_location: bool = False
    route_id: UUID | None = None
    route_mode: str | None = Field(default=None, pattern=ROUTE_MODES)
    vehicle_id: UUID | None = None
    clear_route: bool = False
    clear_vehicle: bool = False

    @field_validator("full_name", "shop_name", "owner_name", "address", "city", mode="before")
    @classmethod
    def _text(cls, v):
        return None if v is None else required_text(v)

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        return None if v is None else phone10(v)

    @field_validator("postal_code", mode="before")
    @classmethod
    def _pin(cls, v):
        return None if v is None else pin6(v)

    @field_validator("email", mode="before")
    @classmethod
    def _email(cls, v):
        return blank_to_none(v)

    @field_validator("gstin", mode="before")
    @classmethod
    def _gstin(cls, v):
        return optional_gstin(v)

    @field_validator("latitude", "longitude", mode="before")
    @classmethod
    def _round_coordinate(cls, v):
        return _six_places(v)

    @model_validator(mode="after")
    def _combos(self):
        _check_route_mode(self.route_mode, self.route_id)
        _check_location(self.latitude, self.longitude)
        if self.clear_location and self.latitude is not None:
            raise ValueError("Send either a location or clearLocation, not both")
        return self


class ResetPasswordRequest(CamelModel):
    new_password: str | None = Field(default=None, min_length=MIN_PASSWORD_LENGTH, max_length=MAX_PASSWORD_LENGTH, description="Omit it to reset to the standard temporary password")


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
    avatar_file_id: UUID | None = None   # the person's own profile photo (same file as /auth/me); shown in the Users list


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
    state: str | None = None
    phone: str
    route_id: UUID | None
    route_name: str | None
    credit_limit: Decimal
    status: str
    latitude: float | None = None           # optional; None means the shop location has not been set
    longitude: float | None = None


class SalesmanAssignmentOut(CamelModel):
    route_mode: str = "NONE"                # ALL | SPECIFIC | NONE (no route assigned yet)
    active_route_count: int | None = None   # with ALL: how many active routes that covers today
    route_id: UUID | None
    route_name: str | None
    vehicle_id: UUID | None
    vehicle_registration: str | None
    vehicle_name: str | None


class UserDetail(UserListItem):
    password_changed_at: datetime | None = None
    customer: CustomerProfileOut | None = None
    salesman: SalesmanAssignmentOut | None = None
