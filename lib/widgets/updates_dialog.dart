import 'package:flutter/material.dart';

import 'app_dialog.dart';
import '../design/app_theme.dart';
import 'motion.dart';
import '../l10n/words.dart';

/// A long list of updates in a dialog, so a card on the page stays short:
/// a search box, optional filters ("Notes", "Steps") and the rows, built
/// as they scroll into view (hundreds stay quick).
Future<void> showUpdatesDialog<T>(
  BuildContext context, {
  required String title,
  required List<T> items,
  required Widget Function(BuildContext context, T item) row,
  String Function(T item)? searchText,
  List<(String, bool Function(T item))> filters = const [],
  String empty = 'Nothing here.',
}) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => _UpdatesDialog<T>(
    title: title,
    items: items,
    row: row,
    searchText: searchText,
    filters: filters,
    empty: empty,
  ),
);

class _UpdatesDialog<T> extends StatefulWidget {
  const _UpdatesDialog({
    required this.title,
    required this.items,
    required this.row,
    required this.searchText,
    required this.filters,
    required this.empty,
  });

  final String title;
  final List<T> items;
  final Widget Function(BuildContext context, T item) row;

  /// What the search box looks in; null: no search box.
  final String Function(T item)? searchText;
  final List<(String, bool Function(T item))> filters;
  final String empty;

  @override
  State<_UpdatesDialog<T>> createState() => _UpdatesDialogState<T>();
}

class _UpdatesDialogState<T> extends State<_UpdatesDialog<T>> {
  final _search = TextEditingController();

  /// The chosen filter (an index into the filters); null: all.
  int? _filter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final terms = _search.text
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final shown = [
      for (final i in widget.items)
        if ((_filter == null || widget.filters[_filter!].$2(i)) &&
            (widget.searchText == null ||
                terms.every(widget.searchText!(i).toLowerCase().contains)))
          i,
    ];
    final size = MediaQuery.sizeOf(context);
    final title = '${widget.title} · ${widget.items.length}';
    final rest = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.searchText != null)
              SizedBox(
                width: 260,
                child: TextField(
                  key: const ValueKey('updates-search'),
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Search',
                  ),
                ),
              ),
            if (widget.filters.isNotEmpty) ...[
              ChoiceChip(
                key: const ValueKey('updates-filter-all'),
                label: const TrText('All'),
                selected: _filter == null,
                onSelected: (_) => setState(() => _filter = null),
              ),
              for (final (i, f) in widget.filters.indexed)
                ChoiceChip(
                  key: ValueKey('updates-filter-${f.$1}'),
                  label: Text(f.$1),
                  selected: _filter == i,
                  onSelected: (_) => setState(() => _filter = i),
                ),
            ],
          ],
        ),
      ),
      Divider(height: 1, color: c.borderSubtle),
      Flexible(
        child: shown.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  widget.empty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              )
            : ListView.separated(
                key: const ValueKey('updates-list'),
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                itemCount: shown.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: c.borderSubtle),
                itemBuilder: (context, i) => widget.row(context, shown[i]),
              ),
      ),
    ];
    if (PhonePageScope.here(context)) {
      return PhonePageFrame(
        key: const ValueKey('updates-dialog'),
        title: Text(title),
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rest,
        ),
      );
    }
    return Dialog(
      key: const ValueKey('updates-dialog'),
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 640,
          maxHeight: size.height * .86,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('updates-close'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            ...rest,
          ],
        ),
      ),
    );
  }
}
