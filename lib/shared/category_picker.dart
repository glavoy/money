import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import 'providers.dart';

/// Categories ranked by recent usage, most-used first; falls back to the
/// user-defined sort order when counts tie (or no history exists yet).
List<Category> rankCategoriesByUsage(
  List<Category> categories,
  Map<String, int> usage,
) {
  return [...categories]..sort((a, b) {
    final byUsage = (usage[b.id] ?? 0).compareTo(usage[a.id] ?? 0);
    if (byUsage != 0) return byUsage;
    return a.sortOrder.compareTo(b.sortOrder);
  });
}

/// Searchable category picker for filtering, most-used first.
///
/// Returns the chosen category id, `''` for "All categories", or null when
/// dismissed. When [kind] is an expense/income kind, only categories of that
/// kind are offered.
Future<String?> showCategoryPicker(
  BuildContext context, {
  String? selectedId,
  String? kind,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (context) =>
        _CategoryPickerSheet(selected: [?selectedId], kind: kind, max: null),
  );
}

/// Multi-select variant of [showCategoryPicker]: tick up to [max]
/// categories. Returns the ids in the order they were picked (empty after
/// Clear), or null when dismissed.
Future<List<String>?> showCategoryMultiPicker(
  BuildContext context, {
  List<String> selectedIds = const [],
  String? kind,
  int max = 4,
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    builder: (context) =>
        _CategoryPickerSheet(selected: selectedIds, kind: kind, max: max),
  );
}

class _CategoryPickerSheet extends ConsumerStatefulWidget {
  const _CategoryPickerSheet({
    required this.selected,
    required this.kind,
    required this.max,
  });

  final List<String> selected;
  final String? kind;

  /// Null for single-select (tap returns immediately).
  final int? max;

  @override
  ConsumerState<_CategoryPickerSheet> createState() =>
      _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends ConsumerState<_CategoryPickerSheet> {
  final _search = TextEditingController();
  var _query = '';
  late final List<String> _picked = [...widget.selected];

  bool get _multi => widget.max != null;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(String id) {
    setState(() {
      if (!_picked.remove(id) && _picked.length < widget.max!) {
        _picked.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = ref.watch(allCategoriesProvider).value ?? [];
    final usage = ref.watch(categoryUsageProvider).value ?? {};
    final kind = widget.kind;
    final q = _query.trim().toLowerCase();
    final ranked = rankCategoriesByUsage([
      for (final c in categories)
        if (!c.archived &&
            (kind != TxKind.expense && kind != TxKind.income ||
                c.kind == kind) &&
            (q.isEmpty || c.name.toLowerCase().contains(q)))
          c,
    ], usage);
    final nameById = {for (final c in categories) c.id: c.name};
    final media = MediaQuery.of(context);
    final full = _multi && _picked.length >= widget.max!;
    final singleSelected = _multi ? null : widget.selected.firstOrNull;

    Widget? dot(Category c) => c.color == null
        ? null
        : CircleAvatar(radius: 6, backgroundColor: Color(c.color!));

    return Padding(
      // Keeps the search box and list above the on-screen keyboard.
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.75),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_multi)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _picked.isEmpty
                              ? 'Up to ${widget.max} categories'
                              : '${[for (final id in _picked) nameById[id] ?? '?'].join(', ')}'
                                    ' (${_picked.length}/${widget.max})',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, <String>[]),
                        child: const Text('Clear'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, _picked),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: TextField(
                  key: const ValueKey('category-search'),
                  controller: _search,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Search categories',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
                          ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (!_multi && q.isEmpty)
                      ListTile(
                        title: const Text('All categories'),
                        selected: singleSelected == null,
                        trailing: singleSelected == null
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () => Navigator.pop(context, ''),
                      ),
                    for (final c in ranked)
                      if (_multi)
                        CheckboxListTile(
                          secondary: dot(c),
                          title: Text(c.name),
                          value: _picked.contains(c.id),
                          // Once full, only ticked rows can change.
                          enabled: !full || _picked.contains(c.id),
                          onChanged: (_) => _toggle(c.id),
                        )
                      else
                        ListTile(
                          leading: dot(c),
                          title: Text(c.name),
                          selected: c.id == singleSelected,
                          trailing: c.id == singleSelected
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.pop(context, c.id),
                        ),
                    if (ranked.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No matching categories',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
