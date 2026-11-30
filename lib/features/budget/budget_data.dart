import '../../data/database.dart';
import '../../shared/currency.dart';
import '../reports/report_data.dart';

/// What period the budget screen compares.
enum BudgetMode {
  /// One month.
  month,

  /// January up to the selected month, stepped a month at a time, to watch
  /// the year build up (e.g. Jan–Jun for a mid-year check).
  ytd,

  /// A whole year, stepped a year at a time: January to December for past
  /// years, January to now for the current one.
  year,
}

/// How a category is tracking against its budget.
enum BudgetStatus {
  /// Spent no more than the share of the budget the period so far allows.
  onTrack,

  /// Still under budget, but spending faster than the period is passing.
  aheadOfPace,

  /// Spent more than the whole budget.
  over,
}

class BudgetLine {
  const BudgetLine({
    required this.categoryId,
    required this.name,
    required this.spent,
    required this.budget,
    required this.status,
  });

  final String categoryId;
  final String name;
  final double spent;
  final double budget;
  final BudgetStatus status;

  double get remaining => budget - spent;

  /// Share of the budget used; can exceed 1. Infinite for a zero budget
  /// with spending.
  double get fraction =>
      budget > 0 ? spent / budget : (spent > 0 ? double.infinity : 0);
}

class BudgetReport {
  const BudgetReport({
    required this.month,
    required this.mode,
    required this.from,
    required this.to,
    required this.pace,
    required this.lines,
    required this.unbudgeted,
    required this.hasAnyBudget,
    required this.missingRates,
    required this.report,
  });

  /// The selected month (UTC, 1st of the month).
  final DateTime month;
  final BudgetMode mode;

  /// The date range compared (inclusive).
  final DateTime from;
  final DateTime to;

  /// Share of the period that has passed, 0..1.
  final double pace;

  /// Budgeted categories, most used first.
  final List<BudgetLine> lines;

  /// Categories with spending but no budget: id -> spent, largest first.
  final List<MapEntry<String, double>> unbudgeted;

  /// Whether this ledger has any budget rows at all (drives the empty
  /// state, as opposed to "no budget in force this month").
  final bool hasAnyBudget;

  /// True when spending or a budget couldn't be converted (no FX rate).
  final bool missingRates;

  /// The underlying report, for the transactions behind each category.
  final ReportData report;

  double get spentTotal => lines.fold(0.0, (s, l) => s + l.spent);
  double get budgetTotal => lines.fold(0.0, (s, l) => s + l.budget);

  BudgetStatus get status => statusFor(spentTotal, budgetTotal, pace);

  /// Entries of [categoryId] that fall inside [from]..[to], newest first.
  List<ReportEntry> entriesFor(String categoryId) => [
    for (final e in categoryEntries(report, categoryId))
      if (!e.tx.date.isBefore(from) && !e.tx.date.isAfter(to)) e,
  ];
}

BudgetStatus statusFor(double spent, double budget, double pace) {
  if (spent > budget + 0.005) return BudgetStatus.over;
  if (spent > budget * pace + 0.005) return BudgetStatus.aheadOfPace;
  return BudgetStatus.onTrack;
}

int _daysIn(DateTime month) => DateTime.utc(month.year, month.month + 1, 0).day;

/// Share of [month] that has passed by [today]: 0 before it, 1 after it.
double monthPace(DateTime month, DateTime today) {
  final start = DateTime.utc(month.year, month.month);
  final day = DateTime.utc(today.year, today.month, today.day);
  if (day.isBefore(start)) return 0;
  if (day.year != start.year || day.month != start.month) return 1;
  return day.day / _daysIn(start);
}

Future<BudgetReport> computeBudget({
  required AppDatabase db,
  required String ledgerId,
  required DateTime month,
  required BudgetMode mode,
  required Currency currency,
  DateTime? today,
}) async {
  final now = today ?? DateTime.now();
  final selected = DateTime.utc(month.year, month.month);
  final months = mode == BudgetMode.month
      ? [selected]
      : [
          for (var m = 1; m <= selected.month; m++)
            DateTime.utc(selected.year, m),
        ];

  // Spending reuses the report pipeline, so FX conversion, transfers and
  // "exclude from report" behave exactly as they do in Reports.
  final report = await computeReport(
    db: db,
    ledgerId: ledgerId,
    period: mode == BudgetMode.month ? ReportPeriod.month : ReportPeriod.year,
    anchor: selected,
    currency: currency,
  );
  final spent = <String, double>{};
  if (mode == BudgetMode.month) {
    for (final e in report.expenseByCategory) {
      spent[e.key] = e.value;
    }
  } else {
    for (final e in report.expenseByCategory) {
      final trend = categoryTrend(report, e.key);
      spent[e.key] = trend.take(selected.month).fold(0.0, (s, v) => s + v);
    }
  }

  final rows = await db.getBudgets(ledgerId);
  final rate = await db.getRateOn(DateTime.utc(now.year, now.month, now.day));
  var missingRates = report.missingRates;
  final budget = <String, double>{};
  for (final m in months) {
    for (final e in effectiveBudgets(rows, m).entries) {
      final converted = convertWithRate(
        e.value.amount,
        CurrencyX.fromCode(e.value.currency),
        currency,
        rate,
      );
      if (converted == null) {
        missingRates = true;
        continue;
      }
      budget[e.key] = (budget[e.key] ?? 0) + converted;
    }
  }

  final pace =
      months.fold(0.0, (s, m) => s + monthPace(m, now)) / months.length;

  final lines =
      [
        for (final e in budget.entries)
          BudgetLine(
            categoryId: e.key,
            name: report.nameOf(e.key),
            spent: spent[e.key] ?? 0,
            budget: e.value,
            status: statusFor(spent[e.key] ?? 0, e.value, pace),
          ),
      ]..sort((a, b) {
        final byFraction = b.fraction.compareTo(a.fraction);
        return byFraction != 0 ? byFraction : b.budget.compareTo(a.budget);
      });
  final unbudgeted = [
    for (final e in spent.entries)
      if (!budget.containsKey(e.key) && e.value > 0) e,
  ]..sort((a, b) => b.value.compareTo(a.value));

  return BudgetReport(
    month: selected,
    mode: mode,
    from: months.first,
    to: DateTime.utc(selected.year, selected.month + 1, 0),
    pace: pace,
    lines: lines,
    unbudgeted: unbudgeted,
    hasAnyBudget: rows.any((r) => r.amount != null),
    missingRates: missingRates,
    report: report,
  );
}
