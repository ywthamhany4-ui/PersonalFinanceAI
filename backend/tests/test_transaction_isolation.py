from datetime import date

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, User


def test_transactions_are_scoped_to_authenticated_user():
    engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(engine)
    session_factory = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with session_factory() as db:
        first_user = User(firebase_uid="uid-first", email="first@example.com")
        second_user = User(firebase_uid="uid-second", email="second@example.com")
        db.add_all([first_user, second_user])
        db.flush()
        global_category = Category(name="مصروفات أخرى", type="expense", user_id=None)
        private_category = Category(name="خاص", type="expense", user_id=first_user.id)
        db.add_all([global_category, private_category])
        db.commit()
        first_id, second_id = first_user.id, second_user.id
        global_category_id, private_category_id = global_category.id, private_category.id

    active_user_id = first_id

    def override_user():
        with session_factory() as db:
            return db.get(User, active_user_id)

    def override_db():
        with session_factory() as db:
            yield db

    existing_overrides = dict(app.dependency_overrides)
    app.dependency_overrides[get_current_user] = override_user
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app) as client:
            created = client.post(
                "/api/v1/transactions",
                json={
                    "amount": "125.50",
                    "type": "expense",
                    "category_id": global_category_id,
                    "note": "شراء",
                    "transaction_date": date.today().isoformat(),
                },
            )
            assert created.status_code == 201
            transaction_id = created.json()["id"]
            replay = client.post(
                "/api/v1/transactions",
                headers={"Idempotency-Key": "offline-operation-1"},
                json={
                    "amount": "125.50",
                    "type": "expense",
                    "category_id": global_category_id,
                    "note": "شراء",
                    "transaction_date": date.today().isoformat(),
                },
            )
            assert replay.status_code == 201
            replay_id = replay.json()["id"]
            repeated_replay = client.post(
                "/api/v1/transactions",
                headers={"Idempotency-Key": "offline-operation-1"},
                json={
                    "amount": "125.50",
                    "type": "expense",
                    "category_id": global_category_id,
                    "note": "شراء",
                    "transaction_date": date.today().isoformat(),
                },
            )
            assert repeated_replay.json()["id"] == replay_id
            duplicate = client.post(
                "/api/v1/transactions",
                headers={"Idempotency-Key": "offline-operation-1"},
                json={
                    "amount": "126.00",
                    "type": "expense",
                    "category_id": global_category_id,
                    "note": "شراء",
                    "transaction_date": date.today().isoformat(),
                },
            )
            assert duplicate.status_code == 409
            assert replay_id != transaction_id

            active_user_id = second_id
            assert client.get("/api/v1/transactions").json() == []
            assert client.get(f"/api/v1/transactions/{transaction_id}").status_code == 404
            rejected = client.post(
                "/api/v1/transactions",
                json={
                    "amount": "10.00",
                    "type": "expense",
                    "category_id": private_category_id,
                    "transaction_date": date.today().isoformat(),
                },
            )
            assert rejected.status_code == 422
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(existing_overrides)
        Base.metadata.drop_all(engine)
        engine.dispose()
