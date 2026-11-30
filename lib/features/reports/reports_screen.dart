import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../shared/category_picker.dart';
import '../../shared/currency.dart';
import '../../shared/providers.dart';
import '../../shared/widgets.dart';
import '../budget/budget_data.dart';
import '../budget/budget_screen.dart';
import '../quick_add/transaction_sheet.dart';
import 'report_data.dart';

/// CVD-validated categorical palette (fixed slot order — the ordering is the
/// colourblind-safety mechanism). Categories past the 8th fold into "Other".
const _seriesLight = [
  Color(0xFF2A78D6), // blue
  Color(0xFF1BAF7A), // aqua
  Color(0xFFEDA100), // yellow
  Color(0xFF008300), // green
  Color(0xFF4A3AA7), // violet
  Color(0xFFE34948), // red
  Color(0xFFE87BA4), // magenta
  Color(0xFFEB6834), // orange
];
const _seriesDark = [
  Color(0xFF3987E5),
  Color(0xFF199E70),
  Color(0xFFC98500),
  Color(0xFF008300),
  Color(0xFF9085E9),
  Color(0xFFE66767),
  Color(0xFFD55181),
  Color(0xFFD95926),
];

List<Color> seriesColors(Brightness brightness) =>
    brightness == Brightness.dark ? _seriesDark : _seriesLight;

/// How the category comparison is drawn.
enum _ChartStyle { bar, line }

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  ReportPeriod _period = ReportPeriod.month;
  DateTime _anchor = DateTime.now();
  ReportView _view = ReportView.both;

  /// Categories being compared, in the order picked; empty for the normal
  /// report. All of one kind: income in the Income view, expense otherwise.
  List<String> _categoryIds = [];

  /// The user's chart choice for the comparison; null picks bars for one
  /// category and lines for several.
  _ChartStyle? _chartStyle;

  String get _categoryKind =>
      _view == ReportView.income ? TxKind.income : TxKind.expense;

  void _setView(ReportView view) {
    setState(() {
      final wasIncome = _view == ReportView.income;
      _view = view;
      if (wasIncome != (view == ReportView.income)) _categoryIds = [];
    });
  }

  Future<void> _pickCategories() async {
    final picked = await showCategoryMultiPicker(
      context,
      selectedIds: _categoryIds,
      kind: _categoryKind,
    );
    if (picked != null && mounted) setState(() => _categoryIds = picked);
  }

  /// Bumped to recompute after edits made from a category drill-down.
  int _refresh = 0;

  Future<ReportData> _load() => computeReport(
    db: ref.read(databaseProvider),
    ledgerId: ref.read(selectedLedgerProvider),
    period: _period,
    anchor: _anchor,
    currency: ref.read(displayCurrencyProvider),
  );

  Future<void> _openCategory(ReportData data, String categoryId) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _CategoryDetailSheet(
        initial: data,
        reload: _load,
        kind: _categoryKind,
        categoryId: categoryId,
        currency: ref.read(displayCurrencyProvider),
      ),
    );
    if (mounted) setState(() => _refresh++);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = ref.watch(displayCurrencyProvider);
    final db = ref.watch(databaseProvider);
    final ledgerId = ref.watch(selectedLedgerProvider);
    final isAll = _period == ReportPeriod.all;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            children: [
              SegmentedButton<ReportPeriod>(
                segments: const [
                  ButtonSegment(
                    value: ReportPeriod.month,
                    label: Text('Month'),
                  ),
                  ButtonSegment(
                    value: ReportPeriod.quarter,
                    label: Text('Qtr'),
                  ),
                  ButtonSegment(value: ReportPeriod.year, label: Text('Year')),
                  ButtonSegment(value: ReportPeriod.last12, label: Text('12M')),
                  ButtonSegment(value: ReportPeriod.last24, label: Text('24M')),
                  ButtonSegment(value: ReportPeriod.all, label: Text('All')),
                ],
                selected: {_period},
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity(horizontal: -3, vertical: -2),
                ),
                onSelectionChanged: (s) => setState(() => _period = s.first),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: isAll
                        ? null
                        : () => setState(
                            () => _anchor = shiftAnchor(_period, _anchor, -1),
                          ),
                  ),
                  Expanded(
                    // One line always: a wrapped title would push the
                    // report off a small phone screen.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        reportTitle(_period, _anchor),
                        maxLines: 1,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: isAll
                        ? null
                        : () => setState(
                            () => _anchor = shiftAnchor(_period, _anchor, 1),
                          ),
                  ),
                  SegmentedButton<Currency>(
                    segments: const [
                      ButtonSegment(value: Currency.ugx, label: Text('UGX')),
                      ButtonSegment(value: Currency.usd, label: Text('USD')),
                      ButtonSegment(value: Currency.cad, label: Text('CAD')),
                    ],
                    selected: {currency},
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity(
                        horizontal: -3,
                        vertical: -3,
                      ),
                    ),
                    onSelectionChanged: (s) =>
                        ref.read(displayCurrencyProvider.notifier).set(s.first),
                  ),
                ],
              ),
              SegmentedButton<ReportView>(
                segments: const [
                  ButtonSegment(
                    value: ReportView.expenses,
                    label: Text('Expenses'),
                  ),
                  ButtonSegment(
                    value: ReportView.income,
                    label: Text('Income'),
                  ),
                  ButtonSegment(value: ReportView.both, label: Text('Both')),
                ],
                selected: {_view},
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity(horizontal: -2, vertical: -3),
                ),
                onSelectionChanged: (s) => _setView(s.first),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: FilterChip(
                  key: const ValueKey('report-categories-chip'),
                  avatar: const Icon(Icons.category_outlined, size: 18),
                  label: Text(
                    _categoryIds.isEmpty
                        ? 'All categories'
                        : _selectionLabel(
                            ref.watch(allCategoriesProvider).value ?? [],
                          ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: _categoryIds.isNotEmpty,
                  showCheckmark: false,
                  onSelected: (_) => _pickCategories(),
                  onDeleted: _categoryIds.isEmpty
                      ? null
                      : () => setState(() => _categoryIds = []),
                  deleteButtonTooltipMessage: 'Show all categories',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<ReportData>(
            // Recomputes when period/anchor/currency change; the key also
            // makes edits elsewhere refresh on tab switch.
            key: ValueKey('$ledgerId-$_period-$_anchor-$currency-$_refresh'),
            future: computeReport(
              db: db,
              ledgerId: ledgerId,
              period: _period,
              anchor: _anchor,
              currency: currency,
            ),
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final data = snapshot.data!;
              return _ReportBody(
                data: data,
                currency: currency,
                period: _period,
                view: _view,
                categoryIds: _categoryIds,
                chartStyle: _chartStyle,
                onChartStyle: (style) => setState(() => _chartStyle = style),
                onCategoryTap: (id) => _openCategory(data, id),
              );
            },
          ),
        ),
      ],
    );
  }
}

extension on _ReportsScreenState {
  /// "food, beer +1" for the categories chip.
  String _selectionLabel(List<Category> categories) {
    final names = {for (final c in categories) c.id: c.name};
    final shown = [for (final id in _categoryIds.take(2)) names[id] ?? '?'];
    final more = _categoryIds.length - shown.length;
    return '${shown.join(', ')}${more > 0 ? ' +$more' : ''}';
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({
    required this.data,
    required this.currency,
    required this.period,
    required this.view,
    required this.categoryIds,
    required this.chartStyle,
    required this.onChartStyle,
    required this.onCategoryTap,
  });

  final ReportData data;
  final Currency currency;
  final ReportPeriod period;
  final ReportView view;
  final List<String> categoryIds;
  final _ChartStyle? chartStyle;
  final ValueChanged<_ChartStyle> onChartStyle;
  final ValueChanged<String> onCategoryTap;

  /// Sub-periods that have started, so averages for the current period are
  /// not diluted by days/months/years that have not happened yet.
  int get _elapsedUnits {
    final today = DateTime.utc(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final n = data.buckets.where((b) => !b.from.isAfter(today)).length;
    return n == 0 ? 1 : n;
  }

  String get _unitName => switch (period) {
    ReportPeriod.month => 'day',
    ReportPeriod.quarter ||
    ReportPeriod.year ||
    ReportPeriod.last12 ||
    ReportPeriod.last24 => 'month',
    ReportPeriod.all => 'year',
  };

  @override
  Widget build(BuildContext context) {
    if (categoryIds.isNotEmpty) {
      return _CategoryCompareBody(
        data: data,
        currency: currency,
        period: period,
        isIncome: view == ReportView.income,
        categoryIds: categoryIds,
        unitName: _unitName,
        chartStyle:
            chartStyle ??
            (categoryIds.length == 1 ? _ChartStyle.bar : _ChartStyle.line),
        onChartStyle: onChartStyle,
        onCategoryTap: onCategoryTap,
      );
    }
    final theme = Theme.of(context);
    final colors = seriesColors(theme.brightness);
    final isIncome = view == ReportView.income;
    final byCategory = isIncome
        ? data.incomeByCategory
        : data.expenseByCategory;
    final categoryTotal = isIncome ? data.incomeTotal : data.expenseTotal;
    final spentSeries = (
      'Spent',
      theme.colorScheme.primary,
      [for (final b in data.buckets) b.expense],
    );
    final incomeSeries = (
      'Income',
      theme.colorScheme.tertiary,
      [for (final b in data.buckets) b.income],
    );
    final series = switch (view) {
      ReportView.expenses => [spentSeries],
      ReportView.income => [incomeSeries],
      ReportView.both =>
        period == ReportPeriod.month
            ? [spentSeries]
            : [spentSeries, incomeSeries],
    };

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: _StatCard(
                label: 'Spent',
                value: formatMoney(
                  data.expenseTotal,
                  currency,
                  withCode: false,
                ),
                color: theme.colorScheme.error,
                delta: _delta(data.expenseTotal, data.prevExpenseTotal),
                downIsGood: true,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatCard(
                label: 'Income',
                value: formatMoney(data.incomeTotal, currency, withCode: false),
                color: theme.colorScheme.tertiary,
                delta: _delta(data.incomeTotal, data.prevIncomeTotal),
                downIsGood: false,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatCard(
                label: 'Net',
                value: formatMoney(
                  data.incomeTotal - data.expenseTotal,
                  currency,
                  withCode: false,
                ),
                color: data.incomeTotal >= data.expenseTotal
                    ? theme.colorScheme.tertiary
                    : theme.colorScheme.error,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${isIncome ? 'Average income' : 'Average spend'} '
          '${formatMoney(categoryTotal / _elapsedUnits, currency, withCode: false)}'
          ' per $_unitName',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (period == ReportPeriod.month && !isIncome)
          _BudgetSummaryLine(month: data.from),
        if (data.missingRates)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Some entries were skipped: no exchange rate available.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
        SectionLabel(
          series.length == 2
              ? 'Cash flow by $_unitName'
              : '${series.first.$1 == 'Income' ? 'Income' : 'Spending'} by $_unitName',
        ),
        const SizedBox(height: 8),
        if (series.length > 1) ...[
          _ChartLegend(entries: [for (final s in series) (s.$1, s.$2)]),
          const SizedBox(height: 8),
        ],
        SizedBox(
          height: 200,
          child: _BucketChart(
            labels: [for (final b in data.buckets) b.label],
            series: series,
            currency: currency,
          ),
        ),
        const SizedBox(height: 24),
        SectionLabel(isIncome ? 'Income by category' : 'By category'),
        const SizedBox(height: 8),
        if (byCategory.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              isIncome
                  ? 'No income in this period.'
                  : 'No expenses in this period.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else ...[
          _CategoryDonut(
            byCategory: byCategory,
            total: categoryTotal,
            centerLabel: isIncome ? 'EARNED' : 'SPENT',
            currency: currency,
            colors: colors,
          ),
          const SizedBox(height: 12),
          _CategoryList(
            byCategory: byCategory,
            total: categoryTotal,
            currency: currency,
            colors: colors,
            nameOf: data.nameOf,
            onTap: onCategoryTap,
          ),
        ],
        if (period != ReportPeriod.month) ...[
          const SizedBox(height: 24),
          SectionLabel(
            period == ReportPeriod.all ? 'Yearly summary' : 'Monthly summary',
          ),
          const SizedBox(height: 8),
          _SummaryTable(data: data, currency: currency, view: view),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  double? _delta(double current, double? previous) {
    if (previous == null || previous <= 0) return null;
    return (current - previous) / previous;
  }
}

/// How many of [buckets] have started, so averages for the current period
/// aren't diluted by months or years that haven't happened yet. At least 1.
int startedBuckets(List<ReportBucket> buckets) {
  final now = DateTime.now();
  final today = DateTime.utc(now.year, now.month, now.day);
  final n = buckets.where((b) => !b.from.isAfter(today)).length;
  return n == 0 ? 1 : n;
}

/// Mean of the first [count] values (the buckets that have started).
double averageOf(List<double> values, int count) =>
    values.take(count).fold(0.0, (sum, v) => sum + v) / count;

/// Bold, ruled-off look for a table's average row.
BoxDecoration averageRowDecoration(ThemeData theme) => BoxDecoration(
  border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
);

/// Colour of the slice for the category at [rank], honouring an explicit
/// category colour when the ranked entry carries one.
Color sliceColor(int rank, List<Color> colors, ColorScheme scheme) =>
    rank < colors.length ? colors[rank] : scheme.outline;

class _CategoryDonut extends StatelessWidget {
  const _CategoryDonut({
    required this.byCategory,
    required this.total,
    required this.centerLabel,
    required this.currency,
    required this.colors,
  });

  final List<MapEntry<String, double>> byCategory;
  final double total;
  final String centerLabel;
  final Currency currency;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = byCategory.take(colors.length).toList();
    final otherTotal = byCategory
        .skip(colors.length)
        .fold(0.0, (sum, e) => sum + e.value);

    return SizedBox(
      height: 200,
      child: Stack(
        alignment: Alignment.center,
        children: [
          PieChart(
            PieChartData(
              sectionsSpace: 2,
              centerSpaceRadius: 56,
              startDegreeOffset: -90,
              sections: [
                for (var i = 0; i < top.length; i++)
                  PieChartSectionData(
                    value: top[i].value,
                    color: sliceColor(i, colors, theme.colorScheme),
                    radius: 34,
                    showTitle: false,
                  ),
                if (otherTotal > 0)
                  PieChartSectionData(
                    value: otherTotal,
                    color: theme.colorScheme.outlineVariant,
                    radius: 34,
                    showTitle: false,
                  ),
              ],
            ),
          ),
          // Centre label: what the donut adds up to.
          SizedBox(
            width: 96,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  centerLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    letterSpacing: 0.6,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatMoney(total, currency, withCode: false),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Ranked category rows: colour dot, name, share bar, percentage, amount.
class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.byCategory,
    required this.total,
    required this.currency,
    required this.colors,
    required this.nameOf,
    required this.onTap,
  });

  /// Category id -> total, in display order.
  final List<MapEntry<String, double>> byCategory;
  final double total;
  final Currency currency;
  final List<Color> colors;
  final String Function(String categoryId) nameOf;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxCategory = byCategory.fold(
      0.0,
      (m, e) => e.value > m ? e.value : m,
    );

    return Column(
      children: [
        for (var i = 0; i < byCategory.length; i++)
          InkWell(
            key: ValueKey('report-category-${nameOf(byCategory[i].key)}'),
            borderRadius: BorderRadius.circular(6),
            onTap: () => onTap(byCategory[i].key),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < colors.length
                          ? sliceColor(i, colors, theme.colorScheme)
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 86,
                    child: Text(
                      nameOf(byCategory[i].key),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Expanded(
                    child: MagnitudeBar(
                      fraction: maxCategory == 0
                          ? 0
                          : byCategory[i].value / maxCategory,
                      color: i < colors.length
                          ? sliceColor(i, colors, theme.colorScheme)
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text(
                      total == 0
                          ? ''
                          : '${(byCategory[i].value / total * 100).toStringAsFixed(0)}%',
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 92,
                    child: Text(
                      formatMoney(
                        byCategory[i].value,
                        currency,
                        withCode: false,
                      ),
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.entries});

  final List<(String, Color)> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Wraps: four category names don't fit one line on a small phone.
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final (label, color) in entries)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Spent / Income / Net per sub-period; the Expenses and Income views keep
/// only their own column.
class _SummaryTable extends StatelessWidget {
  const _SummaryTable({
    required this.data,
    required this.currency,
    required this.view,
  });

  final ReportData data;
  final Currency currency;
  final ReportView view;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    TextStyle? netStyle(double net) => theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: net >= 0 ? theme.colorScheme.tertiary : theme.colorScheme.error,
    );
    final showSpent = view != ReportView.income;
    final showIncome = view != ReportView.expenses;
    final showNet = view == ReportView.both;
    final started = startedBuckets(data.buckets);
    final avgSpent = averageOf([
      for (final b in data.buckets) b.expense,
    ], started);
    final avgIncome = averageOf([
      for (final b in data.buckets) b.income,
    ], started);
    final bold = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    Widget header(String text) => Text(
      text,
      textAlign: TextAlign.right,
      style: theme.textTheme.labelLarge,
    );
    Widget amount(double v, {TextStyle? style}) => Text(
      formatMoney(v, currency, withCode: false),
      textAlign: TextAlign.right,
      style: style,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Table(
          // Sized to its labels: rolling periods use "Jan 26".
          columnWidths: const {0: IntrinsicColumnWidth()},
          children: [
            TableRow(
              children: [
                const SizedBox(),
                if (showSpent) header('Spent'),
                if (showIncome) header('Income'),
                if (showNet) header('Net'),
              ],
            ),
            for (final b in data.buckets)
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(b.label),
                  ),
                  if (showSpent) amount(b.expense),
                  if (showIncome) amount(b.income),
                  if (showNet)
                    amount(
                      b.income - b.expense,
                      style: netStyle(b.income - b.expense),
                    ),
                ],
              ),
            TableRow(
              key: const ValueKey('report-average-row'),
              decoration: averageRowDecoration(theme),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4, right: 8),
                  child: Text('Avg', style: bold),
                ),
                if (showSpent) amount(avgSpent, style: bold),
                if (showIncome) amount(avgIncome, style: bold),
                if (showNet)
                  amount(
                    avgIncome - avgSpent,
                    style: netStyle(avgIncome - avgSpent),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.color,
    this.delta,
    this.downIsGood = true,
  });

  final String label;
  final String value;
  final Color color;

  /// Fractional change vs the previous period (0.12 = +12%); null hides it.
  final double? delta;
  final bool downIsGood;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = delta;
    final up = d != null && d >= 0;
    final good = d != null && (up != downIsGood);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (d != null) ...[
              const SizedBox(height: 2),
              Text(
                '${up ? '▲' : '▼'} ${(d.abs() * 100).toStringAsFixed(0)}% vs prev',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: good
                      ? theme.colorScheme.tertiary
                      : theme.colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One chart series: legend label, colour, and a value per bucket.
typedef _Series = (String, Color, List<double>);

class _BucketChart extends StatelessWidget {
  const _BucketChart({
    required this.labels,
    required this.series,
    required this.currency,
  });

  final List<String> labels;
  final List<_Series> series;
  final Currency currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (labels.isEmpty) return const SizedBox.shrink();
    final paired = series.length > 1;
    // Sized from the space available, so up to four categories across 24
    // months still fit without bars overlapping.
    return LayoutBuilder(
      builder: (context, constraints) {
        final slots = labels.length * series.length;
        final barWidth = (constraints.maxWidth / slots * 0.6).clamp(1.5, 14.0);
        return _chart(theme, paired, barWidth);
      },
    );
  }

  Widget _chart(ThemeData theme, bool paired, double barWidth) {
    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (value) => FlLine(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => theme.colorScheme.inverseSurface,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final name = paired ? '${series[rodIndex].$1} ' : '';
              return BarTooltipItem(
                '${labels[group.x]}\n$name${formatMoney(rod.toY, currency)}',
                TextStyle(color: theme.colorScheme.onInverseSurface),
              );
            },
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: _bottomTitles(labels, theme),
        ),
        barGroups: [
          for (var i = 0; i < labels.length; i++)
            BarChartGroupData(
              x: i,
              barsSpace: paired ? (barWidth / 4).clamp(0.5, 2.0) : 2,
              barRods: [
                for (final (_, color, values) in series)
                  BarChartRodData(
                    toY: values[i],
                    color: color,
                    width: barWidth,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(4),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Drill-down for one category: its total, trend across the period's
/// buckets, and the transactions behind it (tap one to edit).
class _CategoryDetailSheet extends ConsumerStatefulWidget {
  const _CategoryDetailSheet({
    required this.initial,
    required this.reload,
    required this.kind,
    required this.categoryId,
    required this.currency,
  });

  final ReportData initial;
  final Future<ReportData> Function() reload;
  final String kind;
  final String categoryId;
  final Currency currency;

  @override
  ConsumerState<_CategoryDetailSheet> createState() =>
      _CategoryDetailSheetState();
}

class _CategoryDetailSheetState extends ConsumerState<_CategoryDetailSheet> {
  late ReportData _data = widget.initial;

  Future<void> _edit(Transaction tx) async {
    await showTransactionSheet(context, ref, tx: tx);
    final fresh = await widget.reload();
    if (mounted) setState(() => _data = fresh);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = widget.currency;
    final isIncome = widget.kind == TxKind.income;
    final color = isIncome
        ? theme.colorScheme.tertiary
        : theme.colorScheme.primary;
    final entries = categoryEntries(_data, widget.categoryId);
    final trend = categoryTrend(_data, widget.categoryId);
    final name = _data.nameOf(widget.categoryId);
    final total = entries.fold(0.0, (sum, e) => sum + e.converted);
    final kindTotal = isIncome ? _data.incomeTotal : _data.expenseTotal;
    final accounts = ref.watch(everyLedgerAccountsProvider).value ?? [];
    final accountById = {for (final a in accounts) a.id: a};

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              name,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${formatMoney(total, currency)}'
              '${kindTotal > 0 ? ' · ${(total / kindTotal * 100).toStringAsFixed(0)}% of ${isIncome ? 'income' : 'spending'}' : ''}'
              ' · ${entries.length} transaction${entries.length == 1 ? '' : 's'}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (trend.length > 1) ...[
              const SizedBox(height: 16),
              SizedBox(
                height: 140,
                child: _BucketChart(
                  labels: [for (final b in _data.buckets) b.label],
                  series: [(name, color, trend)],
                  currency: currency,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No transactions left in this category.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final e in entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  e.tx.note?.isNotEmpty == true
                      ? e.tx.note!
                      : accountById[e.tx.accountId]?.name ?? '?',
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    DateFormat('d MMM yyyy').format(e.tx.date),
                    if (e.tx.note?.isNotEmpty == true)
                      accountById[e.tx.accountId]?.name ?? '?',
                  ].join(' · '),
                ),
                trailing: Text(
                  formatMoney(
                    e.tx.amount,
                    CurrencyX.fromCode(
                      accountById[e.tx.accountId]?.currency ?? 'UGX',
                    ),
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isIncome
                        ? theme.colorScheme.tertiary
                        : theme.colorScheme.error,
                  ),
                ),
                onTap: () => _edit(e.tx),
              ),
          ],
        ),
      ),
    );
  }
}

/// Bucket labels along the x axis, thinned to about eight so they never
/// collide (31 days, 24 months, many years).
AxisTitles _bottomTitles(List<String> labels, ThemeData theme) {
  final step = (labels.length / 8).ceil().clamp(1, labels.length);
  return AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 24,
      interval: 1,
      getTitlesWidget: (value, meta) {
        final i = value.toInt();
        if (i != value || i < 0 || i >= labels.length || i % step != 0) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            labels[i],
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        );
      },
    ),
  );
}

/// The report narrowed to a handful of categories: their combined total,
/// one line (or bar series) per category over time, and a column each in
/// the summary table.
class _CategoryCompareBody extends StatelessWidget {
  const _CategoryCompareBody({
    required this.data,
    required this.currency,
    required this.period,
    required this.isIncome,
    required this.categoryIds,
    required this.unitName,
    required this.chartStyle,
    required this.onChartStyle,
    required this.onCategoryTap,
  });

  final ReportData data;
  final Currency currency;
  final ReportPeriod period;
  final bool isIncome;
  final List<String> categoryIds;
  final String unitName;
  final _ChartStyle chartStyle;
  final ValueChanged<_ChartStyle> onChartStyle;
  final ValueChanged<String> onCategoryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = seriesColors(theme.brightness);
    final labels = [for (final b in data.buckets) b.label];
    final series = <_Series>[
      for (var i = 0; i < categoryIds.length; i++)
        (
          data.nameOf(categoryIds[i]),
          colors[i % colors.length],
          categoryTrend(data, categoryIds[i]),
        ),
    ];
    final totals = [
      for (final id in categoryIds) MapEntry(id, categoriesTotal(data, [id])),
    ];
    final total = totals.fold(0.0, (sum, e) => sum + e.value);
    final kindTotal = isIncome ? data.incomeTotal : data.expenseTotal;
    final prev = data.prevByCategory;
    final prevTotal = prev == null
        ? null
        : categoryIds.fold(0.0, (sum, id) => sum + (prev[id] ?? 0));
    final delta = prevTotal == null || prevTotal <= 0
        ? null
        : (total - prevTotal) / prevTotal;
    final elapsed = startedBuckets(data.buckets);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _StatCard(
          label: categoryIds.length == 1
              ? data.nameOf(categoryIds.single)
              : '${categoryIds.length} categories',
          value: formatMoney(total, currency, withCode: false),
          color: isIncome
              ? theme.colorScheme.tertiary
              : theme.colorScheme.error,
          delta: delta,
          downIsGood: !isIncome,
        ),
        const SizedBox(height: 8),
        Text(
          [
            if (kindTotal > 0)
              '${(total / kindTotal * 100).toStringAsFixed(0)}% of '
                  '${isIncome ? 'income' : 'spending'}',
            'average ${formatMoney(total / elapsed, currency, withCode: false)} per $unitName',
          ].join(' · '),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (data.missingRates)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Some entries were skipped: no exchange rate available.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: SectionLabel('By $unitName')),
            SegmentedButton<_ChartStyle>(
              key: const ValueKey('report-chart-style'),
              segments: const [
                ButtonSegment(
                  value: _ChartStyle.bar,
                  icon: Icon(Icons.bar_chart, size: 18),
                  tooltip: 'Bar chart',
                ),
                ButtonSegment(
                  value: _ChartStyle.line,
                  icon: Icon(Icons.show_chart, size: 18),
                  tooltip: 'Line chart',
                ),
              ],
              selected: {chartStyle},
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity(horizontal: -4, vertical: -4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onSelectionChanged: (s) => onChartStyle(s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (series.length > 1) ...[
          _ChartLegend(entries: [for (final s in series) (s.$1, s.$2)]),
          const SizedBox(height: 8),
        ],
        SizedBox(
          height: 200,
          child: chartStyle == _ChartStyle.bar
              ? _BucketChart(labels: labels, series: series, currency: currency)
              : _CategoryLineChart(
                  labels: labels,
                  series: series,
                  currency: currency,
                ),
        ),
        const SizedBox(height: 24),
        const SectionLabel('Categories'),
        const SizedBox(height: 8),
        _CategoryList(
          byCategory: totals,
          total: total,
          currency: currency,
          colors: colors,
          nameOf: data.nameOf,
          onTap: onCategoryTap,
        ),
        if (period != ReportPeriod.month) ...[
          const SizedBox(height: 24),
          SectionLabel(
            period == ReportPeriod.all ? 'Yearly summary' : 'Monthly summary',
          ),
          const SizedBox(height: 8),
          _CompareTable(
            labels: labels,
            series: series,
            currency: currency,
            started: elapsed,
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

/// One line per category; used when comparing two or more.
class _CategoryLineChart extends StatelessWidget {
  const _CategoryLineChart({
    required this.labels,
    required this.series,
    required this.currency,
  });

  final List<String> labels;
  final List<_Series> series;
  final Currency currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LineChart(
      LineChartData(
        minY: 0,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (value) => FlLine(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: _bottomTitles(labels, theme),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => theme.colorScheme.inverseSurface,
            getTooltipItems: (spots) => [
              for (var i = 0; i < spots.length; i++)
                LineTooltipItem(
                  '${i == 0 ? '${labels[spots[i].x.toInt()]}\n' : ''}'
                  '${series[spots[i].barIndex].$1} '
                  '${formatMoney(spots[i].y, currency, withCode: false)}',
                  TextStyle(
                    color: series[spots[i].barIndex].$2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
        lineBarsData: [
          for (final (_, color, values) in series)
            LineChartBarData(
              spots: [
                for (var i = 0; i < values.length; i++)
                  FlSpot(i.toDouble(), values[i]),
              ],
              color: color,
              barWidth: 2.5,
              isCurved: false,
              dotData: FlDotData(show: values.length <= 24),
            ),
        ],
      ),
    );
  }
}

/// Per-bucket amounts with a column per category and a Total when there is
/// more than one; scrolls sideways if it outgrows the screen.
class _CompareTable extends StatelessWidget {
  const _CompareTable({
    required this.labels,
    required this.series,
    required this.currency,
    required this.started,
  });

  final List<String> labels;
  final List<_Series> series;
  final Currency currency;

  /// Buckets that have started, for the average row.
  final int started;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final withTotal = series.length > 1;
    Widget cell(String text, {TextStyle? style, bool left = false}) => Padding(
      padding: EdgeInsets.fromLTRB(left ? 0 : 16, 4, 0, 4),
      child: Text(
        text,
        textAlign: left ? TextAlign.left : TextAlign.right,
        style: style,
      ),
    );
    final header = theme.textTheme.labelLarge;
    final bold = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    String money(double v) => formatMoney(v, currency, withCode: false);

    return Card(
      key: const ValueKey('report-compare-table'),
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(12),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            TableRow(
              children: [
                cell('', left: true),
                for (final s in series) cell(s.$1, style: header),
                if (withTotal) cell('Total', style: header),
              ],
            ),
            for (var i = 0; i < labels.length; i++)
              TableRow(
                children: [
                  cell(labels[i], left: true),
                  for (final s in series) cell(money(s.$3[i])),
                  if (withTotal)
                    cell(
                      money(series.fold(0.0, (sum, s) => sum + s.$3[i])),
                      style: bold,
                    ),
                ],
              ),
            TableRow(
              key: const ValueKey('report-average-row'),
              decoration: averageRowDecoration(theme),
              children: [
                cell('Avg', style: bold, left: true),
                for (final s in series)
                  cell(money(averageOf(s.$3, started)), style: bold),
                if (withTotal)
                  cell(
                    money(
                      series.fold(
                        0.0,
                        (sum, s) => sum + averageOf(s.$3, started),
                      ),
                    ),
                    style: bold,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One compact line linking to the budget: "Budget 18.2M of 26.9M · 68%"
/// with a bar. Shows nothing for a ledger without a budget.
class _BudgetSummaryLine extends ConsumerWidget {
  const _BudgetSummaryLine({required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);
    final ledgerId = ref.watch(selectedLedgerProvider);
    final currency = ref.watch(displayCurrencyProvider);
    return FutureBuilder<BudgetReport>(
      key: ValueKey('budget-$ledgerId-$month-$currency'),
      future: computeBudget(
        db: db,
        ledgerId: ledgerId,
        month: month,
        mode: BudgetMode.month,
        currency: currency,
      ),
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null || data.lines.isEmpty) return const SizedBox();
        final spent = data.spentTotal;
        final budget = data.budgetTotal;
        final color = budgetStatusColor(data.status, theme);
        String money(double v) => formatMoney(v, currency, withCode: false);
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: InkWell(
            key: const ValueKey('report-budget-line'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => BudgetScreen(initialMonth: month),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Budget ${money(spent)} of ${money(budget)}',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        budget > 0
                            ? '${(spent / budget * 100).toStringAsFixed(0)}%'
                            : '',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  BudgetBar(
                    fraction: budget > 0 ? spent / budget : 0,
                    pace: data.pace,
                    color: color,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
