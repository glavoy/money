import 'dart:convert';

import 'package:file_picker/file_picker.dart' as file_picker;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../shared/currency.dart';
import '../../shared/providers.dart';
import '../../shared/transaction_filters.dart';
import '../../sync/sync_service.dart';
import '../export/csv_export.dart';
import '../quick_add/transaction_sheet.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balances = ref.watch(balancesProvider).value ?? [];
    final latestRate = ref.watch(latestRateProvider).value;

    double totalUgx = 0;
    for (final b in balances) {
      if (b.account.type == AccountType.creditCard) continue;
      final c = CurrencyX.fromCode(b.account.currency);
      totalUgx += convertWithRate(b.balance, c, Currency.ugx, latestRate) ?? 0;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        // Hero total.
        Card(
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'TOTAL BALANCE',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  formatMoney(totalUgx, Currency.ugx),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (latestRate?.usdUgx != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '≈ ${formatMoney(convertWithRate(totalUgx, Currency.ugx, Currency.usd, latestRate) ?? 0, Currency.usd)}'
                    '${latestRate?.cadUgx != null ? '   ·   ${formatMoney(convertWithRate(totalUgx, Currency.ugx, Currency.cad, latestRate) ?? 0, Currency.cad)}' : ''}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer.withValues(
                        alpha: 0.8,
                      ),
                    ),
                  ),
                ],
                if (latestRate != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Excludes credit card · rate of ${DateFormat('d MMM yyyy').format(latestRate.date)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: balances.length,
          onReorderItem: (oldIndex, newIndex) =>
              _reorder(ref, balances, oldIndex, newIndex),
          itemBuilder: (context, i) {
            final b = balances[i];
            return Card(
              key: ValueKey(b.account.id),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  foregroundColor: theme.colorScheme.onSecondaryContainer,
                  child: Icon(switch (b.account.type) {
                    AccountType.cash => Icons.payments_outlined,
                    AccountType.bank => Icons.account_balance_outlined,
                    AccountType.mobileMoney => Icons.phone_android_outlined,
                    _ => Icons.credit_card_outlined,
                  }, size: 20),
                ),
                title: Text(
                  b.account.name,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                subtitle: b.account.currency == 'UGX'
                    ? null
                    : Text(
                        '≈ ${formatMoney(convertWithRate(b.balance, CurrencyX.fromCode(b.account.currency), Currency.ugx, latestRate) ?? 0, Currency.ugx)}',
                      ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatMoney(
                        b.balance,
                        CurrencyX.fromCode(b.account.currency),
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: b.balance < 0 ? theme.colorScheme.error : null,
                      ),
                    ),
                    ReorderableDragStartListener(
                      index: i,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(
                          Icons.drag_handle,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AccountLedgerScreen(account: b.account),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Future<void> _reorder(
    WidgetRef ref,
    List<AccountBalance> balances,
    int oldIndex,
    int newIndex,
  ) async {
    final ids = [for (final b in balances) b.account.id];
    final id = ids.removeAt(oldIndex);
    ids.insert(newIndex, id);
    await ref.read(databaseProvider).reorderAccounts(ids);
    ref.read(syncServiceProvider).syncSilently();
  }
}

/// Ledger for one account — replaces the per-account spreadsheet tabs.
class AccountLedgerScreen extends ConsumerStatefulWidget {
  const AccountLedgerScreen({super.key, required this.account});

  final Account account;

  @override
  ConsumerState<AccountLedgerScreen> createState() =>
      _AccountLedgerScreenState();
}

class _AccountLedgerScreenState extends ConsumerState<AccountLedgerScreen> {
  bool _exporting = false;

  /// All history by default, so the unfiltered ledger shows every entry.
  static const _defaultFilter = TxFilter(datePreset: DatePreset.allHistory);
  var _filter = _defaultFilter;

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);
    final currency = CurrencyX.fromCode(account.currency);
    // Spans every ledger: the far side of a transfer on this account may
    // live in another one, and would otherwise render as "?".
    final accounts = ref.watch(everyLedgerAccountsProvider).value ?? [];
    final categories = ref.watch(allCategoriesProvider).value ?? [];
    final accountById = {for (final a in accounts) a.id: a};
    final categoryById = {for (final c in categories) c.id: c};
    final ledgerNames = {
      for (final l in ref.watch(allLedgersProvider).value ?? <Ledger>[])
        l.id: l.name,
    };
    // Account names are only unique within a ledger, so a counterpart in a
    // different ledger is qualified with it.
    String label(Account? other) {
      if (other == null) return '?';
      if (other.ledgerId == account.ledgerId) return other.name;
      final ledger = ledgerNames[other.ledgerId];
      return ledger == null ? other.name : '$ledger · ${other.name}';
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(account.name),
        actions: [
          IconButton(
            tooltip: 'Download CSV',
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined),
            onPressed: _exporting ? null : _downloadCsv,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add transaction',
        onPressed: () =>
            showTransactionSheet(context, ref, initialAccountId: account.id),
        child: const Icon(Icons.add),
      ),
      body: StreamBuilder<List<Transaction>>(
        // Scoped by account alone: naming an account already pins the
        // ledger, and filtering by ledger too would drop transfers arriving
        // from another one — making this screen's running balance disagree
        // with the Accounts tab.
        stream: db.watchTransactions(accountId: account.id, limit: 2000),
        builder: (context, snapshot) {
          final txs = snapshot.data ?? [];
          // Compute running balance from oldest to newest.
          final asc = txs.reversed.toList();
          var running = account.openingBalance;
          final runningAfter = <String, double>{};
          for (final t in asc) {
            running += _effect(t, account.id);
            runningAfter[t.id] = running;
          }
          // Filtered for display only: the running balance above has to be
          // computed over every entry, or each row's balance would be wrong.
          final filtering = _filter != _defaultFilter;
          final shown = filtering ? txs.where(_filter.matches).toList() : txs;
          var net = 0.0;
          for (final t in shown) {
            net += _effect(t, account.id);
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Card(
                  color: theme.colorScheme.secondaryContainer,
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Current balance',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                        Text(
                          formatMoney(running, currency),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              TransactionFilterBar(
                filter: _filter,
                defaultFilter: _defaultFilter,
                onChanged: (f) => setState(() => _filter = f),
                categoryName: categoryById[_filter.categoryId]?.name,
              ),
              if (filtering && shown.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${shown.length} transaction${shown.length == 1 ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'Net ${net >= 0 ? '+' : '−'}${formatMoney(net.abs(), currency)}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Text(
                          filtering
                              ? 'No matching transactions'
                              : 'No transactions on this account',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        // Clears the add-transaction FAB.
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final t = shown[i];
                          final effect = _effect(t, account.id);
                          final title = switch (t.kind) {
                            TxKind.transfer =>
                              t.accountId == account.id
                                  ? 'To ${label(accountById[t.toAccountId])}'
                                  : 'From ${label(accountById[t.accountId])}',
                            _ => categoryById[t.categoryId]?.name ?? t.kind,
                          };
                          final amountText =
                              '${effect >= 0 ? '+' : '−'}${formatMoney(effect.abs(), currency, withCode: false)}';
                          return ListTile(
                            dense: true,
                            title: Text(title),
                            subtitle: Text(
                              [
                                DateFormat('d MMM yyyy').format(t.date),
                                if (t.note != null) t.note!,
                              ].join(' · '),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      amountText,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: effect >= 0
                                                ? theme.colorScheme.tertiary
                                                : theme.colorScheme.error,
                                          ),
                                    ),
                                    Text(
                                      formatMoney(
                                        runningAfter[t.id] ?? 0,
                                        currency,
                                        withCode: false,
                                      ),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  tooltip: 'Delete entry',
                                  onPressed: () async {
                                    final confirmed =
                                        await confirmDeleteTransaction(
                                          context,
                                          title,
                                          amountText,
                                        );
                                    if (confirmed) {
                                      await deleteTransactionWithSync(
                                        ref,
                                        t.id,
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                            onTap: () =>
                                showTransactionSheet(context, ref, tx: t),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Signed effect of a transaction on [accountId]'s balance.
  static double _effect(Transaction t, String accountId) {
    if (t.kind == TxKind.transfer) {
      if (t.accountId == accountId) return -t.amount;
      if (t.toAccountId == accountId) return t.toAmount ?? 0;
      return 0;
    }
    if (t.accountId != accountId) return 0;
    return t.kind == TxKind.income ? t.amount : -t.amount;
  }

  Future<void> _downloadCsv() async {
    final messenger = ScaffoldMessenger.of(context);
    final account = widget.account;
    setState(() => _exporting = true);
    try {
      final db = ref.read(databaseProvider);
      final ledgers = await db.getLedgers(includeArchived: true);
      // Names only, so span every ledger — a transfer's counterpart account
      // may sit outside this one and would otherwise export as a raw id.
      final accounts = await db.getAccounts(includeArchived: true);
      final categories = await db.getCategories(
        ledgerId: account.ledgerId,
        includeArchived: true,
      );
      // Scoped by account alone, matching the on-screen list: adding the
      // ledger filter would silently drop transfers arriving from another
      // ledger, so the CSV would not reconcile with the balance shown.
      final transactions = await db.getTransactionsForExport(
        accountId: account.id,
      );
      final content = transactionsToCsv(
        transactions,
        ledgerNames: {for (final l in ledgers) l.id: l.name},
        accountsById: {for (final a in accounts) a.id: a},
        categoryNames: {for (final c in categories) c.id: c.name},
      );
      final fileName = '${_sanitizeFileName(account.name)}_transactions.csv';
      final path = await file_picker.FilePicker.saveFile(
        dialogTitle: 'Save $fileName',
        fileName: fileName,
        type: file_picker.FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: utf8.encode(content),
      );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            path == null ? 'Export cancelled.' : 'Saved $fileName.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  static String _sanitizeFileName(String name) =>
      name.replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '_');
}
