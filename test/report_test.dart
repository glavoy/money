import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:money/data/database.dart';
import 'package:money/data/seed.dart';
import 'package:money/features/reports/report_data.dart';
import 'package:money/shared/currency.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> addExpense(
    String id,
    DateTime date,
    double amount, {
    String category = 'food',
    String account = 'acc-cash',
    bool excludeFromReport = false,
  }) async {
    final now = DateTime.now().toUtc();
    await db.upsertTransaction(
      TransactionsCompanion.insert(
        id: id,
        date: date,
        kind: TxKind.expense,
        amount: amount,
        accountId: account,
        categoryId: Value(seedCategoryId(category, CategoryKind.expense)),
        excludeFromReport: Value(excludeFromReport),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  test('period ranges and titles', () {
    final anchor = DateTime.utc(2026, 5, 15);
    final month = reportRange(ReportPeriod.month, anchor);
    expect(month.from, DateTime.utc(2026, 5, 1));
    expect(month.to, DateTime.utc(2026, 5, 31));
    final quarter = reportRange(ReportPeriod.quarter, anchor);
    expect(quarter.from, DateTime.utc(2026, 4, 1));
    expect(quarter.to, DateTime.utc(2026, 6, 30));
    final year = reportRange(ReportPeriod.year, anchor);
    expect(year.from, DateTime.utc(2026, 1, 1));
    expect(year.to, DateTime.utc(2026, 12, 31));
    expect(reportTitle(ReportPeriod.quarter, anchor), 'Q2 2026');
    expect(
      shiftAnchor(ReportPeriod.month, DateTime.utc(2026, 1, 10), -1).month,
      12,
    );
  });

  test('monthly report sums categories and buckets by day', () async {
    await addExpense('e1', DateTime.utc(2026, 5, 2), 10000);
    await addExpense('e2', DateTime.utc(2026, 5, 2), 5000, category: 'beer');
    await addExpense('e3', DateTime.utc(2026, 5, 20), 20000);
    await addExpense('outside', DateTime.utc(2026, 6, 1), 99999);

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );

    expect(report.expenseTotal, 35000);
    expect(report.nameOf(report.expenseByCategory.first.key), 'food');
    expect(report.expenseByCategory.first.value, 30000);
    expect(report.buckets.length, 31);
    expect(report.buckets[1].expense, 15000); // May 2nd
    expect(report.buckets[19].expense, 20000); // May 20th
  });

  test(
    'excludeFromReport keeps a transaction out of totals and buckets',
    () async {
      await addExpense('e1', DateTime.utc(2026, 5, 2), 10000);
      await addExpense(
        'per-diem',
        DateTime.utc(2026, 5, 2),
        50000,
        excludeFromReport: true,
      );

      final report = await computeReport(
        db: db,
        ledgerId: personalLedgerId,
        period: ReportPeriod.month,
        anchor: DateTime.utc(2026, 5, 1),
        currency: Currency.ugx,
      );

      expect(report.expenseTotal, 10000);
      expect(report.expenseByCategory.first.value, 10000);
      expect(report.buckets[1].expense, 10000); // May 2nd
    },
  );

  test('converts USD account expenses using the fx rate of the day', () async {
    await db.upsertRate(
      date: DateTime.utc(2026, 5, 1),
      usdUgx: 3600,
      cadUgx: 2600,
      source: FxSource.import,
      newId: () => 'fx1',
    );
    await addExpense('e1', DateTime.utc(2026, 5, 2), 100, account: 'acc-visa');
    await addExpense('e2', DateTime.utc(2026, 5, 3), 36000);

    final ugxReport = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );
    expect(ugxReport.expenseTotal, 100 * 3600 + 36000);

    final usdReport = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.usd,
    );
    expect(usdReport.expenseTotal, closeTo(100 + 10, 0.001));
  });

  test('flags missing rates instead of guessing', () async {
    await addExpense('e1', DateTime.utc(2026, 5, 2), 100, account: 'acc-visa');
    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );
    expect(report.missingRates, true);
    expect(report.expenseTotal, 0);
  });

  test('all-time report buckets by year from the first transaction', () async {
    await addExpense('e1', DateTime.utc(2024, 3, 10), 10000);
    await addExpense('e2', DateTime.utc(2024, 8, 2), 5000, category: 'beer');
    await addExpense('e3', DateTime.utc(2026, 2, 1), 20000);

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.all,
      anchor: DateTime.now(),
      currency: Currency.ugx,
    );

    final currentYear = DateTime.now().year;
    expect(report.buckets.first.label, '2024');
    expect(report.buckets.last.label, '$currentYear');
    expect(report.buckets.length, currentYear - 2024 + 1);
    expect(report.buckets.first.expense, 15000);
    expect(report.buckets[2].expense, 20000);
    expect(report.expenseTotal, 35000);
    // The all-time view has no previous period to compare against.
    expect(report.prevExpenseTotal, null);
    expect(reportTitle(ReportPeriod.all, DateTime.now()), 'All years');
    final anchor = DateTime.utc(2026, 5, 1);
    expect(shiftAnchor(ReportPeriod.all, anchor, -1), anchor);
  });

  test('reports include previous-period totals for comparison', () async {
    await addExpense('apr', DateTime.utc(2026, 4, 10), 40000);
    await addExpense('may', DateTime.utc(2026, 5, 5), 30000);

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );

    expect(report.expenseTotal, 30000);
    expect(report.prevExpenseTotal, 40000);
    expect(report.prevIncomeTotal, 0);
  });

  test('transfers do not appear as spending', () async {
    final now = DateTime.now().toUtc();
    await db.upsertTransaction(
      TransactionsCompanion.insert(
        id: 'tr1',
        date: DateTime.utc(2026, 5, 2),
        kind: TxKind.transfer,
        amount: 1000000,
        accountId: 'acc-cash',
        toAccountId: const Value('acc-mtn'),
        toAmount: const Value(1000000.0),
        createdAt: now,
        updatedAt: now,
      ),
    );
    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );
    expect(report.expenseTotal, 0);
    expect(report.incomeTotal, 0);
  });

  test('income is broken down by category, transfers excluded', () async {
    final now = DateTime.now().toUtc();
    Future<void> addIncome(
      String id,
      DateTime date,
      double amount,
      String c, {
      bool exclude = false,
    }) => db.upsertTransaction(
      TransactionsCompanion.insert(
        id: id,
        date: date,
        kind: TxKind.income,
        amount: amount,
        accountId: 'acc-cash',
        categoryId: Value(seedCategoryId(c, CategoryKind.income)),
        excludeFromReport: Value(exclude),
        createdAt: now,
        updatedAt: now,
      ),
    );
    await addIncome('s1', DateTime.utc(2026, 5, 1), 500000, 'Salary');
    await addIncome('r1', DateTime.utc(2026, 5, 3), 200000, 'Rent income');
    await addIncome('s2', DateTime.utc(2026, 5, 15), 100000, 'Salary');
    await addIncome(
      'x',
      DateTime.utc(2026, 5, 4),
      999,
      'Salary',
      exclude: true,
    );
    await addExpense('e1', DateTime.utc(2026, 5, 2), 10000);
    await db.upsertTransaction(
      TransactionsCompanion.insert(
        id: 'tr1',
        date: DateTime.utc(2026, 5, 2),
        kind: TxKind.transfer,
        amount: 70000,
        accountId: 'acc-cash',
        toAccountId: const Value('acc-mtn'),
        toAmount: const Value(70000.0),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.month,
      anchor: DateTime.utc(2026, 5, 1),
      currency: Currency.ugx,
    );

    expect(report.incomeByCategory.map((e) => report.nameOf(e.key)), [
      'Salary',
      'Rent income',
    ]);
    expect(report.incomeByCategory.first.value, 600000);
    expect(report.nameOf(report.expenseByCategory.single.key), 'food');
    // Entries hold only counted expense/income rows, newest first.
    expect(report.entries.map((e) => e.tx.id), ['s2', 'r1', 'e1', 's1']);
  });

  test('categoryTrend spreads one category across the buckets', () async {
    await addExpense('a', DateTime.utc(2026, 1, 10), 1000);
    await addExpense('b', DateTime.utc(2026, 1, 20), 500);
    await addExpense('c', DateTime.utc(2026, 3, 5), 2000);
    await addExpense('beer', DateTime.utc(2026, 3, 6), 7000, category: 'beer');

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.year,
      anchor: DateTime.utc(2026, 6, 1),
      currency: Currency.ugx,
    );

    final trend = categoryTrend(
      report,
      seedCategoryId('food', CategoryKind.expense),
    );
    expect(trend.length, 12);
    expect(trend[0], 1500);
    expect(trend[1], 0);
    expect(trend[2], 2000);
    expect(
      categoryEntries(
        report,
        seedCategoryId('food', CategoryKind.expense),
      ).map((e) => e.tx.id),
      ['c', 'b', 'a'],
    );
  });

  test('rolling 12/24-month periods cross year boundaries', () {
    final anchor = DateTime.utc(2026, 3, 15);
    final r12 = reportRange(ReportPeriod.last12, anchor);
    expect(r12.from, DateTime.utc(2025, 4, 1));
    expect(r12.to, DateTime.utc(2026, 3, 31));
    final r24 = reportRange(ReportPeriod.last24, anchor);
    expect(r24.from, DateTime.utc(2024, 4, 1));
    expect(reportTitle(ReportPeriod.last12, anchor), 'Apr 25 – Mar 26');
    final back = shiftAnchor(ReportPeriod.last24, anchor, -1);
    expect(
      reportRange(ReportPeriod.last24, back).to,
      DateTime.utc(2024, 3, 31),
    );
  });

  test('rolling report buckets by month and compares categories', () async {
    await addExpense('a', DateTime.utc(2025, 12, 5), 1000);
    await addExpense('b', DateTime.utc(2026, 1, 9), 3000);
    await addExpense('c', DateTime.utc(2026, 1, 9), 700, category: 'beer');
    // The previous 12 months, for the comparison.
    await addExpense('old', DateTime.utc(2025, 2, 1), 400);

    final report = await computeReport(
      db: db,
      ledgerId: personalLedgerId,
      period: ReportPeriod.last12,
      anchor: DateTime.utc(2026, 2, 10),
      currency: Currency.ugx,
    );

    expect(report.buckets.length, 12);
    expect(report.buckets.first.label, 'Mar 25');
    expect(report.buckets[9].label, 'Dec');
    expect(report.buckets[10].label, 'Jan 26');
    final food = seedCategoryId('food', CategoryKind.expense);
    final beer = seedCategoryId('beer', CategoryKind.expense);
    expect(categoryTrend(report, food).sublist(9), [1000, 3000, 0]);
    expect(categoriesTotal(report, [food, beer]), 4700);
    expect(report.prevByCategory?[food], 400);
    expect(report.prevByCategory?[beer], null);
  });
}
