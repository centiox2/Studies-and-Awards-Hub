import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';

/// The tables as tabs along the top, as in Airtable, with a list of them
/// all at the end once there are several.
class GridTabs extends StatefulWidget {
  const GridTabs({
    super.key,
    required this.tables,
    required this.open,
    required this.onOpen,
  });

  final List<GridTable> tables;
  final GridTable open;
  final ValueChanged<GridTable> onOpen;

  @override
  State<GridTabs> createState() => _GridTabsState();
}

class _GridTabsState extends State<GridTabs> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal(Duration.zero);
  }

  @override
  void didUpdateWidget(GridTabs old) {
    super.didUpdateWidget(old);
    if (old.open.id != widget.open.id) {
      _reveal(const Duration(milliseconds: 200));
    }
  }

  /// Brings the open table's tab into sight.
  void _reveal(Duration duration) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _current.currentContext;
        if (tab == null || !tab.mounted) return;
        Scrollable.ensureVisible(
          tab,
          alignment: .5,
          duration: duration,
          curve: Curves.easeOut,
        );
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final strip = theme.brightness == Brightness.dark
        ? c.accentSoft
        : const Color(0xFFFFF5DD);
    final height = MediaQuery.textScalerOf(context).scale(18) + 16;

    Widget tab(GridTable t) {
      final on = t.id == widget.open.id;
      return Semantics(
        key: on ? _current : null,
        selected: on,
        button: true,
        child: Material(
          key: ValueKey('tables-item-${t.id}'),
          color: on ? c.surface : Colors.transparent,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: on ? null : () => widget.onOpen(t),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 280),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Center(
                widthFactor: 1,
                child: Text(
                  t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    color: on ? c.text : c.textSecondary,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    PopupMenuItem<GridTable> row(GridTable t) => PopupMenuItem(
      key: ValueKey('tables-all-${t.id}'),
      value: t,
      height: Dt.menuRow,
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: t.id == widget.open.id
                ? Icon(Icons.check, size: 16, color: c.accent)
                : null,
          ),
          Expanded(
            child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );

    final groups = <String, List<GridTable>>{};
    for (final t in widget.tables) {
      groups.putIfAbsent(t.group, () => []).add(t);
    }
    return Container(
      key: const ValueKey('tables-tabs'),
      height: height,
      color: strip,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 10),
              child: Row(
                children: [
                  for (final (i, t) in widget.tables.indexed) ...[
                    // A thin line between two that aren't open.
                    if (i > 0)
                      Container(
                        width: 1,
                        height: 14,
                        color:
                            t.id == widget.open.id ||
                                widget.tables[i - 1].id == widget.open.id
                            ? Colors.transparent
                            : c.text.withValues(alpha: .12),
                      ),
                    tab(t),
                  ],
                ],
              ),
            ),
          ),
          if (widget.tables.length > 1)
            PopupMenuButton<GridTable>(
              key: const ValueKey('tables-all'),
              tooltip: 'All tables',
              position: PopupMenuPosition.under,
              constraints: const BoxConstraints(minWidth: 240, maxWidth: 340),
              onSelected: widget.onOpen,
              itemBuilder: (_) => [
                for (final MapEntry(key: name, value: list)
                    in groups.entries) ...[
                  if (name.isNotEmpty)
                    PopupMenuItem(
                      enabled: false,
                      height: 28,
                      child: Text(
                        name,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ),
                  for (final t in list) row(t),
                ],
              ],
              child: SizedBox(
                width: 44,
                height: height,
                child: Icon(
                  Icons.expand_more,
                  size: 20,
                  color: c.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
