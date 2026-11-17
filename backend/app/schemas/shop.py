from decimal import Decimal
from typing import Literal
from uuid import UUID

from pydantic import EmailStr, Field, field_validator, model_validator

from .common import CamelModel
from .users import _check_location, _six_places
from .validators import blank_to_none, optional_gstin, phone10, pin6


class MyShopOut(CamelModel):
    customer_id: UUID
    customer_code: str | None = None
    shop_name: str
    owner_name: str | None = None
    contact_person: str | None = None
    phone: str | None = None
    email: str | None = None
    address: str | None = None
    city: str | None = None
    postal_code: str | None = None
    state: str | None = None
    gstin: str | None = None
    latitude: float | None = None
    longitude: float | None = None
    route_name: str | None = None


class MyShopUpdate(CamelModel):
    """The signed-in customer corrects their own shop details. Only the fields sent change. The address and the map location are independent: saving one never changes the other.
    Phone and email are sign-in details, so changing either needs the current password (the same rule as the account profile)."""
    shop_name: str | None = Field(default=None, min_length=1, max_length=200)
    owner_name: str | None = Field(default=None, min_length=1, max_length=150)
    contact_person: str | None = Field(default=None, min_length=1, max_length=150)
    phone: str | None = Field(default=None, max_length=20)
    email: EmailStr | None = None
    clear_email: bool = False
    address: str | None = Field(default=None, min_length=1)
    city: str | None = Field(default=None, min_length=1, max_length=100)
    postal_code: str | None = Field(default=None, max_length=15)
    state: str | None = Field(default=None, min_length=1, max_length=100)
    gstin: str | None = None
    clear_gstin: bool = False
    latitude: Decimal | None = Field(default=None, ge=-90, le=90)
    longitude: Decimal | None = Field(default=None, ge=-180, le=180)
    clear_location: bool = False
    current_password: str | None = Field(default=None, max_length=200)

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        return None if blank_to_none(v) is None else phone10(v)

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
    def _coord(cls, v):
        return _six_places(v)

    @model_validator(mode="after")
    def _shape(self):
        _check_location(self.latitude, self.longitude)
        if self.clear_gstin and self.gstin:
            raise ValueError("Either enter a GST number or clear it")
        if self.clear_location and self.latitude is not None:
            raise ValueError("Either set the location or clear it")
        return self


class DiscountPolicyIn(CamelModel):
    """A shop's standing discount. It is copied onto each NEW invoice draft for that shop; the office can still change or remove it on any invoice."""
    type: Literal["FIXED", "PERCENT", "NONE"]
    value: Decimal = Field(default=Decimal("0"), ge=0, le=Decimal("99999999.99"))

    @field_validator("value")
    @classmethod
    def _two_places(cls, v):
        if v != v.quantize(Decimal("0.01")):
            raise ValueError("The discount can have at most 2 decimal places")
        return v

    @model_validator(mode="after")
    def _percent(self):
        if self.type == "PERCENT" and self.value > 100:
            raise ValueError("A percentage discount cannot be more than 100")
        if self.type != "NONE" and self.value == 0:
            raise ValueError("Enter the discount, or choose No discount")
        return self


class DiscountPolicyOut(CamelModel):
    type: Literal["FIXED", "PERCENT", "NONE"]
    value: Decimal | None = None
