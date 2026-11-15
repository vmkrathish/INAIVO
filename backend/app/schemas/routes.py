from uuid import UUID

from .common import CamelModel


class RouteOut(CamelModel):
    id: UUID
    name: str
    description: str | None = None
    active: bool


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
