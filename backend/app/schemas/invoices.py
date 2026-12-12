from datetime import datetime
from decimal import Decimal
from typing import Literal
from uuid import UUID

from pydantic import Field, field_validator, model_validator

from app.schemas.common import CamelModel
from app.schemas.payments import normalize_reference


class InvoiceLineIn(CamelModel):
    """One invoice line as the office types it: product, cases + loose pieces, rate per case. Amounts are always computed by the server."""
    product_id: UUID
    cases: int = Field(default=0, ge=0, le=1_000_000, strict=True)
    pieces: int = Field(default=0, ge=0, le=1_000_000, strict=True)
    rate_per_case: Decimal | None = Field(default=None, ge=0, le=Decimal("99999999.99"), description="Omit to use the product's approved price; complementary lines are always 0")
    line_type: Literal["ORDERED", "COMPLEMENTARY"] = "ORDERED"
    order_item_id: UUID | None = None

    @field_validator("rate_per_case")
    @classmethod
    def _two_places(cls, v):
        if v is not None and v != v.quantize(Decimal("0.01")):
            raise ValueError("The rate can have at most 2 decimal places")
        return v

    @model_validator(mode="after")
    def _some_quantity(self):
        if self.cases + self.pieces < 1:
            raise ValueError("Enter a quantity")
        return self


class InvoiceDiscountIn(CamelModel):
    """The discount on this invoice: FIXED rupees or PERCENT of the bill amount; NONE removes it. Validated again in the database."""
    type: Literal["FIXED", "PERCENT", "NONE"]
    value: Decimal = Field(default=Decimal("0"), ge=0, le=Decimal("99999999.99"))
    reason: str | None = Field(default=None, max_length=300)

    @field_validator("value")
    @classmethod
    def _two_places(cls, v):
        if v != v.quantize(Decimal("0.01")):
            raise ValueError("The discount can have at most 2 decimal places")
        return v

    @model_validator(mode="after")
    def _check(self):
        if self.type == "PERCENT" and self.value > 100:
            raise ValueError("A percentage discount cannot be more than 100")
        if self.type != "NONE" and self.value == 0:
            raise ValueError("Enter the discount, or choose No discount")
        return self


def _unique_lines(lines):
    keys = [(line.product_id, line.line_type, line.order_item_id) for line in lines]
    if len(keys) != len(set(keys)):
        raise ValueError("A product can appear once per line type")
    return lines


class InvoiceDraftCreate(CamelModel):
    """From an order (lines come from the order; repeating the request returns the same draft) or manual (customerId + lines)."""
    order_id: UUID | None = None
    customer_id: UUID | None = None
    lines: list[InvoiceLineIn] | None = Field(default=None, max_length=200)
    discount: InvoiceDiscountIn | None = None
    vehicle_number: str | None = Field(default=None, max_length=30)
    notes: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _shape(self):
        if self.order_id is None and (self.customer_id is None or not self.lines):
            raise ValueError("Choose an order, or a customer with at least one line")
        if self.order_id is not None and self.customer_id is not None:
            raise ValueError("An order invoice takes its customer from the order")
        if self.lines:
            _unique_lines(self.lines)
        return self


class InvoiceDraftSave(CamelModel):
    lines: list[InvoiceLineIn] | None = Field(default=None, min_length=1, max_length=200)
    discount: InvoiceDiscountIn | None = None
    vehicle_number: str | None = Field(default=None, max_length=30)
    notes: str | None = Field(default=None, max_length=500)
    expected_updated_at: datetime | None = Field(default=None, description="The updatedAt you loaded; a newer edit by someone else is refused")

    @model_validator(mode="after")
    def _u(self):
        if self.lines:
            _unique_lines(self.lines)
        return self


class InvoiceCancelIn(CamelModel):
    reason: str | None = Field(default=None, max_length=300)


class InvoicePaymentIn(CamelModel):
    amount: Decimal = Field(gt=0, le=Decimal("99999999.99"))
    method: Literal["CASH", "UPI", "BANK_TRANSFER", "OTHER"]
    reference: str | None = Field(default=None, max_length=150)

    @field_validator("amount")
    @classmethod
    def _two_places(cls, v):
        if v != v.quantize(Decimal("0.01")):
            raise ValueError("The amount can have at most 2 decimal places")
        return v

    @field_validator("reference")
    @classmethod
    def _trim_reference(cls, v):
        return normalize_reference(v)


class InvoiceShareIn(CamelModel):
    hours: int = Field(default=72, ge=1, le=720)
