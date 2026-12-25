class FinanceBudget {
  const FinanceBudget({
    required this.id,
    required this.amount,
    required this.month,
    required this.year,
    required this.categoryId,
    required this.spent,
    required this.remaining,
    required this.usagePercent,
    this.remoteId,
    this.updatedAt,
    this.isPending = false,
    this.hasConflict = false,
  });

  final int id;
  final double amount;
  final int month;
  final int year;
  final int? categoryId;
  final double spent;
  final double remaining;
  final double usagePercent;
  final int? remoteId;
  final String? updatedAt;
  final bool isPending;
  final bool hasConflict;

  factory FinanceBudget.fromJson(Map<String, dynamic> json) => FinanceBudget(
        id: (json['id'] as num).toInt(),
        amount: _number(json['amount']),
        month: (json['month'] as num).toInt(),
        year: (json['year'] as num).toInt(),
        categoryId: (json['category_id'] as num?)?.toInt(),
        spent: _number(json['spent']),
        remaining: _number(json['remaining']),
        usagePercent: _number(json['usage_percent']),
      );

  static double _number(Object? value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;
}
