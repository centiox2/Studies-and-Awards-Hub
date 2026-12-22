import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import 'grid_cells.dart';

/// A table as a sheet: the record's name stays in place while the other
/// columns scroll sideways, headings sort, and records may be grouped.
class GridSheet extends StatefulWidget {
  const GridSheet({
    super.key,
    required this.columns,
    required this.rows,
    required this.groups,
    required this.sorts,
    required this.words,
    required this.onSort,
    required this.onOpen,
    required this.empty,
  });

  /// The columns shown, the record's name first.
  final List<GridField> columns;
  final List<GridRow> rows;
  final List<GridGroup>? groups;
  final List<GridSort> sorts;
  final GridWords words;

  /// A heading was pressed.
  final ValueChanged<GridField> onSort;
  final ValueChanged<GridRow> onOpen;

  /// Shown when there are no [rows].
  final Widget empty;

  @override
  State<GridSheet> createState() => _GridSheetState();
}

class _GridSheetState extends State<GridSheet> {
  final _across = ScrollController();
  final _down = ScrollController();

  /// Groups folded away.
  final _folded = <String>{};

  static const _numberWidth = 52.0;

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  /// [first] stays at the left edge as the sheet scrolls across.
  /// [edge]: a line at its right once others pass under it.
  Widget _pinned(Widget first, Color colour, {bool edge = true}) {
    final line = context.clarity.border;
    return AnimatedBuilder(
      animation: _across,
      child: first,
      builder: (context, child) {
        final x = _across.hasClients
            ? _across.position.pixels.clamp(0.0, double.infinity)
            : 0.0;
        return Transform.translate(
          offset: Offset(x, 0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colour,
              border: Border(
                right: BorderSide(
                  color: line.withValues(alpha: edge && x > 0 ? 1 : 0),
                ),
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }

  Widget _box(double width, Widget child, {bool right = false}) => SizedBox(
    width: width,
    height: double.infinity,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: child,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final scaler = MediaQuery.textScalerOf(context);
    final name = widget.columns.first;
    final rest = widget.columns.sublist(1);
    // Larger text gets wider columns too, so as much of it still fits.
    final grow = (scaler.scale(12) / 12).clamp(1.0, 1.6);
    // Worked out once: a choice column's looks at all its options.
    final widths = {
      for (final f in widget.columns)
        f.id: gridColumnWidth(f, name: identical(f, name)) * grow,
    };
    double widthOf(GridField f) => widths[f.id]!;
    final numbers = _numberWidth * grow;
    final pinnedWidth = numbers + widthOf(name);
    final width = rest.fold<double>(pinnedWidth, (s, f) => s + widthOf(f));
    final small = theme.textTheme.labelSmall!;

    Widget heading(GridField f) {
      final sort = widget.sorts.where((s) => s.field == f.id).firstOrNull;
      return Tooltip(
        message: f.sensitive ? '${f.name} (managers only)' : f.name,
        waitDuration: const Duration(milliseconds: 600),
        child: Semantics(
          button: true,
          label: 'Sort by ${f.name}',
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('grid-heading-${f.id}'),
            onTap: () => widget.onSort(f),
            child: Ink(
              color: sort == null ? null : c.accentSoft,
              child: _box(
                widthOf(f),
                Row(
                  // Over their numbers.
                  mainAxisAlignment: f.type.isNumber
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.start,
                  children: [
                    Icon(
                      f.sensitive ? Icons.lock_outline : gridTypeIcon(f.type),
                      size: 14,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (sort != null)
                      Icon(
                        sort.descending
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                        size: 13,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final header = Material(
      color: c.neutralBg,
      child: Container(
        height: scaler.scale(24) + 20,
        foregroundDecoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Stack(
          children: [
            Row(
              children: [
                SizedBox(width: pinnedWidth),
                for (final f in rest) heading(f),
              ],
            ),
            _pinned(
              // Its own ink, over the headings passing under it.
              Material(
                color: c.neutralBg,
                child: SizedBox(
                  width: pinnedWidth,
                  child: Row(
                    children: [
                      _box(
                        numbers,
                        Text('#', style: small.copyWith(color: c.textMuted)),
                      ),
                      heading(name),
                    ],
                  ),
                ),
              ),
              c.neutralBg,
            ),
          ],
        ),
      ),
    );

    // Group headings and records, one list.
    final items = <Object>[
      if (widget.groups case final groups?)
        for (final g in groups) ...[g, if (!_folded.contains(g.key)) ...g.rows]
      else
        ...widget.rows,
    ];
    // Records are numbered as they're shown, past the headings.
    final numberOf = <GridRow, int>{
      for (final (i, r) in widget.rows.indexed) r: i + 1,
    };

    Widget record(GridRow r) => _HoverRow(
      key: ValueKey('grid-row-${r.rec}'),
      onTap: () => widget.onOpen(r),
      builder: (colour) => Container(
        foregroundDecoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.borderSubtle)),
        ),
        child: Stack(
          children: [
            Row(
              children: [
                SizedBox(width: pinnedWidth),
                for (final f in rest)
                  _box(
                    widthOf(f),
                    GridCell(field: f, value: r[f], words: widget.words),
                    right: f.type.isNumber,
                  ),
              ],
            ),
            _pinned(
              SizedBox(
                width: pinnedWidth,
                child: Row(
                  children: [
                    _box(
                      numbers,
                      Text(
                        '${numberOf[r]}',
                        maxLines: 1,
                        style: Dt.tab(small).copyWith(color: c.textMuted),
                      ),
                    ),
                    _box(
                      widthOf(name),
                      r[name] == null
                          ? Text(
                              'No name',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            )
                          : GridCell(
                              field: name,
                              value: r[name],
                              words: widget.words,
                              name: true,
                            ),
                    ),
                  ],
                ),
              ),
              colour,
            ),
          ],
        ),
      ),
    );

    Widget group(GridGroup g) {
      final folded = _folded.contains(g.key);
      return Semantics(
        expanded: !folded,
        button: true,
        child: Material(
          key: ValueKey('grid-group-${g.key}'),
          color: c.neutralBg,
          child: InkWell(
            onTap: () => setState(
              () => folded ? _folded.remove(g.key) : _folded.add(g.key),
            ),
            child: Container(
              foregroundDecoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  _pinned(
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.min(420 * grow, width),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              folded ? Icons.chevron_right : Icons.expand_more,
                              size: 18,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: g.choice != null
                                  ? GridTag(g.choice!)
                                  : Text(
                                      g.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${g.rows.length}',
                              style: Dt.tab(small).copyWith(color: c.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Colors.transparent,
                    edge: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: widget.rows.isEmpty
          ? Center(child: SingleChildScrollView(child: widget.empty))
          : Scrollbar(
              controller: _across,
              thumbVisibility: true,
              notificationPredicate: (n) => n.depth == 0,
              child: SingleChildScrollView(
                key: const ValueKey('grid-across'),
                controller: _across,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  child: Column(
                    children: [
                      header,
                      Expanded(
                        child: ListView.builder(
                          key: const ValueKey('grid-rows'),
                          controller: _down,
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemExtent: scaler.scale(28) + 18,
                          // Clear of the sideways scrollbar.
                          padding: const EdgeInsets.only(bottom: 14),
                          itemCount: items.length,
                          itemBuilder: (context, i) => switch (items[i]) {
                            final GridGroup g => group(g),
                            final GridRow r => record(r),
                            _ => null,
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// A record's row: one colour under the pointer, the name that stays in
/// place included.
class _HoverRow extends StatefulWidget {
  const _HoverRow({super.key, required this.onTap, required this.builder});
  final VoidCallback onTap;
  final Widget Function(Color colour) builder;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final colour = _on
        ? Color.alphaBlend(c.neutralBg.withValues(alpha: .6), c.surface)
        : c.surface;
    return Material(
      color: colour,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (on) => setState(() => _on = on),
        onFocusChange: (on) => setState(() => _on = on),
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        child: widget.builder(colour),
      ),
    );
  }
}
