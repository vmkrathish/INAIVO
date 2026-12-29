from decimal import Decimal
from typing import Literal
from uuid import UUID

from pydantic import Field

from app.schemas.common import CamelModel as _Base



class LineSaleItem(_Base):
    product_id: UUID
    pieces: int = Field(ge=1, le=1_000_000)


class LineSaleQuote(_Base):
    vehicle_id: UUID
    customer_id: UUID | None = None   # None = cash customer
    items: list[LineSaleItem] = Field(min_length=1, max_length=200)


class LineSaleCreate(LineSaleQuote):
    buyer_name: str | None = Field(default=None, max_length=120)
    buyer_mobile: str | None = Field(default=None, max_length=15)
    paid: Decimal = Field(ge=0, max_digits=12, decimal_places=2)
    method: Literal["CASH", "UPI"] | None = None
    reference: str | None = Field(default=None, max_length=40)
    expected_total: Decimal | None = Field(default=None, ge=0, max_digits=12, decimal_places=2)


class LineSaleCancel(_Base):
    reason: str = Field(min_length=3, max_length=300)
