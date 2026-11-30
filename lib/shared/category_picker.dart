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
        _CategoryPickerSheet(selectedId: selectedId, kind: kind),
  );
}

class _CategoryPickerSheet extends ConsumerStatefulWidget {
  const _CategoryPickerSheet({required this.selectedId, required this.kind});

  final String? selectedId;
  final String? kind;

  @override
  ConsumerState<_CategoryPickerSheet> createState() =>
      _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends ConsumerState<_CategoryPickerSheet> {
  final _search = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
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
    final media = MediaQuery.of(context);

    return Padding(
      // Keeps the search box and list above the on-screen keyboard.
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.75),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                    if (q.isEmpty)
                      ListTile(
                        title: const Text('All categories'),
                        selected: widget.selectedId == null,
                        trailing: widget.selectedId == null
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () => Navigator.pop(context, ''),
                      ),
                    for (final c in ranked)
                      ListTile(
                        leading: c.color == null
                            ? null
                            : CircleAvatar(
                                radius: 6,
                                backgroundColor: Color(c.color!),
                              ),
                        title: Text(c.name),
                        selected: c.id == widget.selectedId,
                        trailing: c.id == widget.selectedId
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
