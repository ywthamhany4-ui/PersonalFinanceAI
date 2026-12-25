import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as plain;
import 'package:personal_finance_ai/core/offline/offline_database_key.dart';
import 'package:personal_finance_ai/core/offline/offline_store.dart';
import 'package:personal_finance_ai/models/finance_category.dart';

class _MemoryKeyStore implements OfflineDatabaseKeyStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android SQLCipher migrates legacy DB and reopens encrypted data',
      (tester) async {
    final directory = await plain.getDatabasesPath();
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final legacyPath = p.join(directory, 'migration-test-$suffix.db');
    final encryptedPath = p.join(directory, 'migration-test-$suffix.enc.db');
    final legacy = await plain.openDatabase(legacyPath,
        options: plain.OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute('''CREATE TABLE transactions_local (
                local_id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_uid TEXT NOT NULL, remote_id INTEGER,
                amount_cents INTEGER NOT NULL, type TEXT NOT NULL,
                category_id INTEGER NOT NULL, note TEXT,
                transaction_date TEXT NOT NULL,
                remote_updated_at TEXT, deleted INTEGER NOT NULL DEFAULT 0)''');
            }));
    await legacy.insert('transactions_local', {
      'user_uid': 'integration-user',
      'amount_cents': 4525,
      'type': 'expense',
      'category_id': 9,
      'note': 'legacy row',
      'transaction_date': '2026-12-20',
    });
    await legacy.close();

    final keys = _MemoryKeyStore();
    final store = await OfflineStore.open(
      databasePath: legacyPath,
      encryptedDatabasePath: encryptedPath,
      keyStore: keys,
    );
    expect((await store.transactions('integration-user')).single.amount, 45.25);
    await store.putCategories('integration-user', const [
      FinanceCategory(id: 9, name: 'اختبار', type: 'expense'),
    ]);
    await store.addTransaction(
        'integration-user',
        {
          'amount': '12.50',
          'type': 'expense',
          'category_id': 9,
          'note': 'new row',
          'transaction_date': '2026-12-21',
        },
        'android-sqlcipher-idem');
    await store.saveBudget(
        'integration-user',
        null,
        {
          'amount': '100.00',
          'month': 12,
          'year': 2026,
          'category_id': 9,
        },
        'android-budget-idem');
    await store.cache('integration-user', 'dashboard', {'income': '1.00'});
    expect(await store.pendingCount('integration-user'), 2);
    await store.close();

    expect(await File(legacyPath).exists(), isFalse);
    expect(await File(encryptedPath).exists(), isTrue);
    final reopened = await OfflineStore.open(
      databasePath: legacyPath,
      encryptedDatabasePath: encryptedPath,
      keyStore: keys,
    );
    expect((await reopened.transactions('integration-user')).length, 2);
    expect((await reopened.budgets('integration-user')).single.amount, 100);
    expect(
        (await reopened.categories('integration-user')).single.name, 'اختبار');
    expect((await reopened.cached('integration-user', 'dashboard'))?['income'],
        '1.00');
    await reopened.close();

    for (final path in [legacyPath, encryptedPath]) {
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final file = File('$path$suffix');
        if (await file.exists()) await file.delete();
      }
    }
  });
}
