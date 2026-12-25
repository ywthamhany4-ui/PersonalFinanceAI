class FinanceTransaction {
  const FinanceTransaction({
    required this.id,
    required this.amount,
    required this.type,
    required this.categoryId,
    required this.note,
    required this.date,
    this.remoteId,
    this.updatedAt,
    this.isPending = false,
    this.hasConflict = false,
  });

  final int id;
  final double amount;
  final String type;
  final int categoryId;
  final String? note;
  final DateTime date;
  final int? remoteId;
  final String? updatedAt;
  final bool isPending;
  final bool hasConflict;
  bool get isIncome => type == 'income';

  factory FinanceTransaction.fromJson(Map<String, dynamic> json) =>
      FinanceTransaction(
        id: (json['id'] as num).toInt(),
        amount: double.parse(json['amount'].toString()),
        type: json['type'] as String,
        categoryId: (json['category_id'] as num).toInt(),
        note: json['note'] as String?,
        date: DateTime.parse(json['transaction_date'] as String),
      );
}
