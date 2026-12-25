import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

typedef SyncDiagnosticSink = void Function(Map<String, Object?> event);

void _logSyncDiagnostic(Map<String, Object?> event) {
  final message = jsonEncode(event);
  developer.log(message, name: 'PersonalFinanceAI.SyncDiagnostic');
  if (kDebugMode) debugPrint('PFI_SYNC_DIAGNOSTIC $message');
}

/// Diagnostics never include payloads, record IDs, credentials, or exception text.
class SyncDiagnostics {
  SyncDiagnostics({SyncDiagnosticSink? sink})
      : _sink = sink ?? _logSyncDiagnostic;

  final SyncDiagnosticSink _sink;
  final Map<String, int> _attempts = {};
  final Random _random = Random.secure();

  SyncDiagnosticAttempt begin(String operationId, String entity, String action,
      {required bool background}) {
    final attempt = (_attempts[operationId] ?? 0) + 1;
    _attempts[operationId] = attempt;
    final safeEntity =
        const {'transaction', 'budget'}.contains(entity) ? entity : 'unknown';
    final safeAction = const {'create', 'update', 'delete'}.contains(action)
        ? action
        : 'unknown';
    return SyncDiagnosticAttempt._(
        _newId(),
        _newId,
        '$safeEntity.$safeAction',
        '/${entity == 'transaction' ? 'transactions' : 'budgets'}${action == 'create' ? '' : '/{id}'}',
        attempt,
        background,
        _sink);
  }

  String _newId() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  void completed(String operationId) => _attempts.remove(operationId);
}

class SyncDiagnosticAttempt {
  SyncDiagnosticAttempt._(this.id, this._newId, this.operation, this.endpoint,
      this.attempt, this.background, this._sink);

  String id;
  final String Function() _newId;
  final String operation;
  final String endpoint;
  final int attempt;
  final bool background;
  final SyncDiagnosticSink _sink;
  final Stopwatch _watch = Stopwatch();
  int? _status;
  Object? _error;
  bool _sent = false;
  int _dispatch = 1;

  Future<Response<T>> request<T>(
      Options options, Future<Response<T>> Function(Options) send) async {
    options.headers ??= <String, dynamic>{};
    options.headers!['X-Sync-Correlation-ID'] = id;
    options.extra ??= <String, dynamic>{};
    options.extra!['syncDiagnosticAttempt'] = this;
    _sent = true;
    _watch.start();
    try {
      final response = await send(options);
      _status = response.statusCode;
      return response;
    } catch (error) {
      _error ??= error;
      if (_status == null && error is DioException) {
        _status = error.response?.statusCode;
      }
      rethrow;
    } finally {
      _watch.stop();
    }
  }

  void observeError(DioException error) {
    _error = error;
    _status = error.response?.statusCode;
  }

  /// Called only when the existing token-refresh retry is about to dispatch.
  void onTokenRetry(RequestOptions options, DioException error) {
    try {
      _watch.stop();
      _status = error.response?.statusCode;
      _error = error;
      finish(pending: true, localError: null);
      id = _newId();
      _dispatch++;
      options.headers['X-Sync-Correlation-ID'] = id;
      _status = null;
      _error = null;
      _watch
        ..reset()
        ..start();
    } catch (_) {
      // Diagnostics must not interfere with the existing retry.
    }
  }

  void finish({required bool pending, Object? localError}) {
    final error = _error ?? localError;
    final status = _status;
    final classification = status != null && status >= 500
        ? 'server_error'
        : status != null && status >= 400
            ? 'http_error'
            : error is DioException
                ? error.type.name
                : error != null
                    ? 'local_error'
                    : 'success';
    try {
      _sink({
        'event': 'sync_request',
        'correlation_id': id,
        'execution': background ? 'background' : 'foreground',
        'operation': operation,
        'endpoint': endpoint,
        'attempt': attempt,
        'dispatch': _dispatch,
        'request_attempted': _sent,
        'status': status,
        'exception_class': error?.runtimeType.toString(),
        'duration_ms': _watch.elapsedMilliseconds,
        'classification': classification,
        'pending_at_completion': pending,
      });
    } catch (_) {
      // Diagnostics must never affect synchronization.
    }
  }
}
