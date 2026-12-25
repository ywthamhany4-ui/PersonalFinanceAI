from datetime import date

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, Transaction, User


def test_category_lifecycle_and_referenced_deletion():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine)
    with factory() as db:
        user = User(firebase_uid="category-lifecycle", email="category-lifecycle@example.com")
        db.add(user)
        db.flush()
        system = Category(name="راتب", type="income")
        db.add(system)
        db.commit()
        user_id, system_id = user.id, system.id

    def db_override():
        with factory() as db:
            yield db

    def user_override():
        with factory() as db:
            return db.get(User, user_id)

    previous = dict(app.dependency_overrides)
    app.dependency_overrides[get_db] = db_override
    app.dependency_overrides[get_current_user] = user_override
    try:
        with TestClient(app) as client:
            assert client.delete(f"/api/v1/categories/{system_id}").status_code == 404
            assert client.post("/api/v1/categories", json={"name": " ", "type": "expense"}).status_code == 422
            created = client.post("/api/v1/categories", json={"name": "قهوة", "type": "expense"})
            assert created.status_code == 201
            category_id = created.json()["id"]
            assert created.json()["is_system"] is False
            assert client.post("/api/v1/categories", json={"name": "قهوة", "type": "expense"}).status_code == 409
            assert client.patch(f"/api/v1/categories/{category_id}", json={"name": "مشروبات"}).status_code == 200
            with factory() as db:
                db.add(Transaction(user_id=user_id, category_id=category_id, amount=10,
                                   type="expense", transaction_date=date(2026, 1, 1)))
                db.commit()
            assert client.delete(f"/api/v1/categories/{category_id}").status_code == 409
            unused = client.post("/api/v1/categories", json={"name": "أخرى", "type": "expense"}).json()["id"]
            assert client.delete(f"/api/v1/categories/{unused}").status_code == 204
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous)
        engine.dispose()
