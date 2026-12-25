from datetime import date

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Budget, Category, User


def test_notifications_are_user_scoped_and_can_be_marked_read():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with factory() as db:
        owner = User(firebase_uid="notify-owner", email="notify-owner@example.com")
        other = User(firebase_uid="notify-other", email="notify-other@example.com")
        db.add_all([owner, other])
        db.flush()
        category = Category(name="طعام", type="expense", user_id=None)
        db.add(category)
        db.flush()
        db.add(Budget(user_id=owner.id, amount=100, month=1, year=2026, category_id=category.id))
        db.commit()
        owner_id, other_id, category_id = owner.id, other.id, category.id

    active_user_id = owner_id

    def override_user():
        with factory() as db:
            return db.get(User, active_user_id)

    def override_db():
        with factory() as db:
            yield db

    previous = dict(app.dependency_overrides)
    app.dependency_overrides[get_current_user] = override_user
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app) as client:
            created = client.post("/api/v1/transactions", json={
                "amount": "120.00", "type": "expense", "category_id": category_id,
                "transaction_date": date(2026, 1, 10).isoformat(),
            })
            assert created.status_code == 201
            listing = client.get("/api/v1/notifications").json()
            assert listing["unread_count"] == 1
            notification_id = listing["items"][0]["id"]

            active_user_id = other_id
            assert client.get("/api/v1/notifications").json() == {"items": [], "unread_count": 0}
            assert client.patch(f"/api/v1/notifications/{notification_id}/read").status_code == 404

            active_user_id = owner_id
            marked = client.patch(f"/api/v1/notifications/{notification_id}/read")
            assert marked.status_code == 200
            assert marked.json()["is_read"] is True
            assert client.get("/api/v1/notifications").json()["unread_count"] == 0
            assert client.post("/api/v1/notifications/read-all").json()["marked_read"] is True
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous)
        Base.metadata.drop_all(engine)
        engine.dispose()
