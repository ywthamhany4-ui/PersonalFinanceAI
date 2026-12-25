from datetime import date, datetime, timezone
from decimal import Decimal
from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session
from app.core.auth_boundary import get_current_user
from app.database.session import get_db
from app.models import Budget, Transaction, Category, Notification, User
from app.schemas.transaction import TransactionCreate, TransactionRead, TransactionUpdate

router = APIRouter(prefix="/transactions", tags=["Transactions"])


@router.post("", response_model=TransactionRead, status_code=status.HTTP_201_CREATED)
def create_transaction(payload: TransactionCreate, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key", max_length=64), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    if idempotency_key:
        existing = db.scalar(select(Transaction).where(Transaction.user_id == user.id, Transaction.idempotency_key == idempotency_key))
        if existing:
            same_payload = all(getattr(existing, key) == value for key, value in payload.model_dump().items())
            if not same_payload:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different transaction")
            return existing
    category = db.scalar(select(Category).where(Category.id == payload.category_id, (Category.user_id == user.id) | (Category.user_id.is_(None))))
    if not category or category.type != payload.type:
        code = "category_unavailable" if category is None else "category_type_mismatch"
        raise HTTPException(status_code=422, detail="Invalid category for transaction type",
                            headers={"X-Finance-Validation-Code": code})
    item = Transaction(**payload.model_dump(), user_id=user.id, idempotency_key=idempotency_key)
    db.add(item)
    if payload.type == "expense":
        budgets = db.scalars(
            select(Budget).where(
                Budget.user_id == user.id,
                Budget.month == payload.transaction_date.month,
                Budget.year == payload.transaction_date.year,
                (Budget.category_id.is_(None) | (Budget.category_id == payload.category_id)),
            )
        ).all()
        period_start = payload.transaction_date.replace(day=1)
        period_end = date(
            period_start.year + (period_start.month == 12),
            1 if period_start.month == 12 else period_start.month + 1,
            1,
        )
        for budget in budgets:
            spent_query = select(func.coalesce(func.sum(Transaction.amount), 0)).where(
                Transaction.user_id == user.id,
                Transaction.type == "expense",
                Transaction.transaction_date >= period_start,
                Transaction.transaction_date < period_end,
            )
            if budget.category_id is not None:
                spent_query = spent_query.where(Transaction.category_id == budget.category_id)
            spent_before = Decimal(str(db.scalar(spent_query) or 0))
            if spent_before <= Decimal(budget.amount) < spent_before + payload.amount:
                key = f"budget-overspend-{budget.id}-{budget.year}-{budget.month}"
                existing_notice = db.scalar(select(Notification.id).where(
                    Notification.user_id == user.id, Notification.dedupe_key == key
                ))
                if existing_notice is None:
                    db.add(Notification(
                    user_id=user.id,
                    title="تم تجاوز حد الميزانية",
                    body="وصل إنفاقك إلى ما يتجاوز الحد المحدد لهذه الفترة.",
                    kind="budget_overspend",
                    dedupe_key=key,
                    ))
    db.commit()
    db.refresh(item)
    return item


@router.get("", response_model=list[TransactionRead])
def list_transactions(start_date: date | None = None, end_date: date | None = None, type: str | None = Query(default=None, pattern="^(income|expense)$"), limit: int = Query(default=50, ge=1, le=100), offset: int = Query(default=0, ge=0), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    stmt = select(Transaction).where(Transaction.user_id == user.id)
    if start_date:
        stmt = stmt.where(Transaction.transaction_date >= start_date)
    if end_date:
        stmt = stmt.where(Transaction.transaction_date <= end_date)
    if type:
        stmt = stmt.where(Transaction.type == type)
    return list(db.scalars(stmt.order_by(Transaction.transaction_date.desc(), Transaction.id.desc()).limit(limit).offset(offset)).all())


@router.get("/{transaction_id}", response_model=TransactionRead)
def get_transaction(transaction_id: int, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = db.scalar(select(Transaction).where(Transaction.id == transaction_id, Transaction.user_id == user.id))
    if not item:
        raise HTTPException(status_code=404, detail="Transaction not found")
    return item


@router.patch("/{transaction_id}", response_model=TransactionRead)
def update_transaction(transaction_id: int, payload: TransactionUpdate, expected_updated_at: datetime | None = Query(default=None), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = db.scalar(select(Transaction).where(Transaction.id == transaction_id, Transaction.user_id == user.id))
    if not item:
        raise HTTPException(status_code=404, detail="Transaction not found")
    if expected_updated_at is not None and _timestamp(item.updated_at) != _timestamp(expected_updated_at):
        raise HTTPException(status_code=409, detail="Transaction changed on the server; resolve the sync conflict before retrying")
    changes = payload.model_dump(exclude_unset=True)
    if "category_id" in changes or "type" in changes:
        category_id = changes.get("category_id", item.category_id)
        tx_type = changes.get("type", item.type)
        category = db.scalar(select(Category).where(Category.id == category_id, (Category.user_id == user.id) | (Category.user_id.is_(None))))
        if not category or category.type != tx_type:
            code = "category_unavailable" if category is None else "category_type_mismatch"
            raise HTTPException(status_code=422, detail="Invalid category for transaction type",
                                headers={"X-Finance-Validation-Code": code})
    for key, value in changes.items():
        setattr(item, key, value)
    db.commit()
    db.refresh(item)
    return item


@router.delete("/{transaction_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_transaction(transaction_id: int, expected_updated_at: datetime | None = Query(default=None), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = db.scalar(select(Transaction).where(Transaction.id == transaction_id, Transaction.user_id == user.id))
    if not item:
        raise HTTPException(status_code=404, detail="Transaction not found")
    if expected_updated_at is not None and _timestamp(item.updated_at) != _timestamp(expected_updated_at):
        raise HTTPException(status_code=409, detail="Transaction changed on the server; resolve the sync conflict before retrying")
    db.delete(item)
    db.commit()


def _timestamp(value: datetime) -> datetime:
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)
