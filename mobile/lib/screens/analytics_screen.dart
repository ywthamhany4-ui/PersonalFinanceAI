import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/theme/app_theme.dart';
import '../models/analytics_report.dart';
import '../providers/analytics_provider.dart';

const _months = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر'
];
const _colors = [
  Color(0xFF16A6A1),
  Color(0xFF142B4A),
  Color(0xFFF4A261),
  Color(0xFF8E6CBB),
  Color(0xFFE76F51),
  Color(0xFF4C956C),
  Color(0xFF5DA9E9)
];

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AnalyticsProvider>().load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AnalyticsProvider>();
    final report = provider.report;
    return Scaffold(
      appBar: AppBar(
          title: const Text('التحليلات',
              style: TextStyle(fontWeight: FontWeight.bold))),
      body: _body(provider, report),
    );
  }

  Widget _body(AnalyticsProvider provider, AnalyticsReport? report) {
    if (provider.isLoading && report == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.error != null && report == null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off_outlined,
                    size: 52, color: AppTheme.teal),
                const SizedBox(height: 12),
                Text(provider.error!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.icon(
                    onPressed: provider.load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('إعادة المحاولة')),
              ])));
    }
    if (report == null) return const SizedBox.shrink();
    return RefreshIndicator(
      onRefresh: provider.load,
      child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            if (provider.error != null)
              MaterialBanner(content: Text(provider.error!), actions: [
                TextButton(
                    onPressed: provider.load,
                    child: const Text('إعادة المحاولة'))
              ]),
            _monthPicker(provider),
            _totalsCard(report),
            const SizedBox(height: 14),
            _card('الدخل والمصروفات', _incomeExpenseChart(report.selected)),
            const SizedBox(height: 14),
            _card('توزيع المصروفات حسب التصنيف', _categoryChart(report)),
            const SizedBox(height: 14),
            _card('مقارنة بالشهر السابق', _comparison(report)),
            const SizedBox(height: 14),
            _card('اتجاه آخر 6 أشهر', _trendChart(report.trend)),
            const SizedBox(height: 14),
            _card('المصروفات اليومية', _dailyChart(report.dailyExpenses)),
            const SizedBox(height: 14),
            _card(
                'أعلى 5 تصنيفات إنفاقًا', _topCategories(report.topCategories)),
          ]),
    );
  }

  Widget _monthPicker(AnalyticsProvider provider) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: () async {
            final value = await showDatePicker(
              context: context,
              initialDate: provider.selectedMonth,
              firstDate: DateTime(2020),
              lastDate: DateTime.now(),
              initialDatePickerMode: DatePickerMode.year,
              helpText: 'اختر شهر التحليل',
            );
            if (value != null) provider.selectMonth(value);
          },
          icon: const Icon(Icons.calendar_month_outlined),
          label: Text(
              '${_months[provider.selectedMonth.month - 1]} ${provider.selectedMonth.year}'),
        ),
      );

  Widget _totalsCard(AnalyticsReport report) => Card(
        color: AppTheme.navy,
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('صافي الحركة',
                      style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 4),
                  Text(_money(report.selected.netBalance),
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 25)),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(
                        child: _metric('إجمالي الدخل', report.selected.income,
                            AppTheme.teal)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: _metric('إجمالي المصروفات',
                            report.selected.expenses, Colors.orangeAccent)),
                  ]),
                ])),
      );

  Widget _metric(String label, double value, Color color) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 4),
          Text(_money(value),
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ]),
      );

  Widget _incomeExpenseChart(AnalyticsPeriod period) {
    final maxValue =
        period.income > period.expenses ? period.income : period.expenses;
    if (maxValue <= 0) return _empty('لا توجد بيانات دخل أو مصروف لهذا الشهر.');
    return SizedBox(
        height: 210,
        child: BarChart(BarChartData(
          maxY: maxValue * 1.2,
          gridData: const FlGridData(show: true, drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          barTouchData: BarTouchData(enabled: true),
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (value, _) {
                      if (value == 0) {
                        return const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Text('الدخل'));
                      }
                      if (value == 1) {
                        return const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Text('المصروف'));
                      }
                      return const SizedBox.shrink();
                    })),
          ),
          barGroups: [
            BarChartGroupData(x: 0, barsSpace: 22, barRods: [
              BarChartRodData(
                  toY: period.income,
                  color: AppTheme.teal,
                  width: 42,
                  borderRadius: BorderRadius.circular(6)),
              BarChartRodData(
                  toY: period.expenses,
                  color: Colors.orange,
                  width: 42,
                  borderRadius: BorderRadius.circular(6)),
            ])
          ],
        )));
  }

  Widget _categoryChart(AnalyticsReport report) {
    final categories = report.expenseCategories;
    if (categories.isEmpty) {
      return _empty('لا توجد مصروفات مسجلة في هذا الشهر.');
    }
    final total = categories.fold<double>(0, (sum, item) => sum + item.total);
    return Column(children: [
      SizedBox(
          height: 205,
          child: PieChart(PieChartData(
            sectionsSpace: 2,
            centerSpaceRadius: 38,
            sections: [
              for (var i = 0; i < categories.length; i++)
                PieChartSectionData(
                  value: categories[i].total,
                  color: _colors[i % _colors.length],
                  title:
                      '${(categories[i].total / total * 100).toStringAsFixed(0)}%',
                  titleStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold),
                  radius: 75,
                )
            ],
          ))),
      for (var i = 0; i < categories.length; i++)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
              radius: 6, backgroundColor: _colors[i % _colors.length]),
          title: Text(categories[i].name),
          trailing: Text(_money(categories[i].total),
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
    ]);
  }

  Widget _comparison(AnalyticsReport report) {
    final expensesUp = report.expensesChange > 0;
    final trendIcon = report.expensesChange > 0
        ? Icons.trending_up
        : report.expensesChange < 0
            ? Icons.trending_down
            : Icons.trending_flat;
    final trendColor = expensesUp ? Colors.red : AppTheme.teal;
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('${_months[report.previous.month - 1]} ${report.previous.year}',
            style: const TextStyle(color: Colors.black54)),
        const Icon(Icons.arrow_forward, size: 18),
        Text('${_months[report.selected.month - 1]} ${report.selected.year}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ]),
      const SizedBox(height: 12),
      _compareRow('الدخل', report.previous.income, report.selected.income,
          report.incomeChange),
      _compareRow('المصروفات', report.previous.expenses,
          report.selected.expenses, report.expensesChange,
          positiveIsGood: false),
      _compareRow('صافي الحركة', report.previous.netBalance,
          report.selected.netBalance, report.netChange),
      const SizedBox(height: 8),
      Row(children: [
        Icon(trendIcon, color: trendColor),
        const SizedBox(width: 6),
        Expanded(
            child: Text(
          report.expensesPercentChange == null
              ? 'لا توجد مصروفات في الشهر السابق للمقارنة.'
              : 'تغير المصروفات ${report.expensesPercentChange! >= 0 ? '+' : ''}${report.expensesPercentChange!.toStringAsFixed(2)}% عن الشهر السابق',
          style: TextStyle(color: trendColor, fontWeight: FontWeight.w600),
        )),
      ]),
    ]);
  }

  Widget _compareRow(
          String label, double previous, double current, double change,
          {bool positiveIsGood = true}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(_money(previous), style: const TextStyle(color: Colors.black54)),
          const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.arrow_back, size: 14)),
          Text(_money(current),
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 6),
          Text('${change >= 0 ? '+' : ''}${change.toStringAsFixed(2)}',
              style: TextStyle(
                  color: (change >= 0) == positiveIsGood
                      ? AppTheme.teal
                      : Colors.red,
                  fontSize: 11)),
        ]),
      );

  Widget _trendChart(List<AnalyticsPeriod> trend) {
    if (trend.every((item) => item.income == 0 && item.expenses == 0)) {
      return _empty('لا توجد بيانات كافية لعرض الاتجاه.');
    }
    var maxValue = 0.0;
    for (final item in trend) {
      if (item.income > maxValue) maxValue = item.income;
      if (item.expenses > maxValue) maxValue = item.expenses;
    }
    return Column(children: [
      SizedBox(
          height: 220,
          child: BarChart(BarChartData(
            maxY: maxValue * 1.2,
            gridData: const FlGridData(show: true, drawVerticalLine: false),
            borderData: FlBorderData(show: false),
            barTouchData: BarTouchData(enabled: true),
            titlesData: FlTitlesData(
              topTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              leftTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (value, _) {
                        final index = value.toInt();
                        if (index < 0 || index >= trend.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                                _months[trend[index].month - 1].substring(0, 3),
                                style: const TextStyle(fontSize: 10)));
                      })),
            ),
            barGroups: [
              for (var i = 0; i < trend.length; i++)
                BarChartGroupData(x: i, barsSpace: 2, barRods: [
                  BarChartRodData(
                      toY: trend[i].income,
                      color: AppTheme.teal,
                      width: 9,
                      borderRadius: BorderRadius.circular(3)),
                  BarChartRodData(
                      toY: trend[i].expenses,
                      color: Colors.orange,
                      width: 9,
                      borderRadius: BorderRadius.circular(3)),
                ])
            ],
          ))),
      const Wrap(spacing: 18, children: [
        _Legend(color: AppTheme.teal, label: 'الدخل'),
        _Legend(color: Colors.orange, label: 'المصروفات')
      ]),
    ]);
  }

  Widget _topCategories(List<AnalyticsCategoryTotal> categories) {
    if (categories.isEmpty) return _empty('لا توجد تصنيفات إنفاق لهذا الشهر.');
    return Column(children: [
      for (var i = 0; i < categories.length; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
              backgroundColor:
                  _colors[i % _colors.length].withValues(alpha: .12),
              child: Text('${i + 1}',
                  style: TextStyle(
                      color: _colors[i % _colors.length],
                      fontWeight: FontWeight.bold))),
          title: Text(categories[i].name),
          trailing: Text(_money(categories[i].total),
              style: const TextStyle(fontWeight: FontWeight.bold)),
        )
    ]);
  }

  Widget _dailyChart(List<DailyExpense> days) {
    if (days.isEmpty) return _empty('لا توجد مصروفات يومية لهذا الشهر.');
    final maxAmount = days.fold<double>(0, (max, day) => day.amount > max ? day.amount : max);
    return Column(children: [
      for (final day in days)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Text(DateFormat('d MMM', 'ar').format(day.date)),
            const SizedBox(width: 10),
            Expanded(child: LinearProgressIndicator(
              value: maxAmount == 0 ? 0 : day.amount / maxAmount,
              color: AppTheme.teal,
            )),
            const SizedBox(width: 10),
            Text(_money(day.amount)),
          ]),
        ),
    ]);
  }

  Widget _card(String title, Widget child) => Card(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  color: AppTheme.navy)),
          const SizedBox(height: 12),
          child,
        ]),
      ));

  Widget _empty(String message) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 26),
      child: Text(message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.black54)));
  String _money(double value) =>
      NumberFormat.currency(locale: 'ar_EG', symbol: 'ج.م ', decimalDigits: 2)
          .format(value);
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12)),
      ]);
}
