import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/favourites_service.dart' show FavouriteKind;
import '../../services/grid_tables.dart';
import '../../state/menu_pages.dart' show starredTableRef;
import '../../widgets/star_button.dart';
import 'grid_editing.dart' show gridTouch, showGridNear;
import 'grid_talk.dart' show GridNewsDot;
import 'grid_find.dart';

/// More tables than this get a box to find one by name.
const gridFindTables = 8;

/// [tables] whose name has [find] in it, by group.
Map<String, List<GridTable>> gridTableGroups(
  List<GridTable> tables,
  String find,
) {
  final words = find.trim().toLowerCase();
  final groups = <String, List<GridTable>>{};
  for (final t in tables) {
    if (t.name.toLowerCase().contains(words)) {
      groups.putIfAbsent(t.group, () => []).add(t);
    }
  }
  return groups;
}

/// The tables as tabs along the top, as in Airtable, with a list of them
/// all at the end once there are several.
class GridTabs extends StatefulWidget {
  const GridTabs({
    super.key,
    required this.tables,
    required this.open,
    required this.onOpen,
    this.onNew,
    this.onDeleted,
  });

  final List<GridTable> tables;
  final GridTable open;
  final ValueChanged<GridTable> onOpen;

  /// Makes a table (null: not theirs to do).
  final VoidCallback? onNew;

  /// Shows the tables that were deleted (null: none, or not theirs to see).
  final VoidCallback? onDeleted;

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

  /// The list of them all, under its button.
  Future<void> _all(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final end = box.localToGlobal(Offset(box.size.width, 0));
    final picked = await showGridNear<Object>(
      context,
      near: Rect.fromLTWH(end.dx - 44, end.dy, 44, box.size.height),
      width: 320,
      height: 560,
      builder: (_) => _AllTables(
        tables: widget.tables,
        open: widget.open,
        onNew: widget.onNew,
        onDeleted: widget.onDeleted,
      ),
    );
    if (!mounted) return;
    switch (picked) {
      case final GridTable t:
        widget.onOpen(t);
      case final VoidCallback run:
        run();
    }
  }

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
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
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
                    GridNewsDot(t.id),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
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
                  if (widget.onNew case final add?)
                    Tooltip(
                      message: 'New table',
                      child: InkWell(
                        key: const ValueKey('tables-new'),
                        onTap: add,
                        child: SizedBox(
                          width: 44,
                          height: height,
                          child: Icon(
                            Icons.add,
                            size: 18,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.tables.length > 1) ...[
            Tooltip(
              message: gridTouch
                  ? 'Search every table'
                  : 'Search every table (Ctrl+Shift+F)',
              child: InkWell(
                key: const ValueKey('tables-search-all'),
                onTap: () => showGridFind(context),
                child: SizedBox(
                  width: 44,
                  height: height,
                  child: Icon(
                    Icons.manage_search,
                    size: 20,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ),
            Tooltip(
              message: 'All tables',
              child: InkWell(
                key: const ValueKey('tables-all'),
                onTap: () => _all(context),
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
            ),
          ],
        ],
      ),
    );
  }
}

/// Every table by group, and a box to find one.
class _AllTables extends StatefulWidget {
  const _AllTables({
    required this.tables,
    required this.open,
    this.onNew,
    this.onDeleted,
  });
  final List<GridTable> tables;
  final GridTable open;
  final VoidCallback? onNew;
  final VoidCallback? onDeleted;

  @override
  State<_AllTables> createState() => _AllTablesState();
}

class _AllTablesState extends State<_AllTables> {
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  void _open(GridTable t) =>
      Navigator.pop(context, t.id == widget.open.id ? null : t);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final groups = gridTableGroups(widget.tables, _find.text);
    return Padding(
      key: const ValueKey('tables-all-list'),
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.tables.length > gridFindTables) ...[
            TextField(
              key: const ValueKey('tables-find'),
              controller: _find,
              autofocus: !gridTouch,
              onChanged: (_) => setState(() {}),
              // Enter opens the first one found.
              onSubmitted: (_) {
                if (groups.values.firstOrNull?.first case final t?) _open(t);
              },
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Find a table',
                prefixIcon: Icon(Icons.search, size: 18),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'No table like that',
                        style: TextStyle(color: c.textMuted),
                      ),
                    ),
                  for (final MapEntry(key: name, value: list)
                      in groups.entries) ...[
                    if (name.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                        child: Text(
                          name,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ),
                    for (final t in list)
                      InkWell(
                        key: ValueKey('tables-all-${t.id}'),
                        borderRadius: BorderRadius.circular(Dt.rSm),
                        onTap: () => _open(t),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: Dt.menuRow,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 26,
                                  child: t.id == widget.open.id
                                      ? Icon(
                                          Icons.check,
                                          size: 16,
                                          color: c.accent,
                                        )
                                      : null,
                                ),
                                Expanded(
                                  child: Text(
                                    t.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                                GridNewsDot(t.id),
                                GridTableStar(t),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          for (final (key, icon, label, run) in [
            ('tables-all-new', Icons.add, 'New table', widget.onNew),
            (
              'tables-all-deleted',
              Icons.restore_from_trash_outlined,
              'Deleted tables',
              widget.onDeleted,
            ),
          ])
            if (run != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: ValueKey(key),
                  onPressed: () => Navigator.pop(context, run),
                  icon: Icon(icon, size: 16),
                  label: Text(label),
                ),
              ),
        ],
      ),
    );
  }
}

/// Keeps [table] in the menu, under Starred.
class GridTableStar extends StatelessWidget {
  const GridTableStar(this.table, {super.key});

  final GridTable table;

  @override
  Widget build(BuildContext context) => StarButton(
    kind: FavouriteKind.page,
    id: starredTableRef(table.id),
    what: '${table.name} (it shows under Starred in the menu)',
  );
}
