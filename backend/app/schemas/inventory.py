from datetime import date, datetime
from uuid import UUID

from pydantic import Field, field_validator, model_validator

from app.schemas.common import CamelModel


class QtyIn(CamelModel):
    """A quantity the way people count it: whole cases plus loose pieces. The server converts to pieces with the product's own case size."""
    product_id: UUID
    cases: int = Field(default=0, ge=0, le=1_000_000, strict=True)
    loose: int = Field(default=0, ge=0, le=1_000_000, strict=True)

    @model_validator(mode="after")
    def _non_empty(self):
        if self.cases + self.loose <= 0:
            raise ValueError("Enter a quantity greater than zero")
        return self


class InwardItemIn(QtyIn):
    unit_cost: float = Field(default=0, ge=0, le=10_000_000)


def _unique(items):
    ids = [i.product_id for i in items]
    if len(ids) != len(set(ids)):
        raise ValueError("Each product can appear only once")
    return items


class SupplierCreate(CamelModel):
    name: str = Field(min_length=1, max_length=200)
    phone: str | None = Field(default=None, max_length=20)
    gstin: str | None = Field(default=None, max_length=15)


class InwardCreate(CamelModel):
    supplier_id: UUID | None = None
    supplier_invoice_number: str | None = Field(default=None, max_length=80)
    document_file_id: UUID | None = None
    godown_id: UUID | None = None
    inward_date: datetime | None = None
    notes: str | None = Field(default=None, max_length=1000)
    items: list[InwardItemIn] = Field(min_length=1, max_length=200)

    _u = field_validator("items")(_unique)

    @field_validator("supplier_invoice_number", "notes")
    @classmethod
    def _strip(cls, v):
        v = (v or "").strip()
        return v or None


class Decision(CamelModel):
    approve: bool
    note: str | None = Field(default=None, max_length=500)


class VehicleCreate(CamelModel):
    registration_number: str = Field(min_length=3, max_length=30)
    vehicle_name: str = Field(min_length=1, max_length=80)

    @field_validator("registration_number")
    @classmethod
    def _reg(cls, v):
        return " ".join(v.upper().split())

    @field_validator("vehicle_name")
    @classmethod
    def _nm(cls, v):
        return v.strip()


class VehicleUpdate(CamelModel):
    vehicle_name: str | None = Field(default=None, min_length=1, max_length=80)
    active: bool | None = None


class VehicleAssign(CamelModel):
    salesman_id: UUID


class VehicleSalesmen(CamelModel):
    salesman_ids: list[UUID] = Field(max_length=50)


class LoadCreate(CamelModel):
    vehicle_id: UUID
    direction: str = Field(default="LOAD", pattern="^(LOAD|UNLOAD)$")
    godown_id: UUID | None = None
    notes: str | None = Field(default=None, max_length=500)
    items: list[QtyIn] = Field(min_length=1, max_length=200)

    _u = field_validator("items")(_unique)


class AdjustmentCreate(CamelModel):
    location_id: UUID
    product_id: UUID
    kind: str = Field(pattern="^(DAMAGE|SHORTAGE|CORRECTION_ADD|CORRECTION_REMOVE)$")
    cases: int = Field(default=0, ge=0, le=1_000_000, strict=True)
    loose: int = Field(default=0, ge=0, le=1_000_000, strict=True)
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reason")
    @classmethod
    def _r(cls, v):
        return v.strip()

    @model_validator(mode="after")
    def _q(self):
        if self.cases + self.loose <= 0:
            raise ValueError("Enter a quantity greater than zero")
        return self
