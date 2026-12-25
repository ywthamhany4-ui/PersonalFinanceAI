import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/theme/app_theme.dart';
import '../providers/dashboard_provider.dart';
import '../models/dashboard_summary.dart';
import '../widgets/summary_card.dart';
import '../core/network/notifications_repository.dart';
import '../core/offline/offline_finance_service.dart';
import 'notifications_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.onViewTransactions});
  final VoidCallback? onViewTransactions;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _unreadNotifications = 0;
  late final _notifications =
      NotificationsRepository(offline: context.read<OfflineFinanceService>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => context.read<DashboardProvider>().load());
    _loadUnreadCount();
  }

  Future<void> _loadUnreadCount() async {
    try {
      final page = await _notifications.load();
      if (mounted) setState(() => _unreadNotifications = page.unreadCount);
    } catch (_) {}
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()));
    await _loadUnreadCount();
  }

  String money(double? value) => value == null
      ? '— ج.م'
      : '${NumberFormat.currency(locale: 'ar_EG', symbol: '', decimalDigits: 2).format(value).trim()} ج.م';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DashboardProvider>();
    final data = provider.summary;
    return RefreshIndicator(
      onRefresh: provider.load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        children: [
          Text(
            provider.lastUpdated == null
                ? 'بيانات محلية • لم يتم تأكيد المزامنة في هذه الجلسة'
                : 'آخر مزامنة مؤكدة ${DateFormat('HH:mm', 'ar').format(provider.lastUpdated!.toLocal())}',
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
          const SizedBox(height: 8),
          if (provider.syncError != null)
            _InfoPanel(message: provider.syncError!, onRetry: provider.retry),
          Row(children: [
            const Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('أهلاً بيك 👋',
                      style: TextStyle(color: Colors.black54, fontSize: 14)),
                  SizedBox(height: 4),
                  Text('ملخص أموالك',
                      style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.navy)),
                ])),
            Stack(children: [
              IconButton(
                tooltip: 'الإشعارات',
                onPressed: _openNotifications,
                icon: const CircleAvatar(
                    backgroundColor: Colors.white,
                    child:
                        Icon(Icons.notifications_none, color: AppTheme.navy)),
              ),
              if (_unreadNotifications > 0)
                Positioned(
                  top: 1,
                  right: 1,
                  child: CircleAvatar(
                    radius: 9,
                    backgroundColor: Colors.redAccent,
                    child: Text(
                      _unreadNotifications > 9 ? '9+' : '$_unreadNotifications',
                      style: const TextStyle(color: Colors.white, fontSize: 9),
                    ),
                  ),
                ),
            ]),
          ]),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [AppTheme.navy, Color(0xFF245477)]),
                borderRadius: BorderRadius.circular(24)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('صافي حركة الشهر',
                  style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              Text(data == null ? '— ج.م' : money(data.netBalance),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                    child: _WhiteMetric(
                        label: 'الدخل',
                        value: data == null ? '—' : money(data.income),
                        icon: Icons.arrow_downward)),
                const SizedBox(width: 12),
                Expanded(
                    child: _WhiteMetric(
                        label: 'المصروفات',
                        value: data == null ? '—' : money(data.expenses),
                        icon: Icons.arrow_upward)),
              ]),
            ]),
          ),
          const SizedBox(height: 22),
          const Text('نظرة سريعة',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.navy)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: SummaryCard(
                    title: 'الميزانية',
                    value: data == null ? '—' : money(data.budget),
                    icon: Icons.account_balance_wallet_outlined,
                    color: AppTheme.teal)),
            const SizedBox(width: 12),
            Expanded(
                child: SummaryCard(
                    title: 'المتبقي',
                    value: data == null ? '—' : money(data.budgetRemaining),
                    icon: Icons.savings_outlined,
                    color: Colors.orange)),
          ]),
          if (data?.budget != null) ...[
            const SizedBox(height: 12),
            Text(
                'استهلاك الميزانية ${data!.budgetUsagePercent.toStringAsFixed(1)}%'),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: (data.budgetUsagePercent / 100).clamp(0.0, 1.0),
              color: data.budgetUsagePercent > 100 ? Colors.red : AppTheme.teal,
            ),
          ],
          const SizedBox(height: 22),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('آخر المعاملات',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.navy)),
            TextButton(
                onPressed: widget.onViewTransactions,
                child: const Text('عرض الكل'))
          ]),
          if (provider.isLoading && data == null)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator()))
          else if (provider.error != null && data == null)
            _InfoPanel(message: provider.error!, onRetry: provider.load)
          else if ((data?.recentTransactions ?? const []).isEmpty)
            const _InfoPanel(
                message: 'لسه مفيش معاملات. ابدأ بتسجيل أول دخل أو مصروف.')
          else
            ...(data!.recentTransactions.map((RecentFinanceTransaction item) =>
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                      backgroundColor: Colors.teal.withValues(alpha: .10),
                      child: Icon(
                          item.isIncome ? Icons.south_west : Icons.north_east,
                          color: AppTheme.teal)),
                  title: Text(item.note?.trim().isNotEmpty == true
                      ? item.note!.trim()
                      : (item.isIncome ? 'دخل' : 'مصروف')),
                  subtitle: Text(DateFormat('d MMM y', 'ar').format(item.date)),
                  trailing: Text(money(item.amount),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ))),
        ],
      ),
    );
  }
}

class _WhiteMetric extends StatelessWidget {
  const _WhiteMetric(
      {required this.label, required this.value, required this.icon});
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, color: Colors.white70, size: 18),
        const SizedBox(width: 6),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis)
        ]))
      ]);
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Column(children: [
        Text(message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54)),
        if (onRetry != null)
          TextButton(onPressed: onRetry, child: const Text('إعادة المحاولة'))
      ]));
}
