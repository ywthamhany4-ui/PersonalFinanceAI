import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as plain;
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'offline_database_key.dart';
import 'sync_pause_store.dart';
import '../../models/finance_budget.dart';
import '../../models/finance_category.dart';
import '../../models/finance_transaction.dart';

class OfflineStore {
  static final Map<String, Future<void>> _initializationTails = {};

  OfflineStore(this.db);
  final cipher.Database db;
  int _activeLeases = 0;
  bool _closing = false;
  Completer<void>? _idleCompleter;
  Future<void>? _closeFuture;

  Future<T> withLease<T>(Future<T> Function() action) async {
    if (_closing) throw StateError('Database handle is closing.');
    _activeLeases++;
    try {
      return await action();
    } finally {
      _activeLeases--;
      if (_closing && _activeLeases == 0) {
        _idleCompleter?.complete();
        _idleCompleter = null;
      }
    }
  }

  static void logDatabaseFailure(
      String operation, String table, Object error, StackTrace stackTrace) {
    // Keep the diagnostic actionable without serializing query arguments,
    // financial values, credentials, or the database key.
    final text = error.toString().toLowerCase();
    final message = text.contains('database_closed')
        ? 'database_closed'
        : text.contains('locked') || text.contains('busy')
            ? 'database_busy'
            : 'database_error';
    developer.log(
      'operation=$operation table=$table exception=${error.runtimeType} cause=$message',
      name: 'PersonalFinanceAI.SQLite',
      stackTrace: stackTrace,
    );
  }

  static Future<OfflineStore> open(
      {cipher.DatabaseFactory? factory,
      plain.DatabaseFactory? legacyFactory,
      String? databasePath,
      String? encryptedDatabasePath,
      OfflineDatabaseKeyStore? keyStore,
      bool backgroundWorker = false}) async {
    final directory = factory == null ? await cipher.getDatabasesPath() : '';
    final encryptedPath = encryptedDatabasePath ??
        (factory != null && legacyFactory == null
            ? databasePath ?? p.join(directory, 'personal_finance_offline.db')
            : p.join(directory, 'personal_finance_offline_encrypted.db'));
    final lockPath = encryptedPath == cipher.inMemoryDatabasePath
        ? encryptedPath
        : p.absolute('$encryptedPath.initialization-lock');
    final store = await _serializeInitialization(
        lockPath,
        () => _openUnlocked(
              factory: factory,
              legacyFactory: legacyFactory,
              databasePath: databasePath,
              encryptedDatabasePath: encryptedDatabasePath,
              keyStore: keyStore,
              backgroundWorker: backgroundWorker,
            ));
    developer.log(
        'operation=open role=${backgroundWorker ? 'worker' : 'foreground'}',
        name: 'PersonalFinanceAI.SQLite');
    return store;
  }

  static Future<OfflineStore> _openUnlocked(
      {cipher.DatabaseFactory? factory,
      plain.DatabaseFactory? legacyFactory,
      String? databasePath,
      String? encryptedDatabasePath,
      OfflineDatabaseKeyStore? keyStore,
      required bool backgroundWorker}) async {
    Future<void> onCreate(cipher.Database db, int _) async {
      await db.execute('''CREATE TABLE IF NOT EXISTS transactions_local (
          local_id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_uid TEXT NOT NULL,
          remote_id INTEGER,
          amount_cents INTEGER NOT NULL,
          type TEXT NOT NULL,
          category_id INTEGER NOT NULL,
          note TEXT,
          transaction_date TEXT NOT NULL,
          remote_updated_at TEXT,
          deleted INTEGER NOT NULL DEFAULT 0
        )''');
      await db.execute(
          'CREATE UNIQUE INDEX IF NOT EXISTS uq_local_transaction_remote ON transactions_local(user_uid, remote_id) WHERE remote_id IS NOT NULL');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS ix_local_transactions_user_date ON transactions_local(user_uid, transaction_date)');
      await db.execute('''CREATE TABLE IF NOT EXISTS budgets_local (
          local_id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_uid TEXT NOT NULL,
          remote_id INTEGER,
          amount_cents INTEGER NOT NULL,
          month INTEGER NOT NULL,
          year INTEGER NOT NULL,
          category_id INTEGER,
          remote_updated_at TEXT,
          deleted INTEGER NOT NULL DEFAULT 0
        )''');
      await db.execute(
          'CREATE UNIQUE INDEX IF NOT EXISTS uq_local_budget_remote ON budgets_local(user_uid, remote_id) WHERE remote_id IS NOT NULL');
      await db.execute('''CREATE TABLE IF NOT EXISTS categories_local (
          user_uid TEXT NOT NULL,
          remote_id INTEGER NOT NULL,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          PRIMARY KEY(user_uid, remote_id)
        )''');
      await db.execute('''CREATE TABLE IF NOT EXISTS offline_outbox (
          operation_id TEXT PRIMARY KEY,
          user_uid TEXT NOT NULL,
          entity TEXT NOT NULL,
          local_id INTEGER NOT NULL,
          action TEXT NOT NULL,
          payload_json TEXT NOT NULL,
          base_updated_at TEXT,
          created_at TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'pending',
          error TEXT
        )''');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS ix_outbox_user_status ON offline_outbox(user_uid, status, created_at)');
      await db.execute('''CREATE TABLE IF NOT EXISTS offline_cache (
          user_uid TEXT NOT NULL,
          cache_key TEXT NOT NULL,
          payload_json TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          PRIMARY KEY(user_uid, cache_key)
        )''');
      await _createSyncLock(db);
    }

    Future<void> onOpen(cipher.Database db) async {
      // Foreground and WorkManager use separate connections to the same file.
      // Give an active writer a chance to finish instead of surfacing SQLITE_BUSY.
      // PRAGMA returns rows; execute() is invalid for this statement on
      // sqflite_sqlcipher and throws before schema initialization can proceed.
      await db.rawQuery('PRAGMA busy_timeout = 10000');
      await onCreate(db, 1);
      await _ensureColumn(
          db, 'transactions_local', 'remote_updated_at', 'TEXT');
      await _ensureColumn(
          db, 'transactions_local', 'deleted', 'INTEGER NOT NULL DEFAULT 0');
      await _ensureColumn(db, 'budgets_local', 'remote_updated_at', 'TEXT');
      await _ensureColumn(
          db, 'budgets_local', 'deleted', 'INTEGER NOT NULL DEFAULT 0');
      await _ensureColumn(db, 'offline_outbox', 'base_updated_at', 'TEXT');
      await _ensureColumn(
          db, 'offline_outbox', 'status', "TEXT NOT NULL DEFAULT 'pending'");
      await _ensureColumn(db, 'offline_outbox', 'error', 'TEXT');
      await _createSyncLock(db);
    }

    final directory = factory == null ? await cipher.getDatabasesPath() : '';
    final oldPath =
        databasePath ?? p.join(directory, 'personal_finance_offline.db');
    if (factory != null && legacyFactory == null) {
      if (backgroundWorker && !await File(oldPath).exists()) {
        throw StateError(
            'Background sync deferred until database initialization.');
      }
      final database = await factory.openDatabase(oldPath,
          options: cipher.OpenDatabaseOptions(
              singleInstance: false,
              version: backgroundWorker ? null : 2,
              onCreate: backgroundWorker ? null : onCreate,
              onUpgrade: backgroundWorker ? null : (db, _, __) => onOpen(db),
              onOpen: backgroundWorker ? _validateWorkerSchema : onOpen));
      return OfflineStore(database);
    }

    final encryptedPath = encryptedDatabasePath ??
        p.join(directory, 'personal_finance_offline_encrypted.db');
    final oldExists = await File(oldPath).exists();
    final encryptedExists = await File(encryptedPath).exists();
    if (backgroundWorker && !encryptedExists) {
      // A worker must not create a key or start a plaintext-to-encrypted
      // migration while the foreground app is responsible for first launch.
      throw StateError(
          'Background sync deferred until database initialization.');
    }
    final keyStorage = keyStore ?? KeystoreOfflineDatabaseKeyStore();
    var key = await keyStorage.read();
    if (key == null) {
      if (encryptedExists) {
        throw StateError(
            'مفتاح قاعدة البيانات المشفرة غير متاح؛ أُبقيت الملفات كما هي.');
      }
      key = createDatabaseKey();
      await keyStorage.write(key);
    }

    if (backgroundWorker) {
      // Never migrate or reconcile files from a background engine.
      return OfflineStore(await _openEncrypted(
          encryptedPath, key, onCreate, onOpen, factory,
          backgroundWorker: true));
    }

    if (oldExists) {
      if (encryptedExists) {
        final encrypted =
            await _openEncrypted(encryptedPath, key, onCreate, onOpen, factory);
        if (await _legacyCopyVerified(encrypted)) {
          return OfflineStore(encrypted);
        }
        final old = await _openPlain(oldPath, legacyFactory);
        final matches = await _sameContents(old, encrypted);
        await old.close();
        final intact = await _integrityIsValid(encrypted);
        if (!matches || !intact) {
          await encrypted.close();
          throw StateError(
              'توجد نسختان محليتان مختلفتان؛ أُبقيت البيانات دون استبدال.');
        }
        await _recordLegacyCopyVerified(encrypted);
        return OfflineStore(encrypted);
      }

      final tempPath = '$encryptedPath.migrating';
      final tempFile = File(tempPath);
      if (await tempFile.exists()) {
        throw StateError(
            'توجد عملية نقل سابقة محفوظة في ملف مؤقت؛ أُبقيت الملفات كما هي للمراجعة.');
      }
      final old = await _openPlain(oldPath, legacyFactory);
      cipher.Database? encrypted;
      var oldClosed = false;
      try {
        encrypted =
            await _openEncrypted(tempPath, key, onCreate, onOpen, factory);
        await _copyAllTables(old, encrypted);
        if (!await _sameContents(old, encrypted) ||
            !await _integrityIsValid(encrypted)) {
          throw StateError('فشل التحقق من بيانات SQLite بعد التشفير.');
        }
        await encrypted.close();
        encrypted = null;
        await old.close();
        oldClosed = true;
        await tempFile.rename(encryptedPath);
        final verified =
            await _openEncrypted(encryptedPath, key, onCreate, onOpen, factory);
        if (!await _integrityIsValid(verified)) {
          await verified.close();
          throw StateError('فشل فحص سلامة قاعدة SQLCipher بعد النقل.');
        }
        await _recordLegacyCopyVerified(verified);
        return OfflineStore(verified);
      } catch (_) {
        try {
          await encrypted?.close();
        } catch (_) {}
        if (!oldClosed) {
          try {
            await old.close();
          } catch (_) {}
        }
        // Retain the source and any partial copy for recovery.
        rethrow;
      }
    }

    return OfflineStore(await _openEncrypted(
        encryptedPath, key, onCreate, onOpen, factory,
        backgroundWorker: backgroundWorker));
  }

  static Future<cipher.Database> _openEncrypted(
      String path,
      String key,
      cipher.OnDatabaseCreateFn onCreate,
      cipher.OnDatabaseOpenFn onOpen,
      cipher.DatabaseFactory? factory,
      {bool backgroundWorker = false}) {
    if (factory != null) {
      return factory.openDatabase(path,
          options: cipher.OpenDatabaseOptions(
              singleInstance: false,
              version: backgroundWorker ? null : 2,
              onCreate: backgroundWorker ? null : onCreate,
              onUpgrade: backgroundWorker ? null : (db, _, __) => onOpen(db),
              onOpen: backgroundWorker ? _validateWorkerSchema : onOpen));
    }
    return cipher.openDatabase(path,
        password: key,
        // Each engine owns its connection. Closing a worker must never close
        // a connection reused by the UI engine.
        singleInstance: false,
        version: backgroundWorker ? null : 2,
        onCreate: backgroundWorker ? null : onCreate,
        onUpgrade: backgroundWorker ? null : (db, _, __) => onOpen(db),
        onOpen: backgroundWorker ? _validateWorkerSchema : onOpen);
  }

  static Future<void> _validateWorkerSchema(cipher.Database db) async {
    await db.rawQuery('PRAGMA busy_timeout = 10000');
    // Background engines never create or upgrade the schema.
    for (final table in [..._tables, 'offline_sync_lock']) {
      final rows = await db.rawQuery(
          'SELECT name FROM sqlite_master WHERE type=? AND name=?',
          ['table', table]);
      if (rows.isEmpty) {
        throw StateError('Background sync deferred until initialization.');
      }
    }
  }

  static Future<void> _ensureColumn(cipher.Database db, String table,
      String column, String definition) async {
    final columns = await db.rawQuery('PRAGMA table_info("$table")');
    if (columns.any((row) => row['name'] == column)) return;
    await db.execute('ALTER TABLE "$table" ADD COLUMN "$column" $definition');
  }

  static Future<T> _serializeInitialization<T>(
      String path, Future<T> Function() action) async {
    final previous = _initializationTails[path] ?? Future<void>.value();
    final done = Completer<void>();
    _initializationTails[path] = done.future;
    await previous;
    RandomAccessFile? lockFile;
    try {
      if (path != cipher.inMemoryDatabasePath) {
        final file = File(path);
        await file.parent.create(recursive: true);
        lockFile = await file.open(mode: FileMode.append);
        // This OS file lock also serializes separate Dart isolates, including
        // the UI isolate and WorkManager worker.
        await lockFile.lock(FileLock.exclusive);
      }
      return await action();
    } finally {
      try {
        if (lockFile != null) {
          try {
            await lockFile.unlock();
          } finally {
            await lockFile.close();
          }
        }
      } finally {
        if (identical(_initializationTails[path], done.future)) {
          _initializationTails.remove(path);
        }
        done.complete();
      }
    }
  }

  static Future<void> _createSyncLock(cipher.Database db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS offline_sync_lock (
      lock_id INTEGER PRIMARY KEY CHECK(lock_id=1), owner TEXT NOT NULL, lease_until TEXT NOT NULL
    )''');

  static Future<bool> _legacyCopyVerified(cipher.Database db) async =>
      (await db.query('offline_cache',
              columns: ['cache_key'],
              where: 'user_uid=? AND cache_key=?',
              whereArgs: ['', 'legacy_copy_verified'],
              limit: 1))
          .isNotEmpty;

  static Future<void> _recordLegacyCopyVerified(cipher.Database db) async {
    await db.insert(
        'offline_cache',
        {
          'user_uid': '',
          'cache_key': 'legacy_copy_verified',
          'payload_json': '{"verified":true}',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: cipher.ConflictAlgorithm.replace);
  }

  static Future<plain.Database> _openPlain(
      String path, plain.DatabaseFactory? factory) {
    if (factory != null) {
      return factory.openDatabase(path,
          options: plain.OpenDatabaseOptions(readOnly: true));
    }
    return plain.openDatabase(path, readOnly: true);
  }

  static const _tables = [
    'transactions_local',
    'budgets_local',
    'categories_local',
    'offline_outbox',
    'offline_cache'
  ];

  static Future<void> _copyAllTables(
      plain.Database old, cipher.Database encrypted) async {
    await encrypted.transaction((txn) async {
      for (final table in _tables) {
        final rows =
            await old.rawQuery('SELECT * FROM "$table" ORDER BY rowid');
        for (final row in rows) {
          await txn.insert(table, Map<String, Object?>.from(row),
              conflictAlgorithm: cipher.ConflictAlgorithm.abort);
        }
      }
    });
  }

  static Future<bool> _sameContents(
      plain.Database old, cipher.Database encrypted) async {
    try {
      for (final table in _tables) {
        final oldRows =
            await old.rawQuery('SELECT * FROM "$table" ORDER BY rowid');
        final newRows =
            await encrypted.rawQuery('SELECT * FROM "$table" ORDER BY rowid');
        if (jsonEncode(oldRows) != jsonEncode(newRows)) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _integrityIsValid(cipher.Database database) async {
    try {
      final result = await database.rawQuery('PRAGMA integrity_check');
      return result.length == 1 && result.single.values.single == 'ok';
    } catch (_) {
      return false;
    }
  }

  static String newOperationId() {
    final random = Random.secure();
    final suffix =
        List.generate(20, (_) => random.nextInt(16).toRadixString(16)).join();
    return '${DateTime.now().microsecondsSinceEpoch}-$suffix';
  }

  static int cents(Object? value) {
    final amount = double.parse(value.toString());
    return (amount * 100).round();
  }

  static String amount(int cents) => (cents / 100).toStringAsFixed(2);

  Future<void> cache(String uid, String key, Object value) async {
    await db.insert(
        'offline_cache',
        {
          'user_uid': uid,
          'cache_key': key,
          'payload_json': jsonEncode(value),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: cipher.ConflictAlgorithm.replace);
  }

  Future<Map<String, dynamic>?> cached(String uid, String key) async {
    final rows = await db.query('offline_cache',
        where: 'user_uid = ? AND cache_key = ?',
        whereArgs: [uid, key],
        limit: 1);
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(
        jsonDecode(rows.single['payload_json']! as String) as Map);
  }

  Future<List<FinanceCategory>> categories(String uid) async {
    final rows = await db.query('categories_local',
        where: 'user_uid = ?', whereArgs: [uid], orderBy: 'type, name');
    return rows
        .map((row) => FinanceCategory(
            id: row['remote_id']! as int,
            name: row['name']! as String,
            type: row['type']! as String))
        .toList();
  }

  Future<void> putCategories(
      String uid, List<FinanceCategory> categories) async {
    await db.transaction((txn) async {
      for (final category in categories) {
        await txn.insert(
            'categories_local',
            {
              'user_uid': uid,
              'remote_id': category.id,
              'name': category.name,
              'type': category.type,
            },
            conflictAlgorithm: cipher.ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> replaceCategoryCache(
      String uid, List<FinanceCategory> categories) async {
    await db.transaction((txn) async {
      // Only the catalog cache is replaced. Financial rows and outbox
      // operations are retained, including unsynchronized changes.
      await txn
          .delete('categories_local', where: 'user_uid=?', whereArgs: [uid]);
      for (final category in categories) {
        await txn.insert('categories_local', {
          'user_uid': uid,
          'remote_id': category.id,
          'name': category.name,
          'type': category.type,
        });
      }
    });
  }

  Future<bool> hasLocalCategoryReferences(String uid, int categoryId) async {
    final rows = await db.rawQuery('''SELECT 1 FROM transactions_local
      WHERE user_uid=? AND category_id=?
      UNION ALL SELECT 1 FROM budgets_local
      WHERE user_uid=? AND category_id=? LIMIT 1''',
        [uid, categoryId, uid, categoryId]);
    return rows.isNotEmpty;
  }

  Future<List<FinanceTransaction>> transactions(String uid) async {
    final rows = await db.rawQuery('''SELECT t.*,
      EXISTS(SELECT 1 FROM offline_outbox o WHERE o.user_uid=t.user_uid AND o.entity='transaction' AND o.local_id=t.local_id AND o.status='pending') AS pending,
      EXISTS(SELECT 1 FROM offline_outbox o WHERE o.user_uid=t.user_uid AND o.entity='transaction' AND o.local_id=t.local_id AND o.status='conflict') AS conflict
      FROM transactions_local t WHERE t.user_uid=? AND t.deleted=0
      ORDER BY t.transaction_date DESC, t.local_id DESC''', [uid]);
    return rows
        .map((row) => FinanceTransaction(
              id: row['local_id']! as int,
              amount: (row['amount_cents']! as int) / 100,
              type: row['type']! as String,
              categoryId: row['category_id']! as int,
              note: row['note'] as String?,
              date: DateTime.parse(row['transaction_date']! as String),
              remoteId: row['remote_id'] as int?,
              updatedAt: row['remote_updated_at'] as String?,
              isPending: (row['pending']! as int) == 1,
              hasConflict: (row['conflict']! as int) == 1,
            ))
        .toList();
  }

  Future<List<FinanceBudget>> budgets(String uid) async {
    final rows = await db.rawQuery('''SELECT b.*,
      EXISTS(SELECT 1 FROM offline_outbox o WHERE o.user_uid=b.user_uid AND o.entity='budget' AND o.local_id=b.local_id AND o.status='pending') AS pending,
      EXISTS(SELECT 1 FROM offline_outbox o WHERE o.user_uid=b.user_uid AND o.entity='budget' AND o.local_id=b.local_id AND o.status='conflict') AS conflict
      FROM budgets_local b WHERE b.user_uid=? AND b.deleted=0
      ORDER BY b.year DESC, b.month DESC, b.category_id''', [uid]);
    final transactions = await this.transactions(uid);
    return rows.map((row) {
      final amountCents = row['amount_cents']! as int;
      final spentCents = transactions
          .where((tx) =>
              tx.type == 'expense' &&
              tx.date.year == row['year'] &&
              tx.date.month == row['month'] &&
              (row['category_id'] == null ||
                  tx.categoryId == row['category_id']))
          .fold<int>(0, (sum, tx) => sum + cents(tx.amount));
      return FinanceBudget(
        id: row['local_id']! as int,
        amount: amountCents / 100,
        month: row['month']! as int,
        year: row['year']! as int,
        categoryId: row['category_id'] as int?,
        spent: spentCents / 100,
        remaining: (amountCents - spentCents) / 100,
        usagePercent: amountCents == 0 ? 0 : spentCents * 100 / amountCents,
        remoteId: row['remote_id'] as int?,
        updatedAt: row['remote_updated_at'] as String?,
        isPending: (row['pending']! as int) == 1,
        hasConflict: (row['conflict']! as int) == 1,
      );
    }).toList();
  }

  Future<List<Map<String, Object?>>> outbox(String uid) =>
      db.query('offline_outbox',
          where: "user_uid=? AND status='pending'",
          whereArgs: [uid],
          orderBy: 'created_at, rowid');

  Future<List<Map<String, Object?>>> conflicts(String uid) =>
      db.query('offline_outbox',
          where: "user_uid=? AND status='conflict'",
          whereArgs: [uid],
          orderBy: 'created_at, rowid');

  Future<int> pendingCount(String uid) async =>
      cipher.Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COUNT(*) FROM offline_outbox WHERE user_uid=? AND status='pending'",
          [uid])) ??
      0;

  Future<int> conflictCount(String uid) async =>
      cipher.Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COUNT(*) FROM offline_outbox WHERE user_uid=? AND status='conflict'",
          [uid])) ??
      0;

  Future<bool> acquireSyncLock(String owner) async =>
      db.transaction((txn) async {
        final rows =
            await txn.query('offline_sync_lock', where: 'lock_id=1', limit: 1);
        final now = DateTime.now().toUtc();
        if (rows.isNotEmpty) {
          final leaseUntil =
              DateTime.tryParse(rows.single['lease_until']! as String);
          if (leaseUntil != null && leaseUntil.isAfter(now)) return false;
        }
        await txn.insert(
            'offline_sync_lock',
            {
              'lock_id': 1,
              'owner': owner,
              'lease_until':
                  now.add(const Duration(minutes: 10)).toIso8601String(),
            },
            conflictAlgorithm: cipher.ConflictAlgorithm.replace);
        return true;
      });

  Future<void> releaseSyncLock(String owner) => db.delete('offline_sync_lock',
      where: 'lock_id=1 AND owner=?', whereArgs: [owner]);

  Future<Map<String, Object?>?> transactionRow(String uid, int localId) async {
    final rows = await db.query('transactions_local',
        where: 'user_uid=? AND local_id=?',
        whereArgs: [uid, localId],
        limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  /// Read only the non-financial linkage needed by the pending-delete report.
  Future<Map<String, Object?>?> transactionLink(String uid, int localId) async {
    final rows = await db.query('transactions_local',
        columns: ['local_id', 'remote_id'],
        where: 'user_uid=? AND local_id=?',
        whereArgs: [uid, localId],
        limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<Map<String, Object?>?> budgetRow(String uid, int localId) async {
    final rows = await db.query('budgets_local',
        where: 'user_uid=? AND local_id=?',
        whereArgs: [uid, localId],
        limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<int> addTransaction(
          String uid, Map<String, Object?> payload, String operationId) async =>
      db.transaction((txn) async {
        final localId = await txn.insert('transactions_local', {
          'user_uid': uid,
          'amount_cents': cents(payload['amount']),
          'type': payload['type'],
          'category_id': payload['category_id'],
          'note': payload['note'],
          'transaction_date': payload['transaction_date'],
        });
        await _enqueue(txn, uid, 'transaction', localId, 'create', operationId,
            payload, null);
        return localId;
      });

  Future<void> _protectPending(cipher.Transaction txn, String uid,
      String entity, int localId, bool Function()? preservePending) async {
    if (preservePending == null || !preservePending()) return;
    final rows = await txn.query('offline_outbox',
        columns: ['operation_id'],
        where: 'user_uid=? AND entity=? AND local_id=?',
        whereArgs: [uid, entity, localId],
        limit: 1);
    if (rows.isNotEmpty) throw const PendingOperationProtected();
  }

  Future<void> updateTransaction(
          String uid, int localId, Map<String, Object?> payload,
          {bool Function()? preservePending}) async =>
      db.transaction((txn) async {
        await _protectPending(
            txn, uid, 'transaction', localId, preservePending);
        final rows = await txn.query('transactions_local',
            where: 'user_uid=? AND local_id=? AND deleted=0',
            whereArgs: [uid, localId],
            limit: 1);
        if (rows.isEmpty) throw StateError('المعاملة غير موجودة');
        final row = rows.single;
        await txn.update(
            'transactions_local',
            {
              'amount_cents': cents(payload['amount']),
              'type': payload['type'],
              'category_id': payload['category_id'],
              'note': payload['note'],
              'transaction_date': payload['transaction_date'],
            },
            where: 'user_uid=? AND local_id=?',
            whereArgs: [uid, localId]);
        await _saveOperation(txn, uid, 'transaction', localId, row['remote_id'],
            payload, row['remote_updated_at'] as String?);
      });

  Future<void> deleteTransaction(String uid, int localId,
          {bool Function()? preservePending}) async =>
      db.transaction((txn) async {
        await _protectPending(
            txn, uid, 'transaction', localId, preservePending);
        final rows = await txn.query('transactions_local',
            where: 'user_uid=? AND local_id=? AND deleted=0',
            whereArgs: [uid, localId],
            limit: 1);
        if (rows.isEmpty) return;
        final row = rows.single;
        if (row['remote_id'] == null) {
          await txn.delete('offline_outbox',
              where: "user_uid=? AND entity='transaction' AND local_id=?",
              whereArgs: [uid, localId]);
          await txn.delete('transactions_local',
              where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
          return;
        }
        await txn.update('transactions_local', {'deleted': 1},
            where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
        await _saveOperation(txn, uid, 'transaction', localId, row['remote_id'],
            const {}, row['remote_updated_at'] as String?,
            action: 'delete');
      });

  Future<int> saveBudget(String uid, int? localId, Map<String, Object?> payload,
          String operationId,
          {bool Function()? preservePending}) async =>
      db.transaction((txn) async {
        if (localId == null) {
          final id = await txn.insert('budgets_local', {
            'user_uid': uid,
            'amount_cents': cents(payload['amount']),
            'month': payload['month'],
            'year': payload['year'],
            'category_id': payload['category_id'],
          });
          await _enqueue(
              txn, uid, 'budget', id, 'create', operationId, payload, null);
          return id;
        }
        await _protectPending(txn, uid, 'budget', localId, preservePending);
        final rows = await txn.query('budgets_local',
            where: 'user_uid=? AND local_id=? AND deleted=0',
            whereArgs: [uid, localId],
            limit: 1);
        if (rows.isEmpty) throw StateError('الميزانية غير موجودة');
        final row = rows.single;
        await txn.update(
            'budgets_local',
            {
              'amount_cents': cents(payload['amount']),
              'month': payload['month'],
              'year': payload['year'],
              'category_id': payload['category_id'],
            },
            where: 'user_uid=? AND local_id=?',
            whereArgs: [uid, localId]);
        await _saveOperation(txn, uid, 'budget', localId, row['remote_id'],
            payload, row['remote_updated_at'] as String?);
        return localId;
      });

  Future<void> deleteBudget(String uid, int localId,
          {bool Function()? preservePending}) async =>
      db.transaction((txn) async {
        await _protectPending(txn, uid, 'budget', localId, preservePending);
        final rows = await txn.query('budgets_local',
            where: 'user_uid=? AND local_id=? AND deleted=0',
            whereArgs: [uid, localId],
            limit: 1);
        if (rows.isEmpty) return;
        final row = rows.single;
        if (row['remote_id'] == null) {
          await txn.delete('offline_outbox',
              where: "user_uid=? AND entity='budget' AND local_id=?",
              whereArgs: [uid, localId]);
          await txn.delete('budgets_local',
              where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
          return;
        }
        await txn.update('budgets_local', {'deleted': 1},
            where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
        await _saveOperation(txn, uid, 'budget', localId, row['remote_id'],
            const {}, row['remote_updated_at'] as String?,
            action: 'delete');
      });

  Future<void> _saveOperation(
      cipher.Transaction txn,
      String uid,
      String entity,
      int localId,
      Object? remoteId,
      Map<String, Object?> payload,
      String? baseUpdatedAt,
      {String action = 'update'}) async {
    final pending = await txn.query('offline_outbox',
        where: "user_uid=? AND entity=? AND local_id=? AND status='pending'",
        whereArgs: [uid, entity, localId],
        limit: 1);
    if (pending.isNotEmpty && pending.single['action'] == 'create') {
      if (action == 'delete') {
        await txn.delete('offline_outbox',
            where: 'operation_id=?',
            whereArgs: [pending.single['operation_id']]);
        await txn.delete(
            entity == 'transaction' ? 'transactions_local' : 'budgets_local',
            where: 'user_uid=? AND local_id=?',
            whereArgs: [uid, localId]);
      } else {
        await txn.update(
            'offline_outbox', {'payload_json': jsonEncode(payload)},
            where: 'operation_id=?',
            whereArgs: [pending.single['operation_id']]);
      }
      return;
    }
    if (pending.isNotEmpty && pending.single['action'] == 'update') {
      await txn.update('offline_outbox',
          {'action': action, 'payload_json': jsonEncode(payload)},
          where: 'operation_id=?', whereArgs: [pending.single['operation_id']]);
      return;
    }
    if (pending.isNotEmpty) {
      throw StateError('السجل لديه تعارض مزامنة يحتاج إلى حل');
    }
    await _enqueue(txn, uid, entity, localId, action,
        OfflineStore.newOperationId(), payload, baseUpdatedAt);
  }

  Future<void> _enqueue(
          cipher.Transaction txn,
          String uid,
          String entity,
          int localId,
          String action,
          String operationId,
          Map<String, Object?> payload,
          String? baseUpdatedAt) =>
      txn.insert('offline_outbox', {
        'operation_id': operationId,
        'user_uid': uid,
        'entity': entity,
        'local_id': localId,
        'action': action,
        'payload_json': jsonEncode(payload),
        'base_updated_at': baseUpdatedAt,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'status': 'pending',
      });

  Future<void> upsertTransaction(
          String uid, Map<String, dynamic> remote) async =>
      db.transaction((txn) async {
        final remoteId = (remote['id'] as num).toInt();
        final existing = await txn.query('transactions_local',
            where: 'user_uid=? AND remote_id=?',
            whereArgs: [uid, remoteId],
            limit: 1);
        if (existing.isNotEmpty) {
          final localId = existing.single['local_id'];
          final pending = await txn.query('offline_outbox',
              where: "user_uid=? AND entity='transaction' AND local_id=?",
              whereArgs: [uid, localId],
              limit: 1);
          if (pending.isNotEmpty) return;
          await txn.update(
              'transactions_local',
              {
                'amount_cents': cents(remote['amount']),
                'type': remote['type'],
                'category_id': remote['category_id'],
                'note': remote['note'],
                'transaction_date': remote['transaction_date'],
                'remote_updated_at': remote['updated_at'],
                'deleted': 0,
              },
              where: 'user_uid=? AND local_id=?',
              whereArgs: [uid, localId]);
          return;
        }
        await txn.insert(
            'transactions_local',
            {
              'user_uid': uid,
              'remote_id': remoteId,
              'amount_cents': cents(remote['amount']),
              'type': remote['type'],
              'category_id': remote['category_id'],
              'note': remote['note'],
              'transaction_date': remote['transaction_date'],
              'remote_updated_at': remote['updated_at'],
            },
            conflictAlgorithm: cipher.ConflictAlgorithm.ignore);
      });

  Future<void> upsertBudget(String uid, Map<String, dynamic> remote) async =>
      db.transaction((txn) async {
        final remoteId = (remote['id'] as num).toInt();
        final existing = await txn.query('budgets_local',
            where: 'user_uid=? AND remote_id=?',
            whereArgs: [uid, remoteId],
            limit: 1);
        if (existing.isNotEmpty) {
          final localId = existing.single['local_id'];
          final pending = await txn.query('offline_outbox',
              where: "user_uid=? AND entity='budget' AND local_id=?",
              whereArgs: [uid, localId],
              limit: 1);
          if (pending.isNotEmpty) return;
          await txn.update(
              'budgets_local',
              {
                'amount_cents': cents(remote['amount']),
                'month': remote['month'],
                'year': remote['year'],
                'category_id': remote['category_id'],
                'remote_updated_at': remote['updated_at'],
                'deleted': 0,
              },
              where: 'user_uid=? AND local_id=?',
              whereArgs: [uid, localId]);
          return;
        }
        await txn.insert(
            'budgets_local',
            {
              'user_uid': uid,
              'remote_id': remoteId,
              'amount_cents': cents(remote['amount']),
              'month': remote['month'],
              'year': remote['year'],
              'category_id': remote['category_id'],
              'remote_updated_at': remote['updated_at'],
            },
            conflictAlgorithm: cipher.ConflictAlgorithm.ignore);
      });

  Future<void> resolveConflictUsingServer(String operationId, String uid,
          String entity, int localId, Map<String, dynamic>? remote) async =>
      db.transaction((txn) async {
        final table =
            entity == 'transaction' ? 'transactions_local' : 'budgets_local';
        if (remote == null) {
          await txn.delete(table,
              where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
        } else if (entity == 'transaction') {
          await txn.update(
              table,
              {
                'amount_cents': cents(remote['amount']),
                'type': remote['type'],
                'category_id': remote['category_id'],
                'note': remote['note'],
                'transaction_date': remote['transaction_date'],
                'remote_updated_at': remote['updated_at'],
                'deleted': 0,
              },
              where: 'user_uid=? AND local_id=?',
              whereArgs: [uid, localId]);
        } else {
          await txn.update(
              table,
              {
                'amount_cents': cents(remote['amount']),
                'month': remote['month'],
                'year': remote['year'],
                'category_id': remote['category_id'],
                'remote_updated_at': remote['updated_at'],
                'deleted': 0,
              },
              where: 'user_uid=? AND local_id=?',
              whereArgs: [uid, localId]);
        }
        await txn.delete('offline_outbox',
            where: 'operation_id=? AND user_uid=?',
            whereArgs: [operationId, uid]);
      });

  Future<void> markSynced(
      {required String operationId,
      required String uid,
      required String entity,
      required int localId,
      required String action,
      int? remoteId,
      String? updatedAt}) async {
    await db.transaction((txn) async {
      final table =
          entity == 'transaction' ? 'transactions_local' : 'budgets_local';
      if (action == 'delete') {
        await txn.delete(table,
            where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
      } else {
        final values = <String, Object?>{'remote_updated_at': updatedAt};
        if (remoteId != null) values['remote_id'] = remoteId;
        await txn.update(table, values,
            where: 'user_uid=? AND local_id=?', whereArgs: [uid, localId]);
      }
      await txn.delete('offline_outbox',
          where: 'operation_id=? AND user_uid=?',
          whereArgs: [operationId, uid]);
    });
  }

  Future<Map<String, Object?>?> outboxItem(
      String operationId, String uid) async {
    final rows = await db.query('offline_outbox',
        where: 'operation_id=? AND user_uid=?',
        whereArgs: [operationId, uid],
        limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> markConflict(String operationId, String error) =>
      db.update('offline_outbox', {'status': 'conflict', 'error': error},
          where: 'operation_id=?', whereArgs: [operationId]);

  Future<void> setPending(String operationId, {String? baseUpdatedAt}) =>
      db.update(
          'offline_outbox',
          {
            'status': 'pending',
            'error': null,
            if (baseUpdatedAt != null) 'base_updated_at': baseUpdatedAt
          },
          where: 'operation_id=?',
          whereArgs: [operationId]);

  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closing = true;
    _closeFuture = () async {
      if (_activeLeases > 0) {
        developer.log('operation=close_wait active_leases=$_activeLeases',
            name: 'PersonalFinanceAI.SQLite');
        _idleCompleter ??= Completer<void>();
        await _idleCompleter!.future;
      }
      await db.close();
      developer.log('operation=close', name: 'PersonalFinanceAI.SQLite');
    }();
    return _closeFuture!;
  }
}
