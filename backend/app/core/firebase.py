"""Firebase Admin initialization and ID token verification."""
import firebase_admin
from firebase_admin import auth, credentials
from app.core.config import settings


def get_firebase_app():
    try:
        return firebase_admin.get_app()
    except ValueError:
        options = {"projectId": settings.firebase_project_id}
        credential = (
            credentials.Certificate(settings.firebase_credentials_path)
            if settings.firebase_credentials_path
            else credentials.ApplicationDefault()
        )
        return firebase_admin.initialize_app(credential, options)


def verify_firebase_id_token(token: str) -> dict:
    """Verify signature, issuer, audience and expiry via Firebase Admin."""
    return auth.verify_id_token(token, app=get_firebase_app(), check_revoked=True)
