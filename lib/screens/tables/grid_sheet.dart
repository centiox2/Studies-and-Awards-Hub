import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import 'grid_cells.dart';

/// A table as a sheet, laid out as in Airtable: the record's name stays in
/// place while the other columns scroll sideways, each heading has a menu,
/// the columns sorted, grouped or filtered by are tinted, and the number of
/// records runs along the bottom.
class GridSheet extends StatefulWidget {
  const GridSheet({
    super.key,
    required this.columns,
    required this.rows,
    required this.groups,
    required this.config,
    required this.words,
    required this.headingMenu,
    required this.onWidth,
    required this.onOpen,
    required this.empty,
    required this.footer,
  });

  /// The columns shown, the record's name first.
  final List<GridField> columns;
  final List<GridRow> rows;
  final List<GridGroup>? groups;
  final GridViewConfig config;
  final GridWords words;

  /// What can be done from a column's heading.
  final List<PopupMenuEntry<VoidCallback>> Function(GridField) headingMenu;

  /// A column was made wider or narrower.
  final void Function(GridField, double) onWidth;
  final ValueChanged<GridRow> onOpen;

  /// Shown when there are no [rows].
  final Widget empty;

  /// Along the bottom.
  final Widget footer;

  @override
  State<GridSheet> createState() => _GridSheetState();
}

/// The space between one group and the next.
class _Gap {
  const _Gap();
}

class _GridSheetState extends State<GridSheet> {
  final _across = ScrollController();
  final _down = ScrollController();

  /// Groups folded away.
  final _folded = <String>{};

  /// The column being made wider or narrower, and how wide it is now.
  (int, double)? _dragging;

  static const _numberWidth = 54.0;

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  /// [first] stays at the left edge as the sheet scrolls across, with a
  /// stronger line at its right once others pass under it.
  Widget _pinned(Widget first, Color colour) {
    final c = context.clarity;
    return AnimatedBuilder(
      animation: _across,
      child: first,
      builder: (context, child) {
        final x = _across.hasClients
            ? _across.position.pixels.clamp(0.0, double.infinity)
            : 0.0;
        return Transform.translate(
          offset: Offset(x, 0),
          child: Container(
            color: colour,
            foregroundDecoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: x > 0 ? c.textMuted.withValues(alpha: .5) : c.border,
                  width: x > 0 ? 2 : 1,
                ),
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final dark = theme.brightness == Brightness.dark;
    final scaler = MediaQuery.textScalerOf(context);
    final config = widget.config;
    final name = widget.columns.first;
    final rest = widget.columns.sublist(1);
    // Larger text gets wider columns too, so as much of it still fits.
    final grow = (scaler.scale(13) / 13).clamp(1.0, 1.6);
    // Worked out once: a choice column's looks at all its options.
    final widths = {
      for (final f in widget.columns)
        f.id:
            (_dragging?.$1 == f.id
                ? _dragging!.$2
                : config.widths[f.id] ??
                      gridColumnWidth(f, name: identical(f, name))) *
            grow,
    };
    double widthOf(GridField f) => widths[f.id]!;
    final numbers = _numberWidth * grow;
    final pinnedWidth = numbers + widthOf(name);
    final width = rest.fold<double>(pinnedWidth, (s, f) => s + widthOf(f));
    final small = theme.textTheme.labelSmall!;

    final lines = config.height.lines;
    final touch =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final rowHeight = math.max(
      lines * scaler.scale(18) + (lines == 1 ? 14 : 18),
      // A finger needs more than a pointer.
      touch ? 42.0 : 0.0,
    );
    final groupHeight = scaler.scale(34) + 17;
    const gap = 8.0;

    final groupColour = dark ? c.neutralBg : const Color(0xFFF6F8FC);
    final uses = <int, GridUse>{
      for (final f in config.filters)
        if (f.complete) f.field: GridUse.filtered,
      for (final s in config.sorts) s.field: GridUse.sorted,
      ?config.group: GridUse.grouped,
    };
    final tints = {
      for (final MapEntry(:key, :value) in uses.entries)
        key: gridUseTint(context, value, c.surface),
    };
    final line = BorderSide(color: c.border);
    final down = BoxDecoration(border: Border(right: line));

    Widget cell(GridField f, Widget child, {Color? colour}) {
      final wide = f.type == GridType.checkbox;
      return Container(
        width: widthOf(f),
        height: double.infinity,
        color: colour,
        foregroundDecoration: identical(f, name) ? null : down,
        padding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: lines == 1 ? 0 : 7,
        ),
        alignment: lines == 1
            ? (wide
                  ? Alignment.center
                  : f.type.isNumber
                  ? Alignment.centerRight
                  : Alignment.centerLeft)
            : (wide
                  ? Alignment.topCenter
                  : f.type.isNumber
                  ? Alignment.topRight
                  : Alignment.topLeft),
        child: child,
      );
    }

    Widget heading(GridField f) {
      final sort = config.sorts.where((s) => s.field == f.id).firstOrNull;
      final use = uses[f.id];
      final base = widthOf(f) / grow;
      return SizedBox(
        width: widthOf(f),
        height: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PopupMenuButton<VoidCallback>(
              key: ValueKey('grid-heading-${f.id}'),
              tooltip: f.sensitive ? '${f.name} (managers only)' : f.name,
              position: PopupMenuPosition.under,
              onSelected: (run) => run(),
              itemBuilder: (_) => widget.headingMenu(f),
              child: Ink(
                decoration: BoxDecoration(
                  color: use == null
                      ? null
                      : gridUseTint(
                          context,
                          use,
                          c.surface,
                        ).withValues(alpha: .5),
                  border: identical(f, name) ? null : Border(right: line),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Icon(
                      f.sensitive ? Icons.lock_outline : gridTypeIcon(f.type),
                      size: 15,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(
                          color: c.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                        ),
                      ),
                    ),
                    if (sort != null)
                      Icon(
                        sort.descending
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                        size: 13,
                        color: c.textMuted,
                      ),
                    Icon(Icons.expand_more, size: 15, color: c.textMuted),
                  ],
                ),
              ),
            ),
            // Its right edge makes it wider or narrower.
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 7,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: ValueKey('grid-width-${f.id}'),
                  behavior: HitTestBehavior.opaque,
                  // Fingers scroll the sheet.
                  supportedDevices: const {
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                  },
                  onHorizontalDragStart: (_) =>
                      setState(() => _dragging = (f.id, base)),
                  onHorizontalDragUpdate: (d) => setState(() {
                    final w = (_dragging?.$2 ?? base) + d.delta.dx / grow;
                    _dragging = (f.id, w.clamp(gridMinWidth, gridMaxWidth));
                  }),
                  onHorizontalDragCancel: () =>
                      setState(() => _dragging = null),
                  onHorizontalDragEnd: (_) {
                    final w = _dragging?.$2;
                    setState(() => _dragging = null);
                    if (w != null) widget.onWidth(f, w.roundToDouble());
                  },
                ),
              ),
            ),
          ],
        ),
      );
    }

    final header = Material(
      color: c.surface,
      child: Container(
        height: scaler.scale(32) + 12,
        foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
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
                color: c.surface,
                child: SizedBox(
                  width: pinnedWidth,
                  child: Row(
                    children: [
                      SizedBox(width: numbers),
                      heading(name),
                    ],
                  ),
                ),
              ),
              c.surface,
            ),
          ],
        ),
      ),
    );

    // Group headings and records, one list.
    final items = <Object>[
      if (widget.groups case final groups?)
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) const _Gap(),
          g,
          if (!_folded.contains(g.key)) ...g.rows,
        ]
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
      builder: (over) {
        Color colour(GridField f) {
          final base = tints[f.id] ?? c.surface;
          return over
              ? Color.alphaBlend(c.text.withValues(alpha: .04), base)
              : base;
        }

        final plain = over
            ? Color.alphaBlend(c.text.withValues(alpha: .04), c.surface)
            : c.surface;
        return Container(
          foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
          child: Stack(
            children: [
              Row(
                children: [
                  SizedBox(width: pinnedWidth),
                  for (final f in rest)
                    cell(
                      f,
                      GridCell(
                        field: f,
                        value: r[f],
                        words: widget.words,
                        lines: lines,
                      ),
                      colour: colour(f),
                    ),
                ],
              ),
              _pinned(
                SizedBox(
                  width: pinnedWidth,
                  child: Row(
                    children: [
                      SizedBox(
                        width: numbers,
                        height: double.infinity,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: lines == 1 ? 0 : 8,
                          ),
                          child: Align(
                            alignment: lines == 1
                                ? Alignment.center
                                : Alignment.topCenter,
                            // Under the pointer: it opens.
                            child: over
                                ? Icon(
                                    Icons.open_in_full,
                                    size: 14,
                                    color: c.textMuted,
                                  )
                                : Text(
                                    '${numberOf[r]}',
                                    maxLines: 1,
                                    style: Dt.tab(small)
                                        .copyWith(color: c.textMuted),
                                  ),
                          ),
                        ),
                      ),
                      cell(
                        name,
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
                                lines: lines,
                              ),
                        colour: colour(name),
                      ),
                    ],
                  ),
                ),
                plain,
              ),
            ],
          ),
        );
      },
    );

    final groupedBy = widget.columns
        .where((f) => f.id == config.group)
        .firstOrNull
        ?.name;

    Widget group(GridGroup g) {
      final folded = _folded.contains(g.key);
      return Semantics(
        expanded: !folded,
        button: true,
        child: Material(
          key: ValueKey('grid-group-${g.key}'),
          color: groupColour,
          child: InkWell(
            onTap: () => setState(
              () => folded ? _folded.remove(g.key) : _folded.add(g.key),
            ),
            child: Container(
              foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
              child: Stack(
                children: [
                  Row(
                    children: [
                      SizedBox(width: pinnedWidth),
                      for (final f in rest)
                        Container(
                          width: widthOf(f),
                          foregroundDecoration: down,
                        ),
                    ],
                  ),
                  _pinned(
                    SizedBox(
                      width: pinnedWidth,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Icon(
                              folded ? Icons.chevron_right : Icons.expand_more,
                              size: 18,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (groupedBy != null)
                                    Text(
                                      groupedBy.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: small.copyWith(
                                        color: c.textMuted,
                                        fontSize: 10,
                                        height: 1.2,
                                        letterSpacing: .4,
                                      ),
                                    ),
                                  const SizedBox(height: 2),
                                  Flexible(
                                    child: g.choice != null
                                        ? GridTag(g.choice!)
                                        : Text(
                                            g.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                          ),
                                  ),
                                ],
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
                    groupColour,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: line),
      ),
      child: Column(
        children: [
          Expanded(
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
                                itemExtentBuilder: (i, _) => i >= items.length
                                    ? null
                                    : switch (items[i]) {
                                        GridGroup() => groupHeight,
                                        _Gap() => gap,
                                        _ => rowHeight,
                                      },
                                // Clear of the sideways scrollbar.
                                padding: const EdgeInsets.only(bottom: 14),
                                itemCount: items.length,
                                itemBuilder: (context, i) => switch (items[i]) {
                                  final GridGroup g => group(g),
                                  final GridRow r => record(r),
                                  _ => Container(
                                    decoration: BoxDecoration(
                                      color: groupColour,
                                      border: Border(bottom: line),
                                    ),
                                  ),
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          Container(
            constraints: BoxConstraints(minHeight: scaler.scale(18) + 18),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(border: Border(top: line)),
            child: widget.footer,
          ),
        ],
      ),
    );
  }
}

/// A record's row: shaded under the pointer, the name that stays in place
/// included.
class _HoverRow extends StatefulWidget {
  const _HoverRow({super.key, required this.onTap, required this.builder});
  final VoidCallback onTap;
  final Widget Function(bool over) builder;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => Material(
    color: context.clarity.surface,
    child: InkWell(
      onTap: widget.onTap,
      onHover: (on) => setState(() => _on = on),
      onFocusChange: (on) => setState(() => _on = on),
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      child: widget.builder(_on),
    ),
  );
}
