from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, User


def test_categories_endpoint_returns_both_system_types_and_hides_other_users():
    engine = create_engine(
        "sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool
    )
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with factory() as db:
        active = User(firebase_uid="category-owner", email="category@example.com")
        other = User(firebase_uid="category-other", email="other-category@example.com")
        db.add_all([active, other])
        db.flush()
        income = Category(name="راتب", type="income", user_id=None)
        expense = Category(name="طعام", type="expense", user_id=None)
        private = Category(name="دخل خاص", type="income", user_id=other.id)
        db.add_all([income, expense, private])
        db.commit()
        active_id = active.id

    def override_user():
        with factory() as db:
            return db.get(User, active_id)

    def override_db():
        with factory() as db:
            yield db

    existing = dict(app.dependency_overrides)
    app.dependency_overrides[get_current_user] = override_user
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app) as client:
            categories = client.get("/api/v1/categories").json()
            assert {item["type"] for item in categories} == {"income", "expense"}
            assert {item["name"] for item in categories} == {"راتب", "طعام"}
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(existing)
        Base.metadata.drop_all(engine)
        engine.dispose()
