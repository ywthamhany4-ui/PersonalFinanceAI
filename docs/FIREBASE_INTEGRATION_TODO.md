# Firebase Authentication Setup and Deployment

The app uses Firebase email/password authentication. Flutter persists/restores the Firebase session and sends short-lived ID tokens to FastAPI. FastAPI validates tokens with Firebase Admin and keys local profiles by the verified Firebase UID. The mobile client uses `GET /api/v1/transactions`, `POST /api/v1/transactions`, and `GET /api/v1/categories`; see the API documentation for payload fields.

## Firebase project

The configured project is `personalfinanceai-e4030`; Android application ID is `com.example.personal_finance_ai`. `mobile/lib/firebase_options.dart` and `mobile/android/app/google-services.json` are generated/configured Firebase client files and must match this project. Enable **Email/Password** in Firebase Console → Authentication → Sign-in method. Never put Admin credentials in Flutter.

## Backend credentials

Install backend packages with `pip install -r requirements.txt`. Set `FIREBASE_PROJECT_ID=personalfinanceai-e4030` in the backend environment. For local development, set `FIREBASE_CREDENTIALS_PATH` to a downloaded service-account JSON outside the repository, with access restricted to the developer account. The backend does not print or return credentials. For hosted deployment, use the platform's workload identity/Application Default Credentials and grant the runtime service account Firebase Authentication token verification privileges; do not bake a JSON key into an image or commit it. The Admin SDK checks signature, project audience/issuer, expiry, and revocation.

## Database migration

The existing `0001_initial` Alembic revision creates nullable unique/indexed `users.firebase_uid`. Revision `0002_system_categories` adds shared Arabic income and expense categories idempotently for the transaction form. Run `alembic upgrade head` on existing and new databases. New authenticated users receive a local profile on the first verified API request. Existing rows are not linked by email: account identity is bound only by the verified UID.

## API and deployment

`GET /health` is public. Every dashboard, category, transaction, budget, and analytics endpoint uses the verified local user. Transaction reads and mutations are filtered by that user's local ID; another user's transaction IDs return 404. Global categories are read-only shared choices. Run `alembic upgrade head` before deploying the backend, then configure a TLS API URL in Flutter with `--dart-define=API_BASE_URL=https://your-api.example.com/api/v1`. Configure Firebase authorized domains where applicable. Android needs the registered package name and current `google-services.json`.

Never trust a user ID supplied by the client, and never log bearer tokens. ID tokens are attached by Dio from the current Firebase session and refresh through Firebase Auth when requested.

The current auth boundary deliberately returns HTTP 503. This is fail-closed behavior, not a working authentication implementation.
