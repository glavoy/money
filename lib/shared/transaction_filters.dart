import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import 'category_picker.dart';

/// Date windows offered by [TransactionFilterBar].
enum DatePreset {
  recentMonths,
  last30Days,
  last3Months,
  thisYear,
  lastYear,
  allHistory,
  custom,
}

String datePresetLabel(DatePreset preset) {
  return switch (preset) {
    DatePreset.recentMonths => 'Last 12 months',
    DatePreset.last30Days => 'Last 30 days',
    DatePreset.last3Months => 'Last 3 months',
    DatePreset.thisYear => 'This year',
    DatePreset.lastYear => 'Last year',
    DatePreset.allHistory => 'All history',
    DatePreset.custom => 'Custom range',
  };
}

DateTime _addMonths(DateTime date, int months) {
  return DateTime.utc(date.year, date.month + months, date.day);
}

/// The filter state shared by History and an account's ledger.
@immutable
class TxFilter {
  const TxFilter({
    this.kind,
    this.accountId,
    this.categoryId,
    this.datePreset = DatePreset.recentMonths,
    this.customRange,
    this.recentMonths = pageMonths,
  });

  /// How many months "recent" covers, and how far "Load older" extends it.
  static const pageMonths = 12;

  final String? kind;
  final String? accountId;
  final String? categoryId;
  final DatePreset datePreset;
  final DateTimeRange? customRange;
  final int recentMonths;

  TxFilter copyWith({
    String? Function()? kind,
    String? Function()? accountId,
    String? Function()? categoryId,
    DatePreset? datePreset,
    DateTimeRange? Function()? customRange,
    int? recentMonths,
  }) {
    return TxFilter(
      kind: kind == null ? this.kind : kind(),
      accountId: accountId == null ? this.accountId : accountId(),
      categoryId: categoryId == null ? this.categoryId : categoryId(),
      datePreset: datePreset ?? this.datePreset,
      customRange: customRange == null ? this.customRange : customRange(),
      recentMonths: recentMonths ?? this.recentMonths,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TxFilter &&
      other.kind == kind &&
      other.accountId == accountId &&
      other.categoryId == categoryId &&
      other.datePreset == datePreset &&
      other.customRange == customRange &&
      other.recentMonths == recentMonths;

  @override
  int get hashCode => Object.hash(
    kind,
    accountId,
    categoryId,
    datePreset,
    customRange,
    recentMonths,
  );

  /// Whether "Load older" applies (only the rolling recent window grows).
  bool get canLoadOlder => datePreset == DatePreset.recentMonths;

  /// The date window as `[start, end)` UTC days, or null for all history.
  DateTimeRange? get range {
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    return switch (datePreset) {
      DatePreset.recentMonths => DateTimeRange(
        start: _addMonths(tomorrow, -recentMonths),
        end: tomorrow,
      ),
      DatePreset.last30Days => DateTimeRange(
        start: tomorrow.subtract(const Duration(days: 30)),
        end: tomorrow,
      ),
      DatePreset.last3Months => DateTimeRange(
        start: _addMonths(tomorrow, -3),
        end: tomorrow,
      ),
      DatePreset.thisYear => DateTimeRange(
        start: DateTime.utc(today.year),
        end: tomorrow,
      ),
      DatePreset.lastYear => DateTimeRange(
        start: DateTime.utc(today.year - 1),
        end: DateTime.utc(today.year),
      ),
      DatePreset.custom => customRange,
      DatePreset.allHistory => null,
    };
  }

  /// [range] truncated to UTC midnights, as the database queries expect.
  DateTime? get fromUtc {
    final r = range;
    return r == null
        ? null
        : DateTime.utc(r.start.year, r.start.month, r.start.day);
  }

  DateTime? get toUtc {
    final r = range;
    return r == null ? null : DateTime.utc(r.end.year, r.end.month, r.end.day);
  }

  String get dateLabel {
    return switch (datePreset) {
      DatePreset.recentMonths =>
        recentMonths == pageMonths
            ? 'Last 12 months'
            : 'Last $recentMonths months',
      DatePreset.custom =>
        range == null
            ? 'Custom range'
            : '${DateFormat('d MMM yy').format(range!.start)} – ${DateFormat('d MMM yy').format(range!.end)}',
      _ => datePresetLabel(datePreset),
    };
  }

  /// Client-side equivalent of the `watchTransactions` filters, for screens
  /// that must load everything (e.g. to compute a running balance) but only
  /// show a subset. Mirrors the query's `date >= from AND date < to`.
  bool matches(Transaction t) {
    if (kind != null && t.kind != kind) return false;
    if (categoryId != null && t.categoryId != categoryId) return false;
    if (accountId != null &&
        t.accountId != accountId &&
        t.toAccountId != accountId) {
      return false;
    }
    final from = fromUtc;
    final to = toUtc;
    if (from != null && t.date.isBefore(from)) return false;
    if (to != null && !t.date.isBefore(to)) return false;
    return true;
  }
}

/// Kind selector plus date / account / category chips and a clear button.
///
/// [defaultFilter] is what "clear" resets to, and the button only shows
/// while [filter] differs from it.
class TransactionFilterBar extends StatelessWidget {
  const TransactionFilterBar({
    super.key,
    required this.filter,
    required this.onChanged,
    this.defaultFilter = const TxFilter(),
    this.accounts,
    this.accountName,
    this.categoryName,
  });

  final TxFilter filter;
  final TxFilter defaultFilter;
  final ValueChanged<TxFilter> onChanged;

  /// Accounts offered by the account chip; null hides the chip.
  final List<Account>? accounts;
  final String? accountName;
  final String? categoryName;

  @override
  Widget build(BuildContext context) {
    final accounts = this.accounts;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: SegmentedButton<String?>(
            segments: const [
              ButtonSegment(value: null, label: Text('All')),
              ButtonSegment(value: TxKind.income, label: Text('Income')),
              ButtonSegment(value: TxKind.expense, label: Text('Expense')),
              ButtonSegment(value: TxKind.transfer, label: Text('Transfer')),
            ],
            selected: {filter.kind},
            showSelectedIcon: false,
            onSelectionChanged: (s) =>
                onChanged(filter.copyWith(kind: () => s.first)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        label: Text(filter.dateLabel),
                        selected: filter.datePreset != DatePreset.allHistory,
                        onSelected: (_) => _pickDatePreset(context),
                      ),
                      if (accounts != null) ...[
                        const SizedBox(width: 6),
                        FilterChip(
                          label: Text(
                            filter.accountId == null
                                ? 'All accounts'
                                : accountName ?? '?',
                          ),
                          selected: filter.accountId != null,
                          onSelected: (_) async {
                            final id = await _pickAccount(context, accounts);
                            if (id != null) {
                              onChanged(
                                filter.copyWith(
                                  accountId: () => id == '' ? null : id,
                                ),
                              );
                            }
                          },
                        ),
                      ],
                      const SizedBox(width: 6),
                      FilterChip(
                        label: Text(
                          filter.categoryId == null
                              ? 'All categories'
                              : categoryName ?? '?',
                        ),
                        selected: filter.categoryId != null,
                        onSelected: (_) async {
                          final id = await showCategoryPicker(
                            context,
                            selectedId: filter.categoryId,
                            kind: filter.kind,
                          );
                          if (id != null) {
                            onChanged(
                              filter.copyWith(
                                categoryId: () => id == '' ? null : id,
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
              if (filter != defaultFilter)
                IconButton(
                  tooltip: 'Clear filters',
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  onPressed: () => onChanged(defaultFilter),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickDatePreset(BuildContext context) async {
    final picked = await showModalBottomSheet<DatePreset>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Date range',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final preset in DatePreset.values)
              ListTile(
                selected: preset == filter.datePreset,
                title: Text(datePresetLabel(preset)),
                trailing: preset == filter.datePreset
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(context, preset),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;

    if (picked == DatePreset.custom) {
      final custom = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime.now().add(const Duration(days: 1)),
        initialDateRange: filter.customRange ?? filter.range,
      );
      if (custom == null) return;
      onChanged(filter.copyWith(datePreset: picked, customRange: () => custom));
      return;
    }

    onChanged(
      filter.copyWith(datePreset: picked, recentMonths: TxFilter.pageMonths),
    );
  }

  static Future<String?> _pickAccount(
    BuildContext context,
    List<Account> accounts,
  ) {
    return showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Account',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              title: const Text('All'),
              onTap: () => Navigator.pop(context, ''),
            ),
            for (final a in accounts)
              ListTile(
                title: Text(a.name),
                onTap: () => Navigator.pop(context, a.id),
              ),
          ],
        ),
      ),
    );
  }
}
