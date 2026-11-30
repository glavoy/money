import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money/data/database.dart';
import 'package:money/data/seed.dart';
import 'package:money/main.dart';
import 'package:money/shared/currency.dart';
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

Finder inSheet(Finder f) =>
    find.descendant(of: find.byType(BottomSheet), matching: f);

void main() {
  testWidgets('History category picker lists most-used first and searches', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    await pumpApp(
      tester,
      seed: (db) async {
        // DSTV is near the end of the seed order but the most used.
        for (var i = 0; i < 3; i++) {
          await addTx(
            db,
            id: 'tx-dstv-$i',
            kind: TxKind.expense,
            amount: 100,
            categoryId: seedCategoryId('DSTV', CategoryKind.expense),
            date: today,
          );
        }
        await addTx(
          db,
          id: 'tx-beer',
          kind: TxKind.expense,
          amount: 777,
          categoryId: seedCategoryId('beer', CategoryKind.expense),
          date: today,
        );
      },
    );

    await tester.tap(find.text('All categories'));
    await tester.pumpAndSettle();

    final dstvY = tester.getTopLeft(inSheet(find.text('DSTV'))).dy;
    final foodY = tester.getTopLeft(inSheet(find.text('food'))).dy;
    expect(dstvY, lessThan(foodY));

    await tester.enterText(
      find.byKey(const ValueKey('category-search')),
      'BEER',
    );
    await tester.pumpAndSettle();
    expect(inSheet(find.text('beer')), findsOneWidget);
    expect(inSheet(find.text('beer_r')), findsOneWidget);
    expect(inSheet(find.text('food')), findsNothing);
    expect(inSheet(find.text('DSTV')), findsNothing);

    await tester.tap(inSheet(find.text('beer')));
    await tester.pumpAndSettle();

    expect(find.text('1 transaction'), findsOneWidget);
    expect(find.textContaining('777'), findsWidgets);

    await tearDownTree(tester);
  });

  testWidgets('account ledger filters rows but keeps true running balances', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    final db = await pumpApp(
      tester,
      seed: (db) async {
        await addTx(
          db,
          id: 'tx-salary',
          kind: TxKind.income,
          amount: 50000,
          categoryId: seedCategoryId('Salary', CategoryKind.income),
          date: today.subtract(const Duration(days: 2)),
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
    final cash = await tester.runAsync(
      () => (db.select(
        db.accounts,
      )..where((a) => a.id.equals('acc-cash'))).getSingle(),
    );
    final balanceAfterFood = formatMoney(
      cash!.openingBalance + 50000 - 12000,
      Currency.ugx,
      withCode: false,
    );

    await tester.tap(find.text('Accounts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash'));
    await tester.pumpAndSettle();

    expect(find.text('Salary'), findsOneWidget);
    expect(find.text('food'), findsOneWidget);

    await tester.tap(find.text('Expense'));
    await tester.pumpAndSettle();

    expect(find.text('Salary'), findsNothing);
    expect(find.text('food'), findsOneWidget);
    // The row still shows the balance after all earlier entries, not just
    // the filtered ones.
    expect(find.text(balanceAfterFood), findsOneWidget);
    expect(find.text('1 transaction'), findsOneWidget);
    expect(find.textContaining('Net −'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Salary'), findsOneWidget);
    expect(find.byTooltip('Clear filters'), findsNothing);

    await tearDownTree(tester);
  });
}
