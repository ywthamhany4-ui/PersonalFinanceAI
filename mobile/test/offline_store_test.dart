import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:personal_finance_ai/core/offline/offline_store.dart';
import 'package:personal_finance_ai/core/offline/offline_database_key.dart';
import 'package:personal_finance_ai/models/finance_category.dart';

class MemoryKeyStore implements OfflineDatabaseKeyStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
}

void main() {
  late OfflineStore store;
  setUpAll(() {
    sqfliteFfiInit();
  });
  setUp(() async {
    store = await OfflineStore.open(
        factory: databaseFactoryFfi, databasePath: inMemoryDatabasePath);
  });
  tearDown(() async {
    await store.close();
  });

  test('offline creates stay scoped to their Firebase user and queue once',
      () async {
    final payload = {
      'amount': '12.34',
      'type': 'expense',
      'category_id': 2,
      'note': 'غداء',
      'transaction_date': '2026-04-03'
    };
    await store.addTransaction('uid-a', payload, 'idem-1');
    expect((await store.transactions('uid-a')).single.amount, 12.34);
    expect(await store.transactions('uid-b'), isEmpty);
    expect(await store.pendingCount('uid-a'), 1);
    expect(await store.pendingCount('uid-b'), 0);
  });

  test(
      'multiple local edits coalesce and deleting an unsynced create cancels it',
      () async {
    final payload = {
      'amount': '4.00',
      'type': 'expense',
      'category_id': 1,
      'note': null,
      'transaction_date': '2026-04-03'
    };
    final id = await store.addTransaction('uid-a', payload, 'idem-2');
    await store.updateTransaction('uid-a', id, {...payload, 'amount': '5.00'});
    expect(await store.pendingCount('uid-a'), 1);
    expect((await store.transactions('uid-a')).single.amount, 5.00);
    await store.deleteTransaction('uid-a', id);
    expect(await store.pendingCount('uid-a'), 0);
    expect(await store.transactions('uid-a'), isEmpty);
  });

  test('local budget writes are private to their owner', () async {
    await store.saveBudget(
        'uid-a',
        null,
        {'amount': '100.00', 'month': 4, 'year': 2026, 'category_id': null},
        'idem-3');
    expect((await store.budgets('uid-a')).single.amount, 100);
    expect(await store.budgets('uid-b'), isEmpty);
  });

  test('legacy migration verifies and retains the original database', () async {
    final directory =
        await Directory.systemTemp.createTemp('finance-db-migration-');
    final oldPath = '${directory.path}${Platform.pathSeparator}old.db';
    final encryptedPath =
        '${directory.path}${Platform.pathSeparator}encrypted.db';
    final old = await OfflineStore.open(
        factory: databaseFactoryFfi, databasePath: oldPath);
    await old.putCategories('uid-migrate', const [
      FinanceCategory(id: 3, name: 'راتب', type: 'income'),
      FinanceCategory(id: 4, name: 'طعام', type: 'expense'),
    ]);
    await old.addTransaction(
        'uid-migrate',
        {
          'amount': '33.25',
          'type': 'expense',
          'category_id': 4,
          'note': 'test',
          'transaction_date': '2026-12-20',
        },
        'migration-idem-key');
    await old.saveBudget(
        'uid-migrate',
        null,
        {
          'amount': '300.00',
          'month': 12,
          'year': 2026,
          'category_id': 4,
        },
        'budget-idem-key');
    await old.cache('uid-migrate', 'dashboard', {'income': '10.00'});
    await old.close();

    final keys = MemoryKeyStore();
    final migrated = await OfflineStore.open(
      factory: databaseFactoryFfi,
      legacyFactory: databaseFactoryFfi,
      databasePath: oldPath,
      encryptedDatabasePath: encryptedPath,
      keyStore: keys,
    );
    expect(await File(oldPath).exists(), isTrue);
    expect(keys.value, hasLength(64));
    expect((await migrated.transactions('uid-migrate')).single.amount, 33.25);
    expect((await migrated.budgets('uid-migrate')).single.amount, 300);
    expect(
        (await migrated.categories('uid-migrate'))
            .map((item) => item.type)
            .toSet(),
        {'income', 'expense'});
    expect((await migrated.outbox('uid-migrate')).length, 2);
    expect((await migrated.cached('uid-migrate', 'dashboard'))?['income'],
        '10.00');
    await migrated.close();
    final reopened = await OfflineStore.open(
      factory: databaseFactoryFfi,
      legacyFactory: databaseFactoryFfi,
      databasePath: oldPath,
      encryptedDatabasePath: encryptedPath,
      keyStore: keys,
    );
    expect((await reopened.outbox('uid-migrate')).length, 2);
    expect(await File(oldPath).exists(), isTrue);
    await reopened.close();
    await directory.delete(recursive: true);
  });

  test('failed legacy migration keeps the original database intact', () async {
    final directory =
        await Directory.systemTemp.createTemp('finance-db-failure-');
    final oldPath = '${directory.path}${Platform.pathSeparator}old.db';
    final encryptedPath =
        '${directory.path}${Platform.pathSeparator}encrypted.db';
    final emptyLegacy = await databaseFactoryFfi.openDatabase(oldPath);
    await emptyLegacy.close();
    await expectLater(
      OfflineStore.open(
        factory: databaseFactoryFfi,
        legacyFactory: databaseFactoryFfi,
        databasePath: oldPath,
        encryptedDatabasePath: encryptedPath,
        keyStore: MemoryKeyStore(),
      ),
      throwsA(isA<Exception>()),
    );
    expect(await File(oldPath).exists(), isTrue);
    await directory.delete(recursive: true);
  });

  test('version 1 local schema upgrades in place without losing rows',
      () async {
    final directory = await Directory.systemTemp.createTemp('finance-v1-');
    final path = '${directory.path}${Platform.pathSeparator}v1.db';
    final old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute('''CREATE TABLE transactions_local (
                local_id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_uid TEXT NOT NULL, remote_id INTEGER,
                amount_cents INTEGER NOT NULL, type TEXT NOT NULL,
                category_id INTEGER NOT NULL, note TEXT,
                transaction_date TEXT NOT NULL)''');
              await db.insert('transactions_local', {
                'user_uid': 'uid-upgrade',
                'amount_cents': 9876,
                'type': 'expense',
                'category_id': 4,
                'note': 'kept',
                'transaction_date': '2026-12-20',
              });
            }));
    await old.close();
    final upgraded = await OfflineStore.open(
        factory: databaseFactoryFfi, databasePath: path);
    expect((await upgraded.transactions('uid-upgrade')).single.amount, 98.76);
    expect((await upgraded.transactions('uid-upgrade')).single.note, 'kept');
    await upgraded.close();
    await directory.delete(recursive: true);
  });

  test('concurrent opens serialize and PRAGMA busy_timeout initializes',
      () async {
    final directory = await Directory.systemTemp.createTemp('finance-open-');
    final path = '${directory.path}${Platform.pathSeparator}shared.db';
    final opened = await Future.wait(List.generate(
        4,
        (_) => OfflineStore.open(
            factory: databaseFactoryFfi, databasePath: path)));
    for (final item in opened) {
      final result = await item.db.rawQuery('PRAGMA busy_timeout');
      expect(result.single.values.single, 10000);
    }
    for (final item in opened) {
      await item.close();
    }
    await directory.delete(recursive: true);
  });

  test('background worker defers instead of creating a missing database',
      () async {
    final directory = await Directory.systemTemp.createTemp('finance-worker-');
    final path = '${directory.path}${Platform.pathSeparator}not-ready.db';
    await expectLater(
      OfflineStore.open(
        factory: databaseFactoryFfi,
        databasePath: path,
        backgroundWorker: true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await File(path).exists(), isFalse);
    await directory.delete(recursive: true);
  });

  test('worker closing its connection leaves foreground usable', () async {
    final directory =
        await Directory.systemTemp.createTemp('finance-connections-');
    final path = '${directory.path}${Platform.pathSeparator}shared.db';
    final foreground = await OfflineStore.open(
        factory: databaseFactoryFfi, databasePath: path);
    final worker = await OfflineStore.open(
        factory: databaseFactoryFfi,
        databasePath: path,
        backgroundWorker: true);
    await worker.close();
    await foreground.putCategories('uid-a', [
      const FinanceCategory(id: 1, name: 'راتب', type: 'income'),
    ]);
    expect((await foreground.categories('uid-a')).single.name, 'راتب');
    await foreground.close();
    await directory.delete(recursive: true);
  });

  test('catalog refresh replaces only the selected cache', () async {
    await store.putCategories('uid-a', [
      const FinanceCategory(id: 1, name: 'قديم', type: 'expense'),
    ]);
    await store.putCategories('uid-b', [
      const FinanceCategory(id: 2, name: 'دخل', type: 'income'),
    ]);
    await store.replaceCategoryCache('uid-a', [
      const FinanceCategory(id: 3, name: 'جديد', type: 'expense'),
    ]);
    expect((await store.categories('uid-a')).single.id, 3);
    expect((await store.categories('uid-b')).single.id, 2);
  });

  test('close waits until an active store lease completes', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    var operationFinished = false;
    final operation = store.withLease(() async {
      entered.complete();
      await release.future;
      operationFinished = true;
    });
    await entered.future;
    var closeFinished = false;
    final close = store.close().then((_) => closeFinished = true);
    await Future<void>.delayed(Duration.zero);
    expect(closeFinished, isFalse);
    release.complete();
    await operation;
    await close;
    expect(operationFinished, isTrue);
    expect(closeFinished, isTrue);
  });
}
