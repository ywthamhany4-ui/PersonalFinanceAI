import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/offline/offline_finance_service.dart';
import '../core/network/api_client.dart';
import '../core/network/notifications_repository.dart';
import '../core/theme/app_theme.dart';
import '../widgets/sync_status_panel.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final _repository =
      NotificationsRepository(offline: context.read<OfflineFinanceService>());
  NotificationPage? _page;
  String? _error;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _repository.load();
      if (!mounted) return;
      setState(() => _page = page);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = apiFailureMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markRead(AppNotification notification) async {
    if (notification.isRead || _saving || _page?.isCached == true) return;
    setState(() => _saving = true);
    try {
      await _repository.markRead(notification.id);
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = apiFailureMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _markAllRead() async {
    if (_saving || _page?.isCached == true || (_page?.unreadCount ?? 0) == 0) {
      return;
    }
    setState(() => _saving = true);
    try {
      await _repository.markAllRead();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = apiFailureMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('الإشعارات'),
          actions: [
            TextButton(
              onPressed:
                  _saving || _page?.isCached == true ? null : _markAllRead,
              child: const Text('قراءة الكل'),
            ),
          ],
        ),
        body: Column(children: [
          const SyncStatusPanel(),
          if (_page?.isCached == true)
            const MaterialBanner(
                content: Text(
                    'عرض الإشعارات المحفوظة. اتصل بالإنترنت لتحديثها وقراءتها.'),
                actions: [SizedBox.shrink()]),
          if (_error != null && _page != null)
            MaterialBanner(content: Text(_error!), actions: [
              TextButton(onPressed: _load, child: const Text('إعادة المحاولة'))
            ]),
          Expanded(
              child: RefreshIndicator(
            onRefresh: _load,
            child: _loading && _page == null
                ? ListView(
                    children: const [
                      SizedBox(height: 250),
                      Center(child: CircularProgressIndicator())
                    ],
                  )
                : _error != null && _page == null
                    ? ListView(children: [
                        const SizedBox(height: 100),
                        Center(
                            child: Text(_error!, textAlign: TextAlign.center)),
                        Center(
                            child: TextButton(
                                onPressed: _load,
                                child: const Text('إعادة المحاولة'))),
                      ])
                    : (_page?.items.isEmpty ?? true)
                        ? ListView(children: const [
                            SizedBox(height: 140),
                            Icon(Icons.notifications_none,
                                size: 52, color: Colors.black38),
                            SizedBox(height: 12),
                            Center(child: Text('لا توجد إشعارات حتى الآن')),
                          ])
                        : ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount: _page!.items.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final item = _page!.items[index];
                              return ListTile(
                                onTap: () => _markRead(item),
                                leading: Icon(
                                  item.kind == 'budget_overspend'
                                      ? Icons.warning_amber_rounded
                                      : Icons.notifications_outlined,
                                  color:
                                      item.isRead ? Colors.grey : AppTheme.teal,
                                ),
                                title: Text(item.title,
                                    style: TextStyle(
                                        fontWeight: item.isRead
                                            ? FontWeight.normal
                                            : FontWeight.bold)),
                                subtitle: Text(
                                    '${item.body}\n${DateFormat('d MMM y • HH:mm', 'ar').format(item.createdAt.toLocal())}'),
                                isThreeLine: true,
                                trailing: item.isRead
                                    ? null
                                    : const Icon(Icons.circle,
                                        size: 10, color: AppTheme.teal),
                              );
                            },
                          ),
          )),
        ]),
      );
}
