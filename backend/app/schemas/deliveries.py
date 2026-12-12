from decimal import Decimal
from typing import Literal
from uuid import UUID

from pydantic import Field, field_validator, model_validator

from app.schemas.common import CamelModel


class LineIn(CamelModel):
    item_id: UUID
    delivered: int = Field(default=0, ge=0, le=10_000_000)
    returned: int = Field(default=0, ge=0, le=10_000_000)


class RecordIn(CamelModel):
    """One delivery attempt. DELIVERED takes everything still outstanding; PARTIAL needs the per-line quantities and a reason; FAILED needs a reason."""
    outcome: Literal["DELIVERED", "PARTIAL", "FAILED"]
    reason: str | None = Field(default=None, max_length=500)
    lines: list[LineIn] = Field(default_factory=list, max_length=500)

    @field_validator("reason")
    @classmethod
    def _trim(cls, v):
        return (v or "").strip() or None


class ReviewIn(CamelModel):
    decision: Literal["RETRY", "CLOSE"]
    note: str = Field(min_length=3, max_length=500)

    @field_validator("note")
    @classmethod
    def _trim(cls, v):
        v = v.strip()
        if len(v) < 3:
            raise ValueError("a note is required")
        return v


class CompleteIn(CamelModel):
    """The salesman's "Delivered Successfully" with the money collected at the door. An amount of 0 records the delivery only; a positive amount needs how it was paid."""
    amount: Decimal = Field(default=Decimal("0"), ge=0, le=Decimal("99999999.99"), decimal_places=2)
    method: Literal["CASH", "UPI", "BANK_TRANSFER"] | None = None
    reference: str | None = Field(default=None, max_length=40)

    @field_validator("reference")
    @classmethod
    def _trim_ref(cls, v):
        return (v or "").strip() or None

    @model_validator(mode="after")
    def _method_needed(self):
        if self.amount > 0 and self.method is None:
            raise ValueError("choose how the money was paid: Cash, UPI or Bank Transfer")
        if self.amount == 0:
            self.method, self.reference = None, None
        return self
