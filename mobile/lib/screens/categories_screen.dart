import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/network/api_client.dart';
import '../core/offline/offline_finance_service.dart';
import '../models/finance_category.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<FinanceCategory> _items = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await context.read<OfflineFinanceService>().categories();
      if (mounted) setState(() => _items = items);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _message(Object error) {
    if (error is StateError) return error.message;
    if (error is DioException && error.response?.statusCode == 409) {
      return 'التصنيف موجود بالفعل أو مرتبط بمعاملات أو ميزانيات.';
    }
    return apiFailureMessage(error);
  }

  Future<void> _edit([FinanceCategory? item]) async {
    final controller = TextEditingController(text: item?.name ?? '');
    var type = item?.type ?? 'expense';
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
                title: Text(item == null ? 'إضافة تصنيف' : 'تعديل التصنيف'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                      controller: controller,
                      maxLength: 80,
                      decoration:
                          const InputDecoration(labelText: 'اسم التصنيف')),
                  if (item == null)
                    DropdownButton<String>(
                        value: type,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(
                              value: 'expense', child: Text('مصروف')),
                          DropdownMenuItem(value: 'income', child: Text('دخل')),
                        ],
                        onChanged: (value) =>
                            setDialogState(() => type = value!)),
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () {
                        final name = controller.text.trim();
                        if (name.isNotEmpty) {
                          Navigator.pop(dialogContext, (name, type));
                        }
                      },
                      child: const Text('حفظ')),
                ],
              )),
    );
    controller.dispose();
    if (!mounted || result == null) return;
    await _change(() => context
        .read<OfflineFinanceService>()
        .saveCategory(result.$1, result.$2, id: item?.id));
  }

  Future<void> _delete(FinanceCategory item) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('حذف التصنيف؟'),
              content: const Text(
                  'يمكن حذف التصنيف إذا لم يكن مرتبطًا بمعاملات أو ميزانيات.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('حذف')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    await _change(
        () => context.read<OfflineFinanceService>().deleteCategory(item.id));
  }

  Future<void> _change(Future<void> Function() action) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final online = context.watch<OfflineFinanceService>().isOnline;
    return Scaffold(
      appBar: AppBar(title: const Text('التصنيفات')),
      floatingActionButton: FloatingActionButton(
          onPressed: online && !_saving ? () => _edit() : null,
          child: const Icon(Icons.add)),
      body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading || _saving) const LinearProgressIndicator(),
              if (_error != null)
                Padding(padding: const EdgeInsets.all(8), child: Text(_error!)),
              if (!online)
                const Text('التصنيفات المحفوظة متاحة للعرض دون اتصال.'),
              if (!_loading && _items.isEmpty)
                const Text('لا توجد تصنيفات حتى الآن.'),
              for (final type in ['income', 'expense']) ...[
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(type == 'income' ? 'الدخل' : 'المصروفات',
                        style: Theme.of(context).textTheme.titleLarge)),
                for (final item in _items.where((item) => item.type == type))
                  Card(
                      child: ListTile(
                    leading: Icon(
                        type == 'income' ? Icons.south_west : Icons.north_east),
                    title: Text(item.name),
                    subtitle: item.isSystem ? const Text('تصنيف النظام') : null,
                    trailing: !item.isSystem && online
                        ? PopupMenuButton<String>(
                            enabled: !_saving,
                            onSelected: (action) =>
                                action == 'edit' ? _edit(item) : _delete(item),
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                  value: 'edit', child: Text('تعديل')),
                              PopupMenuItem(
                                  value: 'delete', child: Text('حذف')),
                            ],
                          )
                        : null,
                  )),
              ],
            ],
          )),
    );
  }
}
