# Offline-first, encrypted storage, and background sync

## Categories

`GET /api/v1/categories` returns shared system categories and categories owned by the authenticated user. Alembic `0002_system_categories` seeds four income and nine expense categories. `0005_system_category_repair` safely inserts any missing shared defaults and leaves existing rows untouched. Apply it explicitly before relying on first-run category loading:

```powershell
cd backend
.\.venv\Scripts\alembic.exe upgrade head
```

The app caches category IDs, names, and types under the current Firebase UID. Repeated refreshes upsert by `(user_uid, remote_id)`, so they do not duplicate entries. An empty API response uses a previously loaded local catalog; a first offline run with no cache reports that it needs an online category download.

## SQLCipher and old database migration

The app uses `sqflite_sqlcipher` with a random 256-bit key. `flutter_secure_storage` stores that key using Android Keystore-backed encryption. Tokens and passwords are not included in database rows, WorkManager input, or logs.

At first launch after this change, the client reads the existing plaintext `personal_finance_offline.db`, copies every app table into a separate encrypted temporary database, compares the full table contents, and runs SQLite `integrity_check`. It then opens and verifies the encrypted database again. Only after those checks pass does it remove the old database and its SQLite sidecars. If migration or verification fails, the original file remains and the app reports an error instead of silently replacing it. The SQLCipher file and key are separate: losing the secure key makes the encrypted data unavailable, so Android app data/secure storage must not be cleared independently during restore or device migration.

The encrypted database schema is version 2. Opening it adds the lock and any known v1 columns with non-destructive `ALTER TABLE` operations. Connections set a 10-second SQLite busy timeout because the UI isolate and WorkManager use separate connections to the same SQLCipher file. A failed migration keeps the plaintext source and any temporary encrypted copy for diagnosis; the app never removes either file on an unverified migration.

`flutter test` covers store behavior with SQLite FFI. The native SQLCipher migration test is separate and must run on a connected Android device or emulator:

```powershell
flutter test integration_test/sqlcipher_android_migration_test.dart -d <android-device-id>
```

This test migrates an isolated test database, reopens it through SQLCipher, and verifies transaction, budget, category, dashboard-cache, and outbox data. It does not touch the app's normal user database. The release ProGuard rule keeps SQLCipher classes.

## Android background sync

WorkManager schedules UID-scoped one-off sync work with a connected-network constraint and exponential backoff. The worker initializes Firebase, checks that the currently persisted Firebase UID equals the UID captured when the work was queued, and gets a current Firebase ID token from Firebase Auth before sending the durable outbox. Idempotency keys and optimistic `updated_at` checks are the same as foreground sync. The app refreshes its sync status when it resumes.

Android can defer work for power, quota, or system policy reasons. Work is not guaranteed to run immediately, and Android Force Stop prevents it from running until the user opens the app again. A queued operation remains on the device when a job is skipped, so foreground sync retries it on launch. WorkManager receives only the Firebase UID, never an ID token or credential.

## Run and verify

From `mobile` on Windows:

```powershell
flutter pub get
flutter analyze
flutter test
flutter test integration_test/sqlcipher_android_migration_test.dart -d <android-device-id>
flutter run -d <android-device-id>
```

The first online signed-in session downloads categories. After that, transactions and budgets can be edited offline; pending and conflict counts appear in the app. For an Android debug build, run `flutter build apk --debug`.

From `backend`, use the project virtual environment:

```powershell
.\.venv\Scripts\python.exe -m pytest -q
.\.venv\Scripts\alembic.exe upgrade head
```

Do not run `alembic upgrade head` against a user database until its current version and backup/restore plan have been reviewed. The migrations added by this feature do not delete user transaction, budget, or category data.
