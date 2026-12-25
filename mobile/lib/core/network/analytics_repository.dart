import '../../models/analytics_report.dart';
import 'api_client.dart';
import '../offline/offline_finance_service.dart';

abstract interface class AnalyticsRepository {
  String? get activeUserUid;
  Future<AnalyticsReport> loadReport({required int month, required int year});
}

class OfflineAnalyticsRepository implements AnalyticsRepository {
  OfflineAnalyticsRepository(this.service);
  final OfflineFinanceService service;
  @override
  String? get activeUserUid => service.activeUserUid;
  @override
  Future<AnalyticsReport> loadReport({required int month, required int year}) =>
      service.analytics(month: month, year: year);
}

class ApiAnalyticsRepository implements AnalyticsRepository {
  ApiAnalyticsRepository({ApiClient? apiClient})
      : _api = apiClient ?? ApiClient();
  final ApiClient _api;
  @override
  String? get activeUserUid => null;

  @override
  Future<AnalyticsReport> loadReport(
      {required int month, required int year}) async {
    final response = await _api.dio.get<Map<String, dynamic>>(
      '/analytics/report',
      queryParameters: {'month': month, 'year': year},
    );
    return AnalyticsReport.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }
}

String analyticsErrorMessage(Object error) {
  return apiFailureMessage(error);
}
