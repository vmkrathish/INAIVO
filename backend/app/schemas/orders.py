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


class ConfirmIn(CamelModel):
    godown_id: UUID | None = None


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
