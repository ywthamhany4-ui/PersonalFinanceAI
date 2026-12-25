from types import SimpleNamespace
from unittest.mock import patch

import pytest
from fastapi import HTTPException
from fastapi.security import HTTPAuthorizationCredentials

from app.core.auth import get_current_user


class FakeDb:
    def __init__(self, user=None):
        self.user = user
        self.added = None
        self.committed = False

    def scalar(self, _query):
        return self.user

    def add(self, value):
        self.added = value

    def commit(self):
        self.committed = True

    def refresh(self, _value):
        pass


def test_missing_token_is_rejected():
    with pytest.raises(HTTPException) as error:
        get_current_user(None, FakeDb())
    assert error.value.status_code == 401


def test_invalid_token_is_rejected():
    credentials = HTTPAuthorizationCredentials(scheme="Bearer", credentials="bad")
    with patch("app.core.auth.verify_firebase_id_token", side_effect=ValueError("invalid")):
        with pytest.raises(HTTPException) as error:
            get_current_user(credentials, FakeDb())
    assert error.value.status_code == 401


def test_verified_uid_resolves_or_creates_local_user():
    credentials = HTTPAuthorizationCredentials(scheme="Bearer", credentials="signed")
    db = FakeDb()
    with patch("app.core.auth.verify_firebase_id_token", return_value={"uid": "firebase-user-1", "email": "user@example.com"}):
        user = get_current_user(credentials, db)
    assert user.firebase_uid == "firebase-user-1"
    assert user.email == "user@example.com"
    assert db.committed
