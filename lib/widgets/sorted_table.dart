import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/favourites_service.dart';
import 'table_columns.dart';

/// A column of a [SortedTable].
class SortedColumn<T> {
  const SortedColumn(
    this.label,
    this.width,
    this.sortKey,
    this.cell,
    this.copy,
  );
  final String label;
  final double width;

  /// What the column sorts by (an empty cell: null, always last).
  final Comparable<Object>? Function(T) sortKey;
  final Widget Function(BuildContext, T) cell;

  /// The cell as text, for Copy.
  final String Function(T) copy;
}

/// The columns of [all] that [layout] shows, in its order; [pinned] is
/// always first.
List<SortedColumn<T>> sortedTableColumns<T>(
  List<SortedColumn<T>> all,
  ColumnLayout layout, {
  required String pinned,
}) {
  final byLabel = {for (final c in all) c.label: c};
  return [
    for (final id in layout.visible([
      for (final c in all) c.label,
    ], pinned: pinned))
      byLabel[id]!,
  ];
}

/// [chosen] as rows for Copy: the headings of [columns], then a row each,
/// in [chosen]'s order.
({List<String> headers, List<List<String>> rows}) sortedTableCopy<T>(
  List<SortedColumn<T>> columns,
  List<T> chosen,
) => (
  headers: [for (final c in columns) c.label],
  rows: [
    for (final row in chosen) [for (final c in columns) c.copy(row)],
  ],
);

/// The grid of Applications and of Student tracker: sortable by any column
/// (tap its heading: up, down, then back to the order given), scrolling
/// both ways. Tap a row to open it; while choosing, a tap chooses it.
class SortedTable<T> extends StatefulWidget {
  const SortedTable({
    super.key,
    required this.columns,
    required this.rows,
    required this.idOf,
    required this.sortKeyOf,
    required this.rowKeyOf,
    required this.selectKeyOf,
    required this.onOpen,
    this.listKey,
    this.empty,
    this.above,
    this.chosen,
    this.onChoose,
    this.starred = const {},
    this.starredFirst = false,
    this.star,
    this.order,
  });

  /// The columns shown, in order.
  final List<SortedColumn<T>> columns;

  /// The rows in their own order; a heading sorts on top of it.
  final List<T> rows;
  final String Function(T) idOf;

  /// The keys of a heading, a row and a row's box.
  final Key Function(String label) sortKeyOf;
  final Key Function(T) rowKeyOf;
  final Key Function(T) selectKeyOf;
  final Key? listKey;
  final ValueChanged<T> onOpen;

  /// What to say when there are no rows.
  final String? empty;

  /// What stands over the table: gets how many rows there are, and what
  /// ends the heading's sort (null: not sorted by one).
  final Widget Function(BuildContext, int rows, VoidCallback? unsort)? above;

  /// The ids of the rows chosen (null: not choosing): a box on each row.
  final Set<String>? chosen;
  final ValueChanged<T>? onChoose;

  /// The starred rows' ids; with [starredFirst] they come first (after any
  /// heading's sort).
  final Set<String> starred;
  final bool starredFirst;

  /// The star on each row (null: stars can't be kept).
  final Widget Function(T)? star;

  /// Answers with the rows in the order shown, for the page's Copy.
  final TableOrder<T>? order;

  static double rowHeight(TextScaler s) => s.scale(28) + 18;
  static double headerHeight(TextScaler s) => s.scale(24) + 20;

  /// The height that shows [rows] rows without scrolling (the heading, the
  /// rows, the sideways scrollbar and the edges).
  static double heightFor(BuildContext context, int rows) {
    final s = MediaQuery.textScalerOf(context);
    return headerHeight(s) + rows * rowHeight(s) + 14;
  }

  @override
  State<SortedTable<T>> createState() => _SortedTableState<T>();
}

class _SortedTableState<T> extends State<SortedTable<T>> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  /// The heading sorted by, and which way (null: the rows' own order).
  String? _sortColumn;
  bool _ascending = true;

  @override
  void initState() {
    super.initState();
    widget.order?.attach(ordered);
  }

  @override
  void didUpdateWidget(covariant SortedTable<T> old) {
    super.didUpdateWidget(old);
    if (old.order != widget.order) {
      old.order?.detach(ordered);
      widget.order?.attach(ordered);
    }
  }

  @override
  void dispose() {
    widget.order?.detach(ordered);
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  /// The rows in the order the table shows them: by the heading chosen,
  /// then starred first when asked.
  List<T> ordered() {
    var rows = [...widget.rows];
    final key = widget.columns
        .where((c) => c.label == _sortColumn)
        .firstOrNull
        ?.sortKey;
    if (key != null) {
      // Stable, with empty cells always last.
      final indexed = rows.indexed.toList()
        ..sort((p, r) {
          final kp = key(p.$2), kr = key(r.$2);
          if (kp == null && kr == null) return p.$1.compareTo(r.$1);
          if (kp == null) return 1;
          if (kr == null) return -1;
          final c = _ascending ? kp.compareTo(kr) : kr.compareTo(kp);
          return c != 0 ? c : p.$1.compareTo(r.$1);
        });
      rows = [for (final e in indexed) e.$2];
    }
    if (widget.starredFirst) {
      rows = starredFirst(rows, widget.starred, widget.idOf);
    }
    return rows;
  }

  void _sortBy(String label) => setState(() {
    if (_sortColumn != label) {
      _sortColumn = label;
      _ascending = true;
    } else if (_ascending) {
      _ascending = false;
    } else {
      _sortColumn = null; // back to the rows' own order
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = context.clarity;
    final muted = Dt.textMuted(theme);
    final scaler = MediaQuery.textScalerOf(context);
    final columns = widget.columns;
    final choosing = widget.chosen != null;
    // The row number, or the box that chooses it.
    const numberWidth = 52.0;
    final starWidth = widget.star != null ? 40.0 : 0.0;
    final width =
        numberWidth +
        starWidth +
        columns.fold<double>(0, (s, c) => s + c.width);

    final rows = ordered();

    Widget cellBox(double w, Widget child) => SizedBox(
      width: w,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    );

    final header = Material(
      color: colors.neutralBg,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: SizedBox(
          height: SortedTable.headerHeight(scaler),
          child: Row(
            children: [
              cellBox(
                numberWidth,
                choosing
                    ? const SizedBox()
                    : Text(
                        '#',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                        ),
                      ),
              ),
              if (widget.star != null)
                SizedBox(
                  width: starWidth,
                  child: Icon(Icons.star_border, size: 15, color: muted),
                ),
              for (final c in columns)
                InkWell(
                  key: widget.sortKeyOf(c.label),
                  onTap: () => _sortBy(c.label),
                  child: Ink(
                    color: _sortColumn == c.label ? colors.accentSoft : null,
                    child: cellBox(
                      c.width,
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              c.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (_sortColumn == c.label)
                            Icon(
                              _ascending
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward,
                              size: 13,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final empty = widget.empty;
    final body = rows.isEmpty && empty != null
        ? Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              empty,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          )
        : Scrollbar(
            controller: _vertical,
            child: ListView.builder(
              key: widget.listKey,
              controller: _vertical,
              itemExtent: SortedTable.rowHeight(scaler),
              itemCount: rows.length,
              itemBuilder: (context, r) {
                final row = rows[r];
                final chosen =
                    widget.chosen?.contains(widget.idOf(row)) ?? false;
                return Material(
                  key: widget.rowKeyOf(row),
                  color: chosen ? colors.accentSoft : colors.surface,
                  child: InkWell(
                    onTap: choosing
                        ? () => widget.onChoose?.call(row)
                        : () => widget.onOpen(row),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: colors.borderSubtle),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (choosing)
                            SizedBox(
                              width: numberWidth,
                              child: Center(
                                child: Checkbox(
                                  key: widget.selectKeyOf(row),
                                  value: chosen,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (_) => widget.onChoose?.call(row),
                                ),
                              ),
                            )
                          else
                            cellBox(
                              numberWidth,
                              Text(
                                '${r + 1}',
                                style: Dt.tab(theme.textTheme.labelSmall!)
                                    .copyWith(color: muted),
                              ),
                            ),
                          if (widget.star case final star?)
                            SizedBox(
                              width: starWidth,
                              child: Center(child: star(row)),
                            ),
                          for (final c in columns)
                            cellBox(c.width, c.cell(context, row)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );

    final table = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Scrollbar(
        controller: _horizontal,
        thumbVisibility: true,
        notificationPredicate: (n) => n.depth == 0,
        child: SingleChildScrollView(
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              children: [
                header,
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
    final above = widget.above;
    if (above == null) return table;
    final sorted = columns.any((c) => c.label == _sortColumn);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        above(
          context,
          rows.length,
          sorted ? () => setState(() => _sortColumn = null) : null,
        ),
        const SizedBox(height: 10),
        Expanded(child: table),
      ],
    );
  }
}
