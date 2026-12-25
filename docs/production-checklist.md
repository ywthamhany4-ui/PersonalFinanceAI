# Deployment and validation

## Notifications

Notifications are in-app records. The app does not deliver FCM push notifications.
The repository head is `0006_notifications`. No migration is applied by the
Flutter application or by the checks described here.

Before deployment, stop writes or arrange a consistent backup window. From
`backend` in PowerShell, activate the existing virtual environment and inspect
the target revision:

```powershell
.\.venv\Scripts\Activate.ps1
python -m alembic current
python -m alembic heads
python -m alembic history
```

Confirm the configured database is the intended environment. Create a
PostgreSQL custom-format backup using your approved connection configuration,
for example a preconfigured PostgreSQL service named `personalfinance`.
Keep the backup in a restricted location outside the repository.

```powershell
pg_dump --dbname="service=personalfinance" --format=custom --file="C:\\Backups\\personalfinance-before-0006.dump"
if ($LASTEXITCODE -ne 0) { throw "Backup failed" }
pg_restore --list "C:\\Backups\\personalfinance-before-0006.dump"
if ($LASTEXITCODE -ne 0) { throw "Backup verification failed" }
```

Verify a restore into a separate disposable PostgreSQL instance before
upgrading production. Review the migration and the current revision with the
operator. Only after approval and a verified backup, run
`python -m alembic upgrade 0006_notifications` against the confirmed target,
then check `python -m alembic current`. Do not downgrade a populated database
as a routine rollback. Coordinate recovery with the database operator.

## Categories

The category catalog supports online creation, renaming and deletion of unused
custom categories. System categories cannot be edited. Category type is fixed
after creation. Transactions and budgets continue to use the cached catalog
offline. Category changes require a connection and are not queued.

## Profile photos

The gallery picker previews a resized image before upload. Upload, replace and
remove require a configured Firebase Storage bucket and connectivity.
See `profile-photos.md` for the project setup. A bucket name in generated
options alone does not confirm that the service is enabled. Verify these
operations on a test account before deployment.

## Android verification

Run `flutter test`, `flutter analyze` and `flutter build apk --debug` from
`mobile`. Install on the target device without clearing application storage.
Verify existing login, logout, new login, pending offline edits, reconnect,
background sync, notifications, category changes and photo operations.
Repeat account switching while background work is running. Check logs for
database-closed or lock errors without collecting tokens, keys or financial
payloads. Android may defer WorkManager jobs. Force Stop prevents execution
until the app is opened again.

The host SQLite tests do not establish SQLCipher behavior on Android.

The legacy-copy flow retains the original plaintext database after verifying
the copy. Treat that retained file as sensitive. Do not remove it as part of
testing. A verification marker in the encrypted cache prevents recopying it
on subsequent launches.

Before updating an existing device, obtain and verify an approved backup of
its application data and preserve the device's existing Keystore state.
An encrypted database copy alone may be unusable without that state. If a
verified backup is unavailable, use a separate test device or test installation
with no production data. Never uninstall or clear storage to work around an
installation failure.

For a test installation, verify local-first loading with the API unavailable,
then restore connectivity and confirm the pending count reaches zero and the
records appear on the server. Repeat with account switching during sync.
Test photo upload and removal using a disposable test account. Record only
redacted error categories and timings.
