from datetime import date, datetime
from decimal import Decimal
from typing import Literal
from pydantic import BaseModel, ConfigDict, Field


class TransactionCreate(BaseModel):
    amount: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    type: Literal["income", "expense"]
    category_id: int = Field(gt=0)
    note: str | None = Field(default=None, max_length=500)
    transaction_date: date


class TransactionUpdate(BaseModel):
    amount: Decimal | None = Field(default=None, gt=0, max_digits=12, decimal_places=2)
    type: Literal["income", "expense"] | None = None
    category_id: int | None = Field(default=None, gt=0)
    note: str | None = Field(default=None, max_length=500)
    transaction_date: date | None = None


class TransactionRead(BaseModel):
    id: int
    amount: Decimal
    type: str
    category_id: int
    note: str | None
    transaction_date: date
    created_at: datetime
    updated_at: datetime
    model_config = ConfigDict(from_attributes=True)
