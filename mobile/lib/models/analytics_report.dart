class AnalyticsPeriod {
  const AnalyticsPeriod(
      {required this.month,
      required this.year,
      required this.income,
      required this.expenses,
      required this.netBalance});

  final int month;
  final int year;
  final double income;
  final double expenses;
  final double netBalance;

  factory AnalyticsPeriod.fromJson(Map<String, dynamic> json) =>
      AnalyticsPeriod(
        month: (json['month'] as num).toInt(),
        year: (json['year'] as num).toInt(),
        income: _number(json['income']),
        expenses: _number(json['expenses']),
        netBalance: _number(json['net_balance']),
      );
}

class AnalyticsCategoryTotal {
  const AnalyticsCategoryTotal(
      {required this.categoryId, required this.name, required this.total});
  final int categoryId;
  final String name;
  final double total;

  factory AnalyticsCategoryTotal.fromJson(Map<String, dynamic> json) =>
      AnalyticsCategoryTotal(
        categoryId: (json['category_id'] as num).toInt(),
        name: json['name'] as String,
        total: _number(json['total']),
      );
}

class AnalyticsReport {
  const AnalyticsReport({
    required this.selected,
    required this.previous,
    required this.incomeChange,
    required this.expensesChange,
    required this.netChange,
    required this.expensesPercentChange,
    required this.trend,
    required this.expenseCategories,
    required this.topCategories,
    this.dailyExpenses = const [],
  });

  final AnalyticsPeriod selected;
  final AnalyticsPeriod previous;
  final double incomeChange;
  final double expensesChange;
  final double netChange;
  final double? expensesPercentChange;
  final List<AnalyticsPeriod> trend;
  final List<AnalyticsCategoryTotal> expenseCategories;
  final List<AnalyticsCategoryTotal> topCategories;
  final List<DailyExpense> dailyExpenses;

  factory AnalyticsReport.fromJson(Map<String, dynamic> json) {
    final changes = Map<String, dynamic>.from(json['changes'] as Map);
    return AnalyticsReport(
      selected: AnalyticsPeriod.fromJson(
          Map<String, dynamic>.from(json['selected'] as Map)),
      previous: AnalyticsPeriod.fromJson(
          Map<String, dynamic>.from(json['previous'] as Map)),
      incomeChange: _number(changes['income']),
      expensesChange: _number(changes['expenses']),
      netChange: _number(changes['net_balance']),
      expensesPercentChange: changes['expenses_percent'] == null
          ? null
          : _number(changes['expenses_percent']),
      trend: (json['trend'] as List<dynamic>? ?? const [])
          .map((item) =>
              AnalyticsPeriod.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      expenseCategories:
          (json['expense_categories'] as List<dynamic>? ?? const [])
              .map((item) => AnalyticsCategoryTotal.fromJson(
                  Map<String, dynamic>.from(item as Map)))
              .toList(growable: false),
      topCategories: (json['top_categories'] as List<dynamic>? ?? const [])
          .map((item) => AnalyticsCategoryTotal.fromJson(
              Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      dailyExpenses: (json['daily_expenses'] as List<dynamic>? ?? const [])
          .map((item) => DailyExpense(
              DateTime.parse(item['date'] as String), _number(item['expenses'])))
          .toList(growable: false),
    );
  }
}

class DailyExpense {
  const DailyExpense(this.date, this.amount);
  final DateTime date;
  final double amount;
}

double _number(Object? value) => double.tryParse(value?.toString() ?? '') ?? 0;
