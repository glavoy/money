import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'seed.dart';

part 'database.g.dart';

/// Account types.
class AccountType {
  static const cash = 'cash';
  static const bank = 'bank';
  static const mobileMoney = 'mobile_money';
  static const creditCard = 'credit_card';
}

/// Transaction kinds.
class TxKind {
  static const expense = 'expense';
  static const income = 'income';
  static const transfer = 'transfer';
}

/// Category kinds.
class CategoryKind {
  static const expense = 'expense';
  static const income = 'income';
}

/// FX rate sources, in ascending priority (manual beats api beats import).
class FxSource {
  static const import = 'import';
  static const api = 'api';
  static const manual = 'manual';
}

class Ledgers extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get ledgerId =>
      text().withDefault(const Constant(personalLedgerId))();
  TextColumn get name => text()();
  TextColumn get type => text()();
  TextColumn get currency => text()(); // UGX | USD | CAD
  RealColumn get openingBalance => real().withDefault(const Constant(0))();
  DateTimeColumn get openingDate => dateTime().nullable()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get ledgerId =>
      text().withDefault(const Constant(personalLedgerId))();
  TextColumn get name => text()();
  TextColumn get kind => text()(); // expense | income
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get color => integer().nullable()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Transactions extends Table {
  TextColumn get id => text()();
  TextColumn get ledgerId =>
      text().withDefault(const Constant(personalLedgerId))();
  DateTimeColumn get date => dateTime()();
  TextColumn get kind => text()(); // expense | income | transfer
  RealColumn get amount => real()(); // in the account's currency
  TextColumn get accountId => text()();
  TextColumn get categoryId => text().nullable()(); // null for transfers
  TextColumn get toAccountId => text().nullable()(); // transfers only
  RealColumn get toAmount => real().nullable()(); // transfers only
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  // Real money movement (affects account balances/history as normal) that
  // the user wants left out of income/expense reports — e.g. per diem or
  // money held for someone else. Meaningless for transfers, which are
  // already excluded from reports.
  BoolColumn get excludeFromReport =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class FxRates extends Table {
  TextColumn get id => text()();
  DateTimeColumn get date => dateTime()();
  RealColumn get usdUgx => real().nullable()();
  RealColumn get cadUgx => real().nullable()();
  RealColumn get usdCad => real().nullable()();
  TextColumn get source =>
      text().withDefault(const Constant(FxSource.manual))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {date},
  ];
}

/// A monthly budget for one expense category, effective from [startMonth]
/// until a later row for the same category replaces it. Keeping a row per
/// change (rather than one amount per category) means editing a budget
/// never re-judges past months. A null [amount] removes the budget from
/// that month on.
class Budgets extends Table {
  TextColumn get id => text()();
  TextColumn get ledgerId =>
      text().withDefault(const Constant(personalLedgerId))();
  TextColumn get categoryId => text()();
  DateTimeColumn get startMonth => dateTime()(); // UTC, 1st of the month
  RealColumn get amount => real().nullable()();
  TextColumn get currency => text().withDefault(const Constant('UGX'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Simple key/value store for app settings and sync bookkeeping.
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Balance of one account, as computed from opening balance + transactions.
class AccountBalance {
  const AccountBalance({required this.account, required this.balance});

  final Account account;
  final double balance;
}

@DriftDatabase(
  tables: [
    Ledgers,
    Accounts,
    Categories,
    Transactions,
    FxRates,
    Budgets,
    AppSettings,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  AppDatabase.open() : super(_openConnection());

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await seedDatabase(this);
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(ledgers);
        await into(ledgers).insert(
          LedgersCompanion.insert(
            id: personalLedgerId,
            name: 'Personal',
            sortOrder: const Value(0),
            createdAt: seedTimestamp,
            updatedAt: seedTimestamp,
          ),
          mode: InsertMode.insertOrIgnore,
        );
        await m.addColumn(accounts, accounts.ledgerId);
        await m.addColumn(categories, categories.ledgerId);
        await m.addColumn(transactions, transactions.ledgerId);
      }
      if (from < 3) {
        await m.addColumn(transactions, transactions.excludeFromReport);
      }
      if (from < 4) {
        await m.createTable(budgets);
      }
    },
  );

  // ---------------------------------------------------------------------
  // Ledgers
  // ---------------------------------------------------------------------

  Stream<List<Ledger>> watchLedgers({bool includeArchived = false}) {
    final q = select(ledgers)
      ..where((l) => l.deleted.equals(false))
      ..orderBy([
        (l) => OrderingTerm.asc(l.sortOrder),
        (l) => OrderingTerm.asc(l.name),
      ]);
    if (!includeArchived) {
      q.where((l) => l.archived.equals(false));
    }
    return q.watch();
  }

  Future<List<Ledger>> getLedgers({bool includeArchived = false}) {
    final q = select(ledgers)
      ..where((l) => l.deleted.equals(false))
      ..orderBy([
        (l) => OrderingTerm.asc(l.sortOrder),
        (l) => OrderingTerm.asc(l.name),
      ]);
    if (!includeArchived) {
      q.where((l) => l.archived.equals(false));
    }
    return q.get();
  }

  // ---------------------------------------------------------------------
  // Accounts
  // ---------------------------------------------------------------------

  /// Omit [ledgerId] to watch accounts across every ledger.
  Stream<List<Account>> watchAccounts({
    String? ledgerId,
    bool includeArchived = false,
  }) {
    final q = select(accounts)
      ..where((a) => a.deleted.equals(false))
      ..orderBy([
        (a) => OrderingTerm.asc(a.sortOrder),
        (a) => OrderingTerm.asc(a.name),
      ]);
    if (ledgerId != null) {
      q.where((a) => a.ledgerId.equals(ledgerId));
    }
    if (!includeArchived) {
      q.where((a) => a.archived.equals(false));
    }
    return q.watch();
  }

  Future<List<Account>> getAccounts({
    String? ledgerId,
    bool includeArchived = false,
  }) {
    final q = select(accounts)
      ..where((a) => a.deleted.equals(false))
      ..orderBy([
        (a) => OrderingTerm.asc(a.sortOrder),
        (a) => OrderingTerm.asc(a.name),
      ]);
    if (ledgerId != null) {
      q.where((a) => a.ledgerId.equals(ledgerId));
    }
    if (!includeArchived) {
      q.where((a) => a.archived.equals(false));
    }
    return q.get();
  }

  /// Watches computed balances for all non-deleted accounts.
  Stream<List<AccountBalance>> watchBalances({
    required String ledgerId,
    bool includeArchived = false,
  }) {
    final query = customSelect(
      '''
      SELECT a.id AS account_id,
             a.opening_balance
             + COALESCE((SELECT SUM(CASE t.kind
                                    WHEN 'income' THEN t.amount
                                    ELSE -t.amount END)
                         FROM transactions t
                         WHERE t.account_id = a.id AND t.deleted = 0), 0)
             + COALESCE((SELECT SUM(t.to_amount)
                         FROM transactions t
                         WHERE t.to_account_id = a.id AND t.deleted = 0), 0)
             AS balance
      FROM accounts a
      WHERE a.deleted = 0 AND a.ledger_id = ?
      ''',
      variables: [Variable<String>(ledgerId)],
      readsFrom: {accounts, transactions},
    );
    return query.watch().asyncMap((rows) async {
      final byId = {
        for (final a in await getAccounts(
          ledgerId: ledgerId,
          includeArchived: true,
        ))
          a.id: a,
      };
      final result = <AccountBalance>[];
      for (final row in rows) {
        final account = byId[row.read<String>('account_id')];
        if (account == null) continue;
        if (!includeArchived && account.archived) continue;
        result.add(
          AccountBalance(
            account: account,
            balance: row.read<double>('balance'),
          ),
        );
      }
      result.sort((a, b) => a.account.sortOrder.compareTo(b.account.sortOrder));
      return result;
    });
  }

  Future<int> countTransactionsForAccount(String accountId) async {
    final query = selectOnly(transactions)
      ..addColumns([transactions.id.count()])
      ..where(
        transactions.deleted.equals(false) &
            (transactions.accountId.equals(accountId) |
                transactions.toAccountId.equals(accountId)),
      );
    return await query
        .map((row) => row.read(transactions.id.count()) ?? 0)
        .getSingle();
  }

  Future<bool> softDeleteAccountIfUnused(String id) async {
    final count = await countTransactionsForAccount(id);
    if (count > 0) return false;
    await (update(accounts)..where((a) => a.id.equals(id))).write(
      AccountsCompanion(
        deleted: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    return true;
  }

  /// Assigns sequential sortOrder values matching [orderedIds]' order.
  Future<void> reorderAccounts(List<String> orderedIds) async {
    final now = DateTime.now().toUtc();
    await batch((batch) {
      for (var i = 0; i < orderedIds.length; i++) {
        batch.update(
          accounts,
          AccountsCompanion(sortOrder: Value(i), updatedAt: Value(now)),
          where: (a) => a.id.equals(orderedIds[i]),
        );
      }
    });
  }

  // ---------------------------------------------------------------------
  // Categories
  // ---------------------------------------------------------------------

  Stream<List<Category>> watchCategories({
    required String ledgerId,
    String? kind,
    bool includeArchived = false,
  }) {
    final q = select(categories)
      ..where((c) => c.deleted.equals(false) & c.ledgerId.equals(ledgerId))
      ..orderBy([
        (c) => OrderingTerm.asc(c.sortOrder),
        (c) => OrderingTerm.asc(c.name),
      ]);
    if (kind != null) {
      q.where((c) => c.kind.equals(kind));
    }
    if (!includeArchived) {
      q.where((c) => c.archived.equals(false));
    }
    return q.watch();
  }

  Future<List<Category>> getCategories({
    String? ledgerId,
    String? kind,
    bool includeArchived = false,
  }) {
    final q = select(categories)
      ..where((c) => c.deleted.equals(false))
      ..orderBy([
        (c) => OrderingTerm.asc(c.sortOrder),
        (c) => OrderingTerm.asc(c.name),
      ]);
    if (ledgerId != null) {
      q.where((c) => c.ledgerId.equals(ledgerId));
    }
    if (kind != null) {
      q.where((c) => c.kind.equals(kind));
    }
    if (!includeArchived) {
      q.where((c) => c.archived.equals(false));
    }
    return q.get();
  }

  Future<int> countTransactionsForCategory(String categoryId) async {
    final query = selectOnly(transactions)
      ..addColumns([transactions.id.count()])
      ..where(
        transactions.deleted.equals(false) &
            transactions.categoryId.equals(categoryId),
      );
    return await query
        .map((row) => row.read(transactions.id.count()) ?? 0)
        .getSingle();
  }

  Future<bool> softDeleteCategoryIfUnused(String id) async {
    final count = await countTransactionsForCategory(id);
    if (count > 0) return false;
    await (update(categories)..where((c) => c.id.equals(id))).write(
      CategoriesCompanion(
        deleted: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    return true;
  }

  // ---------------------------------------------------------------------
  // Transactions
  // ---------------------------------------------------------------------

  Stream<List<Transaction>> watchTransactions({
    String? ledgerId,
    DateTime? from,
    DateTime? to,
    String? accountId,
    String? categoryId,
    String? kind,
    int? limit = 500,
  }) {
    final q = select(transactions)
      ..where((t) => t.deleted.equals(false))
      ..orderBy([
        (t) => OrderingTerm.desc(t.date),
        (t) => OrderingTerm.desc(t.createdAt),
      ]);
    if (ledgerId != null) {
      // A transaction belongs to a ledger if it was recorded there, or if a
      // transfer from another ledger lands on one of its accounts. The
      // source side needs no clause: ledgerId is set from the source
      // account, so it is already covered by the first term.
      final ledgerAccounts = selectOnly(accounts)
        ..addColumns([accounts.id])
        ..where(accounts.ledgerId.equals(ledgerId));
      q.where(
        (t) =>
            t.ledgerId.equals(ledgerId) |
            t.toAccountId.isInQuery(ledgerAccounts),
      );
    }
    if (limit != null) q.limit(limit);
    if (from != null) q.where((t) => t.date.isBiggerOrEqualValue(from));
    if (to != null) q.where((t) => t.date.isSmallerOrEqualValue(to));
    if (accountId != null) {
      q.where(
        (t) => t.accountId.equals(accountId) | t.toAccountId.equals(accountId),
      );
    }
    if (categoryId != null) q.where((t) => t.categoryId.equals(categoryId));
    if (kind != null) q.where((t) => t.kind.equals(kind));
    return q.watch();
  }

  Future<List<Transaction>> getTransactionsBetween(
    DateTime from,
    DateTime to, {
    required String ledgerId,
  }) {
    final q = select(transactions)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.ledgerId.equals(ledgerId) &
            t.date.isBiggerOrEqualValue(from) &
            t.date.isSmallerOrEqualValue(to),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.date)]);
    return q.get();
  }

  /// Date of the oldest transaction, or null when the ledger is empty.
  Future<DateTime?> getFirstTransactionDate({required String ledgerId}) async {
    final q = select(transactions)
      ..where((t) => t.deleted.equals(false) & t.ledgerId.equals(ledgerId))
      ..orderBy([(t) => OrderingTerm.asc(t.date)])
      ..limit(1);
    final first = await q.getSingleOrNull();
    return first?.date;
  }

  /// Omit [ledgerId] to export transactions across every ledger. [accountId]
  /// matches both sides of a transfer, mirroring watchTransactions.
  Future<List<Transaction>> getTransactionsForExport({
    String? ledgerId,
    String? accountId,
  }) {
    final q = select(transactions)
      ..where((t) => t.deleted.equals(false))
      ..orderBy([
        (t) => OrderingTerm.asc(t.date),
        (t) => OrderingTerm.asc(t.createdAt),
      ]);
    if (ledgerId != null) {
      q.where((t) => t.ledgerId.equals(ledgerId));
    }
    if (accountId != null) {
      q.where(
        (t) => t.accountId.equals(accountId) | t.toAccountId.equals(accountId),
      );
    }
    return q.get();
  }

  /// Inserts or replaces, bumping updated_at so sync picks it up.
  Future<void> upsertTransaction(TransactionsCompanion companion) async {
    await into(transactions).insertOnConflictUpdate(
      companion.copyWith(updatedAt: Value(DateTime.now().toUtc())),
    );
  }

  Future<void> softDeleteTransaction(String id) async {
    await (update(transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        deleted: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // FX rates
  // ---------------------------------------------------------------------

  Future<FxRate?> getRateOn(DateTime date) async {
    final day = DateTime.utc(date.year, date.month, date.day);
    final q = select(fxRates)
      ..where(
        (r) => r.deleted.equals(false) & r.date.isSmallerOrEqualValue(day),
      )
      ..orderBy([(r) => OrderingTerm.desc(r.date)])
      ..limit(1);
    return q.getSingleOrNull();
  }

  Future<FxRate?> getRateForDate(DateTime date) async {
    final day = DateTime.utc(date.year, date.month, date.day);
    final q = select(fxRates)
      ..where((r) => r.deleted.equals(false) & r.date.equals(day))
      ..limit(1);
    return q.getSingleOrNull();
  }

  Future<List<FxRate>> getRatesBetween(DateTime from, DateTime to) {
    final q = select(fxRates)
      ..where(
        (r) =>
            r.deleted.equals(false) &
            r.date.isBiggerOrEqualValue(from) &
            r.date.isSmallerOrEqualValue(to),
      )
      ..orderBy([(r) => OrderingTerm.asc(r.date)]);
    return q.get();
  }

  Future<List<FxRate>> getFxRatesForExport() {
    final q = select(fxRates)
      ..where((r) => r.deleted.equals(false))
      ..orderBy([(r) => OrderingTerm.asc(r.date)]);
    return q.get();
  }

  /// Latest known rate row (for account cards and quick conversions).
  Stream<FxRate?> watchLatestRate() {
    final q = select(fxRates)
      ..where((r) => r.deleted.equals(false))
      ..orderBy([(r) => OrderingTerm.desc(r.date)])
      ..limit(1);
    return q.watchSingleOrNull();
  }

  /// Upserts a rate for a date. Manual entries overwrite anything; API
  /// entries never overwrite manual ones; imports never overwrite anything.
  Future<void> upsertRate({
    required DateTime date,
    double? usdUgx,
    double? cadUgx,
    double? usdCad,
    required String source,
    required String Function() newId,
  }) async {
    final day = DateTime.utc(date.year, date.month, date.day);
    final existing = await (select(
      fxRates,
    )..where((r) => r.date.equals(day))).getSingleOrNull();
    final now = DateTime.now().toUtc();
    if (existing == null) {
      await into(fxRates).insert(
        FxRatesCompanion.insert(
          id: newId(),
          date: day,
          usdUgx: Value(usdUgx),
          cadUgx: Value(cadUgx),
          usdCad: Value(usdCad),
          source: Value(source),
          createdAt: now,
          updatedAt: now,
        ),
      );
      return;
    }
    const priority = {FxSource.import: 0, FxSource.api: 1, FxSource.manual: 2};
    if ((priority[source] ?? 0) < (priority[existing.source] ?? 0)) return;
    await (update(fxRates)..where((r) => r.id.equals(existing.id))).write(
      FxRatesCompanion(
        usdUgx: Value(usdUgx ?? existing.usdUgx),
        cadUgx: Value(cadUgx ?? existing.cadUgx),
        usdCad: Value(usdCad ?? existing.usdCad),
        source: Value(source),
        deleted: const Value(false),
        updatedAt: Value(now),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Budgets
  // ---------------------------------------------------------------------

  /// Every budget row of [ledgerId], oldest start month first.
  Stream<List<Budget>> watchBudgets(String ledgerId) {
    final q = select(budgets)
      ..where((b) => b.deleted.equals(false) & b.ledgerId.equals(ledgerId))
      ..orderBy([(b) => OrderingTerm.asc(b.startMonth)]);
    return q.watch();
  }

  Future<List<Budget>> getBudgets(String ledgerId) {
    final q = select(budgets)
      ..where((b) => b.deleted.equals(false) & b.ledgerId.equals(ledgerId))
      ..orderBy([(b) => OrderingTerm.asc(b.startMonth)]);
    return q.get();
  }

  /// Sets [categoryId]'s budget from [month] onward ([amount] null removes
  /// it). Updates that month's row if one exists, so repeated edits in a
  /// month don't pile up rows; earlier months keep their own rows.
  Future<void> setBudget({
    required String ledgerId,
    required String categoryId,
    required DateTime month,
    required double? amount,
    String currency = 'UGX',
    required String Function() newId,
  }) async {
    final start = DateTime.utc(month.year, month.month);
    final now = DateTime.now().toUtc();
    final existing =
        await (select(budgets)..where(
              (b) =>
                  b.deleted.equals(false) &
                  b.ledgerId.equals(ledgerId) &
                  b.categoryId.equals(categoryId) &
                  b.startMonth.equals(start),
            ))
            .getSingleOrNull();
    if (existing == null) {
      await into(budgets).insert(
        BudgetsCompanion.insert(
          id: newId(),
          ledgerId: Value(ledgerId),
          categoryId: categoryId,
          startMonth: start,
          amount: Value(amount),
          currency: Value(currency),
          createdAt: now,
          updatedAt: now,
        ),
      );
      return;
    }
    await (update(budgets)..where((b) => b.id.equals(existing.id))).write(
      BudgetsCompanion(
        amount: Value(amount),
        currency: Value(currency),
        updatedAt: Value(now),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------

  Future<String?> getSetting(String key) async {
    final row = await (select(
      appSettings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) async {
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(key: key, value: value),
    );
  }
}

/// The budget in force for each category in [month]: the latest row whose
/// start month is on or before it. Categories whose latest row has no
/// amount (budget removed) are left out.
Map<String, ({double amount, String currency})> effectiveBudgets(
  Iterable<Budget> rows,
  DateTime month,
) {
  final target = DateTime.utc(month.year, month.month);
  final latest = <String, Budget>{};
  for (final r in rows) {
    if (r.deleted || r.startMonth.isAfter(target)) continue;
    final current = latest[r.categoryId];
    if (current == null || r.startMonth.isAfter(current.startMonth)) {
      latest[r.categoryId] = r;
    }
  }
  return {
    for (final e in latest.entries)
      if (e.value.amount != null)
        e.key: (amount: e.value.amount!, currency: e.value.currency),
  };
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'money.db'));
    return NativeDatabase.createInBackground(file);
  });
}
