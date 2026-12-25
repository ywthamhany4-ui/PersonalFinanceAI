import 'api_client.dart';
import 'package:dio/dio.dart';
import '../offline/offline_finance_service.dart';

class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.kind,
    required this.isRead,
    required this.createdAt,
  });

  final int id;
  final String title;
  final String body;
  final String kind;
  final bool isRead;
  final DateTime createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      AppNotification(
        id: (json['id'] as num).toInt(),
        title: json['title'] as String,
        body: json['body'] as String,
        kind: json['kind'] as String,
        isRead: json['is_read'] as bool,
        createdAt: DateTime.parse(json['created_at'] as String),
      );
}

class NotificationPage {
  const NotificationPage(this.items, this.unreadCount, {this.isCached = false});
  final List<AppNotification> items;
  final int unreadCount;
  final bool isCached;
}

class NotificationsRepository {
  NotificationsRepository({ApiClient? apiClient, this.offline})
      : _api = apiClient ?? ApiClient();
  final ApiClient _api;
  final OfflineFinanceService? offline;

  Future<NotificationPage> load() async {
    final service = offline;
    final uid = service?.activeUserUid;
    Map<String, dynamic>? json;
    var cached = false;
    try {
      if (service != null && !service.isOnline) {
        throw DioException.connectionError(
            requestOptions: RequestOptions(path: '/notifications'),
            reason: 'offline');
      }
      final response =
          await _api.dio.get<Map<String, dynamic>>('/notifications');
      json = Map<String, dynamic>.from(response.data as Map);
      if (service != null && uid != null && uid == service.activeUserUid) {
        await service.store
            .withLease(() => service.store.cache(uid, 'notifications', json!));
      }
    } on DioException catch (error) {
      if (error.response != null || service == null || uid == null) rethrow;
      json = await service.store
          .withLease(() => service.store.cached(uid, 'notifications'));
      if (json == null || uid != service.activeUserUid) rethrow;
      cached = true;
    }
    final data = json;
    return NotificationPage(
      (data['items'] as List<dynamic>)
          .map((item) =>
              AppNotification.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      (data['unread_count'] as num).toInt(),
      isCached: cached,
    );
  }

  Future<void> markRead(int id) =>
      _api.dio.patch<void>('/notifications/$id/read');

  Future<void> markAllRead() => _api.dio.post<void>('/notifications/read-all');
}
