from decimal import Decimal
from uuid import UUID

from pydantic import Field, model_validator

from app.schemas.common import CamelModel


class OrderLineIn(CamelModel):
    """A line the way it is ordered: a product, one of its ordering units (case, box, piece ...) and how many of that unit. Prices are never accepted from the client."""
    product_id: UUID
    packaging_option_id: UUID
    quantity: int = Field(ge=1, le=1_000_000, strict=True)


def _no_duplicates(items):
    keys = [(i.product_id, i.packaging_option_id) for i in items]
    if len(keys) != len(set(keys)):
        raise ValueError("Each product and unit can appear only once")
    return items


class OrderCreate(CamelModel):
    """THE order-creation body, for every role. A customer orders for their own account and sends no customerId; a salesman, office staff or an administrator names the customer."""
    customer_id: UUID | None = None
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class SaleCreate(CamelModel):
    customer_id: UUID
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class CancelIn(CamelModel):
    reason: str | None = Field(default=None, max_length=300)


class ApproveDiscount(CamelModel):
    """The ONE overall discount chosen while approving. DEFAULT = the customer's standing discount recorded on the order. The server calculates the amount."""
    mode: str = Field(pattern="^(NONE|DEFAULT|PERCENT|FIXED)$")
    value: Decimal = Field(default=Decimal("0"), ge=0, le=100_000_000, max_digits=14, decimal_places=2)
    reason: str | None = Field(default=None, max_length=300)   # internal: staff only


class ConfirmIn(CamelModel):
    godown_id: UUID | None = None
    note: str | None = Field(default=None, max_length=300)   # optional approval note: kept in the audit trail, staff only
    discount: ApproveDiscount | None = None               # needs order preparation switched on; without it, approval behaves as before


class EditLineIn(CamelModel):
    """A line that stays (itemId + quantity in ITS OWN unit) or a new one (product + unit + quantity). Prices are never accepted from the client."""
    item_id: UUID | None = None
    product_id: UUID | None = None
    packaging_option_id: UUID | None = None
    quantity: int = Field(ge=1, le=1_000_000, strict=True)

    @model_validator(mode="after")
    def _one_kind(self):
        if (self.item_id is None) == (self.product_id is None or self.packaging_option_id is None):
            raise ValueError("Send either the line being kept or a product and its unit")
        return self


class OrderEditIn(CamelModel):
    """The whole of an order still waiting for approval, as it should read after the edit."""
    items: list[EditLineIn] = Field(min_length=1, max_length=200)
    notes: str | None = Field(default=None, max_length=500)
    staff_note: str | None = Field(default=None, max_length=500)
    expected_rev: int = Field(ge=0)


class ReplaceIn(CamelModel):
    reason: str = Field(min_length=3, max_length=300)


class FulfilLine(CamelModel):
    order_item_id: UUID
    pieces: int = Field(ge=1, le=100_000_000, strict=True)


class FulfilIn(CamelModel):
    source: str = Field(pattern="^(GODOWN|VEHICLE)$")
    vehicle_id: UUID | None = None
    lines: list[FulfilLine] | None = Field(default=None, max_length=200)  # omitted = everything still undelivered

    @model_validator(mode="after")
    def _v(self):
        if self.source == "VEHICLE" and self.vehicle_id is None:
            raise ValueError("Choose the vehicle to deliver from")
        if self.lines:
            ids = [line.order_item_id for line in self.lines]
            if len(ids) != len(set(ids)):
                raise ValueError("Each line can appear only once")
        return self


class ReturnItemIn(CamelModel):
    product_id: UUID
    quantity_pieces: int = Field(ge=1, le=100_000_000, strict=True)


class ReturnCreate(CamelModel):
    order_id: UUID
    reason: str = Field(min_length=3, max_length=500)
    evidence_file_id: UUID | None = None
    items: list[ReturnItemIn] = Field(min_length=1, max_length=100)

    @model_validator(mode="after")
    def _u(self):
        ids = [i.product_id for i in self.items]
        if len(ids) != len(set(ids)):
            raise ValueError("Each product can appear only once")
        return self


class ReturnDecision(CamelModel):
    item_id: UUID
    outcome: str = Field(pattern="^(RESTOCK|DAMAGED|REJECTED|PENDING_INSPECTION)$")
    approved_pieces: int | None = Field(default=None, ge=1, le=100_000_000, strict=True)


class ReturnResolve(CamelModel):
    decisions: list[ReturnDecision] = Field(min_length=1, max_length=100)
    location_id: UUID | None = None
    note: str | None = Field(default=None, max_length=500)


class ReturnAssign(CamelModel):
    user_id: UUID
    note: str | None = Field(default=None, max_length=500)


class ReturnInspect(CamelModel):
    result: str = Field(pattern="^(GOOD|BAD)$")
    note: str = Field(min_length=3, max_length=500)


class ClosingLine(CamelModel):
    product_id: UUID
    actual_pieces: int = Field(ge=0, le=100_000_000, strict=True)


class ClosingCreate(CamelModel):
    vehicle_id: UUID | None = None
    notes: str | None = Field(default=None, max_length=500)
    lines: list[ClosingLine] = Field(min_length=1, max_length=500)

    @model_validator(mode="after")
    def _u(self):
        ids = [i.product_id for i in self.lines]
        if len(ids) != len(set(ids)):
            raise ValueError("Each product can be counted only once")
        return self


class ClosingReview(CamelModel):
    approve: bool
    note: str | None = Field(default=None, max_length=500)


class OrderForCustomerCreate(CamelModel):
    """An order placed by staff or a salesman for an active customer. Prices are never accepted from the client."""
    customer_id: UUID
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class RejectIn(CamelModel):
    reason: str = Field(min_length=3, max_length=300)                  # shown to the person who placed the order
    internal_note: str | None = Field(default=None, max_length=500)    # staff only


class RevIn(CamelModel):
    expected_rev: int = Field(ge=0, le=1_000_000, strict=True)         # the revision the screen was showing: a stale screen is refused, never merged


class PrepareLine(CamelModel):
    order_item_id: UUID
    prepared_pieces: int = Field(ge=0, le=100_000_000, strict=True)


class PrepareIn(RevIn):
    lines: list[PrepareLine] = Field(min_length=1, max_length=200)

    @model_validator(mode="after")
    def _u(self):
        ids = [line.order_item_id for line in self.lines]
        if len(ids) != len(set(ids)):
            raise ValueError("Each line can appear only once")
        return self


class DiscountIn(RevIn):
    """ONE overall discount per bill: a percentage or a fixed rupee amount (NONE clears it). The amount is calculated by the server."""
    type: str = Field(pattern="^(PERCENT|FIXED|NONE)$")
    value: Decimal = Field(default=Decimal("0"), ge=0, le=100_000_000, max_digits=14, decimal_places=2)
    reason: str | None = Field(default=None, max_length=300)           # internal: never shown to customers or salesmen
    confirm: bool = False


class DiscountRequestIn(RevIn):
    """Office staff ask for a discount; an administrator decides. The amount is always calculated by the server."""
    type: str = Field(pattern="^(PERCENT|FIXED)$")
    value: Decimal = Field(gt=0, le=100_000_000, max_digits=14, decimal_places=2)
    reason: str | None = Field(default=None, max_length=300)


class DiscountDecisionIn(CamelModel):
    approve: bool
    note: str | None = Field(default=None, max_length=300)


class OrderDraftIn(CamelModel):
    """A draft: the same shape as an order request (no prices ever), but the customer may still be empty for staff while the shop has not been chosen."""
    customer_id: UUID | None = None
    items: list[OrderLineIn] = Field(min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _u(self):
        _no_duplicates(self.items)
        return self


class OrderDraftUpdate(OrderDraftIn):
    rev: int = Field(ge=1, strict=True)


class OrderDraftSubmit(CamelModel):
    rev: int = Field(ge=1, strict=True)
