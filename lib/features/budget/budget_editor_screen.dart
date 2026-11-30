import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../shared/category_picker.dart';
import '../../shared/currency.dart';
import '../../shared/providers.dart';
import '../../sync/sync_service.dart';
import '../reports/report_data.dart';

/// Budgets are entered in UGX, the currency the ledger is run in.
const budgetCurrency = 'UGX';

/// Parses an amount typed with optional thousands separators; null when
/// blank (no budget).
double? parseBudgetAmount(String text) {
  final cleaned = text.replaceAll(RegExp(r'[,\s]'), '');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// Asks for one category's monthly budget (UGX) from [month] onward.
/// Returns the new amount (null = remove the budget), or null when
/// cancelled.
Future<({double? amount})?> showBudgetAmountDialog(
  BuildContext context, {
  required String categoryName,
  required DateTime month,
  double? current,
}) {
  return showDialog<({double? amount})>(
    context: context,
    builder: (context) => _BudgetAmountDialog(
      categoryName: categoryName,
      month: month,
      current: current,
    ),
  );
}

class _BudgetAmountDialog extends StatefulWidget {
  const _BudgetAmountDialog({
    required this.categoryName,
    required this.month,
    required this.current,
  });

  final String categoryName;
  final DateTime month;
  final double? current;

  @override
  State<_BudgetAmountDialog> createState() => _BudgetAmountDialogState();
}

class _BudgetAmountDialogState extends State<_BudgetAmountDialog> {
  late final _controller = TextEditingController(
    text: widget.current == null
        ? ''
        : NumberFormat('#,##0').format(widget.current),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.categoryName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('budget-amount-field'),
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]')),
            ],
            decoration: const InputDecoration(
              labelText: 'Monthly budget',
              suffixText: budgetCurrency,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Applies from ${DateFormat('MMMM yyyy').format(widget.month)} '
            'onward; earlier months keep their budget.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        if (widget.current != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (amount: null)),
            child: const Text('Remove'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            amount: parseBudgetAmount(_controller.text),
          )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Sets a monthly budget per expense category for the selected ledger.
/// Changes apply from the current month onward; earlier months keep the
/// budget they had.
class BudgetEditorScreen extends ConsumerStatefulWidget {
  const BudgetEditorScreen({super.key, this.today});

  /// For tests; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<BudgetEditorScreen> createState() => _BudgetEditorScreenState();
}

class _BudgetEditorScreenState extends ConsumerState<BudgetEditorScreen> {
  late final DateTime _month = () {
    final d = widget.today ?? DateTime.now();
    return DateTime.utc(d.year, d.month);
  }();

  /// Budget in force this month per category (UGX), before editing.
  Map<String, double> _initial = {};

  /// Average monthly spend over the past 12 months, as a reference.
  Map<String, double> _average = {};
  final _controllers = <String, TextEditingController>{};
  late final Future<void> _loading = _load();
  var _saving = false;

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final ledgerId = ref.read(selectedLedgerProvider);
    final rows = await db.getBudgets(ledgerId);
    _initial = {
      for (final e in effectiveBudgets(rows, _month).entries)
        if (e.value.currency == budgetCurrency) e.key: e.value.amount,
    };
    final past = await computeReport(
      db: db,
      ledgerId: ledgerId,
      period: ReportPeriod.last12,
      // The 12 months before this one, so a half-finished month doesn't
      // drag the average down.
      anchor: DateTime.utc(_month.year, _month.month - 1),
      currency: Currency.ugx,
    );
    _average = {for (final e in past.expenseByCategory) e.key: e.value / 12};
  }

  TextEditingController _controllerFor(String categoryId) {
    return _controllers.putIfAbsent(categoryId, () {
      final initial = _initial[categoryId];
      return TextEditingController(
        text: initial == null ? '' : NumberFormat('#,##0').format(initial),
      )..addListener(() => setState(() {}));
    });
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final db = ref.read(databaseProvider);
    final ledgerId = ref.read(selectedLedgerProvider);
    var changed = 0;
    for (final MapEntry(key: id, value: controller) in _controllers.entries) {
      final amount = parseBudgetAmount(controller.text);
      if (amount == _initial[id]) continue;
      await db.setBudget(
        ledgerId: ledgerId,
        categoryId: id,
        month: _month,
        amount: amount,
        currency: budgetCurrency,
        newId: uuid.v4,
      );
      changed++;
    }
    if (changed > 0) ref.read(syncServiceProvider).syncSilently();
    if (mounted) Navigator.pop(context, changed > 0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = ref.watch(allCategoriesProvider).value ?? [];
    final usage = ref.watch(categoryUsageProvider).value ?? {};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit budget'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: FutureBuilder<void>(
        future: _loading,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          // Expense categories still in use, plus any archived one that
          // still carries a budget (so it can be cleared).
          final shown = rankCategoriesByUsage([
            for (final c in categories)
              if (c.kind == CategoryKind.expense &&
                  (!c.archived || _initial.containsKey(c.id)))
                c,
          ], usage);
          var total = 0.0;
          for (final c in shown) {
            total += parseBudgetAmount(_controllerFor(c.id).text) ?? 0;
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'UGX per month. Changes apply from '
                  '${DateFormat('MMMM yyyy').format(_month)} onward; earlier '
                  'months keep their budget. Leave a category blank to keep '
                  'it out of the budget.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final c = shown[i];
                    final avg = _average[c.id];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyLarge,
                                ),
                                Text(
                                  avg == null
                                      ? 'no spending in the past year'
                                      : 'avg ${formatMoney(avg, Currency.ugx, withCode: false)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 140,
                            child: TextField(
                              key: ValueKey('budget-field-${c.name}'),
                              controller: _controllerFor(c.id),
                              textAlign: TextAlign.right,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9,.]'),
                                ),
                              ],
                              decoration: const InputDecoration(
                                isDense: true,
                                hintText: '—',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  color: theme.colorScheme.surfaceContainer,
                  child: Text(
                    'Monthly total ${formatMoney(total, Currency.ugx)}',
                    key: const ValueKey('budget-editor-total'),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
