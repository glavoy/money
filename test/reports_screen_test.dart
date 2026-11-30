import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money/data/database.dart';
import 'package:money/data/seed.dart';
import 'package:money/main.dart';
import 'package:money/shared/providers.dart';

Future<AppDatabase> pumpApp(
  WidgetTester tester, {
  Future<void> Function(AppDatabase db)? seed,
}) async {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  // Seed before the first pump: drift streams that are already subscribed do
  // not reliably re-emit under the widget tester's fake clock.
  await seed?.call(db);

  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        autoFetchTodayRateProvider.overrideWithValue(false),
      ],
      child: const ExpenseTrackerApp(),
    ),
  );
  await tester.pumpAndSettle();
  return db;
}

Future<void> tearDownTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

Future<void> addTx(
  AppDatabase db, {
  required String id,
  required String kind,
  required double amount,
  required String categoryId,
  required DateTime date,
  String accountId = 'acc-cash',
}) {
  final now = DateTime.now().toUtc();
  return db.upsertTransaction(
    TransactionsCompanion.insert(
      id: id,
      ledgerId: const Value(personalLedgerId),
      date: date,
      kind: kind,
      amount: amount,
      accountId: accountId,
      categoryId: Value(categoryId),
      createdAt: now,
      updatedAt: now,
    ),
  );
}

/// The report loads through a FutureBuilder with a spinner, which never
/// lets pumpAndSettle finish; give the database real time instead.
Future<void> waitForReport(WidgetTester tester) async {
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) return;
  }
  fail('report never finished loading');
}

void main() {
  testWidgets('Income view breaks income down and drills into a category', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    await pumpApp(
      tester,
      seed: (db) async {
        await addTx(
          db,
          id: 'tx-salary',
          kind: TxKind.income,
          amount: 400000,
          categoryId: seedCategoryId('Salary', CategoryKind.income),
          date: today,
        );
        await addTx(
          db,
          id: 'tx-food',
          kind: TxKind.expense,
          amount: 12000,
          categoryId: seedCategoryId('food', CategoryKind.expense),
          date: today,
        );
      },
    );

    await tester.tap(find.text('Reports'));
    await waitForReport(tester);
    // Both (the default) shows the expense breakdown. "SPENT" is on the
    // stat card too, so the donut makes it two.
    expect(find.text('SPENT'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('report-category-food')), findsOneWidget);

    await tester.tap(find.text('Income').first);
    await tester.pumpAndSettle();
    expect(find.text('EARNED'), findsOneWidget);
    expect(find.text('SPENT'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-category-food')), findsNothing);
    final salary = find.byKey(const ValueKey('report-category-Salary'));
    expect(salary, findsOneWidget);

    await tester.ensureVisible(salary);
    await tester.tap(salary);
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining('100% of income'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Cash')),
      findsOneWidget,
    );

    await tearDownTree(tester);
  });

  testWidgets('comparing two categories shows a line each and a Total', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    await pumpApp(
      tester,
      seed: (db) async {
        for (final (id, cat, amount) in [
          ('f1', 'food', 12000.0),
          ('b1', 'beer', 8000.0),
          ('h1', 'house', 50000.0),
        ]) {
          await addTx(
            db,
            id: id,
            kind: TxKind.expense,
            amount: amount,
            categoryId: seedCategoryId(cat, CategoryKind.expense),
            date: today,
          );
        }
      },
    );

    await tester.tap(find.text('Reports'));
    await waitForReport(tester);
    await tester.tap(find.text('12M'));
    await waitForReport(tester);

    await tester.tap(find.byKey(const ValueKey('report-categories-chip')));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    await tester.tap(find.descendant(of: sheet, matching: find.text('food')));
    await tester.pump();
    await tester.tap(find.descendant(of: sheet, matching: find.text('beer')));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('food, beer'), findsOneWidget);
    expect(find.text('2 categories'.toUpperCase()), findsOneWidget);
    expect(find.byType(LineChart), findsOneWidget);
    // The user can switch the comparison to grouped bars and back.
    await tester.tap(find.byTooltip('Bar chart'));
    await tester.pumpAndSettle();
    expect(find.byType(LineChart), findsNothing);
    expect(find.byType(BarChart), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Line chart'));
    await tester.pumpAndSettle();
    expect(find.byType(LineChart), findsOneWidget);
    final table = find.byKey(const ValueKey('report-compare-table'));
    await tester.ensureVisible(table);
    expect(
      find.descendant(of: table, matching: find.text('Total')),
      findsOneWidget,
    );
    // Averages over the 12 months: food 12,000/12, beer 8,000/12.
    expect(
      find.descendant(of: table, matching: find.text('Avg')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('1,000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('1,667')),
      findsOneWidget,
    );
    // house wasn't picked, so it's not in the comparison.
    expect(find.byKey(const ValueKey('report-category-house')), findsNothing);

    await tester.tap(find.byTooltip('Show all categories'));
    await tester.pumpAndSettle();
    expect(find.text('All categories'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-category-house')), findsOneWidget);
    // The normal monthly summary has an average row too: 70,000 / 12.
    final avgRow = find.text('Avg');
    await tester.ensureVisible(avgRow);
    expect(avgRow, findsOneWidget);
    expect(find.text('5,833'), findsOneWidget);

    await tearDownTree(tester);
  });
}
