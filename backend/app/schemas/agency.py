from datetime import datetime
from uuid import UUID

import re
from pydantic import EmailStr, Field, TypeAdapter, field_validator

from .common import CamelModel
from .validators import blank_to_none, optional_gstin, phone10, pin6, required_text, trimmed

GSTIN = r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$"


class AgencyProfileIn(CamelModel):
    """Only the agency name is required. Everything else may be left empty until the agency supplies it (nothing is invented), but whatever IS
    provided must be valid: a GSTIN in the standard format, a 10-digit phone number, a real e-mail address, a 6-digit PIN code."""
    legal_name: str = Field(default="", max_length=200)
    display_name: str = Field(min_length=1, max_length=200)
    owner_name: str | None = Field(default=None, max_length=150)
    gstin: str | None = None
    address_line1: str = Field(default="", max_length=500)
    address_line2: str | None = Field(default=None, max_length=500)
    locality: str | None = Field(default=None, max_length=150, description="Village / locality (needs migration 0011)")
    city: str = Field(default="", max_length=100)
    district: str | None = Field(default=None, max_length=100, description="District (needs migration 0011)")
    state: str = Field(default="", max_length=100)
    country_code: str = Field(default="IN", min_length=2, max_length=2)
    postal_code: str = Field(default="", max_length=15)
    phone: str = Field(default="", max_length=20)
    email: str = Field(default="", max_length=255)
    invoice_prefix: str = Field(default="INV", min_length=1, max_length=10)
    invoice_footer: str | None = Field(default=None, max_length=2000)
    timezone: str = Field(default="Asia/Kolkata", max_length=64)
    currency_code: str = Field(default="INR", min_length=3, max_length=3)
    tax_enabled: bool = True

    @field_validator("legal_name", "address_line1", "city", "state", "country_code", "currency_code", "timezone", mode="before")
    @classmethod
    def _trim(cls, v):
        return trimmed(v)

    @field_validator("display_name", mode="before")
    @classmethod
    def _name(cls, v):
        return required_text(v, "The agency name")

    @field_validator("owner_name", "address_line2", "locality", "district", "invoice_footer", mode="before")
    @classmethod
    def _optional_text(cls, v):
        return blank_to_none(v)

    @field_validator("gstin", mode="before")
    @classmethod
    def _gstin(cls, v):
        return optional_gstin(v)

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        v = trimmed(v)
        return "" if v in ("", None) else phone10(v)

    @field_validator("email", mode="before")
    @classmethod
    def _email(cls, v):
        v = trimmed(v)
        if v:
            TypeAdapter(EmailStr).validate_python(v)
        return v or ""

    @field_validator("invoice_prefix", mode="before")
    @classmethod
    def _prefix(cls, v):
        v = trimmed(v)
        if not isinstance(v, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9/-]{0,9}", v):
            raise ValueError("Use 1 to 10 letters, digits, hyphens or slashes (for example INV or SRS/24)")
        return v.upper()

    @field_validator("postal_code", mode="before")
    @classmethod
    def _pin(cls, v, info):
        pin = trimmed(v) or ""
        if pin:
            if str(info.data.get("country_code", "IN")).upper() == "IN":
                pin6(pin)
            elif not re.fullmatch(r"[0-9A-Za-z -]{3,15}", pin):
                raise ValueError("Enter a valid postal code")
        return pin


class AgencyProfileOut(CamelModel):
    """Reading a profile must never fail because of the rules for WRITING one. The database requires a value for address, city, state, postal
    code, phone and email, and a newly set-up agency may not have supplied them yet (nothing is invented), so those can be blank here; the
    strict AgencyProfileIn rules apply when the profile is saved."""
    legal_name: str
    display_name: str
    gstin: str | None
    address_line1: str
    address_line2: str | None
    locality: str | None = None
    city: str
    district: str | None = None
    state: str
    postal_code: str
    country_code: str
    phone: str
    email: str
    invoice_prefix: str
    invoice_footer: str | None
    timezone: str
    currency_code: str
    tax_enabled: bool
    owner_name: str | None = None
    logo_file_id: UUID | None
    updated_at: datetime


class SetLogoRequest(CamelModel):
    file_id: UUID
