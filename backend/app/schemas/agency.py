from datetime import datetime
from uuid import UUID

import re
from pydantic import EmailStr, Field, TypeAdapter, field_validator

from .common import CamelModel
from .validators import blank_to_none, optional_gstin, phone10, pin6, required_text, trimmed

GSTIN = r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$"


class AgencyProfileIn(CamelModel):
    """Required: agency name, proprietor, GSTIN (15 characters, standard format), phone (10 digits), e-mail, address line 1, district, state, PIN code
    (6 digits for India) and country. Optional: legal name, address line 2, invoice footer. Enforced here, never only in the apps."""
    legal_name: str = Field(default="", max_length=200)
    display_name: str = Field(min_length=1, max_length=200)
    owner_name: str = Field(max_length=150)
    gstin: str
    address_line1: str = Field(max_length=500)
    address_line2: str | None = Field(default=None, max_length=500)
    locality: str | None = Field(default=None, max_length=150, description="Village / locality (needs migration 0011)")
    city: str = Field(default="", max_length=100)
    district: str = Field(max_length=100, description="District (needs migration 0011)")
    state: str = Field(max_length=100)
    country_code: str = Field(default="IN", min_length=2, max_length=2)
    postal_code: str = Field(max_length=15)
    phone: str = Field(max_length=20)
    email: str = Field(max_length=255)
    invoice_prefix: str = Field(default="INV", min_length=1, max_length=10)
    invoice_footer: str | None = Field(default=None, max_length=2000)
    timezone: str = Field(default="Asia/Kolkata", max_length=64)
    currency_code: str = Field(default="INR", min_length=3, max_length=3)
    # Retired: the invoice-tax switch no longer exists. Accepted and ignored (never stored, never returned) so an older app that still sends it can save the profile.
    tax_enabled: bool | None = Field(default=None, exclude=True)
    upi_id: str | None = Field(default=None, max_length=100, description="Optional UPI id printed as a QR code on invoices (needs migration 0015)")
    upi_payee_name: str | None = Field(default=None, max_length=100, description="Optional payee name shown by UPI apps when the invoice QR code is scanned (needs migration 0017)")
    fssai_number: str | None = Field(default=None, max_length=14, description="Optional 14-digit FSSAI License / Registration Number")
    invoice_declaration: str | None = Field(default=None, max_length=2000, description="Optional declaration printed on invoices, exactly as the agency words it (needs migration 0015)")
    bank_name: str | None = Field(default=None, max_length=100, description="Optional bank name printed on invoices (needs migration 0038)")
    bank_account_number: str | None = Field(default=None, max_length=24, description="Optional account number printed on invoices (needs migration 0038)")
    bank_ifsc: str | None = Field(default=None, max_length=11, description="Optional IFSC printed on invoices (needs migration 0038)")

    @field_validator("upi_id", "upi_payee_name", "fssai_number", "invoice_declaration", "bank_name", "bank_account_number", "bank_ifsc", mode="before")
    @classmethod
    def _opt_invoice_text(cls, v):
        return blank_to_none(v)

    @field_validator("upi_id")
    @classmethod
    def _upi(cls, v):
        if v is not None and not re.fullmatch(r"[A-Za-z0-9._-]{2,64}@[A-Za-z][A-Za-z0-9.-]{1,31}", v):
            raise ValueError("Enter a valid UPI id such as name@bank")
        return v

    @field_validator("upi_payee_name")
    @classmethod
    def _payee(cls, v):
        if v is not None:
            v = " ".join(v.split())
            if not re.fullmatch(r"[\w .,'&()/-]{2,100}", v):
                raise ValueError("Enter the payee name using letters, digits and . , ' & ( ) / - only")
        return v

    @field_validator("bank_name")
    @classmethod
    def _bank_name(cls, v):
        if v is not None:
            v = " ".join(v.split())
            if not re.fullmatch(r"[\w .,'&()/-]{2,100}", v):
                raise ValueError("Enter the bank name using letters, digits and . , ' & ( ) / - only")
        return v

    @field_validator("bank_account_number")
    @classmethod
    def _bank_account(cls, v):
        if v is not None:
            v = re.sub(r"[ -]", "", v)
            if not re.fullmatch(r"[0-9]{6,24}", v):
                raise ValueError("The account number must be 6 to 24 digits")
        return v

    @field_validator("bank_ifsc")
    @classmethod
    def _bank_ifsc(cls, v):
        if v is not None:
            v = v.replace(" ", "").upper()
            if not re.fullmatch(r"[A-Z]{4}0[A-Z0-9]{6}", v):
                raise ValueError("The IFSC must be 11 characters: 4 letters, the digit 0, then 6 letters or digits (for example ABCD0123456)")
        return v

    @field_validator("fssai_number")
    @classmethod
    def _fssai(cls, v):
        if v is not None and not re.fullmatch(r"[0-9]{14}", v):
            raise ValueError("The FSSAI License / Registration Number must be exactly 14 digits")
        return v

    @field_validator("legal_name", "city", "country_code", "currency_code", "timezone", mode="before")
    @classmethod
    def _trim(cls, v):
        return trimmed(v)

    @field_validator("display_name", mode="before")
    @classmethod
    def _name(cls, v):
        return required_text(v, "The agency name")

    @field_validator("address_line2", "locality", "invoice_footer", mode="before")
    @classmethod
    def _optional_text(cls, v):
        return blank_to_none(v)

    @field_validator("owner_name", mode="before")
    @classmethod
    def _owner(cls, v):
        return required_text(v, "The proprietor name")

    @field_validator("address_line1", mode="before")
    @classmethod
    def _addr(cls, v):
        return required_text(v, "Address line 1")

    @field_validator("district", mode="before")
    @classmethod
    def _district(cls, v):
        return required_text(v, "The district")

    @field_validator("state", mode="before")
    @classmethod
    def _state(cls, v):
        return required_text(v, "The state")

    @field_validator("gstin", mode="before")
    @classmethod
    def _gstin(cls, v):
        v = optional_gstin(v)
        if v is None:
            raise ValueError("The GSTIN is required")
        return v

    @field_validator("phone", mode="before")
    @classmethod
    def _phone(cls, v):
        v = trimmed(v)
        if v in ("", None):
            raise ValueError("The phone number is required")
        return phone10(v)

    @field_validator("email", mode="before")
    @classmethod
    def _email(cls, v):
        v = trimmed(v)
        if not v:
            raise ValueError("The email address is required")
        try:
            TypeAdapter(EmailStr).validate_python(v)
        except Exception:
            raise ValueError("Enter a valid email address")
        return v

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
        if not pin:
            raise ValueError("The PIN code is required")
        if True:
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
    owner_name: str | None = None
    upi_id: str | None = None
    upi_payee_name: str | None = None
    fssai_number: str | None = None
    invoice_declaration: str | None = None
    bank_name: str | None = None
    bank_account_number: str | None = None
    bank_ifsc: str | None = None
    logo_file_id: UUID | None
    updated_at: datetime


class AgencyCardOut(CamelModel):
    """What office staff, salesmen and customers see of the agency: business identity only. No invoice prefix, footer, tax switch, time zone or any other
    configuration. Missing values are None (the apps hide the row), never placeholders."""
    display_name: str
    legal_name: str | None = None
    owner_name: str | None = None
    gstin: str | None = None
    upi_id: str | None = None
    upi_payee_name: str | None = None
    phone: str | None = None
    email: str | None = None
    address_block: str | None = None
    address_line1: str | None = None
    address_line2: str | None = None
    locality: str | None = None
    city: str | None = None
    postal_code: str | None = None
    district: str | None = None
    state: str | None = None
    fssai_number: str | None = None
    bank_name: str | None = None
    bank_account_number: str | None = None
    bank_ifsc: str | None = None
    logo_file_id: UUID | None = None


class SetLogoRequest(CamelModel):
    file_id: UUID
