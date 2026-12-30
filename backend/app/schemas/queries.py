from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, model_validator

Category = Literal["DAMAGED", "CANCEL", "DELIVERY", "BILL", "ORDER", "OTHER"]


class _Message(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    message: str = Field(default="", max_length=1000)
    photo_ids: list[UUID] = Field(default_factory=list, max_length=3)


class QueryCreate(_Message):
    category: Category
    product_id: UUID | None = None

    @model_validator(mode="after")
    def _needs_words(self):
        if not self.message:
            raise ValueError("Please write the problem")
        return self


class QueryReply(_Message):
    @model_validator(mode="after")
    def _needs_something(self):
        if not self.message and not self.photo_ids:
            raise ValueError("Write a message or add a photo")
        return self
