from datetime import datetime, timezone
from decimal import Decimal
from fastapi import APIRouter, Depends, Header, HTTPException, Query, Response, status
from sqlalchemy import extract, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from app.core.auth_boundary import get_current_user
from app.database.session import get_db
from app.models import Budget, Category, Transaction, User
from app.schemas.budget import BudgetCreate, BudgetRead

router = APIRouter(prefix="/budgets", tags=["Budgets"])


def _category_condition(category_id: int | None):
    return Budget.category_id.is_(None) if category_id is None else Budget.category_id == category_id


def _timestamp(value: datetime) -> datetime:
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def _validate_category(db: Session, user: User, category_id: int | None) -> None:
    if category_id is None:
        return
    category = db.scalar(select(Category).where(
        Category.id == category_id,
        (Category.user_id == user.id) | (Category.user_id.is_(None)),
    ))
    if category is None or category.type != "expense":
        code = "category_unavailable" if category is None else "category_type_mismatch"
        raise HTTPException(status_code=422, detail="Budget category must be an available expense category",
                            headers={"X-Finance-Validation-Code": code})


def _budget_read(db: Session, item: Budget) -> dict:
    spent_query = select(func.coalesce(func.sum(Transaction.amount), 0)).where(
        Transaction.user_id == item.user_id,
        Transaction.type == "expense",
        extract("month", Transaction.transaction_date) == item.month,
        extract("year", Transaction.transaction_date) == item.year,
    )
    if item.category_id is not None:
        spent_query = spent_query.where(Transaction.category_id == item.category_id)
    spent = Decimal(str(db.scalar(spent_query) or 0))
    amount = Decimal(str(item.amount))
    return {
        "id": item.id,
        "amount": amount,
        "month": item.month,
        "year": item.year,
        "category_id": item.category_id,
        "created_at": item.created_at,
        "updated_at": item.updated_at,
        "spent": spent,
        "remaining": amount - spent,
        "usage_percent": float((spent / amount * 100).quantize(Decimal("0.1"))),
    }


@router.post("", response_model=BudgetRead, status_code=status.HTTP_201_CREATED)
def create_budget(payload: BudgetCreate, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key", max_length=64), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    if idempotency_key:
        replay = db.scalar(select(Budget).where(Budget.user_id == user.id, Budget.idempotency_key == idempotency_key))
        if replay:
            if any(getattr(replay, key) != value for key, value in payload.model_dump().items()):
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different budget")
            return _budget_read(db, replay)
    _validate_category(db, user, payload.category_id)
    existing = db.scalar(select(Budget).where(
        Budget.user_id == user.id,
        Budget.month == payload.month,
        Budget.year == payload.year,
        _category_condition(payload.category_id),
    ))
    if existing:
        raise HTTPException(status_code=409, detail="A budget already exists for this month and category")
    item = Budget(**payload.model_dump(), user_id=user.id, idempotency_key=idempotency_key)
    db.add(item)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="A budget already exists for this month and category")
    db.refresh(item)
    return _budget_read(db, item)


@router.get("", response_model=list[BudgetRead])
def list_budgets(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    items = db.scalars(select(Budget).where(Budget.user_id == user.id).order_by(Budget.year.desc(), Budget.month.desc(), Budget.category_id)).all()
    return [_budget_read(db, item) for item in items]


@router.patch("/{budget_id}", response_model=BudgetRead)
def update_budget(budget_id: int, payload: BudgetCreate, expected_updated_at: datetime | None = Query(default=None), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = db.scalar(select(Budget).where(Budget.id == budget_id, Budget.user_id == user.id))
    if item is None:
        raise HTTPException(status_code=404, detail="Budget not found")
    if expected_updated_at is not None and _timestamp(item.updated_at) != _timestamp(expected_updated_at):
        raise HTTPException(status_code=409, detail="Budget changed on the server; resolve the sync conflict before retrying")
    _validate_category(db, user, payload.category_id)
    duplicate = db.scalar(select(Budget).where(
        Budget.user_id == user.id,
        Budget.month == payload.month,
        Budget.year == payload.year,
        _category_condition(payload.category_id),
        Budget.id != budget_id,
    ))
    if duplicate:
        raise HTTPException(status_code=409, detail="A budget already exists for this month and category")
    for key, value in payload.model_dump().items():
        setattr(item, key, value)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="A budget already exists for this month and category")
    db.refresh(item)
    return _budget_read(db, item)


@router.delete("/{budget_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_budget(budget_id: int, expected_updated_at: datetime | None = Query(default=None), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = db.scalar(select(Budget).where(Budget.id == budget_id, Budget.user_id == user.id))
    if item is None:
        raise HTTPException(status_code=404, detail="Budget not found")
    if expected_updated_at is not None and _timestamp(item.updated_at) != _timestamp(expected_updated_at):
        raise HTTPException(status_code=409, detail="Budget changed on the server; resolve the sync conflict before retrying")
    db.delete(item)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
