from decimal import Decimal
from typing import Literal

from pydantic import Field, field_validator

from app.schemas.common import CamelModel

Method = Literal["CASH", "UPI", "BANK_TRANSFER", "OTHER"]

# What the React and Flutter editors trim before they validate (JavaScript String.trim / Dart String.trim): ASCII whitespace, no-break and other Unicode spaces, line
# and paragraph separators, BOM. PostgreSQL's btrim() in payment_record removes plain spaces only, so a reference pasted with a trailing newline or tab passed the
# clients and failed the database. Normalising here makes the three layers agree; the transaction-reference RULE itself stays in the database (payment_reference_ok).
_EDGE = "\t\n\v\f\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"


def normalize_reference(v):
    """Trim the client-side whitespace set from both ends and turn an empty result into None. Characters inside the value are never touched."""
    if v is None:
        return None
    return v.strip(_EDGE) or None


class CollectionIn(CamelModel):
    """A salesman's collection on one invoice. It stays PENDING (no effect on what the customer owes) until the office verifies it."""
    amount: Decimal = Field(gt=0, le=Decimal("99999999.99"))
    method: Literal["CASH", "UPI"]
    reference: str | None = Field(default=None, max_length=150)

    @field_validator("amount")
    @classmethod
    def _two_places(cls, v):
        if v != v.quantize(Decimal("0.01")):
            raise ValueError("at most 2 decimal places")
        return v

    @field_validator("reference")
    @classmethod
    def _trim_reference(cls, v):
        return normalize_reference(v)


class ReasonIn(CamelModel):
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reason")
    @classmethod
    def _trim(cls, v):
        v = v.strip()
        if len(v) < 3:
            raise ValueError("a reason is required")
        return v


class ReferenceIn(CamelModel):
    reference: str = Field(min_length=1, max_length=150)

    @field_validator("reference")
    @classmethod
    def _trim_reference(cls, v):
        v = normalize_reference(v)
        if v is None:
            raise ValueError("a transaction reference is required")
        return v


class CancelIn(CamelModel):
    """Withdrawing an unsubmitted collection. A reason is welcome but optional; it goes to the audit history."""
    reason: str | None = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def _trim(cls, v):
        return (v or "").strip() or None
