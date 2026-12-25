from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from app.core.firebase import verify_firebase_id_token
from app.database.session import get_db
from app.models import User

bearer = HTTPBearer(auto_error=False)


def get_current_user(credentials: HTTPAuthorizationCredentials | None = Depends(bearer), db: Session = Depends(get_db)) -> User:
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Bearer token required", headers={"WWW-Authenticate": "Bearer"})
    try:
        claims = verify_firebase_id_token(credentials.credentials)
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid or expired Firebase token", headers={"WWW-Authenticate": "Bearer"})
    uid = claims.get("uid")
    if not isinstance(uid, str) or not uid:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid Firebase identity")
    user = db.scalar(select(User).where(User.firebase_uid == uid))
    if user is None:
        email = claims.get("email")
        # Never bind an existing account by email: only the verified immutable UID establishes identity.
        user = User(firebase_uid=uid, email=email if isinstance(email, str) else None,
                    display_name=claims.get("name") if isinstance(claims.get("name"), str) else None)
        db.add(user)
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
            user = db.scalar(select(User).where(User.firebase_uid == uid))
            if user is None:
                raise HTTPException(status_code=409, detail="Account profile conflicts with existing data")
        else:
            db.refresh(user)
    return user
