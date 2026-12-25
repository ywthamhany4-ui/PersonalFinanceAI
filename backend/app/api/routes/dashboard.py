from datetime import date
from decimal import Decimal
from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import extract, func, select
from sqlalchemy.orm import Session
from app.core.auth_boundary import get_current_user
from app.database.session import get_db
from app.models import Budget, Category, Transaction, User

router = APIRouter(tags=["Dashboard", "Analytics"])


def _month_start(year: int, month: int) -> date:
    return date(year, month, 1)


def _next_month(year: int, month: int) -> date:
    return date(year + (month == 12), 1 if month == 12 else month + 1, 1)


def _previous_month(year: int, month: int) -> tuple[int, int]:
    return (year - 1, 12) if month == 1 else (year, month - 1)


def _amount(value) -> Decimal:
    return Decimal(str(value or 0)).quantize(Decimal("0.01"))


def _totals(income, expenses) -> dict:
    income, expenses = _amount(income), _amount(expenses)
    return {"income": str(income), "expenses": str(expenses), "net_balance": str(income - expenses)}


@router.get("/dashboard")
def dashboard(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    today = date.today()
    totals = db.execute(
        select(Transaction.type, func.coalesce(func.sum(Transaction.amount), 0))
        .where(Transaction.user_id == user.id, extract("month", Transaction.transaction_date) == today.month, extract("year", Transaction.transaction_date) == today.year)
        .group_by(Transaction.type)
    ).all()
    amounts = {kind: Decimal(str(value)) for kind, value in totals}
    income = amounts.get("income", Decimal("0.00"))
    expenses = amounts.get("expense", Decimal("0.00"))
    budget_amount = Decimal(str(db.scalar(
        select(func.coalesce(func.sum(Budget.amount), 0)).where(
            Budget.user_id == user.id, Budget.month == today.month, Budget.year == today.year
        )
    ) or 0))
    has_budget = budget_amount > 0
    remaining = budget_amount - expenses if has_budget else None
    usage = float((expenses / budget_amount * 100).quantize(Decimal("0.1"))) if budget_amount else 0.0
    recent = db.execute(select(Transaction.id, Transaction.amount, Transaction.type, Transaction.note, Transaction.transaction_date).where(Transaction.user_id == user.id).order_by(Transaction.transaction_date.desc(), Transaction.id.desc()).limit(5)).all()
    return {
        "currency": "EGP", "month": today.month, "year": today.year,
        "income": str(income), "expenses": str(expenses), "net_balance": str(income - expenses),
        "budget": str(budget_amount) if has_budget else None,
        "budget_remaining": str(remaining) if remaining is not None else None,
        "budget_usage_percent": usage,
        "recent_transactions": [{"id": r.id, "amount": str(r.amount), "type": r.type, "note": r.note, "transaction_date": r.transaction_date.isoformat()} for r in recent],
    }


@router.get("/analytics/monthly")
def monthly_analytics(year: int | None = Query(default=None, ge=2020, le=2100), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    stmt = select(
        extract("year", Transaction.transaction_date).label("year"),
        extract("month", Transaction.transaction_date).label("month"),
        Transaction.type,
        func.sum(Transaction.amount),
    ).where(Transaction.user_id == user.id)
    if year is not None:
        stmt = stmt.where(extract("year", Transaction.transaction_date) == year)
    rows = db.execute(stmt.group_by("year", "month", Transaction.type).order_by("year", "month")).all()
    periods: dict[tuple[int, int], dict[str, Decimal]] = {}
    for row_year, row_month, kind, total in rows:
        period = periods.setdefault((int(row_year), int(row_month)), {"income": Decimal("0.00"), "expenses": Decimal("0.00")})
        period["income" if kind == "income" else "expenses"] = _amount(total)
    return [
        {"year": y, "month": m, **_totals(values["income"], values["expenses"])}
        for (y, m), values in sorted(periods.items())
    ]


@router.get("/analytics/daily")
def daily_analytics(
    month: int = Query(ge=1, le=12),
    year: int = Query(ge=2020, le=2100),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    rows = db.execute(
        select(Transaction.transaction_date, func.sum(Transaction.amount))
        .where(
            Transaction.user_id == user.id,
            Transaction.type == "expense",
            Transaction.transaction_date >= _month_start(year, month),
            Transaction.transaction_date < _next_month(year, month),
        )
        .group_by(Transaction.transaction_date)
        .order_by(Transaction.transaction_date)
    ).all()
    return [{"date": day.isoformat(), "expenses": str(_amount(total))} for day, total in rows]


@router.get("/analytics/categories")
def category_analytics(month: int | None = Query(default=None, ge=1, le=12), year: int | None = Query(default=None, ge=2020, le=2100), db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    if (month is None) != (year is None):
        raise HTTPException(status_code=422, detail="month and year must be provided together")
    stmt = select(Transaction.category_id, func.sum(Transaction.amount).label("total")).where(
        Transaction.user_id == user.id, Transaction.type == "expense"
    )
    if month is not None and year is not None:
        stmt = stmt.where(Transaction.transaction_date >= _month_start(year, month), Transaction.transaction_date < _next_month(year, month))
    rows = db.execute(stmt.group_by(Transaction.category_id).order_by(func.sum(Transaction.amount).desc())).all()
    return [{"category_id": category_id, "total": str(_amount(total))} for category_id, total in rows]


@router.get("/analytics/report")
def analytics_report(
    month: int | None = Query(default=None, ge=1, le=12),
    year: int | None = Query(default=None, ge=2020, le=2100),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    today = date.today()
    selected_month = month or today.month
    selected_year = year or today.year
    previous_year, previous_month = _previous_month(selected_year, selected_month)
    trend_start_year, trend_start_month = selected_year, selected_month
    for _ in range(5):
        trend_start_year, trend_start_month = _previous_month(trend_start_year, trend_start_month)
    start_date = _month_start(trend_start_year, trend_start_month)
    end_date = _next_month(selected_year, selected_month)

    grouped = db.execute(
        select(
            extract("year", Transaction.transaction_date).label("year"),
            extract("month", Transaction.transaction_date).label("month"),
            Transaction.type,
            func.sum(Transaction.amount),
        )
        .where(Transaction.user_id == user.id, Transaction.transaction_date >= start_date, Transaction.transaction_date < end_date)
        .group_by("year", "month", Transaction.type)
    ).all()
    monthly: dict[tuple[int, int], dict[str, Decimal]] = {}
    for row_year, row_month, kind, total in grouped:
        values = monthly.setdefault((int(row_year), int(row_month)), {"income": Decimal("0.00"), "expenses": Decimal("0.00")})
        values["income" if kind == "income" else "expenses"] = _amount(total)

    trend = []
    trend_year, trend_month = trend_start_year, trend_start_month
    for _ in range(6):
        values = monthly.get((trend_year, trend_month), {"income": Decimal("0.00"), "expenses": Decimal("0.00")})
        trend.append({"year": trend_year, "month": trend_month, **_totals(values["income"], values["expenses"])})
        trend_year, trend_month = (trend_year + 1, 1) if trend_month == 12 else (trend_year, trend_month + 1)

    current_values = monthly.get((selected_year, selected_month), {"income": Decimal("0.00"), "expenses": Decimal("0.00")})
    previous_values = monthly.get((previous_year, previous_month), {"income": Decimal("0.00"), "expenses": Decimal("0.00")})
    current = _totals(current_values["income"], current_values["expenses"])
    previous = _totals(previous_values["income"], previous_values["expenses"])

    category_rows = db.execute(
        select(Category.id, Category.name, func.sum(Transaction.amount).label("total"))
        .join(Category, Category.id == Transaction.category_id)
        .where(
            Transaction.user_id == user.id,
            Transaction.type == "expense",
            Transaction.transaction_date >= _month_start(selected_year, selected_month),
            Transaction.transaction_date < _next_month(selected_year, selected_month),
        )
        .group_by(Category.id, Category.name)
        .order_by(func.sum(Transaction.amount).desc(), Category.id)
    ).all()
    categories = [{"category_id": category_id, "name": name, "total": str(_amount(total))} for category_id, name, total in category_rows]

    def change(key: str) -> str:
        return str(_amount(Decimal(current[key]) - Decimal(previous[key])))

    previous_expenses = Decimal(previous["expenses"])
    expense_change_percent = None if previous_expenses == 0 else str(_amount((Decimal(current["expenses"]) - previous_expenses) / previous_expenses * 100))
    daily = db.execute(
        select(Transaction.transaction_date, func.sum(Transaction.amount))
        .where(Transaction.user_id == user.id, Transaction.type == "expense",
               Transaction.transaction_date >= _month_start(selected_year, selected_month),
               Transaction.transaction_date < _next_month(selected_year, selected_month))
        .group_by(Transaction.transaction_date).order_by(Transaction.transaction_date)
    ).all()
    return {
        "currency": "EGP",
        "selected": {"month": selected_month, "year": selected_year, **current},
        "previous": {"month": previous_month, "year": previous_year, **previous},
        "changes": {
            "income": change("income"),
            "expenses": change("expenses"),
            "net_balance": change("net_balance"),
            "expenses_percent": expense_change_percent,
        },
        "trend": trend,
        "daily_expenses": [{"date": day.isoformat(), "expenses": str(_amount(total))} for day, total in daily],
        "expense_categories": categories,
        "top_categories": categories[:5],
    }
