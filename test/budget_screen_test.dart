import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money/data/database.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:money/data/seed.dart';
import 'package:money/main.dart';
import 'package:money/shared/providers.dart';

Future<AppDatabase> pumpApp(
  WidgetTester tester, {
  Future<void> Function(AppDatabase db)? seed,
}) async {
  // Settings shows the app version; there's no platform plugin in tests.
  PackageInfo.setMockInitialValues(
    appName: 'Money',
    packageName: 'money',
    version: '0.0.0',
    buildNumber: '0',
    buildSignature: '',
  );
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
Future<void> waitForLoad(WidgetTester tester) async {
  // Let a page transition finish first, so the new page's spinner exists
  // before we check for it.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) return;
  }
  fail('never finished loading');
}

/// Budget is a bottom-nav tab.
Future<void> openBudget(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Budget'),
    ),
  );
  await waitForLoad(tester);
}

void main() {
  testWidgets('set up a budget, then see it on the Budget screen and Reports', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    await pumpApp(
      tester,
      seed: (db) async {
        await addTx(
          db,
          id: 'tx-food',
          kind: TxKind.expense,
          amount: 30000,
          categoryId: seedCategoryId('food', CategoryKind.expense),
          date: today,
        );
        await addTx(
          db,
          id: 'tx-house',
          kind: TxKind.expense,
          amount: 5000,
          categoryId: seedCategoryId('house', CategoryKind.expense),
          date: today,
        );
      },
    );

    await openBudget(tester);
    expect(find.text('No budget for Personal'), findsOneWidget);

    await tester.tap(find.text('Set up budget'));
    await waitForLoad(tester);
    await tester.enterText(
      find.byKey(const ValueKey('budget-field-food')),
      '100,000',
    );
    await tester.pump();
    expect(find.text('Monthly total 100,000 UGX'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await waitForLoad(tester);

    expect(find.byKey(const ValueKey('budget-row-food')), findsOneWidget);
    expect(find.text('30,000 of 100,000'), findsWidgets);
    expect(find.text('70,000 left'), findsOneWidget);
    // house has spending but no budget.
    expect(find.textContaining('Not budgeted'), findsOneWidget);

    // Set a budget for an unbudgeted category straight from the list.
    await tester.tap(find.textContaining('Not budgeted'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unbudgeted-house')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('budget-amount-field')),
      '20000',
    );
    await tester.tap(find.text('Save'));
    await waitForLoad(tester);
    expect(find.byKey(const ValueKey('budget-row-house')), findsOneWidget);
    expect(find.text('15,000 left'), findsOneWidget);

    // Change an existing budget from its row.
    await tester.tap(find.byKey(const ValueKey('budget-row-food')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change budget'));
    await tester.pumpAndSettle();
    expect(find.text('100,000'), findsOneWidget); // prefilled
    await tester.enterText(
      find.byKey(const ValueKey('budget-amount-field')),
      '150,000',
    );
    await tester.tap(find.text('Save'));
    await waitForLoad(tester);
    expect(find.text('30,000 of 150,000'), findsOneWidget);
    expect(find.text('Add or change budgets'), findsOneWidget);

    // Reports' Month view links to it with one line.
    await tester.tap(find.text('Reports'));
    await waitForLoad(tester);
    await waitForLoad(tester);
    expect(find.byKey(const ValueKey('report-budget-line')), findsOneWidget);
    expect(find.text('Budget 35,000 of 170,000'), findsOneWidget);

    await tearDownTree(tester);
  });

  testWidgets('Reports shows no budget line without a budget', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Reports'));
    await waitForLoad(tester);
    await waitForLoad(tester);
    expect(find.byKey(const ValueKey('report-budget-line')), findsNothing);
    await tearDownTree(tester);
  });

  testWidgets('Settings opens from the gear; Budget tab has Edit budget', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
      findsNothing,
    );
    expect(find.text('Edit budget'), findsNothing);

    await openBudget(tester);
    expect(find.text('Edit budget'), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Categories'), findsOneWidget);
    expect(find.text('Exchange rates'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit budget'));
    await waitForLoad(tester);
    expect(find.byKey(const ValueKey('budget-field-food')), findsOneWidget);

    await tearDownTree(tester);
  });

  testWidgets('Today resets, Year steps by year, UGX/USD switch', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    await pumpApp(
      tester,
      seed: (db) async {
        await db.upsertRate(
          date: DateTime.utc(today.year, 1, 1),
          usdUgx: 3600,
          cadUgx: 2600,
          source: FxSource.import,
          newId: () => 'fx1',
        );
        await addTx(
          db,
          id: 'tx-food',
          kind: TxKind.expense,
          amount: 36000,
          categoryId: seedCategoryId('food', CategoryKind.expense),
          date: today,
        );
        await db.setBudget(
          ledgerId: personalLedgerId,
          categoryId: seedCategoryId('food', CategoryKind.expense),
          month: DateTime.utc(today.year, 1),
          amount: 360000,
          newId: () => 'b1',
        );
      },
    );
    await openBudget(tester);
    final thisMonth = DateFormat('MMMM yyyy').format(today);
    expect(find.text(thisMonth), findsOneWidget);
    expect(find.text('Today'), findsNothing); // already at today

    await tester.tap(find.byTooltip('Previous month'));
    await waitForLoad(tester);
    expect(find.text(thisMonth), findsNothing);
    expect(find.text('Today'), findsOneWidget);
    await tester.tap(find.text('Today'));
    await waitForLoad(tester);
    expect(find.text(thisMonth), findsOneWidget);
    expect(find.text('Today'), findsNothing);

    // YTD steps a month at a time: back one month is January to then.
    await tester.tap(find.text('YTD'));
    await waitForLoad(tester);
    final lastMonth = DateTime.utc(today.year, today.month - 1);
    await tester.tap(find.byTooltip('Previous month'));
    await waitForLoad(tester);
    expect(
      find.text(
        lastMonth.month == 1
            ? 'Jan ${lastMonth.year}'
            : 'Jan – ${DateFormat('MMM yyyy').format(lastMonth)}',
      ),
      findsOneWidget,
    );

    // Year: this year so far, then the whole of last year.
    await tester.tap(find.text('Year'));
    await waitForLoad(tester);
    expect(find.text('${today.year} to date'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous year'));
    await waitForLoad(tester);
    expect(find.text('${today.year - 1}'), findsOneWidget);
    await tester.tap(find.text('Today'));
    await waitForLoad(tester);
    expect(find.text(thisMonth), findsOneWidget);

    // The budget's own currency switch.
    expect(find.text('36,000 of 360,000'), findsWidgets);
    expect(find.text('UGX'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('budget-currency')));
    await waitForLoad(tester);
    expect(find.text('10.00 of 100.00'), findsWidgets);

    await tearDownTree(tester);
  });
}
