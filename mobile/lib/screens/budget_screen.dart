import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/theme/app_theme.dart';
import '../models/finance_budget.dart';
import '../models/finance_category.dart';
import '../providers/budgets_provider.dart';
import '../providers/dashboard_provider.dart';

const _monthNames = [
  'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
  'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
];

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});
  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<BudgetsProvider>().load();
    });
  }

  Future<void> _openForm([FinanceBudget? budget]) async {
    final provider = context.read<BudgetsProvider>();
    if (provider.categories.isEmpty) await provider.load();
    if (!mounted) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _BudgetForm(categories: provider.categories, budget: budget),
    );
    if (saved == true && mounted) context.read<DashboardProvider>().load();
  }

  Future<void> _delete(FinanceBudget budget) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف الميزانية؟'),
        content: const Text('لن يمكن استعادة هذه الميزانية بعد حذفها.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final provider = context.read<BudgetsProvider>();
    final deleted = await provider.delete(budget.id);
    if (!mounted) return;
    if (deleted) {
      context.read<DashboardProvider>().load();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حذف الميزانية')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(provider.mutationError ?? 'تعذر حذف الميزانية')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<BudgetsProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('الميزانية', style: TextStyle(fontWeight: FontWeight.bold))),
      body: _body(provider),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: provider.isLoading ? null : () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('إضافة ميزانية'),
      ),
    );
  }

  Widget _body(BudgetsProvider provider) {
    if (provider.isLoading && provider.budgets.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.error != null && provider.budgets.isEmpty) {
      return _state(provider.error!, action: FilledButton.icon(
        onPressed: provider.load,
        icon: const Icon(Icons.refresh),
        label: const Text('إعادة المحاولة'),
      ));
    }
    if (provider.budgets.isEmpty) {
      return _state('لا توجد ميزانيات حتى الآن. أنشئ ميزانية عامة أو لتصنيف محدد.');
    }
    final categoryNames = {for (final category in provider.categories) category.id: category.name};
    return RefreshIndicator(
      onRefresh: provider.load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          if (provider.error != null)
            MaterialBanner(content: Text(provider.error!), actions: [TextButton(onPressed: provider.load, child: const Text('إعادة المحاولة'))]),
          for (final budget in provider.budgets)
            _BudgetCard(
              budget: budget,
              categoryName: budget.categoryId == null ? 'ميزانية عامة' : (categoryNames[budget.categoryId] ?? 'تصنيف'),
              onEdit: () => _openForm(budget),
              onDelete: () => _delete(budget),
            ),
        ],
      ),
    );
  }

  Widget _state(String message, {Widget? action}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.account_balance_wallet_outlined, size: 54, color: AppTheme.teal),
            const SizedBox(height: 14),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
            if (action != null) ...[const SizedBox(height: 16), action],
          ]),
        ),
      );
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.budget, required this.categoryName, required this.onEdit, required this.onDelete});
  final FinanceBudget budget;
  final String categoryName;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final formatter = NumberFormat.currency(locale: 'ar_EG', symbol: 'ج.م ', decimalDigits: 2);
    final ratio = (budget.usagePercent / 100).clamp(0.0, 1.0);
    final color = budget.usagePercent >= 100 ? Colors.red : budget.usagePercent >= 80 ? Colors.orange : AppTheme.teal;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(categoryName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
              const SizedBox(height: 3),
              Text('${_monthNames[budget.month - 1]} ${budget.year}', style: const TextStyle(color: Colors.black54)),
            ])),
            IconButton(tooltip: 'تعديل', onPressed: onEdit, icon: const Icon(Icons.edit_outlined)),
            IconButton(tooltip: 'حذف', onPressed: onDelete, icon: const Icon(Icons.delete_outline, color: Colors.red)),
          ]),
          const SizedBox(height: 10),
          Text('الحد: ${formatter.format(budget.amount)}', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          LinearProgressIndicator(value: ratio, minHeight: 9, borderRadius: BorderRadius.circular(8), color: color, backgroundColor: color.withValues(alpha: .12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text('المصروف: ${formatter.format(budget.spent)}'),
            Text('الاستهلاك: ${budget.usagePercent.toStringAsFixed(1)}%', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 4),
          Text('المتبقي: ${formatter.format(budget.remaining)}', style: TextStyle(color: budget.remaining < 0 ? Colors.red : Colors.black54)),
        ]),
      ),
    );
  }
}

class _BudgetForm extends StatefulWidget {
  const _BudgetForm({required this.categories, this.budget});
  final List<FinanceCategory> categories;
  final FinanceBudget? budget;
  @override
  State<_BudgetForm> createState() => _BudgetFormState();
}

class _BudgetFormState extends State<_BudgetForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  late int _month;
  late int _year;
  int? _categoryId;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _amountController = TextEditingController(text: widget.budget?.amount.toStringAsFixed(2));
    _month = widget.budget?.month ?? now.month;
    _year = widget.budget?.year ?? now.year;
    _categoryId = widget.budget?.categoryId;
  }

  @override
  void dispose() { _amountController.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final result = await context.read<BudgetsProvider>().save(
      id: widget.budget?.id,
      amount: double.parse(_amountController.text.trim().replaceAll(',', '.')),
      month: _month,
      year: _year,
      categoryId: _categoryId,
    );
    if (!mounted) return;
    if (result) {
      Navigator.pop(context, true);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<BudgetsProvider>();
    final years = [for (var year = DateTime.now().year - 1; year <= DateTime.now().year + 2; year++) year];
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.budget == null ? 'إنشاء ميزانية' : 'تعديل الميزانية', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
          const SizedBox(height: 20),
          TextFormField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'حد الإنفاق (جنيه)', prefixIcon: Icon(Icons.payments_outlined)),
            validator: (value) {
              final amount = double.tryParse((value ?? '').trim().replaceAll(',', '.'));
              return amount == null || amount <= 0 ? 'أدخل مبلغاً أكبر من صفر' : null;
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: _month,
              decoration: const InputDecoration(labelText: 'الشهر'),
              items: [for (var month = 1; month <= 12; month++) DropdownMenuItem(value: month, child: Text(_monthNames[month - 1]))],
              onChanged: (value) => setState(() => _month = value!),
            )),
            const SizedBox(width: 10),
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: years.contains(_year) ? _year : DateTime.now().year,
              decoration: const InputDecoration(labelText: 'السنة'),
              items: years.map((year) => DropdownMenuItem(value: year, child: Text('$year'))).toList(),
              onChanged: (value) => setState(() => _year = value!),
            )),
          ]),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'النطاق'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('ميزانية عامة')),
              ...widget.categories.map((category) => DropdownMenuItem<int?>(value: category.id, child: Text(category.name))),
            ],
            onChanged: (value) => setState(() => _categoryId = value),
          ),
          if (provider.mutationError != null) ...[
            const SizedBox(height: 8),
            Text(provider.mutationError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: provider.isSaving ? null : _save,
            child: provider.isSaving ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('حفظ الميزانية'),
          ),
        ])),
      ),
    );
  }
}
