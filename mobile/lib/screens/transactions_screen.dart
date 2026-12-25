import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/theme/app_theme.dart';
import '../models/finance_category.dart';
import '../models/finance_transaction.dart';
import '../providers/transactions_provider.dart';
import '../providers/dashboard_provider.dart';
import '../providers/budgets_provider.dart';
import '../providers/analytics_provider.dart';
import 'categories_screen.dart';

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});
  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TransactionsProvider>().load();
    });
  }

  Future<void> _addTransaction() async {
    final provider = context.read<TransactionsProvider>();
    if (provider.categories.isEmpty) {
      await provider.load();
    }
    if (!mounted) return;
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _TransactionForm(categories: provider.categories),
    );
    if (created == true && mounted) {
      context.read<DashboardProvider>().load();
      context.read<BudgetsProvider>().load();
      context.read<AnalyticsProvider>().load();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمت إضافة المعاملة بنجاح')),
      );
    }
  }

  Future<void> _editTransaction(FinanceTransaction transaction) async {
    final provider = context.read<TransactionsProvider>();
    final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        builder: (_) => _TransactionForm(
            categories: provider.categories, transaction: transaction));
    if (saved == true && mounted) _refreshRelated();
  }

  Future<void> _deleteTransaction(FinanceTransaction transaction) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('حذف المعاملة؟'),
                content: const Text(
                    'سيُحذف السجل من الجهاز ويُرسل الحذف عند عودة الاتصال.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('حذف'))
                ]));
    if (confirmed != true || !mounted) return;
    final ok =
        await context.read<TransactionsProvider>().delete(transaction.id);
    if (ok && mounted) _refreshRelated();
  }

  void _refreshRelated() {
    context.read<DashboardProvider>().load();
    context.read<BudgetsProvider>().load();
    context.read<AnalyticsProvider>().load();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TransactionsProvider>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('المعاملات',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'التصنيفات',
            icon: const Icon(Icons.category_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const CategoriesScreen())),
          ),
        ],
      ),
      body: _body(provider),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: provider.isLoading ? null : _addTransaction,
        icon: const Icon(Icons.add),
        label: const Text('إضافة معاملة'),
      ),
    );
  }

  Widget _body(TransactionsProvider provider) {
    if (provider.isLoading && provider.transactions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if ((provider.error ?? provider.syncError) != null &&
        provider.transactions.isEmpty) {
      return _messageState(
        icon: Icons.cloud_off_outlined,
        message: (provider.error ?? provider.syncError)!,
        action: FilledButton.icon(
          onPressed: provider.retry,
          icon: const Icon(Icons.refresh),
          label: const Text('إعادة المحاولة'),
        ),
      );
    }
    if (provider.transactions.isEmpty) {
      return _messageState(
        icon: Icons.receipt_long_outlined,
        message: 'لا توجد معاملات حتى الآن. أضف أول معاملة لك.',
      );
    }
    final categoryNames = {
      for (final category in provider.categories) category.id: category.name
    };
    return RefreshIndicator(
      onRefresh: provider.load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        itemCount: provider.transactions.length +
            (provider.error == null && provider.syncError == null ? 0 : 1),
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final warning = provider.error ?? provider.syncError;
          if (warning != null && index == 0) {
            return MaterialBanner(
              content: Text(warning),
              actions: [
                TextButton(
                    onPressed: provider.retry,
                    child: const Text('إعادة المحاولة'))
              ],
            );
          }
          final transactionIndex = warning == null ? index : index - 1;
          final transaction = provider.transactions[transactionIndex];
          return _TransactionTile(
            transaction: transaction,
            categoryName: categoryNames[transaction.categoryId] ?? 'تصنيف',
            onEdit: () => _editTransaction(transaction),
            onDelete: () => _deleteTransaction(transaction),
          );
        },
      ),
    );
  }

  Widget _messageState(
          {required IconData icon, required String message, Widget? action}) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 54, color: AppTheme.teal),
              const SizedBox(height: 14),
              Text(message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16)),
              if (action != null) ...[const SizedBox(height: 18), action],
            ],
          ),
        ),
      );
}

class _TransactionTile extends StatelessWidget {
  const _TransactionTile(
      {required this.transaction,
      required this.categoryName,
      required this.onEdit,
      required this.onDelete});
  final FinanceTransaction transaction;
  final String categoryName;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final color = transaction.isIncome ? AppTheme.teal : AppTheme.navy;
    final amount =
        NumberFormat.currency(locale: 'ar_EG', symbol: 'ج.م ', decimalDigits: 2)
            .format(transaction.amount);
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: .1),
          child: Icon(
              transaction.isIncome ? Icons.south_west : Icons.north_east,
              color: color),
        ),
        title: Text(categoryName,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text([
          if ((transaction.note ?? '').trim().isNotEmpty)
            transaction.note!.trim(),
          DateFormat('d MMM y', 'ar').format(transaction.date),
        ].join(' • ')),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('${transaction.isIncome ? '+' : '−'}$amount',
              style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          PopupMenuButton<String>(
              onSelected: (value) => value == 'edit' ? onEdit() : onDelete(),
              itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('تعديل')),
                    PopupMenuItem(value: 'delete', child: Text('حذف'))
                  ])
        ]),
      ),
    );
  }
}

class _TransactionForm extends StatefulWidget {
  const _TransactionForm({required this.categories, this.transaction});
  final List<FinanceCategory> categories;
  final FinanceTransaction? transaction;
  @override
  State<_TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<_TransactionForm> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String _type = 'expense';
  int? _categoryId;
  DateTime _date = DateTime.now();

  @override
  void initState() {
    super.initState();
    final transaction = widget.transaction;
    if (transaction != null) {
      _amountController.text = transaction.amount.toStringAsFixed(2);
      _noteController.text = transaction.note ?? '';
      _type = transaction.type;
      _categoryId = transaction.categoryId;
      _date = transaction.date;
    }
  }

  List<FinanceCategory> get _availableCategories =>
      widget.categories.where((category) => category.type == _type).toList();

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<TransactionsProvider>();
    final amount =
        double.parse(_amountController.text.trim().replaceAll(',', '.'));
    final success = widget.transaction == null
        ? await provider.create(
            amount: amount,
            type: _type,
            categoryId: _categoryId!,
            note: _noteController.text,
            date: _date)
        : await provider.update(widget.transaction!.id,
            amount: amount,
            type: _type,
            categoryId: _categoryId!,
            note: _noteController.text,
            date: _date);
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TransactionsProvider>();
    final categories = _availableCategories;
    final categoriesMessage = provider.error ??
        (_type == 'income'
            ? 'لا توجد تصنيفات دخل محفوظة لهذا الحساب.'
            : 'لا توجد تصنيفات مصروفات محفوظة لهذا الحساب.');
    if (_categoryId != null &&
        !categories.any((category) => category.id == _categoryId)) {
      _categoryId = categories.isEmpty ? null : categories.first.id;
    } else if (_categoryId == null && categories.isNotEmpty) {
      _categoryId = categories.first.id;
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                  child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.black26,
                          borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 18),
              Text(widget.transaction == null ? 'إضافة معاملة' : 'تعديل معاملة',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 20)),
              const SizedBox(height: 20),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'expense',
                      label: Text('مصروف'),
                      icon: Icon(Icons.north_east)),
                  ButtonSegment(
                      value: 'income',
                      label: Text('دخل'),
                      icon: Icon(Icons.south_west)),
                ],
                selected: {_type},
                onSelectionChanged: (selection) => setState(() {
                  _type = selection.first;
                  _categoryId = null;
                }),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'المبلغ (جنيه)',
                    prefixIcon: Icon(Icons.payments_outlined)),
                validator: (value) {
                  final amount = double.tryParse(
                      (value ?? '').trim().replaceAll(',', '.'));
                  return amount == null || amount <= 0
                      ? 'أدخل مبلغاً صحيحاً أكبر من صفر'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _categoryId,
                decoration: const InputDecoration(
                    labelText: 'التصنيف',
                    prefixIcon: Icon(Icons.category_outlined)),
                items: categories
                    .map((category) => DropdownMenuItem(
                        value: category.id, child: Text(category.name)))
                    .toList(),
                onChanged: categories.isEmpty
                    ? null
                    : (value) => setState(() => _categoryId = value),
                validator: (value) => value == null ? categoriesMessage : null,
              ),
              if (categories.isEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  categoriesMessage,
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteController,
                maxLength: 500,
                decoration: const InputDecoration(
                    labelText: 'الوصف (اختياري)',
                    prefixIcon: Icon(Icons.notes_outlined)),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                    locale: const Locale('ar'),
                  );
                  if (date != null) setState(() => _date = date);
                },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                    'التاريخ: ${DateFormat('d MMM y', 'ar').format(_date)}'),
              ),
              if (provider.saveError != null) ...[
                const SizedBox(height: 8),
                Text(provider.saveError!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: provider.isSaving ? null : _save,
                child: provider.isSaving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('حفظ المعاملة'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
