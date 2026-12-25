# Personal Finance AI

Arabic-first personal finance MVP for Android, targeting students and young adults in Egypt.

## Stack
- Flutter + Provider + Dio
- FastAPI + SQLAlchemy 2.x + Alembic
- PostgreSQL
- Firebase Authentication: Flutter email/password and verified FastAPI ID tokens

## Repository structure

```text
PersonalFinanceAI/
├── backend/       # FastAPI, models, schemas, routes, migrations, tests
├── mobile/        # Flutter Android application
├── docs/          # Architecture, database, API, Firebase handoff
└── docker-compose.yml
```

## Start PostgreSQL

Install Docker Desktop, then from the repository root:

```bash
docker compose up -d db
```

The compose file uses a local development password only. Change it before any shared or production use.

## Start backend

```bash
cd backend
python -m venv .venv
# Windows PowerShell: .venv\Scripts\Activate.ps1
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
copy .env.example .env  # Windows; on macOS/Linux use: cp .env.example .env
```

Update `DATABASE_URL` in `.env` to match the local PostgreSQL settings, then:

```bash
alembic upgrade head
uvicorn app.main:app --reload
```

Open `http://127.0.0.1:8000/docs`.

`GET /health` is public. All finance endpoints require `Authorization: Bearer <Firebase ID token>`. Follow [Firebase setup and deployment](docs/FIREBASE_INTEGRATION_TODO.md) to configure Admin credentials and deploy safely.

## Start Flutter

Install Flutter SDK and Android Studio/Android SDK. Then:

```bash
cd mobile
flutter pub get
flutter run
```

For an Android emulator, pass `http://10.0.2.2:8000/api/v1`. For a physical phone, pass your computer's LAN IP:

```bash
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000/api/v1
```

Replace the example IP with your machine's actual local IP. HTTP is intended for debug development. Configure an HTTPS backend for release builds.

The existing application includes transaction forms, budgets, analytics, encrypted offline storage and background sync. In-app notifications require migration `0006_notifications`. Profile photo uploads require Firebase Storage setup as described in [profile photos](docs/profile-photos.md).

## Tests

```bash
cd backend
pytest
```

## Firebase handoff

See `docs/FIREBASE_INTEGRATION_TODO.md` for configuration and deployment requirements.

Never commit `.env`, `google-services.json`, or Firebase service-account credentials.
