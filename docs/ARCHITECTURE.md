# Architecture

- Flutter Android client: Arabic-first RTL UI, Provider state management, Dio API client.
- FastAPI backend: REST API, validation, business rules, and authorization boundary.
- PostgreSQL: persistent application data.
- SQLAlchemy 2.x: ORM; Alembic: schema migrations.
- Firebase Authentication handles email/password identity in Flutter. Firebase Admin verifies ID tokens at the FastAPI boundary; `users.firebase_uid` maps each verified identity to a local profile.

Protected endpoints reject missing, invalid, expired, and revoked tokens with HTTP 401. Never enable protected endpoints with a hardcoded or client-supplied user ID.
