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
import '../../sync/sync_service.dart';

/// Returned by the category sheet's "Change budget" button.
const _changeBudget = 'change-budget';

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
  const BudgetScreen({super.key, this.initialMonth, this.embedded = false});

  final DateTime? initialMonth;

  /// As the Budget tab: the home shell supplies the app bar (with the
  /// ledger switcher and Edit action), so this draws only the body.
  final bool embedded;

  @override
  ConsumerState<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends ConsumerState<BudgetScreen> {
  late DateTime _month = _monthOf(widget.initialMonth ?? DateTime.now());
  BudgetMode _mode = BudgetMode.month;

  /// The budget's own currency switch (UGX/USD). Starts from the app's
  /// display currency, or UGX if that is CAD.
  late Currency _currency = switch (ref.read(displayCurrencyProvider)) {
    Currency.usd => Currency.usd,
    _ => Currency.ugx,
  };

  /// Bumped to recompute after edits (budgets or transactions).
  int _refresh = 0;

  static DateTime _monthOf(DateTime d) => DateTime.utc(d.year, d.month);

  static DateTime get _thisMonth => _monthOf(DateTime.now());

  /// In the Year view, a year is shown up to this month: the current month
  /// for this year, December for any other.
  static DateTime _yearAnchor(int year) =>
      year == _thisMonth.year ? _thisMonth : DateTime.utc(year, 12);

  /// Whether the screen is as it first opens: this month, Month view.
  bool get _atToday => _mode == BudgetMode.month && _month == _thisMonth;

  void _goToday() => setState(() {
    _mode = BudgetMode.month;
    _month = _thisMonth;
  });

  void _step(int delta) => setState(() {
    _month = _mode == BudgetMode.year
        ? _yearAnchor(_month.year + delta)
        : DateTime.utc(_month.year, _month.month + delta);
  });

  void _setMode(BudgetMode mode) => setState(() {
    _mode = mode;
    if (mode == BudgetMode.year) _month = _yearAnchor(_month.year);
  });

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
    final currency = _currency;
    final ledgers = ref.watch(allLedgersProvider).value ?? [];
    // Any budget change (here, in the editor, or pulled by sync) recomputes.
    final budgetRows = ref.watch(budgetsProvider).value ?? const <Budget>[];
    final budgetVersion = budgetRows.fold<int>(
      budgetRows.length,
      (v, b) => v ^ b.updatedAt.microsecondsSinceEpoch,
    );
    final ledgerName = ledgers
        .where((l) => l.id == ledgerId)
        .map((l) => l.name)
        .firstOrNull;
    final title = switch (_mode) {
      BudgetMode.month => DateFormat('MMMM yyyy').format(_month),
      BudgetMode.ytd =>
        _month.month == 1
            ? 'Jan ${_month.year}'
            : 'Jan – ${DateFormat('MMM yyyy').format(_month)}',
      BudgetMode.year =>
        _month.year == _thisMonth.year
            ? '${_month.year} to date'
            : '${_month.year}',
    };
    final isMonth = _mode != BudgetMode.year;

    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: isMonth ? 'Previous month' : 'Previous year',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _step(-1),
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
                tooltip: isMonth ? 'Next month' : 'Next year',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _step(1),
              ),
              // One compact button that flips UGX <-> USD: a two-way
              // switch doesn't fit on a small phone.
              OutlinedButton.icon(
                key: const ValueKey('budget-currency'),
                onPressed: () => setState(
                  () => _currency = _currency == Currency.ugx
                      ? Currency.usd
                      : Currency.ugx,
                ),
                icon: const Icon(Icons.swap_horiz, size: 18),
                label: Text(_currency == Currency.ugx ? 'UGX' : 'USD'),
                style: const ButtonStyle(
                  visualDensity: VisualDensity(horizontal: -3, vertical: -3),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              // Shrinks rather than overflows with large system text.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<BudgetMode>(
                    segments: const [
                      ButtonSegment(
                        value: BudgetMode.month,
                        label: Text('Month'),
                      ),
                      ButtonSegment(
                        value: BudgetMode.ytd,
                        label: Text('YTD'),
                        tooltip: 'Year to date: January to the month shown',
                      ),
                      ButtonSegment(
                        value: BudgetMode.year,
                        label: Text('Year'),
                      ),
                    ],
                    selected: {_mode},
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity(
                        horizontal: -3,
                        vertical: -3,
                      ),
                    ),
                    onSelectionChanged: (s) => _setMode(s.first),
                  ),
                ),
              ),
              const Spacer(),
              // Back to where the screen opens; only shown when away.
              if (!_atToday)
                TextButton.icon(
                  style: const ButtonStyle(
                    visualDensity: VisualDensity(horizontal: -3, vertical: -3),
                  ),
                  onPressed: _goToday,
                  icon: const Icon(Icons.today_outlined, size: 18),
                  label: const Text('Today'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: FutureBuilder<BudgetReport>(
            key: ValueKey(
              '$ledgerId-$_month-$_mode-$currency-$_refresh-$budgetVersion',
            ),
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
                onSetBudget: _setBudgetFor,
                onEditAll: _edit,
              );
            },
          ),
        ),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerName == null ? 'Budget' : 'Budget · $ledgerName'),
        actions: [
          TextButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Edit budget'),
          ),
        ],
      ),
      body: body,
    );
  }

  Future<void> _openCategory(BudgetReport data, BudgetLine line) async {
    // The sheet returns what was tapped: a transaction to edit, or a request
    // to change this category's budget. Both are handled here, so the
    // budget refreshes afterwards.
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _BudgetCategorySheet(data: data, line: line),
    );
    if (!mounted) return;
    if (picked is Transaction) {
      await showTransactionSheet(context, ref, tx: picked);
      if (mounted) setState(() => _refresh++);
    } else if (picked == _changeBudget) {
      await _setBudgetFor(line.categoryId, line.name);
    }
  }

  /// Sets or changes one category's budget from the current month onward.
  Future<void> _setBudgetFor(String categoryId, String name) async {
    final db = ref.read(databaseProvider);
    final ledgerId = ref.read(selectedLedgerProvider);
    final now = DateTime.now();
    final month = DateTime.utc(now.year, now.month);
    final current = effectiveBudgets(
      await db.getBudgets(ledgerId),
      month,
    )[categoryId];
    if (!mounted) return;
    final result = await showBudgetAmountDialog(
      context,
      categoryName: name,
      month: month,
      current: current?.currency == budgetCurrency ? current?.amount : null,
    );
    if (result == null) return;
    await db.setBudget(
      ledgerId: ledgerId,
      categoryId: categoryId,
      month: month,
      amount: result.amount,
      currency: budgetCurrency,
      newId: uuid.v4,
    );
    ref.read(syncServiceProvider).syncSilently();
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
    required this.onSetBudget,
    required this.onEditAll,
  });

  final BudgetReport data;
  final Currency currency;
  final ValueChanged<BudgetLine> onCategoryTap;

  /// Set a budget for one category (id, name).
  final void Function(String categoryId, String name) onSetBudget;
  final VoidCallback onEditAll;

  String _paceLabel() {
    final now = DateTime.now();
    if (data.mode == BudgetMode.month) {
      if (data.pace <= 0) return 'not started';
      if (data.pace >= 1) return 'full month';
      final days = DateTime.utc(data.month.year, data.month.month + 1, 0).day;
      return 'day ${now.day} of $days';
    }
    if (data.pace >= 1) {
      return data.mode == BudgetMode.year
          ? 'full year'
          : 'Jan – ${DateFormat('MMM').format(data.month)}';
    }
    return 'Jan – ${DateFormat('MMM').format(data.month)} so far';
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
                    key: ValueKey('unbudgeted-${data.report.nameOf(e.key)}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(data.report.nameOf(e.key)),
                    subtitle: const Text('Tap to set a budget'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          money(e.value),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.add_circle_outline,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                      ],
                    ),
                    onTap: () => onSetBudget(e.key, data.report.nameOf(e.key)),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: onEditAll,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Add or change budgets'),
        ),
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
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, _changeBudget),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Change budget'),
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
