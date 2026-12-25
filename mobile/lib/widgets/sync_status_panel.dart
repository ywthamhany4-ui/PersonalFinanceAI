import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/offline/offline_finance_service.dart';
import '../core/validation/finance_validation.dart';

class SyncStatusPanel extends StatelessWidget {
  const SyncStatusPanel({super.key});

  Future<void> _changePause(
      BuildContext context, OfflineFinanceService sync, bool paused) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(paused
                  ? 'إيقاف المزامنة مؤقتًا؟'
                  : 'استئناف المزامنة التلقائية؟'),
              content: Text(paused
                  ? 'ستبقى العمليات المعلقة محفوظة للمراجعة. قد يكون طلب جارٍ قد وصل إلى الخادم بالفعل.'
                  : 'قد ترسل المزامنة التلقائية والمهام المجدولة العمليات المعلقة بعد الاستئناف.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(paused ? 'إيقاف مؤقت' : 'تأكيد الاستئناف')),
              ],
            ));
    if (confirmed == true) await sync.setSyncPaused(paused);
  }

  Future<void> _showValidationReport(
      BuildContext context, OfflineFinanceService sync) async {
    final uid = sync.activeUserUid;
    final report = sync.pendingValidationReport();
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
              title: const Text('مراجعة العمليات المعلقة'),
              content: AnimatedBuilder(
                  animation: sync,
                  builder: (context, _) {
                    if (uid != sync.activeUserUid) {
                      return const Text('تغير الحساب.');
                    }
                    return FutureBuilder<List<PendingValidationSummary>>(
                      future: report,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Text('تعذر قراءة تقرير المراجعة.');
                        }
                        if (!snapshot.hasData) {
                          return const CircularProgressIndicator();
                        }
                        final items = snapshot.data!;
                        if (items.isEmpty) {
                          return const Text('لا توجد عمليات معلقة.');
                        }
                        return SizedBox(
                            width: double.maxFinite,
                            child: SingleChildScrollView(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                        'فحص محلي فقط، ولا يغيّر العمليات أو يرسلها للخادم.'),
                                    for (var i = 0; i < items.length; i++)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(top: 12),
                                          child: Text(
                                            '${i + 1}. ${items[i].operation} • ${_validationStatus(items[i].status)}'
                                            '\n${[
                                              ...items[i]
                                                  .issues
                                                  .map((issue) => issue.arabic),
                                              ...items[i]
                                                  .deleteChecks
                                                  .map((check) => check.arabic)
                                            ].join('\n')}',
                                          )),
                                  ]),
                            ));
                      },
                    );
                  }),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('إغلاق'))
              ],
            ));
  }

  String _validationStatus(String status) => switch (status) {
        'needs_server' => 'يحتاج تحققًا من الخادم',
        'valid_locally' => 'صالح محليًا',
        'invalid_locally' => 'يحتاج مراجعة',
        'needs_catalog' => 'التصنيفات المحلية غير متاحة',
        'not_applicable' => 'لا توجد حقول للتحقق',
        _ => 'تعذر قراءة العملية',
      };
  @override
  Widget build(BuildContext context) =>
      Consumer<OfflineFinanceService>(builder: (context, sync, _) {
        final text = sync.changingSyncPause
            ? 'جارٍ حفظ إعداد المزامنة…'
            : sync.syncPauseNeedsAttention
                ? 'تعذر تأكيد إعداد إيقاف المزامنة'
                : sync.syncPaused
                    ? 'المزامنة التلقائية متوقفة مؤقتًا • البيانات المحلية محفوظة'
                    : sync.isSyncing
                        ? 'جارٍ مزامنة البيانات…'
                        : sync.lastError != null
                            ? sync.lastError!
                            : !sync.isOnline
                                ? 'غير متصل • التغييرات محفوظة على هذا الجهاز'
                                : sync.conflictCount > 0
                                    ? 'تعارض مزامنة يحتاج مراجعة (${sync.conflictCount})'
                                    : sync.pendingCount > 0
                                        ? 'متصل • بانتظار مزامنة ${sync.pendingCount} عملية'
                                        : sync.apiReachable == false
                                            ? 'الشبكة متاحة • الخادم غير متاح'
                                            : !sync.syncConfirmedThisSession
                                                ? 'الشبكة متاحة • المزامنة غير مؤكدة'
                                                : 'متصل • تمت المزامنة';
        final color = sync.conflictCount > 0
            ? Colors.deepOrange
            : sync.lastError != null
                ? Colors.redAccent
                : sync.isOnline
                    ? Colors.teal
                    : Colors.blueGrey;
        return Material(
            color: color.withValues(alpha: .08),
            child: Column(children: [
              ListTile(
                  dense: true,
                  leading: Icon(
                      sync.isOnline
                          ? Icons.cloud_done_outlined
                          : Icons.cloud_off_outlined,
                      color: color),
                  title:
                      Text(text, style: TextStyle(color: color, fontSize: 13)),
                  subtitle: Text(
                    'المعلّق: ${sync.pendingCount} • '
                    'آخر نجاح: ${sync.successfulSyncForCurrentUser == null ? 'غير مؤكد' : DateFormat('d/M HH:mm', 'ar').format(sync.successfulSyncForCurrentUser!.toLocal())}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: IconButton(
                      tooltip: 'مزامنة الآن',
                      onPressed: sync.isSyncing ||
                              sync.syncPaused ||
                              sync.changingSyncPause
                          ? null
                          : () => sync.syncNow(),
                      icon: const Icon(Icons.sync))),
              if (sync.syncPauseError != null)
                Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(sync.syncPauseError!,
                        style: const TextStyle(color: Colors.red))),
              TextButton.icon(
                onPressed: sync.changingSyncPause
                    ? null
                    : () => _changePause(context, sync,
                        sync.syncPauseNeedsAttention || !sync.syncPaused),
                icon: Icon(sync.syncPauseNeedsAttention
                    ? Icons.pause
                    : sync.syncPaused
                        ? Icons.play_arrow
                        : Icons.pause),
                label: Text(sync.syncPauseNeedsAttention
                    ? 'إعادة محاولة الإيقاف'
                    : sync.syncPaused
                        ? 'استئناف المزامنة يدويًا'
                        : 'إيقاف المزامنة مؤقتًا'),
              ),
              if (sync.pendingCount > 0)
                TextButton.icon(
                  onPressed: () => _showValidationReport(context, sync),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('مراجعة العمليات المعلقة'),
                ),
              if (sync.conflictCount > 0 && !sync.syncPaused)
                FutureBuilder<List<Map<String, Object?>>>(
                    future: sync.getConflicts(),
                    builder: (context, snapshot) {
                      final conflicts = snapshot.data ?? const [];
                      if (conflicts.isEmpty) return const SizedBox.shrink();
                      final conflict = conflicts.first;
                      final operationId = conflict['operation_id']! as String;
                      return Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                          child: Row(children: [
                            const Expanded(
                                child: Text(
                                    'تعدّل هذا السجل على الخادم. اختر نسخة الخادم أو أعد محاولة نسختك.')),
                            TextButton(
                                onPressed: () async {
                                  await sync.resolveUsingServer(operationId);
                                },
                                child: const Text('نسخة الخادم')),
                            TextButton(
                                onPressed: () async {
                                  await sync.retryConflict(operationId);
                                },
                                child: const Text('إعادة المحاولة'))
                          ]));
                    }),
            ]));
      });
}
