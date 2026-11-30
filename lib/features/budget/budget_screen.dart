import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../shared/currency.dart';
import '../../shared/providers.dart';
import '../../shared/widgets.dart';
import '../quick_add/transaction_sheet.dart';
import 'budget_data.dart';
import 'budget_editor_screen.dart';

/// Colour for a budget status: green on track, amber ahead of pace, red
/// over. Amber comes from the report palette's yellow slot.
Color budgetStatusColor(BudgetStatus status, ThemeData theme) =>
    switch (status) {
      BudgetStatus.onTrack => theme.colorScheme.tertiary,
      BudgetStatus.aheadOfPace =>
        theme.brightness == Brightness.dark
            ? const Color(0xFFC98500)
            : const Color(0xFFEDA100),
      BudgetStatus.over => theme.colorScheme.error,
    };

/// How this month's (or year's) spending compares with the budget.
class BudgetScreen extends ConsumerStatefulWidget {
  const BudgetScreen({super.key, this.initialMonth});

  final DateTime? initialMonth;

  @override
  ConsumerState<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends ConsumerState<BudgetScreen> {
  late DateTime _month = _monthOf(widget.initialMonth ?? DateTime.now());
  BudgetMode _mode = BudgetMode.month;

  /// Bumped to recompute after edits (budgets or transactions).
  int _refresh = 0;

  static DateTime _monthOf(DateTime d) => DateTime.utc(d.year, d.month);

  Future<void> _edit() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BudgetEditorScreen()),
    );
    if (mounted) setState(() => _refresh++);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);
    final ledgerId = ref.watch(selectedLedgerProvider);
    final currency = ref.watch(displayCurrencyProvider);
    final ledgers = ref.watch(allLedgersProvider).value ?? [];
    final ledgerName = ledgers
        .where((l) => l.id == ledgerId)
        .map((l) => l.name)
        .firstOrNull;
    final title = _mode == BudgetMode.month
        ? DateFormat('MMMM yyyy').format(_month)
        : _month.month == 1
        ? 'Jan ${_month.year}'
        : 'Jan – ${DateFormat('MMM yyyy').format(_month)}';

    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerName == null ? 'Budget' : 'Budget · $ledgerName'),
        actions: [
          IconButton(
            tooltip: 'Edit budget',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _edit,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => setState(
                    () => _month = DateTime.utc(_month.year, _month.month - 1),
                  ),
                ),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => setState(
                    () => _month = DateTime.utc(_month.year, _month.month + 1),
                  ),
                ),
              ],
            ),
          ),
          SegmentedButton<BudgetMode>(
            segments: const [
              ButtonSegment(value: BudgetMode.month, label: Text('Month')),
              ButtonSegment(value: BudgetMode.ytd, label: Text('Year to date')),
            ],
            selected: {_mode},
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity(horizontal: -2, vertical: -3),
            ),
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: FutureBuilder<BudgetReport>(
              key: ValueKey('$ledgerId-$_month-$_mode-$currency-$_refresh'),
              future: computeBudget(
                db: db,
                ledgerId: ledgerId,
                month: _month,
                mode: _mode,
                currency: currency,
              ),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text('${snapshot.error}'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final data = snapshot.data!;
                if (!data.hasAnyBudget) {
                  return _EmptyBudget(
                    ledgerName: ledgerName ?? 'this ledger',
                    onSetUp: _edit,
                  );
                }
                return _BudgetBody(
                  data: data,
                  currency: currency,
                  onCategoryTap: (line) => _openCategory(data, line),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCategory(BudgetReport data, BudgetLine line) async {
    // The sheet returns the transaction tapped, edited here so the budget
    // refreshes with the change.
    final tx = await showModalBottomSheet<Transaction>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _BudgetCategorySheet(data: data, line: line),
    );
    if (tx == null || !mounted) return;
    await showTransactionSheet(context, ref, tx: tx);
    if (mounted) setState(() => _refresh++);
  }
}

class _EmptyBudget extends StatelessWidget {
  const _EmptyBudget({required this.ledgerName, required this.onSetUp});

  final String ledgerName;
  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.savings_outlined,
              size: 48,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 8),
            Text(
              'No budget for $ledgerName',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Set a monthly amount for the categories you want to track. '
              'Categories you leave blank stay out of the budget.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onSetUp,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Set up budget'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetBody extends StatelessWidget {
  const _BudgetBody({
    required this.data,
    required this.currency,
    required this.onCategoryTap,
  });

  final BudgetReport data;
  final Currency currency;
  final ValueChanged<BudgetLine> onCategoryTap;

  String _paceLabel() {
    final now = DateTime.now();
    if (data.mode == BudgetMode.month) {
      if (data.pace <= 0) return 'not started';
      if (data.pace >= 1) return 'full month';
      final days = DateTime.utc(data.month.year, data.month.month + 1, 0).day;
      return 'day ${now.day} of $days';
    }
    if (data.pace >= 1) return 'full period';
    return '${(data.pace * 100).toStringAsFixed(0)}% of the period gone';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String money(double v) => formatMoney(v, currency, withCode: false);
    final spent = data.spentTotal;
    final budget = data.budgetTotal;
    final left = budget - spent;
    final statusColor = budgetStatusColor(data.status, theme);
    final unbudgetedTotal = data.unbudgeted.fold(0.0, (s, e) => s + e.value);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SPENT',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              letterSpacing: 0.6,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${money(spent)} of ${money(budget)}',
                              key: const ValueKey('budget-total'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          left >= 0 ? 'LEFT' : 'OVER',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            letterSpacing: 0.6,
                          ),
                        ),
                        Text(
                          money(left.abs()),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                BudgetBar(
                  fraction: budget > 0 ? spent / budget : 0,
                  pace: data.pace,
                  color: statusColor,
                  height: 10,
                ),
                const SizedBox(height: 8),
                Text(
                  '${budget > 0 ? '${(spent / budget * 100).toStringAsFixed(0)}% used' : ''}'
                  ' · ${_paceLabel()}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (data.missingRates)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Some amounts were skipped: no exchange rate available.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
        const SectionLabel('By category'),
        const SizedBox(height: 4),
        if (data.lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No budget in force for this period.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final line in data.lines)
          _BudgetRow(
            line: line,
            pace: data.pace,
            currency: currency,
            onTap: () => onCategoryTap(line),
          ),
        if (data.unbudgeted.isNotEmpty) ...[
          const SizedBox(height: 12),
          Theme(
            // No divider lines around the expansion tile.
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Not budgeted · ${money(unbudgetedTotal)}',
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                '${data.unbudgeted.length} categor'
                '${data.unbudgeted.length == 1 ? 'y' : 'ies'} with spending '
                'but no budget',
              ),
              children: [
                for (final e in data.unbudgeted)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(data.report.nameOf(e.key)),
                    trailing: Text(
                      money(e.value),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({
    required this.line,
    required this.pace,
    required this.currency,
    required this.onTap,
  });

  final BudgetLine line;
  final double pace;
  final Currency currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String money(double v) => formatMoney(v, currency, withCode: false);
    final color = budgetStatusColor(line.status, theme);
    final left = line.remaining;
    return InkWell(
      key: ValueKey('budget-row-${line.name}'),
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    line.name,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  left >= 0 ? '${money(left)} left' : '${money(-left)} over',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            BudgetBar(fraction: line.fraction, pace: pace, color: color),
            const SizedBox(height: 4),
            Text(
              '${money(line.spent)} of ${money(line.budget)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A budget progress bar: the fill shows how much is used (capped at full),
/// and a thin tick marks how far through the period we are.
class BudgetBar extends StatelessWidget {
  const BudgetBar({
    super.key,
    required this.fraction,
    required this.pace,
    required this.color,
    this.height = 8,
  });

  final double fraction;
  final double pace;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fill = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 1.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return SizedBox(
          height: height + 4,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: height,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              ),
              Container(
                width: width * fill,
                height: height,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              ),
              if (pace > 0 && pace < 1)
                Positioned(
                  left: (width * pace - 1).clamp(0.0, width - 2),
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 2,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The transactions behind one budget line; tap one to edit it.
class _BudgetCategorySheet extends ConsumerWidget {
  const _BudgetCategorySheet({required this.data, required this.line});

  final BudgetReport data;
  final BudgetLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final entries = data.entriesFor(line.categoryId);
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
              line.name,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${entries.length} transaction${entries.length == 1 ? '' : 's'}'
              ' · ${(line.fraction.isFinite ? line.fraction * 100 : 100).toStringAsFixed(0)}% of budget',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No spending in this period yet.',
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
                    color: theme.colorScheme.error,
                  ),
                ),
                onTap: () => Navigator.pop(context, e.tx),
              ),
          ],
        ),
      ),
    );
  }
}
