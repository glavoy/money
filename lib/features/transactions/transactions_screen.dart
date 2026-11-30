import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../shared/currency.dart';
import '../../shared/providers.dart';
import '../../shared/transaction_filters.dart';
import '../../shared/widgets.dart';
import '../quick_add/transaction_sheet.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  var _filter = const TxFilter();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);
    final ledgerId = ref.watch(selectedLedgerProvider);
    final accounts = ref.watch(accountsProvider).value ?? [];
    final everyAccount = ref.watch(everyLedgerAccountsProvider).value ?? [];
    final categories = ref.watch(allCategoriesProvider).value ?? [];
    final latestRate = ref.watch(latestRateProvider).value;
    final ledgerNames = {
      for (final l in ref.watch(allLedgersProvider).value ?? <Ledger>[])
        l.id: l.name,
    };
    // Resolves each transaction's own account so its true currency and name
    // are shown correctly. This has to span every ledger, not just the
    // selected one: archived accounts (imported-history buckets) live here,
    // and a transfer showing in this ledger may have its other side in a
    // different one. `accounts` (current ledger, non-archived) is used below
    // only for the account filter picker.
    final accountById = {for (final a in everyAccount) a.id: a};
    final categoryById = {for (final c in categories) c.id: c};

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add transaction',
        onPressed: () => showTransactionSheet(
          context,
          ref,
          initialAccountId: _filter.accountId,
          initialKind: _filter.kind,
        ),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          TransactionFilterBar(
            filter: _filter,
            onChanged: (f) => setState(() => _filter = f),
            accounts: accounts,
            accountName: accountById[_filter.accountId]?.name,
            categoryName: categoryById[_filter.categoryId]?.name,
          ),
          Expanded(
            child: StreamBuilder<List<Transaction>>(
              stream: db.watchTransactions(
                ledgerId: ledgerId,
                from: _filter.fromUtc,
                to: _filter.toUtc,
                accountId: _filter.accountId,
                categoryId: _filter.categoryId,
                kind: _filter.kind,
                limit: null,
              ),
              builder: (context, snapshot) {
                final txs = snapshot.data ?? [];
                if (txs.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 48,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'No transactions',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (_filter.canLoadOlder) ...[
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: _loadOlder,
                              icon: const Icon(Icons.history),
                              label: const Text('Load older'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }
                // Amounts that can't be converted (no FX rate covers that
                // currency) are left out of the total rather than added in
                // raw and mislabelled as UGX, which would silently fabricate
                // a wrong figure.
                double totalUgx = 0;
                var missingRateCount = 0;
                for (final t in txs) {
                  final c = CurrencyX.fromCode(
                    accountById[t.accountId]?.currency ?? 'UGX',
                  );
                  final converted = convertWithRate(
                    t.amount,
                    c,
                    Currency.ugx,
                    latestRate,
                  );
                  if (converted == null) {
                    missingRateCount++;
                  } else {
                    totalUgx += converted;
                  }
                }
                // Group by day.
                final groups = <DateTime, List<Transaction>>{};
                for (final t in txs) {
                  final day = DateTime.utc(
                    t.date.year,
                    t.date.month,
                    t.date.day,
                  );
                  groups.putIfAbsent(day, () => []).add(t);
                }
                final days = groups.keys.toList()
                  ..sort((a, b) => b.compareTo(a));
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              '${txs.length} transaction${txs.length == 1 ? '' : 's'}',
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Tooltip(
                              message: missingRateCount == 0
                                  ? ''
                                  : '$missingRateCount transaction${missingRateCount == 1 ? '' : 's'} left out — no FX rate to convert to UGX',
                              child: Text(
                                'Total ${formatMoney(totalUgx, Currency.ugx)}'
                                '${missingRateCount == 0 ? '' : '*'}',
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        // Clears the add-transaction FAB.
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: days.length + (_filter.canLoadOlder ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i == days.length) {
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                24,
                              ),
                              child: OutlinedButton.icon(
                                onPressed: _loadOlder,
                                icon: const Icon(Icons.history),
                                label: const Text('Load older'),
                              ),
                            );
                          }
                          final day = days[i];
                          final dayTxs = groups[day]!;
                          double spentUgx = 0;
                          for (final t in dayTxs.where(
                            (t) => t.kind == TxKind.expense,
                          )) {
                            final c = CurrencyX.fromCode(
                              accountById[t.accountId]?.currency ?? 'UGX',
                            );
                            spentUgx +=
                                convertWithRate(
                                  t.amount,
                                  c,
                                  Currency.ugx,
                                  latestRate,
                                ) ??
                                t.amount;
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  14,
                                  16,
                                  2,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      _dayLabel(day),
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                          ),
                                    ),
                                    if (spentUgx > 0)
                                      Text(
                                        formatMoney(spentUgx, Currency.ugx),
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              for (final t in dayTxs)
                                _TransactionTile(
                                  tx: t,
                                  account: accountById[t.accountId],
                                  toAccount: t.toAccountId == null
                                      ? null
                                      : accountById[t.toAccountId],
                                  category: t.categoryId == null
                                      ? null
                                      : categoryById[t.categoryId],
                                  ledgerNames: ledgerNames,
                                  viewingLedgerId: ledgerId,
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return DateFormat('EEEE d MMMM yyyy').format(day);
  }

  void _loadOlder() {
    setState(
      () => _filter = _filter.copyWith(
        recentMonths: _filter.recentMonths + TxFilter.pageMonths,
      ),
    );
  }
}

class _TransactionTile extends ConsumerWidget {
  const _TransactionTile({
    required this.tx,
    required this.account,
    required this.toAccount,
    required this.category,
    required this.ledgerNames,
    required this.viewingLedgerId,
  });

  final Transaction tx;
  final Account? account;
  final Account? toAccount;
  final Category? category;
  final Map<String, String> ledgerNames;
  final String viewingLedgerId;

  /// Account names are only unique within a ledger — there is a "Cash" in
  /// more than one — so the far side of a cross-ledger transfer is qualified
  /// with its ledger. Accounts in the ledger being viewed stay unqualified.
  String _label(Account? a) {
    if (a == null) return '?';
    if (a.ledgerId == viewingLedgerId) return a.name;
    final ledger = ledgerNames[a.ledgerId];
    return ledger == null ? a.name : '$ledger · ${a.name}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final currency = CurrencyX.fromCode(account?.currency ?? 'UGX');
    final isTransfer = tx.kind == TxKind.transfer;
    final title = isTransfer
        ? '${_label(account)} → ${_label(toAccount)}'
        : (category?.name ?? 'Uncategorised');
    final subtitleParts = [
      if (!isTransfer) account?.name,
      tx.note,
    ].whereType<String>();
    return Dismissible(
      key: ValueKey(tx.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: theme.colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.delete, color: theme.colorScheme.onErrorContainer),
      ),
      confirmDismiss: (_) async {
        return confirmDeleteTransaction(
          context,
          title,
          formatMoney(tx.amount, currency),
        );
      },
      onDismissed: (_) => deleteTransactionWithSync(ref, tx.id),
      child: ListTile(
        leading: KindAvatar(kind: tx.kind),
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
            ),
            if (tx.excludeFromReport) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: 'Excluded from reports',
                child: Icon(
                  Icons.visibility_off_outlined,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        subtitle: subtitleParts.isEmpty
            ? null
            : Text(subtitleParts.join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${tx.kind == TxKind.expense
                  ? '−'
                  : tx.kind == TxKind.income
                  ? '+'
                  : ''}${formatMoney(tx.amount, currency)}',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: switch (tx.kind) {
                  TxKind.income => theme.colorScheme.tertiary,
                  TxKind.expense => theme.colorScheme.error,
                  _ => theme.colorScheme.onSurfaceVariant,
                },
                fontWeight: FontWeight.w600,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete entry',
              onPressed: () async {
                final confirmed = await confirmDeleteTransaction(
                  context,
                  title,
                  formatMoney(tx.amount, currency),
                );
                if (confirmed) {
                  await deleteTransactionWithSync(ref, tx.id);
                }
              },
            ),
          ],
        ),
        onTap: () => showTransactionSheet(context, ref, tx: tx),
      ),
    );
  }
}
