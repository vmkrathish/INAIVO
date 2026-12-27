from typing import Any, Literal

from pydantic import Field

from app.schemas.common import CamelModel


class SettingsUpdate(CamelModel):
    """Changed settings only, keyed by setting key. Every value is validated against the registry; a reason is kept in the audit record."""
    values: dict[str, Any] = Field(min_length=1, max_length=40)
    reason: str | None = Field(default=None, max_length=300)


class DataResetIn(CamelModel):
    password: str = Field(min_length=1, max_length=200)
    reason: str = Field(min_length=10, max_length=500)
    godown_stock: Literal["KEEP", "ZERO"] = "KEEP"
    parts: list[Literal["SALES", "PAYMENTS", "VEHICLE", "CLOSINGS", "INWARD", "HISTORY", "GODOWN", "NOTIFICATIONS"]] | None = Field(default=None, min_length=1, max_length=8)
