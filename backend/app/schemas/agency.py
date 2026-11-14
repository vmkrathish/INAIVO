from datetime import datetime
from uuid import UUID

import re
from pydantic import EmailStr, Field, TypeAdapter, field_validator

from .common import CamelModel

GSTIN = r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$"


class AgencyProfileIn(CamelModel):
    """Only the display name is required. Everything else may be left empty until the agency supplies it (nothing is invented), but whatever IS
    provided must be valid: a GSTIN in the standard format, a plausible phone number, a real e-mail address, a PIN code."""
    legal_name: str = Field(default="", max_length=200)
    display_name: str = Field(min_length=1, max_length=200)
    owner_name: str | None = Field(default=None, max_length=150)
    gstin: str | None = Field(default=None, pattern=GSTIN)
    address_line1: str = Field(default="", max_length=500)
    address_line2: str | None = Field(default=None, max_length=500)
    city: str = Field(default="", max_length=100)
    state: str = Field(default="", max_length=100)
    postal_code: str = Field(default="", max_length=15)
    country_code: str = Field(default="IN", min_length=2, max_length=2)
    phone: str = Field(default="", max_length=20)
    email: str = Field(default="", max_length=255)
    invoice_prefix: str = Field(default="INV", min_length=1, max_length=20, pattern=r"^[A-Za-z0-9/-]+$")
    invoice_footer: str | None = Field(default=None, max_length=2000)
    timezone: str = Field(default="Asia/Kolkata", max_length=64)
    currency_code: str = Field(default="INR", min_length=3, max_length=3)
    tax_enabled: bool = True

    @field_validator("legal_name", "display_name", "address_line1", "city", "state", "phone", "email", "postal_code", mode="before")
    @classmethod
    def _trim(cls, v):
        return v.strip() if isinstance(v, str) else v

    @field_validator("phone")
    @classmethod
    def _phone(cls, v: str) -> str:
        if v and not re.fullmatch(r"[0-9+ \-]{8,20}", v):
            raise ValueError("Enter a phone number with 8 to 20 digits")
        return v

    @field_validator("postal_code")
    @classmethod
    def _pin(cls, v: str) -> str:
        if v and not re.fullmatch(r"[0-9A-Za-z -]{3,15}", v):
            raise ValueError("Enter a valid PIN code")
        return v

    @field_validator("email")
    @classmethod
    def _email(cls, v: str) -> str:
        if v:
            TypeAdapter(EmailStr).validate_python(v)
        return v


class AgencyProfileOut(CamelModel):
    """Reading a profile must never fail because of the rules for WRITING one. The database requires a value for address, city, state, postal
    code, phone and email, and a newly set-up agency may not have supplied them yet (nothing is invented), so those can be blank here; the
    strict AgencyProfileIn rules apply when the profile is saved."""
    legal_name: str
    display_name: str
    gstin: str | None
    address_line1: str
    address_line2: str | None
    city: str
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
