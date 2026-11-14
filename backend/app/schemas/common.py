from decimal import Decimal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, EmailStr, Field
from pydantic.alias_generators import to_camel


class CamelModel(BaseModel):
    """JSON is camelCase (same shape as the Zod contracts used by the web app); Python is snake_case. Unknown fields are rejected."""

    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True, from_attributes=True, extra="forbid")


# Money is a Decimal in Python and a string in JSON, so no client ever holds a float.
Money = Decimal
def to_camel_dict(value):
    """Recursively camelCases dict keys (for payloads assembled as plain dicts, such as the dashboard). Decimals stay strings, never floats."""
    if isinstance(value, dict):
        return {to_camel(k): to_camel_dict(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [to_camel_dict(v) for v in value]
    return str(value) if isinstance(value, Decimal) else value


__all__ = ["to_camel_dict", "CamelModel", "Money", "UUID", "EmailStr", "Field"]
