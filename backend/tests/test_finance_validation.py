from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import get_current_user
from app.database.session import Base, get_db
from app.main import app
from app.models import Category, User


def test_category_validation_codes_for_transactions_and_budgets():
    engine = create_engine('sqlite://', connect_args={'check_same_thread': False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    factory = sessionmaker(bind=engine)
    with factory() as db:
        user = User(firebase_uid='validation-test', email='validation@example.com')
        income = Category(name='دخل', type='income', user_id=None)
        expense = Category(name='مصروف', type='expense', user_id=None)
        db.add_all([user, income, expense])
        db.commit()
        uid, income_id, expense_id = user.id, income.id, expense.id

    def override_db():
        with factory() as db:
            yield db

    def override_user():
        with factory() as db:
            return db.get(User, uid)

    previous = dict(app.dependency_overrides)
    app.dependency_overrides[get_db] = override_db
    app.dependency_overrides[get_current_user] = override_user
    try:
        with TestClient(app) as client:
            transaction = {'amount': '1.00', 'type': 'expense', 'category_id': income_id,
                           'transaction_date': '2026-12-25'}
            mismatch = client.post('/api/v1/transactions', json=transaction)
            assert mismatch.status_code == 422
            assert mismatch.headers['X-Finance-Validation-Code'] == 'category_type_mismatch'
            missing = client.post('/api/v1/transactions', json={**transaction, 'category_id': 99999})
            assert missing.headers['X-Finance-Validation-Code'] == 'category_unavailable'
            created = client.post('/api/v1/transactions', json={**transaction, 'category_id': expense_id})
            assert created.status_code == 201
            updated = client.patch(f"/api/v1/transactions/{created.json()['id']}", json={'category_id': income_id})
            assert updated.headers['X-Finance-Validation-Code'] == 'category_type_mismatch'
            budget = client.post('/api/v1/budgets', json={
                'amount': '10.00', 'month': 12, 'year': 2026, 'category_id': income_id})
            assert budget.status_code == 422
            assert budget.headers['X-Finance-Validation-Code'] == 'category_type_mismatch'
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous)
        engine.dispose()
