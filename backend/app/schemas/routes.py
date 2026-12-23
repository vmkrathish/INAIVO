import re
from uuid import UUID

from pydantic import Field, field_validator

from .common import CamelModel


class RouteOut(CamelModel):
    id: UUID
    name: str
    code: str | None = None
    description: str | None = None
    active: bool
    vehicle_id: UUID | None = None
    vehicle_name: str | None = None
    responsible_user_id: UUID | None = None
    responsible_name: str | None = None
    stop_count: int = 0
    customer_count: int = 0
    salesman_names: list[str] = []


class RouteCustomerOut(CamelModel):
    """A shop on a route. Coordinates are None until an administrator places the shop on the map; they are never guessed."""
    id: UUID
    shop_name: str
    owner_name: str
    address: str
    city: str
    postal_code: str
    phone: str
    latitude: float | None = None
    longitude: float | None = None


class StopOut(CamelModel):
    id: UUID
    sequence: int
    name: str
    area: str | None = None
    notes: str | None = None
    customer_id: UUID | None = None
    customer_name: str | None = None
    address: str | None = None   # taken live from the customer record when the stop is a shop


class SalesmanOut(CamelModel):
    id: UUID
    full_name: str
    phone: str | None = None


class RouteDetailOut(RouteOut):
    stops: list[StopOut] = []
    salesmen: list[SalesmanOut] = []


_CODE = re.compile(r"^[A-Z0-9][A-Z0-9_-]{1,29}$")


class RouteIn(CamelModel):
    name: str = Field(min_length=2, max_length=150)
    code: str = Field(min_length=2, max_length=30)
    description: str | None = Field(default=None, max_length=500)
    vehicle_id: UUID | None = None
    responsible_user_id: UUID | None = None

    @field_validator("name")
    @classmethod
    def _name(cls, v: str) -> str:
        v = " ".join(v.split())
        if len(v) < 2:
            raise ValueError("Enter a route name")
        return v

    @field_validator("code")
    @classmethod
    def _code(cls, v: str) -> str:
        v = v.strip().upper()
        if not _CODE.match(v):
            raise ValueError("Use letters, numbers, dash or underscore (2 to 30 characters)")
        return v


class RoutePatch(CamelModel):
    name: str | None = Field(default=None, min_length=2, max_length=150)
    code: str | None = Field(default=None, min_length=2, max_length=30)
    description: str | None = Field(default=None, max_length=500)
    vehicle_id: UUID | None = None
    responsible_user_id: UUID | None = None
    active: bool | None = None

    @field_validator("code")
    @classmethod
    def _code(cls, v):
        if v is None:
            return v
        v = v.strip().upper()
        if not _CODE.match(v):
            raise ValueError("Use letters, numbers, dash or underscore (2 to 30 characters)")
        return v


class StopIn(CamelModel):
    id: UUID | None = None
    name: str = Field(min_length=1, max_length=150)
    area: str | None = Field(default=None, max_length=150)
    notes: str | None = Field(default=None, max_length=500)
    customer_id: UUID | None = None


class StopsIn(CamelModel):
    """The complete ordered list of stops: the position in this list is the sequence. A stop left out is removed."""
    stops: list[StopIn] = Field(max_length=200)


class AssignSalesmanIn(CamelModel):
    salesman_id: UUID
