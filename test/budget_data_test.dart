import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money/data/database.dart';
import 'package:money/data/seed.dart';
import 'package:money/features/budget/budget_data.dart';
import 'package:money/shared/currency.dart';

void main() {
  late AppDatabase db;
  var ids = 0;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  String cat(String name) => seedCategoryId(name, CategoryKind.expense);

  Future<void> spend(
    DateTime date,
    double amount,
    String category, {
    String account = 'acc-cash',
    bool exclude = false,
  }) {
    final now = DateTime.now().toUtc();
    return db.upsertTransaction(
      TransactionsCompanion.insert(
        id: 'tx${ids++}',
        date: date,
        kind: TxKind.expense,
        amount: amount,
        accountId: account,
        categoryId: Value(cat(category)),
        excludeFromReport: Value(exclude),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<void> budget(DateTime month, String category, double? amount) =>
      db.setBudget(
        ledgerId: personalLedgerId,
        categoryId: cat(category),
        month: month,
        amount: amount,
        newId: () => 'b${ids++}',
      );

  Future<BudgetReport> compute(
    DateTime month,
    BudgetMode mode, {
    required DateTime today,
    Currency currency = Currency.ugx,
  }) => computeBudget(
    db: db,
    ledgerId: personalLedgerId,
    month: month,
    mode: mode,
    currency: currency,
    today: today,
  );

  BudgetLine line(BudgetReport r, String category) =>
      r.lines.singleWhere((l) => l.categoryId == cat(category));

  test('month: status follows pace, unbudgeted spending listed', () async {
    await budget(DateTime.utc(2026, 11), 'food', 100000);
    await budget(DateTime.utc(2026, 11), 'beer', 50000);
    await budget(DateTime.utc(2026, 11), 'petrol', 80000);
    await spend(DateTime.utc(2026, 11, 3), 60000, 'food');
    await spend(DateTime.utc(2026, 11, 4), 60000, 'beer');
    await spend(DateTime.utc(2026, 11, 5), 20000, 'house');
    await spend(DateTime.utc(2026, 11, 6), 99999, 'petrol', exclude: true);

    final r = await compute(
      DateTime.utc(2026, 11),
      BudgetMode.month,
      today: DateTime.utc(2026, 11, 15),
    );

    expect(r.pace, 0.5);
    expect(line(r, 'food').status, BudgetStatus.aheadOfPace);
    expect(line(r, 'beer').status, BudgetStatus.over);
    // Excluded from reports, so it doesn't count against the budget.
    expect(line(r, 'petrol').spent, 0);
    expect(line(r, 'petrol').status, BudgetStatus.onTrack);
    expect(r.lines.first.categoryId, cat('beer')); // most used first
    expect(r.budgetTotal, 230000);
    expect(r.spentTotal, 120000);
    expect(r.unbudgeted.single.key, cat('house'));
    expect(r.hasAnyBudget, true);
  });

  test('a past month counts as fully elapsed', () async {
    await budget(DateTime.utc(2026, 10), 'food', 100000);
    await spend(DateTime.utc(2026, 10, 3), 60000, 'food');
    final r = await compute(
      DateTime.utc(2026, 10),
      BudgetMode.month,
      today: DateTime.utc(2026, 11, 15),
    );
    expect(r.pace, 1);
    expect(line(r, 'food').status, BudgetStatus.onTrack);
  });

  test('year to date sums each month\'s budget in force', () async {
    await budget(DateTime.utc(2026, 1), 'food', 100000);
    await budget(DateTime.utc(2026, 3), 'food', 150000);
    await spend(DateTime.utc(2026, 1, 10), 90000, 'food');
    await spend(DateTime.utc(2026, 4, 2), 200000, 'food');
    // After the selected month, so outside year-to-date April.
    await spend(DateTime.utc(2026, 5, 2), 999999, 'food');

    final r = await compute(
      DateTime.utc(2026, 4),
      BudgetMode.ytd,
      today: DateTime.utc(2026, 6, 1),
    );
    final food = line(r, 'food');
    expect(food.budget, 100000 + 100000 + 150000 + 150000);
    expect(food.spent, 290000);
    expect(r.pace, 1);
    expect(r.entriesFor(cat('food')).length, 2);
  });

  test('a removed budget drops out; spending moves to not budgeted', () async {
    await budget(DateTime.utc(2026, 1), 'food', 100000);
    await budget(DateTime.utc(2026, 6), 'food', null);
    await spend(DateTime.utc(2026, 6, 2), 5000, 'food');
    final r = await compute(
      DateTime.utc(2026, 6),
      BudgetMode.month,
      today: DateTime.utc(2026, 6, 20),
    );
    expect(r.lines, isEmpty);
    expect(r.unbudgeted.single.key, cat('food'));
    expect(r.hasAnyBudget, true);
  });

  test('USD spending and display currency are converted', () async {
    await db.upsertRate(
      date: DateTime.utc(2026, 11, 1),
      usdUgx: 3600,
      cadUgx: 2600,
      source: FxSource.import,
      newId: () => 'fx1',
    );
    await budget(DateTime.utc(2026, 11), 'food', 360000);
    await spend(DateTime.utc(2026, 11, 2), 10, 'food', account: 'acc-visa');

    final ugx = await compute(
      DateTime.utc(2026, 11),
      BudgetMode.month,
      today: DateTime.utc(2026, 11, 30),
    );
    expect(line(ugx, 'food').spent, 36000);

    final usd = await compute(
      DateTime.utc(2026, 11),
      BudgetMode.month,
      today: DateTime.utc(2026, 11, 30),
      currency: Currency.usd,
    );
    expect(line(usd, 'food').budget, closeTo(100, 0.001));
    expect(line(usd, 'food').spent, closeTo(10, 0.001));
  });

  test('a ledger without budgets reports none', () async {
    await spend(DateTime.utc(2026, 11, 2), 5000, 'food');
    final r = await compute(
      DateTime.utc(2026, 11),
      BudgetMode.month,
      today: DateTime.utc(2026, 11, 20),
    );
    expect(r.hasAnyBudget, false);
    expect(r.lines, isEmpty);
  });
}
