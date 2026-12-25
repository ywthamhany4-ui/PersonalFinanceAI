from datetime import date

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, User


def test_budget_crud_spending_and_user_isolation():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with factory() as db:
        owner = User(firebase_uid="budget-owner", email="owner@example.com")
        other = User(firebase_uid="budget-other", email="other@example.com")
        db.add_all([owner, other])
        db.flush()
        category = Category(name="طعام", type="expense", user_id=owner.id)
        db.add(category)
        db.commit()
        owner_id, other_id, category_id = owner.id, other.id, category.id

    active_user_id = owner_id

    def override_user():
        with factory() as db:
            return db.get(User, active_user_id)

    def override_db():
        with factory() as db:
            yield db

    existing_overrides = dict(app.dependency_overrides)
    app.dependency_overrides[get_current_user] = override_user
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app) as client:
            transaction = client.post("/api/v1/transactions", json={
                "amount": "40.00", "type": "expense", "category_id": category_id,
                "note": "food", "transaction_date": date.today().isoformat(),
            })
            assert transaction.status_code == 201

            payload = {"amount": "100.00", "month": date.today().month, "year": date.today().year, "category_id": category_id}
            created = client.post("/api/v1/budgets", json=payload)
            assert created.status_code == 201
            budget_id = created.json()["id"]
            assert float(created.json()["spent"]) == 40
            assert float(created.json()["remaining"]) == 60
            assert float(created.json()["usage_percent"]) == 40
            assert client.post("/api/v1/budgets", json=payload).status_code == 409

            updated = client.patch(f"/api/v1/budgets/{budget_id}", json={**payload, "amount": "200.00"})
            assert updated.status_code == 200
            assert float(updated.json()["remaining"]) == 160
            assert float(updated.json()["usage_percent"]) == 20

            active_user_id = other_id
            assert client.get("/api/v1/budgets").json() == []
            assert client.patch(f"/api/v1/budgets/{budget_id}", json=payload).status_code == 404
            assert client.delete(f"/api/v1/budgets/{budget_id}").status_code == 404
            other_budget = client.post("/api/v1/budgets", json=payload)
            assert other_budget.status_code == 422

            active_user_id = owner_id
            assert client.delete(f"/api/v1/budgets/{budget_id}").status_code == 204
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(existing_overrides)
        Base.metadata.drop_all(engine)
        engine.dispose()
