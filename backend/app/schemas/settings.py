from typing import Any

from pydantic import Field

from app.schemas.common import CamelModel


class SettingsUpdate(CamelModel):
    """Changed settings only, keyed by setting key. Every value is validated against the registry; a reason is kept in the audit record."""
    values: dict[str, Any] = Field(min_length=1, max_length=40)
    reason: str | None = Field(default=None, max_length=300)
