class DashboardSummary {
  const DashboardSummary({
    required this.income,
    required this.expenses,
    required this.netBalance,
    required this.budget,
    required this.budgetRemaining,
    required this.budgetUsagePercent,
    required this.recentTransactions,
  });

  final double income;
  final double expenses;
  final double netBalance;
  final double? budget;
  final double? budgetRemaining;
  final double budgetUsagePercent;
  final List<RecentFinanceTransaction> recentTransactions;

  factory DashboardSummary.fromJson(Map<String, dynamic> json) => DashboardSummary(
        income: _number(json['income']),
        expenses: _number(json['expenses']),
        netBalance: _number(json['net_balance']),
        budget: json['budget'] == null ? null : _number(json['budget']),
        budgetRemaining: json['budget_remaining'] == null ? null : _number(json['budget_remaining']),
        budgetUsagePercent: _number(json['budget_usage_percent']),
        recentTransactions: (json['recent_transactions'] as List<dynamic>? ?? const [])
            .map((item) => RecentFinanceTransaction.fromJson(Map<String, dynamic>.from(item as Map)))
            .toList(growable: false),
      );

  static double _number(Object? value) => double.tryParse(value?.toString() ?? '') ?? 0;
}

class RecentFinanceTransaction {
  const RecentFinanceTransaction({
    required this.id,
    required this.amount,
    required this.type,
    required this.note,
    required this.date,
  });

  final int id;
  final double amount;
  final String type;
  final String? note;
  final DateTime date;
  bool get isIncome => type == 'income';

  factory RecentFinanceTransaction.fromJson(Map<String, dynamic> json) => RecentFinanceTransaction(
        id: (json['id'] as num).toInt(),
        amount: DashboardSummary._number(json['amount']),
        type: json['type'] as String,
        note: json['note'] as String?,
        date: DateTime.parse(json['transaction_date'] as String),
      );
}
