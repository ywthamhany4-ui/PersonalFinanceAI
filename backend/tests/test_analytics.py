from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, User


def test_report_month_boundaries_totals_updates_and_isolation():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with factory() as db:
        owner = User(firebase_uid="analytics-owner", email="analytics-owner@example.com")
        other = User(firebase_uid="analytics-other", email="analytics-other@example.com")
        db.add_all([owner, other])
        db.flush()
        food = Category(name="طعام", type="expense", user_id=None)
        transport = Category(name="مواصلات", type="expense", user_id=None)
        income = Category(name="راتب", type="income", user_id=None)
        db.add_all([food, transport, income])
        db.commit()
        owner_id, other_id = owner.id, other.id
        food_id, transport_id, income_id = food.id, transport.id, income.id

    active_user_id = owner_id

    def override_user():
        with factory() as db:
            return db.get(User, active_user_id)

    def override_db():
        with factory() as db:
            yield db

    previous_overrides = dict(app.dependency_overrides)
    app.dependency_overrides[get_current_user] = override_user
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app) as client:
            def add(amount, tx_type, category_id, day):
                response = client.post("/api/v1/transactions", json={
                    "amount": amount,
                    "type": tx_type,
                    "category_id": category_id,
                    "transaction_date": day,
                })
                assert response.status_code == 201
                return response.json()["id"]

            current_expense_id = add("10.20", "expense", food_id, "2026-01-31")
            add("3.30", "expense", transport_id, "2026-01-31")
            add("1000.10", "income", income_id, "2026-01-01")
            add("100.00", "expense", food_id, "2025-12-31")
            add("500.00", "income", income_id, "2025-12-31")
            add("900.00", "income", income_id, "2026-02-01")

            report_response = client.get("/api/v1/analytics/report?month=1&year=2026")
            assert report_response.status_code == 200
            report = report_response.json()
            assert report["currency"] == "EGP"
            assert report["selected"]["income"] == "1000.10"
            assert report["selected"]["expenses"] == "13.50"
            assert report["selected"]["net_balance"] == "986.60"
            assert report["previous"]["income"] == "500.00"
            assert report["previous"]["expenses"] == "100.00"
            assert report["changes"]["expenses"] == "-86.50"
            assert report["daily_expenses"] == [{"date": "2026-01-31", "expenses": "13.50"}]
            assert client.get("/api/v1/analytics/daily?month=1&year=2026").json() == report["daily_expenses"]
            assert len(report["trend"]) == 6
            assert [(item["year"], item["month"]) for item in report["trend"]][-2:] == [(2025, 12), (2026, 1)]
            assert [(item["category_id"], item["total"]) for item in report["top_categories"]] == [
                (food_id, "10.20"), (transport_id, "3.30")
            ]

            monthly = client.get("/api/v1/analytics/monthly?year=2026").json()
            assert monthly == [
                {"year": 2026, "month": 1, "income": "1000.10", "expenses": "13.50", "net_balance": "986.60"},
                {"year": 2026, "month": 2, "income": "900.00", "expenses": "0.00", "net_balance": "900.00"},
            ]

            updated = client.patch(f"/api/v1/transactions/{current_expense_id}", json={"amount": "20.20", "category_id": transport_id})
            assert updated.status_code == 200
            after_update = client.get("/api/v1/analytics/report?month=1&year=2026").json()
            assert after_update["selected"]["expenses"] == "23.50"
            assert after_update["expense_categories"][0]["total"] == "23.50"

            assert client.delete(f"/api/v1/transactions/{current_expense_id}").status_code == 204
            after_delete = client.get("/api/v1/analytics/report?month=1&year=2026").json()
            assert after_delete["selected"]["expenses"] == "3.30"

            active_user_id = other_id
            add("50.00", "expense", food_id, "2026-01-15")
            isolated = client.get("/api/v1/analytics/report?month=1&year=2026").json()
            assert isolated["selected"]["income"] == "0.00"
            assert isolated["selected"]["expenses"] == "50.00"
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous_overrides)
        Base.metadata.drop_all(engine)
        engine.dispose()
