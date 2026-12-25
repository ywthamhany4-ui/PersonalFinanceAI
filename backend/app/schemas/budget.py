from datetime import datetime
from decimal import Decimal
from pydantic import BaseModel, ConfigDict, Field


class BudgetCreate(BaseModel):
    amount: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    month: int = Field(ge=1, le=12)
    year: int = Field(ge=2020, le=2100)
    category_id: int | None = Field(default=None, gt=0)


class BudgetRead(BaseModel):
    id: int
    amount: Decimal
    month: int
    year: int
    category_id: int | None
    spent: Decimal
    remaining: Decimal
    usage_percent: float
    created_at: datetime
    updated_at: datetime
    model_config = ConfigDict(from_attributes=True)
