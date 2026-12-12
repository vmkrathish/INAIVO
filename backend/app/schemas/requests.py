from datetime import date
from decimal import Decimal
from uuid import UUID

from pydantic import Field, field_validator, model_validator

from app.schemas.common import CamelModel
from app.schemas.orders import OrderLineIn, _no_duplicates
from app.schemas.validators import blank_to_none, optional_gstin, phone10, pin6


class CustomerRequestCreate(CamelModel):
    """NEW_CUSTOMER needs shop, owner, phone, address, city and PIN. LOCATION_UPDATE needs the customer and the new coordinates. Nothing here touches the
    official customer record: a reviewer does that on approval."""
    request_type: str = Field(pattern="^(NEW_CUSTOMER|LOCATION_UPDATE)$")
    customer_id: UUID | None = None
    shop_name: str | None = Field(default=None, max_length=200)
    owner_name: str | None = Field(default=None, max_length=150)
    phone: str | None = Field(default=None, max_length=20)
    address: str | None = Field(default=None, max_length=500)
    alt_phone: str | None = Field(default=None, max_length=20)
    city: str | None = Field(default=None, max_length=100)
    district: str | None = Field(default=None, max_length=100)
    state: str | None = Field(default=None, max_length=100)
    postal_code: str | None = Field(default=None, max_length=15)
    gstin: str | None = None
    route_id: UUID | None = None
    latitude: Decimal | None = Field(default=None, ge=-90, le=90, max_digits=12, decimal_places=6)
    longitude: Decimal | None = Field(default=None, ge=-180, le=180, max_digits=12, decimal_places=6)
    notes: str | None = Field(default=None, max_length=500)

    @field_validator("shop_name", "owner_name", "address", "city", "district", "state", "notes", mode="before")
    @classmethod
    def _text(cls, v):
        return blank_to_none(v)

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        v = blank_to_none(v)
        return None if v is None else phone10(v)

    @field_validator("alt_phone", mode="before")
    @classmethod
    def _alt(cls, v):
        v = blank_to_none(v)
        return None if v is None else phone10(v)

    @field_validator("postal_code", mode="before")
    @classmethod
    def _pin(cls, v):
        v = blank_to_none(v)
        return None if v is None else pin6(v)

    @field_validator("gstin", mode="before")
    @classmethod
    def _gstin(cls, v):
        return optional_gstin(v)

    @model_validator(mode="after")
    def _by_type(self):
        if self.request_type == "NEW_CUSTOMER":
            if not all([self.shop_name, self.owner_name, self.phone, self.address, self.city, self.postal_code]):
                raise ValueError("A new customer needs shopName, ownerName, phone, address, city and postalCode")
            if self.customer_id is not None:
                raise ValueError("customerId is only for a location update")
            if (self.latitude is None) != (self.longitude is None):
                raise ValueError("Latitude and longitude must be given together")
        else:
            if self.customer_id is None or self.latitude is None or self.longitude is None:
                raise ValueError("A location update needs customerId, latitude and longitude")
        return self


class RequestApprove(CamelModel):
    temporary_password: str | None = Field(default=None, min_length=6, max_length=72, description="NEW_CUSTOMER only: omit it for the standard temporary password; the customer must change it at first sign-in")
    route_id: UUID | None = None
    note: str | None = Field(default=None, max_length=300)


class RequestReject(CamelModel):
    reason: str = Field(min_length=3, max_length=300)


class CustomerRequestEdit(CustomerRequestCreate):
    """Editing a pending or returned request replaces the shop details as a whole (the type and the customer of a location update cannot change)."""


class BillRequestCreate(CamelModel):
    customer_id: UUID
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)
    delivery_notes: str | None = Field(default=None, max_length=500)
    requested_for: date | None = None
    corrects_request_id: UUID | None = None
    salesman_id: UUID | None = Field(default=None, description="Office staff only: the salesman whose vehicle supplies the goods. A salesman always raises requests for himself")

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class BillRequestUpdate(CamelModel):
    """A draft is replaced as a whole: customer, lines and notes."""
    customer_id: UUID
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)
    delivery_notes: str | None = Field(default=None, max_length=500)
    requested_for: date | None = None

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class BillRequestCancel(CamelModel):
    reason: str | None = Field(default=None, max_length=300)
