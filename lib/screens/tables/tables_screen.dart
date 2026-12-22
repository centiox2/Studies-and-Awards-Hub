import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/profile_service.dart' show staffDirectoryProvider;
import '../../services/table_copy.dart';
import '../../services/table_export.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/table_columns.dart';
import 'grid_cells.dart';
import 'grid_dialogs.dart';
import 'grid_import_dialog.dart';
import 'grid_record.dart';
import 'grid_sheet.dart';

/// Tables: what used to be in Airtable, one sheet per table. A list of the
/// tables beside the open one; on a narrow screen the list comes first.
class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});

  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  static const _openKey = 'tables.open';

  late int? _table = int.tryParse(ref.read(uiPrefProvider).get(_openKey) ?? '');

  /// Narrow screens: the table is open, not the list.
  bool _opened = false;

  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    if (active && !_active) {
      // Tables given (or taken away) since the last look.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(gridTablesProvider.notifier).refresh();
      });
    }
    _active = active;
  }

  void _open(GridTable t) {
    setState(() {
      _table = t.id;
      _opened = true;
    });
    ref.read(uiPrefProvider).set(_openKey, '${t.id}');
  }

  @override
  Widget build(BuildContext context) {
    final tables = [
      for (final t
          in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
        if (!t.archived) t,
    ];
    if (tables.isEmpty) {
      return const EmptyState(
        icon: Icons.table_chart_outlined,
        title: 'No tables yet',
        message: 'Tables you are given show here.',
      );
    }
    final current = tables.where((t) => t.id == _table).firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final pad = clarityHPad(context);
        final phone = box.maxWidth < 600;
        final beside = box.maxWidth >= 900 && tables.length > 1;
        // One table: there's nothing to choose.
        final list = tables.length > 1 && !beside;
        final open = beside || !list || (_opened && current != null);
        final table = current ?? tables.first;
        final page = !open
            ? RefreshIndicator(
                onRefresh: ref.read(gridTablesProvider.notifier).refresh,
                child: ListView(
                  key: const ValueKey('tables-list'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 28),
                  children: _list(tables, null),
                ),
              )
            : _TableView(
                key: ValueKey('table-${table.id}'),
                table: table,
                phone: phone,
                onBack: list ? () => setState(() => _opened = false) : null,
              );
        return PopScope(
          canPop: !(list && open),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _opened = false);
          },
          child: !beside
              ? page
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 228 + pad,
                      child: ListView(
                        key: const ValueKey('tables-list'),
                        padding: EdgeInsets.fromLTRB(pad, 16, 0, 28),
                        children: _list(tables, table.id),
                      ),
                    ),
                    Expanded(child: page),
                  ],
                ),
        );
      },
    );
  }

  /// The tables by group.
  List<Widget> _list(List<GridTable> tables, int? selected) {
    final groups = <String, List<GridTable>>{};
    for (final t in tables) {
      groups.putIfAbsent(t.group, () => []).add(t);
    }
    final theme = Theme.of(context);
    final c = context.clarity;
    return [
      for (final MapEntry(key: name, value: list) in groups.entries) ...[
        if (name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Text(
              name,
              style: theme.textTheme.labelMedium?.copyWith(
                color: c.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        for (final t in list)
          Semantics(
            selected: t.id == selected,
            button: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                key: ValueKey('tables-item-${t.id}'),
                color: t.id == selected ? c.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(Dt.rMd),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _open(t),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: selected == null ? 14 : 9,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.table_chart_outlined,
                          size: 18,
                          color: t.id == selected ? c.accent : c.textMuted,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            t.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: t.id == selected
                                  ? FontWeight.w600
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          NumberFormat.decimalPattern('en').format(t.records),
                          style: Dt.tab(theme.textTheme.bodySmall!)
                              .copyWith(color: c.textMuted),
                        ),
                        if (selected == null)
                          Icon(
                            Icons.chevron_right,
                            size: 20,
                            color: c.textMuted,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ];
  }
}

/// One table: its name, the view, search, filters and sorting, then the
/// records.
class _TableView extends ConsumerStatefulWidget {
  const _TableView({
    super.key,
    required this.table,
    required this.phone,
    this.onBack,
  });

  final GridTable table;
  final bool phone;

  /// To the list of tables (narrow screens).
  final VoidCallback? onBack;

  @override
  ConsumerState<_TableView> createState() => _TableViewState();
}

class _TableViewState extends ConsumerState<_TableView> {
  final _search = TextEditingController();

  /// The saved view open, and how the table is shown now (which may have
  /// changed since the view was saved).
  int? _view;
  GridViewConfig _config = GridViewConfig.standard;

  bool _refreshing = false;
  String? _error;
  bool _active = false;

  /// What [_shown] was worked out from, so typing elsewhere or a rebuild
  /// doesn't sort everything again.
  (GridData, GridViewConfig, String, DateTime, Object?)? _shownFor;
  ({List<GridRow> rows, List<GridGroup>? groups})? _shownNow;

  int get _id => widget.table.id;

  String get _prefKey =>
      'tables.view.$_id.user.${ref.read(currentUserProvider)?.id}';

  @override
  void initState() {
    super.initState();
    try {
      final raw = ref.read(uiPrefProvider).get(_prefKey);
      if (raw != null) {
        final j = (jsonDecode(raw) as Map).cast<String, Object?>();
        _view = (j['view'] as num?)?.toInt();
        _config = GridViewConfig.fromJson(
          (j['config'] as Map).cast<String, Object?>(),
        );
      }
    } catch (_) {
      // Unreadable: the table as it is.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    if (active && !_active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Read before: only what's new.
        if (mounted && ref.read(gridDataProvider(_id)).hasValue) _refresh();
      });
    }
    _active = active;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _show(GridViewConfig config, {int? Function()? view}) {
    setState(() {
      _config = config;
      if (view != null) _view = view();
    });
    ref
        .read(uiPrefProvider)
        .set(_prefKey, jsonEncode({'view': _view, 'config': config.toJson()}));
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(gridDataProvider(_id).notifier).refresh();
      if (!mounted) return;
      setState(() => _error = null);
      if (widget.table.fromAirtable && ref.read(isAdminProvider)) {
        ref.invalidate(gridImportStatusProvider);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  ({List<GridRow> rows, List<GridGroup>? groups}) _shown(
    GridData data,
    GridWords words,
    Object? names,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = (data, _config, _search.text.trim(), today, names);
    if (_shownFor != from) {
      _shownFor = from;
      _shownNow = gridShown(
        data,
        _config,
        search: _search.text,
        words: words,
        today: today,
      );
    }
    return _shownNow!;
  }

  // ---- Views -----------------------------------------------------------------

  Future<void> _saveView(GridData data, {GridSavedView? over}) async {
    var name = over?.name, shared = over?.shared ?? false;
    if (over == null) {
      final asked = await showGridViewName(context, mayShare: data.level >= 3);
      if (asked == null || !mounted) return;
      name = asked.name;
      shared = asked.shared;
    }
    await _change(() async {
      final id = await ref
          .read(gridServiceProvider)
          .saveView(
            _id,
            id: over?.id,
            name: name!,
            shared: shared,
            config: _config,
          );
      if (mounted) _show(_config, view: () => id);
      return 'View “$name” saved';
    });
  }

  Future<void> _renameView(GridData data, GridSavedView v) async {
    final asked = await showGridViewName(
      context,
      name: v.name,
      shared: v.shared,
      mayShare: data.level >= 3,
    );
    if (asked == null || !mounted) return;
    await _change(() async {
      await ref
          .read(gridServiceProvider)
          .saveView(
            _id,
            id: v.id,
            name: asked.name,
            shared: asked.shared,
            config: v.config,
          );
      return 'View changed';
    });
  }

  Future<void> _removeView(GridSavedView v) async {
    final yes = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove “${v.name}”?'),
        content: Text(
          v.shared
              ? 'Everyone who sees this table loses this view. The records '
                    'stay as they are.'
              : 'The records stay as they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('grid-view-remove-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _change(() async {
      await ref.read(gridServiceProvider).deleteView(_id, v.id);
      if (mounted) _show(GridViewConfig.standard, view: () => null);
      return 'View “${v.name}” removed';
    });
  }

  /// Does [run] online, says how it went, and reads the views again.
  Future<void> _change(Future<String> Function() run) async {
    try {
      final done = await run();
      if (!mounted) return;
      _say(done);
      await _refresh();
    } catch (e) {
      if (mounted) _say(describeGridError(e));
    }
  }

  // ---- Copy and download -------------------------------------------------------

  Future<void> _copyRows(
    List<GridField> columns,
    List<GridRow> rows,
    GridWords words,
  ) async {
    // A day as Excel and Sheets read one.
    String cell(GridField f, Object? v) =>
        f.type == GridType.date && v != null ? '$v' : words.text(f, v);
    await copyTable(
      [for (final f in columns) f.name],
      [
        for (final r in rows) [for (final f in columns) cell(f, r[f])],
      ],
    );
    if (mounted) _say(copiedRows(rows.length));
  }

  Future<void> _download(
    GridData data,
    List<GridField> columns,
    List<GridRow> rows,
    GridWords words,
  ) => saveTableAsExcel(
    context,
    ExportTable(
      title: widget.table.name,
      filters: [
        if (_search.text.trim().isNotEmpty) 'Search: ${_search.text.trim()}',
        for (final f in _config.filters)
          if (data.fieldById[f.field] case final field?)
            _describe(field, f, words),
      ],
      headers: [for (final f in columns) f.name],
      rows: [
        for (final r in rows)
          [
            for (final f in columns)
              switch (r[f]) {
                final num n => n,
                final String s when f.type == GridType.date =>
                  DateTime.tryParse(s),
                final v => words.text(f, v),
              },
          ],
      ],
      widths: {
        for (final (i, f) in columns.indexed)
          i: gridColumnWidth(f, name: i == 0) / 7,
      },
    ),
    fileBase: widget.table.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_'),
  );

  /// "Status is any of On hold, Refunded".
  static String _describe(GridField f, GridFilter filter, GridWords words) {
    final v = filter.value;
    final days = filter.op == GridOp.lastDays || filter.op == GridOp.nextDays;
    final value = filter.op.alone
        ? ''
        : days
        ? ' $v days'
        : ' ${f.type.isChoice || f.type.isDate ? words.text(f, v) : '$v'}';
    return '${f.name} ${filter.op.label}$value';
  }

  // ---- The page ----------------------------------------------------------------

  Future<void> _columns(GridData data) async {
    // The chooser goes by name: two columns called the same are told apart.
    final byName = <String, GridField>{};
    for (final f in data.fields) {
      var name = f.name, n = 2;
      while (byName.containsKey(name)) {
        name = '${f.name} (${n++})';
      }
      byName[name] = f;
    }
    final nameOf = {for (final e in byName.entries) e.value.id: e.key};
    final picked = await showColumnChooser(
      context,
      title: 'Columns',
      columns: byName.keys.toList(),
      pinned: byName.keys.first,
      layout: ColumnLayout(
        order: [for (final id in _config.order) ?nameOf[id]],
        hidden: {for (final id in _config.hidden) ?nameOf[id]},
      ),
    );
    if (picked == null || !mounted) return;
    _show(
      _config.copyWith(
        order: [for (final n in picked.order) ?byName[n]?.id],
        hidden: {for (final n in picked.hidden) ?byName[n]?.id},
      ),
    );
  }

  /// A heading: up, then down, then the table's own order.
  void _sortBy(GridField f) {
    final now = _config.sorts.where((s) => s.field == f.id).firstOrNull;
    _show(
      _config.copyWith(
        sorts: [
          if (now == null)
            GridSort(f.id)
          else if (!now.descending)
            GridSort(f.id, descending: true),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(gridDataProvider(_id));
    final data = gridDataShown(async);
    final pad = clarityHPad(context);
    if (data == null || data.fields.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 0),
            child: _title(null),
          ),
          Expanded(
            child: async.hasError
                ? Center(
                    child: SingleChildScrollView(
                      child: EmptyState(
                        icon: Icons.cloud_off_outlined,
                        title: 'Couldn’t open this table',
                        message: describeGridError(async.error!),
                        actionLabel: 'Try again',
                        onAction: () => ref.invalidate(gridDataProvider(_id)),
                      ),
                    ),
                  )
                : data != null
                ? const EmptyState(
                    icon: Icons.table_chart_outlined,
                    title: 'No columns yet',
                  )
                : SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.all(pad),
                    child: const Skeleton(lines: 10),
                  ),
          ),
        ],
      );
    }

    // Names are needed only by a table that has people in it.
    final names = data.fields.any((f) => f.type == GridType.people)
        ? ref.watch(staffDirectoryProvider).value
        : null;
    final words = GridWords(
      people: {for (final p in names ?? const []) p.id: p.fullName},
    );
    final shown = _shown(data, words, names);
    final columns = _config.columns(data.fields);
    void open(GridRow r) =>
        showGridRecord(context, table: _id, rec: r.rec, words: words);
    final narrowed =
        _search.text.trim().isNotEmpty || _config.filters.isNotEmpty;
    final empty = narrowed
        ? PanelEmpty(
            icon: Icons.filter_alt_off_outlined,
            title: 'Nothing matches',
            message: 'No record has all of this. Try fewer words or filters.',
            actions: [
              (
                'Clear search and filters',
                () {
                  _search.clear();
                  _show(_config.copyWith(filters: const []));
                },
              ),
            ],
          )
        : const PanelEmpty(
            icon: Icons.table_rows_outlined,
            title: 'No records yet',
          );
    final top = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _title(data),
        const SizedBox(height: 12),
        _tools(data, words, columns, shown.rows),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Couldn’t refresh: $_error',
              key: const ValueKey('grid-error'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.negativeFg),
            ),
          ),
        const SizedBox(height: 12),
      ],
    );

    if (widget.phone) {
      final cards = <Object>[
        if (shown.groups case final groups?)
          for (final g in groups) ...[g, ...g.rows]
        else
          ...shown.rows,
      ];
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView.builder(
          key: const ValueKey('grid-cards'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(pad, 12, pad, 28),
          itemCount: 1 + math.max(1, cards.length),
          itemBuilder: (context, i) => i == 0
              ? top
              : cards.isEmpty
              ? empty
              : switch (cards[i - 1]) {
                  final GridGroup g => _cardGroup(g),
                  final GridRow r => _Card(
                    key: ValueKey('grid-card-${r.rec}'),
                    row: r,
                    name: words.name(data, r),
                    columns: columns.skip(1).toList(),
                    words: words,
                    onTap: () => open(r),
                  ),
                  _ => null,
                },
        ),
      );
    }

    final sheet = GridSheet(
      // Grouped another way: from the top, nothing folded.
      key: ValueKey('grid-by-${_config.group}'),
      columns: columns,
      rows: shown.rows,
      groups: shown.groups,
      sorts: _config.sorts,
      words: words,
      onSort: _sortBy,
      onOpen: open,
      empty: empty,
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      // The records, whatever they sit in; not the sheet moving sideways.
      notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
      child: LayoutBuilder(
        builder: (context, box) {
          final padding = EdgeInsets.fromLTRB(pad, 16, pad, 24);
          // Too low for the tools and a few records: the page scrolls.
          if (box.maxHeight < MediaQuery.textScalerOf(context).scale(420)) {
            return ListView(
              padding: padding,
              children: [
                top,
                SizedBox(
                  height: math.max(320, box.maxHeight * .85),
                  child: sheet,
                ),
              ],
            );
          }
          return Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                top,
                Expanded(child: sheet),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _cardGroup(GridGroup g) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
    child: Row(
      children: [
        Flexible(
          child: g.choice != null
              ? GridTag(g.choice!)
              : Text(
                  g.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
        ),
        const SizedBox(width: 8),
        Text(
          '${g.rows.length}',
          style: Dt.tab(Theme.of(context).textTheme.bodySmall!)
              .copyWith(color: context.clarity.textMuted),
        ),
      ],
    ),
  );

  /// The table's name, whether it can be changed here, and refreshing it.
  Widget _title(GridData? data) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final airtable = data?.fromAirtable ?? widget.table.fromAirtable;
    final admin = ref.watch(isAdminProvider);
    final status = airtable && admin
        ? (ref.watch(gridImportStatusProvider).value ?? const {})[_id]
        : null;
    final wrong =
        status != null &&
        (status.error != null || (status.differences ?? 0) > 0);
    final Widget? source = !airtable
        ? null
        : admin
        ? Tooltip(
            message: 'How the copy from Airtable is doing',
            child: TextButton.icon(
              key: const ValueKey('grid-import-status'),
              onPressed: () =>
                  showGridImport(context, widget.table, const GridWords()),
              icon: Icon(
                wrong ? Icons.warning_amber_rounded : Icons.sync,
                size: 16,
                color: wrong ? c.warningFg : c.textMuted,
              ),
              label: Text(
                wrong
                    ? 'Check the copy'
                    : status?.copiedAt == null
                    ? 'From Airtable'
                    : 'Copied ${gridWhen(status!.copiedAt!)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: wrong ? c.warningFg : c.textMuted),
              ),
            ),
          )
        : null;
    return Row(
      children: [
        if (widget.onBack != null) ...[
          IconButton(
            key: const ValueKey('tables-back'),
            tooltip: 'All tables',
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back, size: 20),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                widget.table.name,
                key: const ValueKey('grid-title'),
                style: theme.textTheme.titleLarge,
              ),
              if (airtable)
                const Tooltip(
                  message:
                      'Airtable is still in charge: change this table there. '
                      'It is copied here every night.',
                  child: StatusPill('View only'),
                ),
              if (widget.phone) ?source,
            ],
          ),
        ),
        if (!widget.phone) ?source,
        IconButton(
          key: const ValueKey('grid-refresh'),
          tooltip: 'Refresh',
          onPressed: _refreshing || data == null ? null : _refresh,
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh, size: 20),
        ),
      ],
    );
  }

  Widget _tools(
    GridData data,
    GridWords words,
    List<GridField> columns,
    List<GridRow> rows,
  ) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final view = data.views.where((v) => v.id == _view).firstOrNull;
    final changed = _config != (view?.config ?? GridViewConfig.standard);
    final filters = [
      for (final f in _config.filters)
        if (data.fieldById.containsKey(f.field)) f,
    ].length;
    final number = NumberFormat.decimalPattern('en');
    final search = TextField(
      key: const ValueKey('grid-search'),
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Search this table',
        // As high as the buttons beside it.
        contentPadding: const EdgeInsets.symmetric(vertical: 9),
        prefixIcon: const Icon(Icons.search, size: 18),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        suffixIconConstraints: const BoxConstraints(maxHeight: 36),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('grid-search-clear'),
                tooltip: 'Clear',
                onPressed: () => setState(_search.clear),
                icon: const Icon(Icons.close, size: 16),
              ),
      ),
    );
    Widget tool({
      required String key,
      required IconData icon,
      required String label,
      required bool on,
      required VoidCallback onPressed,
    }) => OutlinedButton.icon(
      key: ValueKey(key),
      onPressed: onPressed,
      style: on
          ? OutlinedButton.styleFrom(
              foregroundColor: c.accent,
              backgroundColor: c.accentSoft,
              side: BorderSide(color: c.accent.withValues(alpha: .4)),
            )
          : null,
      icon: Icon(icon, size: 16),
      label: Text(label),
    );
    final arranged = _config.order.isNotEmpty || _config.hidden.isNotEmpty;
    final may = ref.watch(mayDoProvider(ActionRight.exportStudents));
    final tools = <Widget>[
      _viewMenu(data, view, changed),
      tool(
        key: 'grid-filter',
        icon: Icons.filter_list,
        label: filters == 0 ? 'Filter' : 'Filter · $filters',
        on: filters > 0,
        onPressed: () async {
          final next = await showGridFilters(context, data, _config);
          if (next != null && mounted) _show(next);
        },
      ),
      tool(
        key: 'grid-sort',
        icon: Icons.swap_vert,
        label: switch ((_config.sorts.isNotEmpty, _config.group != null)) {
          (false, false) => 'Sort',
          (true, false) => 'Sorted',
          (false, true) => 'Grouped',
          (true, true) => 'Sorted, grouped',
        },
        on: _config.sorts.isNotEmpty || _config.group != null,
        onPressed: () async {
          final next = await showGridSorting(context, data, _config);
          if (next != null && mounted) _show(next);
        },
      ),
      ColumnsButton(
        key: const ValueKey('grid-columns'),
        changed: arranged,
        onPressed: () => _columns(data),
      ),
      if (may && rows.isNotEmpty)
        PhoneMoreMenu(
          key: const ValueKey('grid-more'),
          items: [
            (
              key: const ValueKey('grid-copy'),
              icon: Icons.copy_outlined,
              label: 'Copy these records',
              onTap: () => _copyRows(columns, rows, words),
            ),
            (
              key: const ValueKey('grid-excel'),
              icon: Icons.download_outlined,
              label: 'Download Excel',
              onTap: () => _download(data, columns, rows, words),
            ),
          ],
        ),
    ];
    final count = Text(
      rows.length == data.rows.length
          ? '${number.format(rows.length)} '
                '${rows.length == 1 ? 'record' : 'records'}'
          : '${number.format(rows.length)} of '
                '${number.format(data.rows.length)} records',
      key: const ValueKey('grid-count'),
      style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
    );
    if (widget.phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: tools,
          ),
          const SizedBox(height: 10),
          count,
        ],
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 260, child: search),
        ...tools,
        Padding(padding: const EdgeInsets.only(left: 4), child: count),
      ],
    );
  }

  /// The view open, the others, and saving or removing them.
  Widget _viewMenu(GridData data, GridSavedView? view, bool changed) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final mine = [
      for (final v in data.views)
        if (!v.shared) v,
    ];
    final shared = [
      for (final v in data.views)
        if (v.shared) v,
    ];
    // A shared view is the managers' to change.
    final may = view != null && (!view.shared || data.level >= 3);

    PopupMenuItem<VoidCallback> item(
      String key,
      IconData? icon,
      String label,
      VoidCallback run,
    ) => PopupMenuItem(
      key: ValueKey(key),
      value: run,
      height: Dt.menuRow,
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: icon == null ? null : Icon(icon, size: 16, color: c.text),
          ),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
    PopupMenuItem<VoidCallback> heading(String text) => PopupMenuItem(
      enabled: false,
      height: 28,
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
      ),
    );
    PopupMenuItem<VoidCallback> pick(GridSavedView v) => item(
      'grid-view-${v.id}',
      v.id == view?.id ? Icons.check : null,
      v.name,
      () => _show(v.config, view: () => v.id),
    );

    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('grid-view-menu'),
      tooltip: 'Views of this table',
      position: PopupMenuPosition.under,
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        item(
          'grid-view-all',
          view == null ? Icons.check : null,
          'All records',
          () => _show(GridViewConfig.standard, view: () => null),
        ),
        if (shared.isNotEmpty) ...[
          heading('For everyone'),
          for (final v in shared) pick(v),
        ],
        if (mine.isNotEmpty) ...[
          heading('Mine'),
          for (final v in mine) pick(v),
        ],
        const PopupMenuDivider(),
        if (changed && may)
          item(
            'grid-view-update',
            Icons.save_outlined,
            'Save changes to “${view.name}”',
            () => _saveView(data, over: view),
          ),
        if (changed)
          item(
            'grid-view-undo',
            Icons.undo,
            'Undo the changes',
            () => _show(view?.config ?? GridViewConfig.standard),
          ),
        item(
          'grid-view-new',
          Icons.add,
          'Save as a new view…',
          () => _saveView(data),
        ),
        if (may) ...[
          item(
            'grid-view-rename',
            Icons.edit_outlined,
            'Rename “${view.name}”…',
            () => _renameView(data, view),
          ),
          item(
            'grid-view-remove',
            Icons.delete_outline,
            'Remove “${view.name}”…',
            () => _removeView(view),
          ),
        ],
      ],
      child: Semantics(
        button: true,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(Dt.rSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.table_rows_outlined, size: 16, color: c.textMuted),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  view?.name ?? 'All records',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
              ),
              if (changed) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Changed since it was saved',
                  child: MeaningDot(c.accent),
                ),
              ],
              const SizedBox(width: 4),
              Icon(Icons.expand_more, size: 18, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A record on a phone: its name, its tags, and the first few other things
/// the view shows.
class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.row,
    required this.name,
    required this.columns,
    required this.words,
    required this.onTap,
  });

  final GridRow row;
  final String name;
  final List<GridField> columns;
  final GridWords words;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final tags = [
      for (final f in columns)
        if (f.type.isChoice) ...GridWords.choicesOf(f, row[f] ?? const []),
    ].take(4).toList();
    final others = [
      for (final f in columns)
        if (!f.type.isChoice && row[f] != null) f,
    ].take(3).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ClarityCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final t in tags) GridTag(t)],
                    ),
                  ],
                  for (final f in others)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text.rich(
                        TextSpan(
                          text: '${f.name}  ',
                          style: TextStyle(color: c.textMuted),
                          children: [
                            TextSpan(
                              text: words
                                  .text(f, row[f])
                                  .trim()
                                  .replaceAll(RegExp(r'\s*\n\s*'), ' · '),
                              style: TextStyle(color: c.text),
                            ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}
