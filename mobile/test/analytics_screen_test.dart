import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:personal_finance_ai/core/network/analytics_repository.dart';
import 'package:personal_finance_ai/models/analytics_report.dart';
import 'package:personal_finance_ai/providers/analytics_provider.dart';
import 'package:personal_finance_ai/screens/analytics_screen.dart';

class FakeAnalyticsRepository implements AnalyticsRepository {
  @override
  String? get activeUserUid => 'test-user';
  DateTime? requested;

  @override
  Future<AnalyticsReport> loadReport(
      {required int month, required int year}) async {
    requested = DateTime(year, month);
    return AnalyticsReport.fromJson({
      'currency': 'EGP',
      'daily_expenses': [
        {'date': '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-01', 'expenses': '400.10'},
      ],
      'selected': {
        'month': month,
        'year': year,
        'income': '1250.25',
        'expenses': '400.10',
        'net_balance': '850.15'
      },
      'previous': {
        'month': 4,
        'year': year,
        'income': '900.00',
        'expenses': '500.00',
        'net_balance': '400.00'
      },
      'changes': {
        'income': '350.25',
        'expenses': '-99.90',
        'net_balance': '450.15',
        'expenses_percent': '-19.98'
      },
      'trend': [
        for (var i = 0; i < 6; i++)
          {
            'month': i + 1,
            'year': year,
            'income': '${i * 100}.00',
            'expenses': '${i * 50}.00',
            'net_balance': '${i * 50}.00'
          },
      ],
      'expense_categories': [
        {'category_id': 1, 'name': 'طعام', 'total': '250.10'},
        {'category_id': 2, 'name': 'مواصلات', 'total': '150.00'},
      ],
      'top_categories': [
        {'category_id': 1, 'name': 'طعام', 'total': '250.10'},
        {'category_id': 2, 'name': 'مواصلات', 'total': '150.00'},
      ],
    });
  }
}

void main() {
  setUpAll(() async => initializeDateFormatting('ar'));

  testWidgets('renders report charts and selected period totals',
      (tester) async {
    final repository = FakeAnalyticsRepository();
    final provider = AnalyticsProvider(repository: repository);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: AnalyticsScreen()),
    ));
    await tester.pumpAndSettle();

    expect(repository.requested, isNotNull);
    expect(find.text('الدخل والمصروفات'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('توزيع المصروفات حسب التصنيف'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('توزيع المصروفات حسب التصنيف'), findsOneWidget);
    expect(find.byType(PieChart), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('أعلى 5 تصنيفات إنفاقًا'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('أعلى 5 تصنيفات إنفاقًا'), findsOneWidget);
    expect(find.text('طعام'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('اتجاه آخر 6 أشهر'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(BarChart), findsOneWidget);
    await tester.scrollUntilVisible(find.text('المصروفات اليومية'), 350,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('المصروفات اليومية'), findsOneWidget);
    provider.dispose();
  });
}
