import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/network/api_client.dart';
import 'package:personal_finance_ai/core/offline/sync_diagnostics.dart';

class AuthCaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final authorizationHeaders = <String?>[];
  final correlationIds = <String?>[];
  bool rejectOldToken = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    authorizationHeaders.add(options.headers['Authorization'] as String?);
    correlationIds.add(options.headers['X-Sync-Correlation-ID'] as String?);
    if (rejectOldToken &&
        options.path == '/refresh-test' &&
        options.headers['Authorization'] == 'Bearer stale-token') {
      return ResponseBody.fromString('{}', 401, headers: {
        'content-type': ['application/json']
      });
    }
    final status = options.method == 'DELETE' ? 204 : 200;
    return ResponseBody.fromString('', status);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('sync token retry has a distinct correlation ID per dispatch', () async {
    final adapter = AuthCaptureAdapter()..rejectOldToken = true;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = adapter;
    var token = 'stale-token';
    final api = ApiClient(
      client: dio,
      uidProvider: () => 'test-user',
      tokenProvider: ({required forceRefresh}) async {
        if (forceRefresh) token = 'fresh-token';
        return token;
      },
    );
    final events = <Map<String, Object?>>[];
    final attempt = SyncDiagnostics(sink: events.add)
        .begin('test-operation', 'transaction', 'create', background: false);
    await attempt.request<void>(Options(),
        (options) => api.dio.get<void>('/refresh-test', options: options));
    attempt.finish(pending: false, localError: null);
    expect(adapter.correlationIds, hasLength(2));
    expect(adapter.correlationIds.first, isNot(adapter.correlationIds.last));
    expect(events.map((e) => e['correlation_id']), adapter.correlationIds);
    expect(events.map((e) => e['status']), [401, 200]);
  });

  test('attaches Firebase bearer token to every protected API method',
      () async {
    final adapter = AuthCaptureAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = adapter;
    final api = ApiClient(
      client: dio,
      uidProvider: () => 'firebase-user-a',
      tokenProvider: ({required forceRefresh}) async => 'firebase-token-a',
    );

    await api.dio.get('/categories');
    await api.dio.get('/transactions');
    await api.dio.get('/budgets');
    await api.dio.get('/dashboard');
    await api.dio.get('/analytics/report');
    await api.dio.post('/transactions', data: const {});
    await api.dio.post('/budgets', data: const {});
    await api.dio.patch('/transactions/1', data: const {});
    await api.dio.patch('/budgets/1', data: const {});
    await api.dio.delete('/transactions/1');
    await api.dio.delete('/budgets/1');
    await api.dio.get('/notifications');
    await api.dio.patch('/notifications/2/read');
    await api.dio.post('/notifications/read-all');

    expect(adapter.requests, hasLength(14));
    expect(
      adapter.requests.every((request) =>
          request.headers['Authorization'] == 'Bearer firebase-token-a'),
      isTrue,
    );
  });

  test('rejects protected requests when no Firebase session exists', () async {
    final adapter = AuthCaptureAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = adapter;
    final api = ApiClient(
      client: dio,
      uidProvider: () => null,
      tokenProvider: ({required forceRefresh}) async => 'unused-token',
    );

    await expectLater(
      api.dio.get('/categories'),
      throwsA(isA<DioException>().having(
          (error) => error.error,
          'auth failure',
          isA<ApiAuthenticationException>().having(
              (failure) => failure.reason, 'reason', 'session_missing'))),
    );
    expect(adapter.requests, isEmpty);
  });

  test('refreshes the Firebase ID token once after a 401', () async {
    final adapter = AuthCaptureAdapter()..rejectOldToken = true;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = adapter;
    var currentToken = 'stale-token';
    var forcedRefreshes = 0;
    final api = ApiClient(
      client: dio,
      uidProvider: () => 'firebase-user-a',
      tokenProvider: ({required forceRefresh}) async {
        if (forceRefresh) {
          forcedRefreshes++;
          currentToken = 'fresh-token';
        }
        return currentToken;
      },
    );

    await api.dio.get('/refresh-test');
    expect(forcedRefreshes, 1);
    expect(adapter.requests, hasLength(2));
    expect(adapter.authorizationHeaders.first, 'Bearer stale-token');
    expect(adapter.authorizationHeaders.last, 'Bearer fresh-token');
  });
}
