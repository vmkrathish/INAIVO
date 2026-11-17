from datetime import date
from uuid import UUID

from pydantic import Field

from .common import CamelModel


class PreviewIn(CamelModel):
    invoice_ids: list[UUID] = Field(min_length=1, max_length=200)


class DispatchCreate(CamelModel):
    invoice_ids: list[UUID] = Field(min_length=1, max_length=200)
    vehicle_id: UUID
    salesman_id: UUID | None = None
    route_ids: list[UUID] = Field(default_factory=list, max_length=50)   # optional: the routes the user selected; every invoice's shop must be on one of them
    dispatch_date: date | None = None
    notes: str | None = Field(default=None, max_length=500)


class DispatchCancelIn(CamelModel):
    reason: str = Field(min_length=3, max_length=300)
