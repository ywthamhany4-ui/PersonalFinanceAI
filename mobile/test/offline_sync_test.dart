import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:personal_finance_ai/core/network/api_client.dart';
import 'package:personal_finance_ai/core/network/notifications_repository.dart';
import 'package:personal_finance_ai/core/offline/offline_finance_service.dart';
import 'package:personal_finance_ai/core/offline/offline_store.dart';
import 'package:personal_finance_ai/core/offline/offline_background_sync.dart';
import 'package:personal_finance_ai/core/offline/sync_diagnostics.dart';
import 'package:personal_finance_ai/core/offline/sync_pause_store.dart';
import 'package:personal_finance_ai/core/validation/finance_validation.dart';
import 'package:personal_finance_ai/models/finance_category.dart';
import 'package:personal_finance_ai/core/network/transactions_repository.dart';
import 'package:personal_finance_ai/providers/transactions_provider.dart';
import 'package:personal_finance_ai/providers/dashboard_provider.dart';
import 'package:personal_finance_ai/providers/budgets_provider.dart';
import 'package:personal_finance_ai/providers/analytics_provider.dart';
import 'package:personal_finance_ai/core/network/budgets_repository.dart';
import 'package:personal_finance_ai/core/network/analytics_repository.dart';

class MemorySyncPauseStore implements SyncPauseStore {
  MemorySyncPauseStore(this.paused);
  bool paused;
  @override
  Future<bool> isPaused() async => paused;
  @override
  Future<void> setPaused(bool value) async => paused = value;
}

class SyncAdapter implements HttpClientAdapter {
  int creates = 0;
  bool fail = false;
  bool emptyCategories = false;
  String? lastIdempotencyKey;
  String? lastAuthorization;
  final authorizations = <String?>[];
  final requests = <String>[];
  final correlationIds = <String?>[];
  Completer<void>? blockCreate;
  Completer<void>? createStarted;
  Completer<void>? blockReads;
  String? failingPath;
  int failureStatus = 500;
  bool invalidAnalytics = false;
  bool repeatPages = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    authorizations.add(options.headers['Authorization'] as String?);
    requests.add('${options.method} ${options.path}');
    if (options.method == 'POST') {
      correlationIds.add(options.headers['X-Sync-Correlation-ID'] as String?);
    }
    if (failingPath == options.path) {
      if (options.method == 'POST') {
        lastIdempotencyKey = options.headers['Idempotency-Key'] as String?;
      }
      return ResponseBody.fromString('{"detail":"test failure"}', failureStatus,
          headers: {
            'content-type': ['application/json']
          });
    }
    if (invalidAnalytics && options.path.endsWith('/analytics/report')) {
      return ResponseBody.fromString('{"unexpected":true}', 200, headers: {
        'content-type': ['application/json']
      });
    }
    if (options.path.endsWith('/notifications')) {
      return ResponseBody.fromString(
          jsonEncode({
            'items': [
              {
                'id': 1,
                'title': 'تنبيه',
                'body': 'تم تجاوز الميزانية',
                'kind': 'budget_overspend',
                'is_read': false,
                'created_at': '2026-12-22T10:00:00Z',
              }
            ],
            'unread_count': 1,
          }),
          200,
          headers: {
            'content-type': ['application/json']
          });
    }
    if (options.method == 'POST' && options.path.endsWith('/transactions')) {
      creates++;
      lastIdempotencyKey = options.headers['Idempotency-Key'] as String?;
      lastAuthorization = options.headers['Authorization'] as String?;
      if (blockCreate != null) {
        createStarted?.complete();
        var wasCancelled = false;
        await Future.any<void>([
          blockCreate!.future,
          if (cancelFuture != null)
            cancelFuture.then((_) {
              wasCancelled = true;
            }),
        ]);
        if (wasCancelled) {
          throw DioException.requestCancelled(
              requestOptions: options, reason: 'account changed');
        }
      }
      if (fail) {
        throw DioException(
            requestOptions: options, type: DioExceptionType.connectionError);
      }
      return ResponseBody.fromString(
          jsonEncode({
            'id': 44,
            'amount': '22.50',
            'type': 'expense',
            'category_id': 1,
            'note': null,
            'transaction_date': '2026-12-22',
            'updated_at': '2026-12-22T10:00:00Z'
          }),
          201,
          headers: {
            'content-type': ['application/json']
          });
    }
    if (options.path.endsWith('/transactions')) {
      if (blockReads != null) await blockReads!.future;
      if (repeatPages) {
        return ResponseBody.fromString(
            jsonEncode(List.generate(
                100,
                (i) => {
                      'id': i + 1,
                      'amount': '1.00',
                      'type': 'expense',
                      'category_id': 1,
                      'note': null,
                      'transaction_date': '2026-12-22',
                    })),
            200,
            headers: {
              'content-type': ['application/json']
            });
      }
      return ResponseBody.fromString('[]', 200, headers: {
        'content-type': ['application/json']
      });
    }
    if (options.path.endsWith('/categories')) {
      if (emptyCategories) {
        return ResponseBody.fromString('[]', 200, headers: {
          'content-type': ['application/json']
        });
      }
      return ResponseBody.fromString(
          jsonEncode([
            {'id': 8, 'name': 'راتب', 'type': 'income'},
            {'id': 9, 'name': 'طعام', 'type': 'expense'},
          ]),
          200,
          headers: {
            'content-type': ['application/json']
          });
    }
    if (options.path.endsWith('/budgets')) {
      return ResponseBody.fromString('[]', 200, headers: {
        'content-type': ['application/json']
      });
    }
    return ResponseBody.fromString('{}', 200, headers: {
      'content-type': ['application/json']
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late OfflineStore store;
  late SyncAdapter adapter;
  late OfflineFinanceService service;
  late ApiClient api;
  late String activeUid;
  late StreamController<String?> uidChanges;
  late List<Map<String, Object?>> diagnosticEvents;
  late MemorySyncPauseStore pauseStore;
  Future<void> seedValidationCatalog() => store.putCategories(activeUid, const [
        FinanceCategory(id: 1, name: 'مصروف تجريبي', type: 'expense'),
        FinanceCategory(id: 9, name: 'مصروف آخر', type: 'expense'),
        FinanceCategory(id: 2, name: 'دخل تجريبي', type: 'income'),
      ]);
  setUpAll(() => sqfliteFfiInit());
  setUp(() async {
    activeUid = 'uid-a';
    uidChanges = StreamController<String?>.broadcast(sync: true);
    diagnosticEvents = [];
    pauseStore = MemorySyncPauseStore(false);
    store = await OfflineStore.open(
        factory: databaseFactoryFfi, databasePath: inMemoryDatabasePath);
    adapter = SyncAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = adapter;
    api = ApiClient(
      client: dio,
      uidProvider: () => activeUid,
      tokenProvider: ({required forceRefresh}) async =>
          'test-firebase-id-token-$activeUid',
    );
    service = OfflineFinanceService(
        store: store,
        apiClient: api,
        uidReader: () => activeUid,
        tokenReader: (uid) async => 'test-firebase-id-token-$uid',
        syncDiagnostics: SyncDiagnostics(sink: diagnosticEvents.add),
        syncPauseStore: pauseStore,
        authUidChanges: () => uidChanges.stream);
  });
  tearDown(() async {
    await service.shutdown();
    await uidChanges.close();
    await store.close();
  });

  test('views show local data without waiting for a slow API', () async {
    await store.addTransaction(
        'uid-a',
        {
          'amount': '12.34',
          'type': 'expense',
          'category_id': 1,
          'note': null,
          'transaction_date': DateTime.now().toIso8601String().split('T').first,
        },
        'local-view-test');
    adapter.blockReads = Completer<void>();
    service.isOnline = true;
    final transactions = TransactionsProvider(
        repository: OfflineTransactionsRepository(service));
    final dashboard =
        DashboardProvider(repository: OfflineDashboardRepository(service));
    final budgets =
        BudgetsProvider(repository: OfflineBudgetsRepository(service));
    final analytics =
        AnalyticsProvider(repository: OfflineAnalyticsRepository(service));
    await transactions.load().timeout(const Duration(seconds: 2));
    await dashboard.load().timeout(const Duration(seconds: 2));
    await budgets.load().timeout(const Duration(seconds: 2));
    await analytics.load().timeout(const Duration(seconds: 2));
    expect(transactions.transactions.single.amount, 12.34);
    expect(dashboard.summary!.expenses, 12.34);
    expect(transactions.isLoading, isFalse);
    expect(dashboard.isLoading, isFalse);
    adapter.blockReads!.complete();
    await service.waitForSyncIdle();
    await service.requestAnalyticsRefresh(
        analytics.selectedMonth.month, analytics.selectedMonth.year);
    transactions.dispose();
    dashboard.dispose();
    budgets.dispose();
    analytics.dispose();
  });

  test('validation and read-only report preserve existing pending operations',
      () async {
    await seedValidationCatalog();
    await store.addTransaction(
        'uid-a',
        {
          'amount': '1.00',
          'type': 'income',
          'category_id': 1,
          'note': 'synthetic-private-note',
          'transaction_date': '2026-12-25',
        },
        'synthetic-original-key');
    final before = await store.outbox('uid-a');
    await expectLater(
        service.createTransaction(
            amount: 0,
            type: 'expense',
            categoryId: 1,
            note: null,
            date: DateTime(2026, 12, 25)),
        throwsA(isA<FinanceValidationException>()));
    await expectLater(
        service.saveBudget(amount: 20, month: 12, year: 2026, categoryId: 2),
        throwsA(isA<FinanceValidationException>()
            .having((e) => e.issue, 'issue', FinanceIssue.categoryMismatch)));
    final report = await service.pendingValidationReport();
    expect(report.single.operation, 'transaction.create');
    expect(report.single.issues, contains(FinanceIssue.categoryMismatch));
    expect(report.single.status, 'invalid_locally');
    expect(await store.outbox('uid-a'), before);
    expect(adapter.requests, isEmpty);
  });

  test(
      'paused foreground and worker never transmit or change pending operations',
      () async {
    await seedValidationCatalog();
    final transactionId = await store.addTransaction(
        'uid-a',
        {
          'amount': '1.00',
          'type': 'expense',
          'category_id': 1,
          'note': null,
          'transaction_date': '2026-12-25',
        },
        'original-transaction-key');
    final budgetId = await store.saveBudget(
        'uid-a',
        null,
        {
          'amount': '10.00',
          'month': 12,
          'year': 2026,
          'category_id': 1,
        },
        'original-budget-key');
    final before = await store.outbox('uid-a');
    await service.setSyncPaused(true);
    service.isOnline = true;
    service.requestRefresh();
    await service.syncNow();
    await service.requestAnalyticsRefresh(12, 2026);
    final worker = OfflineFinanceService(
        store: store,
        apiClient: api,
        uidReader: () => activeUid,
        tokenReader: (uid) async => 'test-token',
        syncPauseStore: pauseStore,
        backgroundWorker: true)
      ..isOnline = true;
    try {
      await worker.syncNow();
      expect(await service.pendingValidationReport(), hasLength(2));
      await expectLater(service.deleteTransaction(transactionId),
          throwsA(isA<PendingOperationProtected>()));
      await expectLater(
          service.updateTransaction(transactionId,
              amount: 2,
              type: 'expense',
              categoryId: 1,
              note: null,
              date: DateTime(2026, 12, 25)),
          throwsA(isA<PendingOperationProtected>()));
      await expectLater(service.deleteBudget(budgetId),
          throwsA(isA<PendingOperationProtected>()));
      await expectLater(
          service.saveBudget(
              id: budgetId, amount: 20, month: 12, year: 2026, categoryId: 1),
          throwsA(isA<PendingOperationProtected>()));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(adapter.requests, isEmpty);
      expect(await store.outbox('uid-a'), before);
      await service.setSyncPaused(false);
      expect(service.syncPaused, isFalse);
      expect(adapter.requests, isEmpty,
          reason: 'Resume alone must not start sync');
      expect(await store.outbox('uid-a'), before);
    } finally {
      await worker.shutdown();
    }
  });

  test('pausing an active sync leaves remaining operations intact', () async {
    await seedValidationCatalog();
    final payload = <String, Object?>{
      'amount': '1.00',
      'type': 'expense',
      'category_id': 1,
      'note': null,
      'transaction_date': '2026-12-25',
    };
    await store.addTransaction('uid-a', payload, 'first-original-key');
    await store.addTransaction('uid-a', payload, 'second-original-key');
    final before = await store.outbox('uid-a');
    adapter.blockCreate = Completer<void>();
    adapter.createStarted = Completer<void>();
    service.isOnline = true;
    final sync = service.syncNow();
    await adapter.createStarted!.future.timeout(const Duration(seconds: 5));
    await service.setSyncPaused(true);
    await sync;
    expect(adapter.creates, 1);
    expect(await store.outbox('uid-a'), before);
    await service.syncNow();
    expect(adapter.creates, 1);
  });

  test('delete report reads only the current account linkage without syncing',
      () async {
    await service.setSyncPaused(true);
    await store.upsertTransaction('uid-a', {
      'id': 42,
      'amount': '1.00',
      'type': 'expense',
      'category_id': 1,
      'note': null,
      'transaction_date': '2026-12-25',
      'updated_at': '2026-12-25T14:00:00Z',
    });
    final localId = (await store.transactions('uid-a')).single.id;
    await store.deleteTransaction('uid-a', localId);
    final before = await store.outbox('uid-a');
    final report = await service.pendingValidationReport();
    expect(report.single.operation, 'transaction.delete');
    expect(report.single.deleteChecks, contains(DeleteCheck.remotePresent));
    expect(report.single.deleteChecks, contains(DeleteCheck.needsServer));
    expect(await store.outbox('uid-a'), before);
    expect(await store.transactionLink('uid-b', localId), isNull);
    expect(adapter.requests, isEmpty);
  });

  test('new account has zero local dashboard while offline', () async {
    service.isOnline = false;
    final summary = await service.dashboard();
    expect(summary.income, 0);
    expect(summary.expenses, 0);
    expect(summary.netBalance, 0);
    expect(summary.recentTransactions, isEmpty);
    expect(await service.transactions(), isEmpty);
  });

  test('pending deletion takes precedence over an older dashboard cache',
      () async {
    await store.upsertTransaction('uid-a', {
      'id': 7,
      'amount': '10.00',
      'type': 'expense',
      'category_id': 1,
      'note': null,
      'transaction_date': DateTime.now().toIso8601String().split('T').first,
    });
    await store.cache('uid-a', 'dashboard', {
      'income': '0',
      'expenses': '10',
      'net_balance': '-10',
      'recent_transactions': [],
    });
    final localId = (await store.transactions('uid-a')).single.id;
    await store.deleteTransaction('uid-a', localId);
    service.isOnline = false;
    expect((await service.dashboard()).expenses, 0);
    expect(await store.pendingCount('uid-a'), 1);
  });

  test('category edits require connectivity and refresh the catalog', () async {
    service.isOnline = false;
    await expectLater(
        service.saveCategory('طعام', 'expense'), throwsStateError);
    service.isOnline = true;
    await service.saveCategory('طعام', 'expense');
    expect(adapter.requests, contains('POST /categories'));
    expect((await store.categories('uid-a')).length, 2);
    await service.saveCategory('مطاعم', 'expense', id: 9);
    expect(adapter.requests, contains('PATCH /categories/9'));
    await service.deleteCategory(9);
    expect(adapter.requests, contains('DELETE /categories/9'));
  });

  test('notification snapshot is available offline for its account only',
      () async {
    final repository =
        NotificationsRepository(apiClient: api, offline: service);
    service.isOnline = true;
    final online = await repository.load();
    expect(online.unreadCount, 1);
    expect(online.isCached, isFalse);
    service.isOnline = false;
    final cached = await repository.load();
    expect(cached.isCached, isTrue);
    expect(cached.items.single.kind, 'budget_overspend');
    activeUid = 'uid-b';
    await expectLater(repository.load(), throwsA(isA<DioException>()));
  });

  test('online sync sends a Firebase token and idempotency key once', () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 22.5,
        type: 'expense',
        categoryId: 1,
        note: null,
        date: DateTime(2026, 12, 22));
    service.isOnline = true;
    await service.syncNow();
    await service.waitForSyncIdle();
    await service.syncNow();
    expect(adapter.creates, 1);
    expect(adapter.lastIdempotencyKey, isNotEmpty);
    expect(adapter.lastAuthorization, 'Bearer test-firebase-id-token-uid-a');
    expect(await store.pendingCount('uid-a'), 0);
    expect((await store.transactions('uid-a')).single.remoteId, 44);
  });

  test('network failure leaves the outbox operation queued for retry',
      () async {
    adapter.fail = true;
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 9,
        type: 'expense',
        categoryId: 1,
        note: null,
        date: DateTime(2026, 12, 22));
    service.isOnline = true;
    await service.syncNow();
    expect(await store.pendingCount('uid-a'), 1);
    expect((await store.transactions('uid-a')).single.amount, 9);
  });

  test('retry after a network failure keeps the same operation key', () async {
    adapter.fail = true;
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 9,
        type: 'expense',
        categoryId: 1,
        note: null,
        date: DateTime(2026, 12, 22));
    service.isOnline = true;
    await service.syncNow();
    final key = adapter.lastIdempotencyKey;
    expect(key, isNotNull);
    expect(await store.pendingCount('uid-a'), 1);
    adapter.fail = false;
    await service.syncNow();
    expect(adapter.lastIdempotencyKey, key);
    expect(await store.pendingCount('uid-a'), 0);
    expect(service.successfulSyncForCurrentUser, isNotNull);
  });

  test(
      'diagnostics correlate retries without exposing payload or changing outbox',
      () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 5,
        type: 'expense',
        categoryId: 1,
        note: 'private-test-note',
        date: DateTime(2026, 12, 22));
    service.isOnline = true;
    adapter.failingPath = '/transactions';
    await service.syncNow();
    expect(await store.pendingCount('uid-a'), 1);
    final failed = diagnosticEvents.single;
    final key = adapter.lastIdempotencyKey;
    expect(failed['correlation_id'], adapter.correlationIds.single);
    expect(failed['operation'], 'transaction.create');
    expect(failed['status'], 500);
    expect(failed['pending_at_completion'], isTrue);
    expect(failed['classification'], 'server_error');
    expect(jsonEncode(failed), isNot(contains('private-test-note')));
    expect(jsonEncode(failed), isNot(contains('test-firebase-id-token')));
    expect(jsonEncode(failed), isNot(contains(key!)));
    adapter.failingPath = null;
    await service.syncNow();
    expect(adapter.lastIdempotencyKey, key);
    expect(await store.pendingCount('uid-a'), 0);
    expect(
        diagnosticEvents.last['correlation_id'], adapter.correlationIds.last);
    expect(diagnosticEvents.last['correlation_id'],
        isNot(failed['correlation_id']));
    expect(diagnosticEvents.last['attempt'], 2);
    expect(diagnosticEvents.last['pending_at_completion'], isFalse);
  });

  test('HTTP 500 persists sync failure until a successful retry', () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 5,
        type: 'expense',
        categoryId: 1,
        note: null,
        date: DateTime(2026, 12, 22));
    service.isOnline = true;
    adapter.failingPath = '/transactions';
    await service.syncNow();
    expect(service.lastError, isNotNull);
    expect(await store.pendingCount('uid-a'), 1);
    await service.dashboard();
    await service.budgets();
    expect(service.lastError, isNotNull);
    final key = adapter.lastIdempotencyKey;
    adapter.failingPath = null;
    await service.syncNow();
    expect(adapter.lastIdempotencyKey, key);
    expect(service.lastError, isNull);
    expect(await store.pendingCount('uid-a'), 0);
  });

  test('invalid analytics JSON does not replace sync result', () async {
    service.isOnline = true;
    adapter.failingPath = '/transactions';
    await service.syncNow();
    final failure = service.lastError;
    expect(failure, isNotNull);
    adapter.invalidAnalytics = true;
    await service.requestAnalyticsRefresh(12, 2026);
    expect(service.analyticsError(12, 2026), isNotNull);
    expect(service.lastError, failure);
    expect(await store.cached('uid-a', 'analytics-2026-12'), isNull);
  });

  test('repeated pages stop synchronization without reporting success',
      () async {
    adapter.repeatPages = true;
    service.isOnline = true;
    await service.syncNow().timeout(const Duration(seconds: 10));
    expect(service.lastError, isNotNull);
    expect(service.successfulSyncForCurrentUser, isNull);
    expect(adapter.requests.where((r) => r == 'GET /transactions').length, 2);
  });

  test('sync deadline preserves the pending operation', () async {
    await seedValidationCatalog();
    final timed = OfflineFinanceService(
      store: store,
      syncPauseStore: pauseStore,
      apiClient: api,
      uidReader: () => activeUid,
      tokenReader: (uid) async => 'test-firebase-id-token-$uid',
      syncTimeout: const Duration(milliseconds: 50),
    );
    try {
      await timed.createTransaction(
          amount: 5,
          type: 'expense',
          categoryId: 1,
          note: null,
          date: DateTime(2026, 12, 22));
      adapter.blockCreate = Completer<void>();
      timed.isOnline = true;
      await timed.syncNow().timeout(const Duration(seconds: 5));
      expect(timed.lastError, isNotNull);
      expect(timed.successfulSyncForCurrentUser, isNull);
      expect(await store.pendingCount('uid-a'), 1);
    } finally {
      await timed.shutdown();
    }
  });

  test(
      'categories load online, cache without duplicates, then remain available offline',
      () async {
    service.isOnline = true;
    expect(
        (await service.categories()).map((category) => category.type).toSet(),
        {'income', 'expense'});
    await service.categories();
    expect(
        await store.db.rawQuery(
            'SELECT remote_id FROM categories_local WHERE user_uid=?',
            ['uid-a']),
        hasLength(2));
    service.isOnline = false;
    expect(
        (await service.categories()).map((category) => category.name).toSet(),
        {'راتب', 'طعام'});
  });

  test('account switch never sends another UID queued operations', () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 8,
        type: 'expense',
        categoryId: 9,
        note: null,
        date: DateTime(2026, 12, 22));
    activeUid = 'uid-b';
    service.isOnline = true;
    await service.syncNow();
    expect(adapter.creates, 0);
    expect(await store.pendingCount('uid-a'), 1);
    expect(await store.transactions('uid-b'), isEmpty);
  });

  test('empty server catalog reports missing migration and keeps cache intact',
      () async {
    adapter.emptyCategories = true;
    service.isOnline = true;
    await expectLater(
      service.categories(),
      throwsA(isA<CategoryCatalogException>()
          .having((error) => error.message, 'message', contains('0002 و0005'))),
    );
    await store.putCategories('uid-a', const [
      FinanceCategory(id: 15, name: 'دخل آخر', type: 'income'),
    ]);
    expect((await service.categories()).single.name, 'دخل آخر');
    expect(
        await store.db.rawQuery(
            'SELECT remote_id FROM categories_local WHERE user_uid=?',
            ['uid-a']),
        hasLength(1));
  });

  test('sign out and new account keep databases queues and cache UID-scoped',
      () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 5,
        type: 'expense',
        categoryId: 9,
        note: 'account A',
        date: DateTime(2026, 12, 22));
    await store.cache('uid-a', 'dashboard', {'income': '10.00'});

    activeUid = '';
    uidChanges.add(null);
    await service.accountTransitionsSettled;
    activeUid = 'uid-b';
    uidChanges.add('uid-b');
    await service.accountTransitionsSettled;

    await seedValidationCatalog();
    await service.createTransaction(
        amount: 7,
        type: 'expense',
        categoryId: 9,
        note: 'account B',
        date: DateTime(2026, 12, 23));
    expect((await store.transactions('uid-a')).single.note, 'account A');
    expect((await store.transactions('uid-b')).single.note, 'account B');
    expect(await store.pendingCount('uid-a'), 1);
    expect(await store.pendingCount('uid-b'), 1);
    expect(await store.cached('uid-b', 'dashboard'), isNull);
    expect((await store.cached('uid-a', 'dashboard'))?['income'], '10.00');
  });

  test('account switch cancels a running old UID sync before new UID sync',
      () async {
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 5,
        type: 'expense',
        categoryId: 9,
        note: 'old pending',
        date: DateTime(2026, 12, 22));
    adapter.blockCreate = Completer<void>();
    adapter.createStarted = Completer<void>();
    service.isOnline = true;
    final oldSync = service.syncNow();
    await adapter.createStarted!.future;

    activeUid = 'uid-b';
    uidChanges.add('uid-b');
    await oldSync;
    await service.accountTransitionsSettled;
    adapter.blockCreate = null;

    expect(await store.pendingCount('uid-a'), 1);
    await seedValidationCatalog();
    await service.createTransaction(
        amount: 9,
        type: 'expense',
        categoryId: 9,
        note: 'new pending',
        date: DateTime(2026, 12, 23));
    await service.syncNow();
    await service.waitForSyncIdle();
    expect(await store.pendingCount('uid-b'), 0);
    expect(adapter.authorizations,
        contains('Bearer test-firebase-id-token-uid-b'));
    expect(await store.pendingCount('uid-a'), 1);
  });

  test('background job UID check exits after sign out or account switch', () {
    expect(backgroundSyncUserMatches('uid-a', null), isFalse);
    expect(backgroundSyncUserMatches('uid-a', 'uid-b'), isFalse);
    expect(backgroundSyncUserMatches('uid-a', 'uid-a'), isTrue);
  });
}
