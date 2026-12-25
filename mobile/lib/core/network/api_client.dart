import 'dart:developer' as developer;

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../offline/sync_diagnostics.dart';
import '../offline/sync_pause_store.dart';
import '../validation/finance_validation.dart';

typedef FirebaseUidProvider = String? Function();
typedef FirebaseIdTokenProvider = Future<String?> Function({
  required bool forceRefresh,
});

class ApiAuthenticationException implements Exception {
  const ApiAuthenticationException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

class ApiClient {
  ApiClient({
    String? baseUrl,
    Dio? client,
    FirebaseUidProvider? uidProvider,
    FirebaseIdTokenProvider? tokenProvider,
  })  : dio = client ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl ??
                    const String.fromEnvironment(
                      'API_BASE_URL',
                      defaultValue: 'http://192.168.1.49:8000/api/v1',
                    ),
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                headers: {'Accept': 'application/json'},
              ),
            ),
        _uidProvider = uidProvider ?? _currentUid,
        _tokenProvider = tokenProvider ?? _currentToken {
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: _attachToken,
      onResponse: (response, handler) {
        _log('response', response.requestOptions,
            statusCode: response.statusCode);
        handler.next(response);
      },
      onError: _handleError,
    ));
  }

  final Dio dio;
  final FirebaseUidProvider _uidProvider;
  final FirebaseIdTokenProvider _tokenProvider;

  static String? _currentUid() => FirebaseAuth.instance.currentUser?.uid;

  static Future<String?> _currentToken({required bool forceRefresh}) async =>
      FirebaseAuth.instance.currentUser?.getIdToken(forceRefresh);

  String? _safeCurrentUid() {
    try {
      return _uidProvider();
    } catch (_) {
      return null;
    }
  }

  Future<void> _attachToken(
      RequestOptions options, RequestInterceptorHandler handler) async {
    final uid = _safeCurrentUid();
    final expectedUid = options.extra['firebaseUid'] as String?;
    if (uid == null || uid.isEmpty) {
      _log('auth_rejected', options, reason: 'session_missing');
      handler.reject(_authFailure(options, 'session_missing'));
      return;
    }
    if (expectedUid != null && expectedUid != uid) {
      _log('auth_rejected', options, reason: 'account_changed');
      handler.reject(_authFailure(options, 'account_changed'));
      return;
    }

    try {
      final token = await _tokenProvider(forceRefresh: false)
          .timeout(const Duration(seconds: 10));
      if (token == null || token.isEmpty) {
        _log('auth_rejected', options, reason: 'id_token_unavailable');
        handler.reject(_authFailure(options, 'id_token_unavailable'));
        return;
      }
      if (_safeCurrentUid() != uid) {
        _log('auth_rejected', options, reason: 'account_changed');
        handler.reject(_authFailure(options, 'account_changed'));
        return;
      }
      final pauseCheck = options.extra['syncPauseCheck'];
      if (pauseCheck is Future<bool> Function() && !await pauseCheck()) {
        handler.reject(DioException.requestCancelled(
            requestOptions: options, reason: 'sync_paused'));
        return;
      }
      options.extra['firebaseUid'] = uid;
      options.headers['Authorization'] = 'Bearer $token';
      _log('request', options);
      handler.next(options);
    } catch (_) {
      _log('auth_rejected', options, reason: 'id_token_refresh_failed');
      handler.reject(_authFailure(options, 'id_token_refresh_failed'));
    }
  }

  Future<void> _handleError(
      DioException error, ErrorInterceptorHandler handler) async {
    final options = error.requestOptions;
    final diagnostic = options.extra['syncDiagnosticAttempt'];
    if (diagnostic is SyncDiagnosticAttempt) diagnostic.observeError(error);
    final uid = options.extra['firebaseUid'] as String?;
    final alreadyRetried = options.extra['firebaseTokenRetried'] == true;
    if (error.response?.statusCode == 401 &&
        !alreadyRetried &&
        uid != null &&
        uid == _safeCurrentUid()) {
      try {
        final token = await _tokenProvider(forceRefresh: true)
            .timeout(const Duration(seconds: 10));
        if (token != null && token.isNotEmpty && uid == _safeCurrentUid()) {
          options.extra['firebaseTokenRetried'] = true;
          options.headers['Authorization'] = 'Bearer $token';
          final diagnostic = options.extra['syncDiagnosticAttempt'];
          if (diagnostic is SyncDiagnosticAttempt) {
            diagnostic.onTokenRetry(options, error);
          }
          _log('token_refresh_retry', options);
          final response = await dio.fetch<dynamic>(options);
          handler.resolve(response);
          return;
        }
      } catch (_) {
        // Preserve the original 401 response without logging token material.
      }
    }
    _log('error', options,
        statusCode: error.response?.statusCode, reason: _safeReason(error));
    handler.next(error);
  }

  DioException _authFailure(RequestOptions options, String reason) =>
      DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: ApiAuthenticationException(reason),
      );

  String _safeReason(DioException error) {
    final status = error.response?.statusCode;
    if (status == 401) return 'authentication_rejected';
    if (status == 403) return 'access_denied';
    if (status == 404) return 'endpoint_or_record_not_found';
    if (status == 409) return 'conflict';
    if (status == 422) return 'request_validation_failed';
    if (status != null && status >= 500) return 'server_error';
    return error.type.name;
  }

  void _log(String event, RequestOptions options,
      {int? statusCode, String? reason}) {
    final endpoint =
        RegExp(r'^/(transactions|budgets|categories|notifications)/\d+(?:/read)?$')
                .hasMatch(options.path)
            ? options.path.replaceFirst(RegExp(r'/\d+'), '/{id}')
            : const {
                '/transactions',
                '/budgets',
                '/categories',
                '/dashboard',
                '/analytics/report',
                '/notifications',
                '/notifications/read-all'
              }.contains(options.path)
                ? options.path
                : 'unclassified';
    final parts = <String>[
      'event=$event',
      'method=${options.method}',
      'endpoint=$endpoint',
      if (statusCode != null) 'status=$statusCode',
      if (reason != null) 'reason=$reason',
    ];
    developer.log(parts.join(' '), name: 'PersonalFinanceAI.Api');
  }
}

String apiFailureMessage(Object error) {
  if (error is PendingOperationProtected) {
    return PendingOperationProtected.message;
  }
  if (error is FinanceValidationException) return error.issue.arabic;
  if (error is DioException) {
    final cause = error.error;
    if (cause is ApiAuthenticationException) {
      return switch (cause.reason) {
        'session_missing' => 'جلسة Firebase غير موجودة. سجّل الدخول مجددًا.',
        'account_changed' => 'تغير الحساب؛ أعد فتح الشاشة قبل المحاولة.',
        _ => 'تعذر الحصول على Firebase ID Token. تحقق من جلسة الدخول.',
      };
    }
    final status = error.response?.statusCode;
    if (status == 401) {
      return 'رفض الخادم جلسة Firebase بعد تحديثها. سجّل الدخول مجددًا.';
    }
    if (status == 403) {
      return 'الحساب لا يملك صلاحية الوصول إلى هذا الطلب.';
    }
    if (status == 404) {
      return 'لم يعثر الخادم على المسار أو السجل المطلوب.';
    }
    if (status == 409) {
      return 'تعارضت البيانات مع نسخة الخادم.';
    }
    if (status == 422) {
      return validationIssueFromResponse(error.response?.data,
              code: error.response?.headers.value('x-finance-validation-code'))
          .arabic;
    }
    if (status != null && status >= 500) {
      return 'الخادم واجه خطأ أثناء معالجة الطلب.';
    }
    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return 'تعذر الاتصال بالخادم؛ البيانات المحلية محفوظة.';
    }
  }
  return 'تعذر تحميل البيانات من الخادم.';
}
