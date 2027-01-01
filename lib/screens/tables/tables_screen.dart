import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/favourites_service.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_here.dart';
import '../../services/grid_social.dart';
import '../../services/grid_search.dart';
import '../../services/grid_make.dart';
import '../../services/grid_print.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/grid_words.dart';
import '../../services/table_copy.dart';
import '../../services/table_export.dart';
import '../../state/app_lock.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart' show starredTableRef;
import '../../widgets/app_dialog.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/menu_row.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/star_button.dart' show toggleStar;
import '../../widgets/table_columns.dart';
import '../quick_search/shortcuts_dialog.dart';
import 'grid_access_dialog.dart';
import 'grid_airtable.dart';
import 'grid_board.dart';
import 'grid_calendar.dart';
import 'grid_cells.dart';
import 'grid_contact.dart';
import 'grid_dialogs.dart';
import 'grid_editing.dart';
import 'grid_find.dart';
import 'grid_here.dart';
import 'grid_import_dialog.dart';
import 'grid_move_dialog.dart';
import 'grid_make_dialog.dart';
import 'grid_manage.dart';
import 'grid_mine.dart';
import 'grid_print_dialog.dart';
import 'grid_record.dart';
import 'grid_sheet.dart';
import 'grid_steps.dart';
import 'grid_table_menu.dart';
import 'grid_tabs.dart';
import 'grid_talk.dart';
import 'grid_undo.dart';
import '../inbox/share_things.dart';
import '../../l10n/words.dart';

/// Tables: what used to be in Airtable, one sheet per table, laid out as
/// people know it from there: the tables as tabs along the top, then the
/// view with its buttons, then the sheet. On a phone a list of the tables
/// comes first.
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

  /// Phones: finding a table in the list.
  final _find = TextEditingController();

  /// Phones: the tables left out of the tabs are listed too.
  bool _hiddenToo = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(tableRequestProvider) case final asked?) {
      _table = asked;
      _opened = true;
      _asked();
      Future.microtask(() {
        if (mounted) _note(asked);
      });
    }
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  /// The table asked for is open. After the build: it's only asked once.
  void _asked() => Future.microtask(() {
    if (mounted) ref.read(tableRequestProvider.notifier).set(null);
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    if (active && !_active) {
      // Tables given (or taken away) since the last look.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(gridTablesProvider.notifier).refresh();
        ref.read(gridNewsProvider.notifier).refresh();
        // One being read for the first time is new as it is.
        if (ref.read(gridMakerProvider).hasValue) {
          ref.invalidate(gridMakerProvider);
        }
      });
    }
    // Left before the table came: a record isn't added to it later on.
    if (!active && _active) {
      Future.microtask(() {
        if (mounted && !_active) {
          ref.read(tableAddRequestProvider.notifier).set(null);
        }
      });
    }
    _active = active;
  }

  void _open(GridTable t) => _show(t.id);

  /// Kept under Recently viewed (search, and Home's "Continue").
  void _note(int table) {
    final name = ref
        .read(gridTablesProvider)
        .value
        ?.where((t) => t.id == table)
        .firstOrNull
        ?.name;
    if (name == null) return;
    ref
        .read(recentlyViewedProvider.notifier)
        .note(AppLink(LinkKind.table, '$table'), name, subtitle: 'Table');
  }

  Future<void> _new([GridMakeFrom from = GridMakeFrom.blank]) async {
    final made = await showGridMake(context, from: from);
    if (made == null || !mounted) return;
    _show(made.table);
    gridSay(context, made.said);
  }

  void _show(int table) {
    setState(() {
      _table = table;
      _opened = true;
    });
    ref.read(uiPrefProvider).set(_openKey, '$table');
    _note(table);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(tableRequestProvider, (_, asked) {
      if (asked == null) return;
      _show(asked);
      _asked();
    });
    final all = ref.watch(gridTablesProvider).value ?? const <GridTable>[];
    final tables = [
      for (final t in all)
        if (!t.archived) t,
    ];
    final maker = ref.watch(gridMakerProvider).value ?? const GridMaker();
    final make = maker.make ? _new : null;
    final deleted =
        ref.watch(isAdminProvider) && gridDeletedTables(all, maker).isNotEmpty
        ? () => unawaited(showGridDeletedTables(context))
        : null;
    if (tables.isEmpty) {
      return EmptyState(
        icon: Icons.table_chart_outlined,
        title: 'No tables yet',
        message: 'Tables you are given show here.',
        actionLabel: make == null ? null : 'New table',
        onAction: make,
      );
    }
    final current = tables.where((t) => t.id == _table).firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final pad = clarityHPad(context);
        final phone = box.maxWidth < 600;
        // One table: there's nothing to choose.
        final list = phone && tables.length > 1;
        final open = !list || (_opened && current != null);
        final table =
            current ??
            tables.where((t) => !t.hidden).firstOrNull ??
            tables.first;
        final page = !open
            ? RefreshIndicator(
                onRefresh: ref.read(gridTablesProvider.notifier).refresh,
                child: ListView(
                  key: const ValueKey('tables-list'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 28),
                  children: [
                    ..._list(tables),
                    for (final (key, icon, label, run) in [
                      ('tables-new', Icons.add, 'New table', make),
                      (
                        'tables-all-deleted',
                        Icons.restore_from_trash_outlined,
                        'Deleted tables',
                        deleted,
                      ),
                    ])
                      if (run != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: ValueKey(key),
                            onPressed: run,
                            icon: Icon(icon, size: 18),
                            label: Text(label),
                          ),
                        ),
                  ],
                ),
              )
            : _TableView(
                key: ValueKey('table-${table.id}'),
                table: table,
                phone: phone,
                practice: tables
                    .where((t) => t.practiceOf == table.id)
                    .firstOrNull,
                onOpen: _show,
                onBack: list ? () => setState(() => _opened = false) : null,
              );
        return PopScope(
          // Behind another page, "back" is that one's.
          canPop: !(list && open && _active),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _active) setState(() => _opened = false);
          },
          child: phone
              ? page
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GridTabs(
                      tables: tables,
                      open: table,
                      onOpen: _open,
                      onNew: make,
                      onDeleted: deleted,
                    ),
                    Expanded(child: page),
                  ],
                ),
        );
      },
    );
  }

  /// The tables by group.
  List<Widget> _list(List<GridTable> tables) {
    // Finding one looks through them all.
    final finding = _find.text.trim().isNotEmpty;
    final hidden = [
      for (final t in tables)
        if (t.hidden) t,
    ];
    final groups = gridTableGroups([
      for (final t in tables)
        if (finding || !t.hidden) t,
    ], _find.text);
    final theme = Theme.of(context);
    final c = context.clarity;
    return [
      OutlinedButton.icon(
        key: const ValueKey('tables-search-all'),
        onPressed: () => showGridFind(context),
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
        icon: const Icon(Icons.manage_search, size: 20),
        label: const Text('Search every table'),
      ),
      const SizedBox(height: 10),
      if (tables.length > gridFindTables) ...[
        TextField(
          key: const ValueKey('tables-find'),
          controller: _find,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Find a table',
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _find.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    onPressed: () => setState(_find.clear),
                    icon: const Icon(Icons.close, size: 16),
                  ),
          ),
        ),
        const SizedBox(height: 6),
      ],
      if (groups.isEmpty && finding)
        Padding(
          padding: const EdgeInsets.all(20),
          child: TrText(
            'No table like that',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textMuted),
          ),
        ),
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
        for (final t in list) _listed(t),
      ],
      if (hidden.isNotEmpty && !finding) ...[
        InkWell(
          key: const ValueKey('tables-hidden'),
          borderRadius: BorderRadius.circular(Dt.rMd),
          onTap: () => setState(() => _hiddenToo = !_hiddenToo),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 18,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      hidden.length == 1
                          ? '1 hidden table'
                          : '${hidden.length} hidden tables',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  Icon(
                    _hiddenToo ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: c.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_hiddenToo)
          for (final t in hidden) _listed(t),
      ],
    ];
  }

  /// Phones: one table in the list.
  Widget _listed(GridTable t) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Semantics(
      button: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          key: ValueKey('tables-item-${t.id}'),
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(Dt.rMd),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(t),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.table_chart_outlined,
                    size: 18,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (t.description.isNotEmpty)
                          Text(
                            t.description.replaceAll(RegExp(r'\s+'), ' '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  GridNewsDot(t.id),
                  GridTableStar(t),
                  const SizedBox(width: 8),
                  Text(
                    NumberFormat.decimalPattern('en').format(t.records),
                    style: Dt.tab(theme.textTheme.bodySmall!)
                        .copyWith(color: c.textMuted),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One table: its name, the view, search, filters and sorting, then the
/// records.
class _TableView extends ConsumerStatefulWidget {
  const _TableView({
    super.key,
    required this.table,
    required this.phone,
    required this.onOpen,
    this.practice,
    this.onBack,
  });

  final GridTable table;
  final bool phone;

  /// Opens another table, by its id.
  final ValueChanged<int> onOpen;

  /// The practice copy of this table, if there is one.
  final GridTable? practice;

  /// To the list of tables (narrow screens).
  final VoidCallback? onBack;

  @override
  ConsumerState<_TableView> createState() => _TableViewState();
}

class _TableViewState extends ConsumerState<_TableView> {
  final _search = TextEditingController();
  late final _searchFocus = FocusNode(
    debugLabel: 'grid search',
    onKeyEvent: _searchKey,
  );

  /// How many of the records found were by a hidden column.
  int _foundHidden = 0;

  final _link = GridSheetLink();

  /// Going through what the search found, and the person's own records.
  final _steps = GridStepper();
  final _mineRows = GridMineRows();

  /// Phones: the cards and group headings, as last laid out.
  List<Object> _cards = const [];

  /// Phones: groups folded away, by what they're grouped by and their key.
  final _foldedCards = <String>{};

  /// The saved view open, and how the table is shown now (which may have
  /// changed since the view was saved).
  int? _view;
  GridViewConfig _config = GridViewConfig.standard;

  /// The saved view as it was when this was made from it: tells a change
  /// made here from one someone else saved. [_over]: what was there before
  /// this person saved theirs, until that is read again.
  GridViewConfig? _from;
  GridViewConfig? _over;

  /// Never shown another way on this device: opens on the first view for
  /// everyone, as in Airtable.
  bool _fresh = true;

  /// The search box is open (it stays open on phones).
  bool _searching = false;

  bool _refreshing = false;
  String? _error;
  bool _active = false;

  /// What [_shown] was worked out from, so typing elsewhere or a rebuild
  /// doesn't sort everything again.
  (GridData, GridViewConfig, String, DateTime, GridWords, bool)? _shownFor;
  ({List<GridRow> rows, List<GridGroup>? groups})? _shownNow;

  int get _id => widget.table.id;

  late final _editing = GridEditing(this, ref, _id);

  /// Others change this table too: what they did is brought in now and then.
  Timer? _look;
  static const _lookEvery = Duration(seconds: 20);
  int _looks = 0;

  /// The list of views beside the sheet (as Airtable's), kept open or
  /// closed on this device.
  static const _sideKey = 'tables.views.open';
  late bool _side = ref.read(uiPrefProvider).get(_sideKey) == '1';
  final _findView = TextEditingController();

  /// The sheet stays as it is (scrolled, folded, ticked) wherever it's
  /// put: beside the views, or in a page too low for all of it.
  final _sheetKey = GlobalKey();

  /// Where the tools' panels open.
  final _toolKeys = <String, GlobalKey>{};

  Rect _under(String tool) {
    final box = _toolKeys[tool]?.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
  }

  /// On a computer or tablet a tool changes the records as it's used.
  GridLive? _live(String tool) => widget.phone
      ? null
      : (
          near: _under(tool),
          onChanged: (next) {
            if (mounted) _show(next);
          },
        );

  String get _prefKey =>
      'tables.view.$_id.user.${ref.read(currentUserProvider)?.id}';

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    _life;
    // One that's in Airtable too: this also has the server ask there.
    _look = Timer.periodic(_lookEvery, (_) {
      final app = WidgetsBinding.instance.lifecycleState;
      if (_active &&
          (app == null || app == AppLifecycleState.resumed) &&
          ref.read(gridDataProvider(_id)).hasValue) {
        ref.read(gridDataProvider(_id).notifier).refresh().ignore();
        // And, less often, the tables it links to: a record added there
        // may be linked here already.
        if (++_looks % 6 == 0) _refreshLinked();
      }
    });
    try {
      final raw = ref.read(uiPrefProvider).get(_prefKey);
      if (raw != null) {
        final j = (jsonDecode(raw) as Map).cast<String, Object?>();
        _view = (j['view'] as num?)?.toInt();
        _config = GridViewConfig.fromJson(
          (j['config'] as Map).cast<String, Object?>(),
        );
        if (j['from'] case final Map from) {
          _from = GridViewConfig.fromJson(from.cast<String, Object?>());
        }
        _fresh = false;
      }
    } catch (_) {
      // Unreadable: the table as it is.
    }
  }

  /// Whether the others are told that the person is in the table: while it
  /// can be seen, also beside another window.
  late final _life = AppLifecycleListener(onStateChange: (_) => _tellHere());

  void _tellHere() {
    if (!mounted) return;
    final app = WidgetsBinding.instance.lifecycleState;
    final here = ref.read(gridHereProvider(_id).notifier);
    _here = here;
    here.look(
      _active &&
          (app == null ||
              app == AppLifecycleState.resumed ||
              app == AppLifecycleState.inactive),
    );
  }

  GridHereNotifier? _here;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tellHere());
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
    HardwareKeyboard.instance.removeHandler(_key);
    _look?.cancel();
    _life.dispose();
    _here?.gone();
    _searchFocus.dispose();
    _search.dispose();
    _findView.dispose();
    super.dispose();
  }

  // ---- Keys ------------------------------------------------------------------

  /// Undoing and searching, wherever on the page the last click was.
  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !_active) return false;
    // Under the lock screen: Ctrl+Z there changes nothing here.
    if (ref.read(appLockProvider).locked) return false;
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.f3 &&
        ModalRoute.of(context)?.isCurrent != false) {
      _search.text.trim().isEmpty
          ? _openSearch()
          : _step(keyboard.isShiftPressed ? -1 : 1);
      return true;
    }
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      keyboard.isShiftPressed ? showGridFind(context) : _openSearch();
      return true;
    }
    final typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    if (typing || !(_data?.mayEdit ?? false)) return false;
    final again =
        event.logicalKey == LogicalKeyboardKey.keyY ||
        event.logicalKey == LogicalKeyboardKey.keyZ && keyboard.isShiftPressed;
    if (!again && event.logicalKey != LogicalKeyboardKey.keyZ) return false;
    again ? _editing.redo() : _editing.undo();
    return true;
  }

  GridData? get _data => gridDataShown(ref.read(gridDataProvider(_id)));

  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _searchFocus.requestFocus();
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    });
  }

  void _closeSearch() => setState(() {
    _search.clear();
    _steps.clear();
    _searching = false;
  });

  /// The next cell the search found, or the one before.
  void _step(int by) {
    final to = _steps.go(by);
    if (to == null) return;
    final (rec, field) = to;
    if (!widget.phone) {
      setState(() {});
      return _link.goTo(rec, field);
    }
    bool here(Object x) => x is GridRow && x.rec == rec;
    setState(() {
      // In a group folded away: opened.
      for (final g in _shownNow?.groups ?? const <GridGroup>[]) {
        if (g.rows.any(here)) _foldedCards.remove(_foldKey(g));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = mounted ? _cards.indexWhere(here) : -1;
      // The first in the list is what's over the cards.
      if (at >= 0) gridShowItem(context, const ValueKey('grid-cards'), at + 1);
    });
  }

  /// A record found from elsewhere in the app: shown in the table, and
  /// opened.
  void _openFound(String rec) =>
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || ref.read(gridRecordRequestProvider)?.rec != rec) return;
        ref.read(gridRecordRequestProvider.notifier).set(null);
        if (!(_data?.rowByRec.containsKey(rec) ?? false)) {
          // Added since this table was last read.
          try {
            await ref.read(gridDataProvider(_id).notifier).refresh();
          } catch (e) {
            if (mounted) _say(describeGridError(e));
            return;
          }
          if (!mounted) return;
        }
        final data = _data, row = data?.rowByRec[rec];
        if (data == null || row == null) {
          return _say('That record isn’t in this table any more.');
        }
        if (!widget.phone) _link.goTo(rec, data.fields.first.id);
        unawaited(
          showGridRecord(
            context,
            table: _id,
            rec: rec,
            editing: data.mayEdit ? _editing : null,
            among: _recsNow,
          ),
        );
      });

  KeyEventResult _searchKey(FocusNode node, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (enter && event is! KeyUpEvent && _steps.cells.isNotEmpty) {
      _step(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        _closeSearch();
        // Back to the records.
        WidgetsBinding.instance.addPostFrameCallback((_) => _link.resume());
      case LogicalKeyboardKey.arrowDown:
        _steps.at == null ? _link.start() : _link.resume();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---- Adding, and practice copies ---------------------------------------------

  /// Adds a record, in [group] with that group's value. Its id, or null
  /// when it's opened to fill in: sorted or filtered, it could be anywhere.
  Future<String?> _add(GridData data, GridGroup? group) async {
    final by = data.fieldById[_config.group];
    final cells = <GridField, Object?>{
      if (group != null && by != null && gridCanEdit(by))
        by: group.rows.first[by],
    };
    final rec = await _editing.add(cells);
    if (rec == null || !mounted) return null;
    final anywhere =
        widget.phone ||
        _search.text.trim().isNotEmpty ||
        ref.read(gridMineOnProvider(_id)) ||
        _config.filters.any((f) => f.complete) ||
        _config.sorts.isNotEmpty;
    if (!anywhere) return rec;
    _openRecord(rec, cells);
    return null;
  }

  /// The date column the calendar goes by; null: shown as a sheet (or the
  /// column is gone, or not this person's to see).
  GridField? _calendar(GridData data) =>
      switch (data.fieldById[_config.calendar]) {
        final f? when f.type.isDate => f,
        _ => null,
      };

  /// The choice column the board goes by; null: it isn't shown as one.
  GridField? _board(GridData data) => _calendar(data) != null
      ? null
      : switch (data.fieldById[_config.board]) {
          final f? when f.type == GridType.choice => f,
          _ => null,
        };

  Widget _boardOf(
    GridData data,
    GridField by,
    List<GridRow> rows,
    GridWords words,
    ValueChanged<GridRow> open, {
    Widget? top,
    Widget? empty,
    Widget? footer,
  }) {
    final may = data.mayEdit && gridCanEdit(by);
    void ask(GridRow r, Rect? near) =>
        unawaited(_editing.ask(context, r, by, near: near));
    return GridBoard(
      table: _id,
      data: data,
      rows: rows,
      by: by,
      config: _config,
      words: words,
      phone: widget.phone,
      colorBy: _colorBy(data),
      onConfig: _show,
      onOpen: open,
      onMenu: (r, at) => _cardMenu(
        data,
        r,
        at,
        () => open(r),
        move: may
            ? () => ask(r, widget.phone ? null : at & const Size(1, 1))
            : null,
      ),
      onAdd: data.mayEdit
          ? (id) => _addAndOpen({if (id != null && may) by: id})
          : null,
      onMove: may ? (r, id) => _editing.save(r, {by: id}) : null,
      onAsk: may ? ask : null,
      top: top,
      empty: empty,
      footer: footer,
    );
  }

  /// The choice column records take their colour from, if there is one.
  GridField? _colorBy(GridData data) => switch (data.fieldById[_config.color]) {
    final f? when f.type == GridType.choice => f,
    _ => null,
  };

  Widget _calendarOf(
    GridData data,
    GridField by,
    List<GridRow> rows,
    GridWords words,
    ValueChanged<GridRow> open, {
    Widget? footer,
  }) => GridCalendar(
    data: data,
    rows: rows,
    by: by,
    words: words,
    phone: widget.phone,
    onBy: (f) => _show(_config.copyWith(calendar: () => f.id)),
    onOpen: open,
    onAdd: data.mayEdit && gridCanEdit(by)
        ? (d) => _addAndOpen({by: gridOnDay(by, d)})
        : null,
    onMove: data.mayEdit && gridCanEdit(by)
        ? (r, d) => _editing.save(r, {by: gridMoved(by, r[by], d)})
        : null,
    footer: footer,
  );

  /// [f] dragged to before [before] (null: to the end).
  void _moveColumn(GridData data, GridField f, GridField? before) {
    final order = [
      for (final x in _config.columns(data.fields, withHidden: true))
        if (x.id != f.id) x.id,
    ];
    final at = before == null ? -1 : order.indexOf(before.id);
    if (at < 0) {
      // After the last one that shows, before those hidden behind it.
      final last = _config.columns(data.fields).lastWhere((x) => x.id != f.id);
      order.insert(order.indexOf(last.id) + 1, f.id);
    } else {
      order.insert(at, f.id);
    }
    _show(_config.copyWith(order: order));
  }

  /// "Add a record" was chosen on Home: once, now the table is here.
  void _addAsked(bool editable) => Future.microtask(() {
    if (!mounted || ref.read(tableAddRequestProvider) != _id) return;
    ref.read(tableAddRequestProvider.notifier).set(null);
    if (editable) _addAndOpen();
  });

  Future<void> _addAndOpen([Map<GridField, Object?> cells = const {}]) async {
    final rec = await _editing.add(cells);
    if (rec != null && mounted) _openRecord(rec, cells);
  }

  /// Opens a record just added holding [cells], to fill in; another like it
  /// can be added from there.
  void _openRecord(String rec, Map<GridField, Object?> cells) => showGridRecord(
    context,
    table: _id,
    rec: rec,
    editing: _editing,
    among: _recsNow,
    another: () => _editing.add(cells),
  );

  /// The records as they show now, to go through one after another.
  List<String> _recsNow() => [
    for (final r in _shownNow?.rows ?? const <GridRow>[]) r.rec,
  ];

  bool _busy = false;

  Future<bool> _sure(String title, String text, String yes) async =>
      await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          key: const ValueKey('grid-practice-dialog'),
          title: Text(title),
          content: SizedBox(width: 420, child: Text(text)),
          actions: [
            DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
            FilledButton(
              key: const ValueKey('grid-practice-yes'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  /// A copy to try changes in, or the one there is, started again.
  Future<void> _practice({bool again = false}) async {
    final of = widget.table.practiceOf ?? _id;
    final yes = again
        ? await _sure(
            'Start this practice copy again?',
            'Everything tried in it is lost, and it is filled again with the '
                'records as they are now. The real table isn’t touched.',
            'Start again',
          )
        : await _sure(
            'Make a practice copy?',
            'A copy of “${widget.table.name}” to try adding and changing '
                'records in. Nothing done in it reaches Airtable or the real '
                'table. Only admins see it until you give it to others.',
            'Make a copy',
          );
    if (!yes || !mounted || _busy) return;
    _busy = true;
    try {
      final id = await ref.read(gridServiceProvider).makePractice(of);
      if (!mounted) return;
      await ref.read(gridTablesProvider.notifier).refresh();
      if (!mounted) return;
      if (again) {
        await _refresh();
        if (mounted) _say('Practice copy started again');
      } else {
        widget.onOpen(id);
      }
    } catch (e) {
      if (mounted) _say(describeGridError(e));
    } finally {
      _busy = false;
    }
  }

  Future<void> _rename() async {
    final said = await renameGridTable(context, widget.table);
    if (said != null && mounted) _say(said);
  }

  Future<void> _deleteTable() async {
    final messenger = ScaffoldMessenger.of(context);
    final said = await deleteGridTable(context, ref, widget.table);
    // This page goes with its table.
    if (said != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(said)));
    }
  }

  Future<void> _access() async {
    final saved = await showGridAccess(context, widget.table);
    if (saved && mounted) _say('Access saved');
  }

  Future<void> _removePractice() async {
    final yes = await _sure(
      'Remove this practice copy?',
      'Everything tried in it is lost. The real table isn’t touched.',
      'Remove',
    );
    if (!yes || !mounted || _busy) return;
    _busy = true;
    try {
      await ref.read(gridServiceProvider).removePractice(_id);
      if (!mounted) return;
      _say('Practice copy removed');
      final of = widget.table.practiceOf;
      if (of != null) widget.onOpen(of);
      await ref.read(gridTablesProvider.notifier).refresh();
    } catch (e) {
      if (mounted) _say(describeGridError(e));
    } finally {
      _busy = false;
    }
  }

  void _show(GridViewConfig config, {int? Function()? view}) {
    setState(() {
      _fresh = false;
      _config = config;
      if (view != null) {
        _view = view();
        _from = config;
      }
    });
    ref
        .read(uiPrefProvider)
        .set(
          _prefKey,
          jsonEncode({
            'view': _view,
            'config': config.toJson(),
            'from': ?_from?.toJson(),
          }),
        );
  }

  /// A view opened and not changed here is shown as it's saved now.
  void _follow(GridData data) {
    final saved = data.views.where((v) => v.id == _view).firstOrNull?.config;
    if (saved == null || saved == _over) return;
    _over = null;
    if (_config == saved || _config == _from) _config = _from = saved;
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(gridDataProvider(_id).notifier).refresh();
      if (!mounted) return;
      setState(() => _error = null);
      _refreshLinked();
      if (widget.table.fromAirtable && ref.read(isAdminProvider)) {
        ref.invalidate(gridImportStatusProvider);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// The tables this one links to, for what their records are called now.
  void _refreshLinked() {
    final data = gridDataShown(ref.read(gridDataProvider(_id)));
    if (data == null) return;
    final open = ref.read(gridTablesProvider).value ?? const <GridTable>[];
    for (final to in gridLinkedTables(_id, data, open)) {
      // One being read for the first time is new as it is.
      if (!ref.read(gridDataProvider(to)).isLoading) {
        ref.read(gridDataProvider(to).notifier).refresh().ignore();
      }
    }
  }

  void _say(String text) => gridSay(context, text);

  ({List<GridRow> rows, List<GridGroup>? groups}) _shown(
    GridData data,
    GridWords words,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final mine = ref.watch(gridMineProvider(_id));
    data = _mineRows.of(data, mine);
    final search = _search.text.trim(), phone = widget.phone;
    final from = (data, _config, search, today, words, phone);
    if (_shownFor != from) {
      _shownFor = from;
      _shownNow = gridShown(
        data,
        // The board's own columns are its groups.
        _board(data) == null ? _config : _config.copyWith(group: () => null),
        search: _search.text,
        words: words,
        today: today,
      );
      _foundHidden = gridFoundHidden(
        _shownNow!.rows,
        _config.columns(data.fields),
        gridSearchTerms(_search.text),
        words,
        data: data,
      );
      _steps.found(
        // A calendar and a board have no cells to go through.
        _calendar(data) != null || _board(data) != null
            ? const []
            : gridFoundCells(
                _shownNow!.rows,
                _config.columns(data.fields),
                gridSearchTerms(_search.text),
                words,
                data: data,
                each: phone,
              ),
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
    } else {
      final now = ref
          .read(gridDataProvider(_id))
          .value
          ?.views
          .where((v) => v.id == over.id)
          .firstOrNull;
      if (now != null && _from != null && now.config != _from) {
        final yes = await _sure(
          'Save over a newer “${over.name}”?',
          'Someone saved this view another way since you opened it. Saving '
              'puts yours in its place. To keep both, save yours as a new '
              'view.',
          'Save mine',
        );
        if (!yes || !mounted) return;
      }
      _over = now?.config;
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
      builder: (context) => AppDialog(
        title: Text('Remove “${v.name}”?'),
        content: Text(
          v.shared
              ? 'Everyone who sees this table loses this view. The records '
                    'stay as they are.'
              : 'The records stay as they are.',
        ),
        actions: [
          DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
          FilledButton(
            key: const ValueKey('grid-view-remove-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Remove'),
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
      // One being read since before this may not have it.
      await ref
          .read(gridDataProvider(_id).notifier)
          .refreshAfter()
          .onError((_, _) {});
      if (mounted) await _refresh();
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
      filters: _narrowed(data, words),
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

  /// What the records are narrowed to, in words.
  List<String> _narrowed(GridData data, GridWords words) => [
    if (_search.text.trim().isNotEmpty) 'Search: ${_search.text.trim()}',
    if (ref.read(gridMineProvider(_id)) case final mine?)
      '${mine.whose} is ${ref.read(currentUserProvider)?.fullName ?? 'me'}',
    if (_filtersIn(data, words) case final filters when filters.isNotEmpty)
      if (_config.matchAny && filters.length > 1)
        'Any of these: ${filters.join('; ')}'
      else
        ...filters,
  ];

  /// The filters that are filled in, in words: only those narrow anything.
  List<String> _filtersIn(GridData data, GridWords words) => [
    for (final f in _config.filters)
      if (f.complete)
        if (data.fieldById[f.field] case final field?)
          _describe(field, f, words),
  ];

  /// The view as it is now on paper, or as a PDF. A board goes in the
  /// groups its columns are.
  Future<void> _print(
    GridData data,
    List<GridField> columns,
    List<GridRow> rows,
    GridWords words,
  ) {
    final board = _board(data), colorBy = _colorBy(data);
    final job = gridPrintView(
      table: widget.table.name,
      view:
          data.views.where((v) => v.id == _view).firstOrNull?.name ??
          (board == null ? 'All records' : 'By ${board.name}'),
      about: _narrowed(data, words),
      by: ref.read(currentUserProvider)?.fullName ?? '',
      at: DateTime.now(),
      columns: columns,
      widths: {
        for (final (i, f) in columns.indexed)
          f.id: _config.widths[f.id] ?? gridColumnWidth(f, name: i == 0),
      },
      rows: rows,
      groups: board != null
          ? [
              for (final c in gridBoardColumns(board, rows, hideEmpty: true))
                (label: c.name, choice: c.choice, rows: c.rows),
            ]
          : switch (_calendar(data) == null ? _shownNow?.groups : null) {
              final groups? => [
                for (final g in groups)
                  (label: g.label, choice: g.choice, rows: g.rows),
              ],
              null => null,
            },
      words: words,
      colour: colorBy == null
          ? null
          : (r) => gridRowColor(colorBy, r)?.toARGB32(),
      lines: _config.height.lines,
    );
    return showGridPrint(context, (_) => job);
  }

  /// "Status is any of On hold, Refunded".
  static String _describe(GridField f, GridFilter filter, GridWords words) {
    final v = filter.value;
    final days = filter.op == GridOp.lastDays || filter.op == GridOp.nextDays;
    final value = filter.op.alone
        ? ''
        : days
        ? ' $v days'
        : f.type == GridType.datetime
        // A day is asked for, whatever the column keeps.
        ? ' ${words.text(GridField(id: f.id, name: f.name, type: GridType.date), v)}'
        : ' ${f.type.isChoice || f.type.isDate ? words.text(f, v) : '$v'}';
    return '${f.name} ${filter.op.label}$value';
  }

  // ---- The page ----------------------------------------------------------------

  Future<void> _columns(GridData data) async {
    if (_live('columns') case final live?) {
      await showGridHide(context, data, _config, live: live);
      return;
    }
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
      title: 'Hide fields',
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

  Future<void> _filter(GridData data, {GridField? add}) async {
    final next = await showGridFilters(
      context,
      data,
      _config,
      add: add,
      live: _live('filter'),
    );
    if (next != null && mounted) _show(next);
  }

  /// As wide as what it holds; null: its usual width again.
  void _fit(GridField f, {bool usual = false}) => _show(
    _config.copyWith(
      widths: {
        for (final e in _config.widths.entries)
          if (e.key != f.id) e.key: e.value,
        if (!usual)
          f.id: gridFitWidth(
            context,
            f,
            _shownNow?.rows ?? const [],
            ref.read(gridWordsProvider(_id)),
          ),
      },
    ),
  );

  /// What a column's heading offers, as in Airtable.
  List<PopupMenuEntry<VoidCallback>> _headingMenu(GridData data, GridField f) {
    final c = context.clarity;
    final (up, down) = gridSortWays(f);
    final sort = _config.sorts.where((s) => s.field == f.id).firstOrNull;
    final grouped = _config.group == f.id;
    PopupMenuItem<VoidCallback> item(
      String key,
      IconData icon,
      String label,
      VoidCallback run, {
      bool on = false,
    }) => PopupMenuItem(
      key: ValueKey(key),
      value: run,
      height: Dt.menuRow,
      child: Row(
        children: [
          Icon(icon, size: 16, color: c.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (on) Icon(Icons.check, size: 16, color: c.accent),
        ],
      ),
    );
    void sortBy(bool descending) {
      final on = sort != null && sort.descending == descending;
      _show(
        _config.copyWith(
          // Again: the table's own order.
          sorts: [if (!on) GridSort(f.id, descending: descending)],
        ),
      );
    }

    return [
      item(
        'grid-menu-up',
        Icons.arrow_upward,
        'Sort $up',
        () => sortBy(false),
        on: sort != null && !sort.descending,
      ),
      item(
        'grid-menu-down',
        Icons.arrow_downward,
        'Sort $down',
        () => sortBy(true),
        on: sort?.descending ?? false,
      ),
      const PopupMenuDivider(),
      item(
        'grid-menu-filter',
        Icons.filter_list,
        'Filter by this field',
        () => _filter(data, add: f),
      ),
      if (gridCanGroup(f))
        item(
          'grid-menu-group',
          Icons.splitscreen_outlined,
          grouped ? 'Don’t group by this field' : 'Group by this field',
          () => _show(_config.copyWith(group: () => grouped ? null : f.id)),
        ),
      const PopupMenuDivider(),
      item(
        'grid-menu-fit',
        Icons.width_normal_outlined,
        'Fit to contents',
        () => _fit(f),
      ),
      if (_config.widths.containsKey(f.id))
        item(
          'grid-menu-width',
          Icons.settings_backup_restore,
          'Usual width',
          () => _fit(f, usual: true),
        ),
      // The record's name always shows.
      if (f != data.fields.first) ...[
        item(
          'grid-menu-hide',
          Icons.visibility_off_outlined,
          'Hide field',
          () => _show(_config.copyWith(hidden: {..._config.hidden, f.id})),
        ),
      ],
      if (data.mayManage) ...[
        const PopupMenuDivider(),
        item(
          'grid-menu-edit',
          Icons.edit_outlined,
          'Edit field…',
          () => showGridField(context, _id, field: f),
        ),
        if (f != data.fields.first)
          item(
            'grid-menu-delete',
            Icons.delete_outline,
            'Delete field…',
            () => deleteGridField(context, ref, _id, f),
          ),
      ] else if (data.level >= 3 && f != data.fields.first) ...[
        const PopupMenuDivider(),
        item(
          'grid-menu-edit',
          Icons.lock_outline,
          'Who sees this field…',
          () => showGridField(context, _id, field: f),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(gridDataProvider(_id));
    final data = gridDataShown(async);
    ref.watch(gridOnScreenProvider(_id));
    // Asked for while the page is there; the rows and faces show it.
    ref.listen(gridHereProvider(_id), (_, _) {});
    // For "Mark all as seen" in the menu.
    ref.watch(gridMarksProvider(_id).select((m) => m.changed.isNotEmpty));
    if (_fresh && data != null) {
      final first = data.views.where((v) => v.shared).firstOrNull;
      _view = first?.id;
      _config = first?.config ?? GridViewConfig.standard;
      _from = _config;
    } else if (data != null) {
      _follow(data);
    }
    final pad = clarityHPad(context);
    if (data == null || data.fields.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.phone)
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

    if (ref.watch(gridRecordRequestProvider) case final asked?
        when asked.table == _id) {
      _openFound(asked.rec);
    }
    final words = ref.watch(gridWordsProvider(_id));
    final shown = _shown(data, words);
    final mine = ref.watch(gridMineOnProvider(_id));
    final steps =
        gridSearchTerms(_search.text).isEmpty ||
            _calendar(data) != null ||
            _board(data) != null
        ? null
        : GridSteps(stepper: _steps, onStep: _step);
    final columns = _config.columns(data.fields);
    final editable = data.mayEdit;
    final calendar = _calendar(data);
    if (ref.watch(tableAddRequestProvider) == _id) _addAsked(editable);
    final board = _board(data);
    void open(GridRow r) => showGridRecord(
      context,
      table: _id,
      rec: r.rec,
      editing: editable ? _editing : null,
      among: _recsNow,
    );
    final narrowed =
        _search.text.trim().isNotEmpty || _config.filters.isNotEmpty;
    void all() => ref.read(gridMineOnProvider(_id).notifier).set(false);
    final empty = mine && !narrowed
        ? PanelEmpty(
            icon: Icons.person_outline,
            title: 'No records of yours',
            message:
                'None has you as its ${ref.watch(gridMineProvider(_id))?.whose}.',
            actions: [('Show all records', all)],
          )
        : narrowed
        ? PanelEmpty(
            icon: Icons.filter_alt_off_outlined,
            title: 'Nothing matches',
            message: mine
                ? 'None of your records has all of this. Try fewer words or '
                      'filters, or look at everyone’s.'
                : 'No record has all of this. Try fewer words or filters.',
            actions: [
              (
                'Clear search and filters',
                () {
                  all();
                  _steps.clear();
                  _search.clear();
                  _show(_config.copyWith(filters: const []));
                },
              ),
            ],
          )
        : PanelEmpty(
            icon: Icons.table_rows_outlined,
            title: 'No records yet',
            actions: [if (editable) ('Add a record', _addAndOpen)],
          );
    final error = _error == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Couldn’t refresh: $_error',
              key: const ValueKey('grid-error'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.negativeFg),
            ),
          );

    if (widget.phone) {
      // The ⋯ menu is always the last of them.
      final tools = _tools(data, words, columns, shown.rows, tight: true);
      final more = tools.removeLast();
      // Add is where the thumb is, over the records.
      Widget withAdd(Widget page) => WithPhoneFab(
        page: page,
        fab: editable
            ? PhoneFab(
                key: const ValueKey('grid-add'),
                tooltip: 'Add record',
                onPressed: () => _add(data, null),
              )
            : null,
      );
      final top = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _title(data, more: more),
          const SizedBox(height: 8),
          _searchBox(),
          const SizedBox(height: 8),
          // Its view and tools in one line, sliding sideways.
          PhoneListLine(
            key: const ValueKey('grid-phone-tools'),
            chips: [_viewMenu(data), ...tools],
            trailing: const [],
          ),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [_count(data, shown.rows), ?_source(data)],
          ),
          ?error,
          const SizedBox(height: 8),
        ],
      );
      if (calendar != null) {
        return withAdd(
          RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              key: const ValueKey('grid-cards'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(pad, 4, pad, editable ? 88 : 28),
              children: [
                top,
                _calendarOf(data, calendar, shown.rows, words, open),
              ],
            ),
          ),
        );
      }
      if (board != null) {
        return withAdd(
          RefreshIndicator(
            onRefresh: _refresh,
            child: _boardOf(
              data,
              board,
              shown.rows,
              words,
              open,
              top: top,
              empty:
                  shown.rows.isEmpty &&
                      (narrowed || mine || _config.boardHideEmpty)
                  ? empty
                  : null,
            ),
          ),
        );
      }
      final cards = _cards = <Object>[
        if (shown.groups case final groups?)
          for (final g in groups) ...[
            g,
            if (!_foldedCards.contains(_foldKey(g))) ...g.rows,
          ]
        else
          ...shown.rows,
      ];
      final list = RefreshIndicator(
        onRefresh: _refresh,
        child: ListView.builder(
          key: const ValueKey('grid-cards'),
          physics: const AlwaysScrollableScrollPhysics(),
          // The last card can be moved clear of the round button.
          padding: EdgeInsets.fromLTRB(
            pad,
            4,
            pad,
            editable || steps != null ? 88 : 28,
          ),
          itemCount: 1 + math.max(1, cards.length),
          itemBuilder: (context, i) => i == 0
              ? top
              : cards.isEmpty
              ? empty
              : switch (cards[i - 1]) {
                  final GridGroup g => _cardGroup(g),
                  final GridRow r => _Card(
                    key: ValueKey('grid-card-${r.rec}'),
                    table: _id,
                    row: r,
                    name: words.name(data, r),
                    columns: columns.skip(1).toList(),
                    words: words,
                    color: gridRowColor(_colorBy(data), r),
                    found: _steps.at?.$1 == r.rec,
                    onTap: () => open(r),
                    onHold: (at) => _cardMenu(data, r, at, () => open(r)),
                  ),
                  _ => null,
                },
        ),
      );
      return withAdd(GridStepsOver(steps: steps, child: list));
    }

    final scaler = MediaQuery.textScalerOf(context);
    // [beside]: the views can be shown there. [tight]: few words on the
    // tools, so they stay on one line.
    Widget top({required bool beside, required bool tight}) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 6,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (beside)
                    IconButton(
                      key: const ValueKey('grid-side'),
                      tooltip: _side ? 'Close the views' : 'Show the views',
                      onPressed: () {
                        setState(() => _side = !_side);
                        ref
                            .read(uiPrefProvider)
                            .set(_sideKey, _side ? '1' : '0');
                      },
                      icon: const Icon(Icons.menu, size: 19),
                    ),
                  _viewMenu(data),
                  if (data.fromAirtable) _airtablePill(data.mayEdit),
                  if (widget.table.practiceOf != null) _practicePill,
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ..._tools(data, words, columns, shown.rows, tight: tight),
                  if (_searching || _search.text.isNotEmpty) ...[
                    SizedBox(width: 230, child: _searchBox()),
                    ?steps,
                  ] else
                    IconButton(
                      key: const ValueKey('grid-search-open'),
                      tooltip: gridTouch
                          ? 'Search this table'
                          : 'Search this table (Ctrl+F)',
                      onPressed: _openSearch,
                      icon: const Icon(Icons.search, size: 19),
                    ),
                ],
              ),
            ],
          ),
          ?error,
        ],
      ),
    );
    final footer = LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          if (editable)
            IconButton(
              key: const ValueKey('grid-add'),
              tooltip: 'Add a record',
              onPressed: _addAndOpen,
              icon: const Icon(Icons.add, size: 20),
            ),
          if (editable) _undoButtons(),
          Expanded(child: _count(data, shown.rows)),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .3),
            child: GridHereFaces(
              table: _id,
              words: box.maxWidth >= 700,
              nameOf: _nameOf,
              onGo: _goToPerson,
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .5),
            child: _source(data),
          ),
          _refreshButton(data),
        ],
      ),
    );
    final sheet = KeyedSubtree(
      key: _sheetKey,
      child: calendar != null
          ? _calendarOf(data, calendar, shown.rows, words, open, footer: footer)
          : board != null
          ? _boardOf(
              data,
              board,
              shown.rows,
              words,
              open,
              empty:
                  shown.rows.isEmpty &&
                      (narrowed || mine || _config.boardHideEmpty)
                  ? empty
                  : null,
              footer: footer,
            )
          : GridSheet(
              // Grouped another way: from the top, nothing folded.
              key: ValueKey(
                'grid-by-${_config.group}-${_config.groupDescending}',
              ),
              columns: columns,
              rows: shown.rows,
              groups: shown.groups,
              config: _config,
              words: words,
              headingMenu: (f) => _headingMenu(data, f),
              onWidth: (f, w) =>
                  _show(_config.copyWith(widths: {..._config.widths, f.id: w})),
              onOpen: open,
              editing: editable ? _editing : null,
              onAdd: editable ? (g) => _add(data, g) : null,
              onMove: (f, before) => _moveColumn(data, f, before),
              onSummary: (f, sum) => _show(
                _config.copyWith(
                  summary: {
                    for (final e in _config.summary.entries)
                      if (e.key != f.id) e.key: e.value,
                    f.id: ?sum?.name,
                  },
                ),
              ),
              onCopy: ref.watch(mayDoProvider(ActionRight.exportStudents))
                  ? (rows) => _copyRows(columns, rows, words)
                  : null,
              mayDelete: data.mayDelete,
              inAirtable: data.fromAirtable,
              onShare: mayShareToChat(ref) ? (r) => _share(data, r) : null,
              onAirtable: data.fromAirtable
                  ? (r) => openGridInAirtable(context, ref, _id, r.rec)
                  : null,
              terms: gridSearchTerms(_search.text),
              found: _steps.at,
              link: _link,
              table: _id,
              onFit: _fit,
              onOpenLinked: (f, rec) => showGridRecord(
                context,
                table: f.linkTable!,
                rec: rec,
                editing: _editing.of(f.linkTable!),
              ),
              onAddField: data.mayAddFields
                  ? () => showGridField(context, _id)
                  : null,
              colorBy: _colorBy(data),
              empty: empty,
              footer: footer,
            ),
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      // The records, whatever they sit in; not the sheet moving sideways.
      notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
      child: ColoredBox(
        color: context.clarity.surface,
        child: LayoutBuilder(
          builder: (context, box) {
            final tight = box.maxWidth < scaler.scale(800);
            // Too low for the tools and a few records: the page scrolls.
            if (box.maxHeight < scaler.scale(420)) {
              return ListView(
                children: [
                  top(beside: false, tight: tight),
                  SizedBox(
                    height: math.max(320, box.maxHeight * .85),
                    child: sheet,
                  ),
                ],
              );
            }
            // Beside the sheet only where there's room for both.
            final beside = box.maxWidth >= scaler.scale(860);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                top(beside: beside, tight: tight),
                Expanded(
                  child: beside && _side
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: scaler.scale(236),
                              child: _sideViews(data),
                            ),
                            Expanded(child: sheet),
                          ],
                        )
                      : sheet,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _foldKey(GridGroup g) => '${_config.group}/${g.key}';

  void _foldCards(bool folded) => setState(() {
    _foldedCards.clear();
    if (folded) {
      _foldedCards.addAll([
        for (final g in _shownNow?.groups ?? const <GridGroup>[]) _foldKey(g),
      ]);
    }
  });

  Widget _cardGroup(GridGroup g) {
    final key = _foldKey(g), folded = _foldedCards.contains(key);
    return Semantics(
      button: true,
      expanded: !folded,
      child: InkWell(
        key: ValueKey('grid-card-group-${g.key}'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => setState(
          () => folded ? _foldedCards.remove(key) : _foldedCards.add(key),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 12, 2, 10),
          child: Row(
            children: [
              Icon(
                folded ? Icons.chevron_right : Icons.expand_more,
                size: 20,
                color: context.clarity.textMuted,
              ),
              const SizedBox(width: 4),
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
        ),
      ),
    );
  }

  Future<void> _share(GridData data, GridRow r) => shareToChat(
    context,
    recordCard(
      _id,
      gridTableName(ref, _id),
      r.rec,
      ref.read(gridWordsProvider(_id)).name(data, r),
    ),
  );

  /// What can be done with a record held on a phone, or a card of a board
  /// ([move]: to another of its columns).
  Future<void> _cardMenu(
    GridData data,
    GridRow r,
    Offset at,
    VoidCallback open, {
    VoidCallback? move,
  }) async {
    unawaited(Feedback.forLongPress(context));
    final over = Overlay.of(context).context.findRenderObject()! as RenderBox;
    PopupMenuItem<VoidCallback> item(
      String key,
      IconData icon,
      String label,
      VoidCallback run, {
      bool danger = false,
    }) => PopupMenuItem(
      key: ValueKey('grid-hold-$key'),
      value: run,
      height: Dt.menuRow,
      child: MenuRow(icon, label, danger: danger),
    );
    // The first number, email and link in it.
    final contact = <String, GridAction>{};
    for (final f in data.fields) {
      for (final a in gridActions(f, r[f])) {
        contact.putIfAbsent(a.key, () => a);
      }
    }
    final run = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(
        over.globalToLocal(at) & Size.zero,
        Offset.zero & over.size,
      ),
      items: [
        item('open', Icons.open_in_full, 'Open', open),
        if (data.fromAirtable)
          item(
            'airtable',
            Icons.open_in_new,
            'Open in Airtable',
            () => openGridInAirtable(context, ref, _id, r.rec),
          ),
        if (move != null) item('move', Icons.arrow_forward, 'Move to…', move),
        for (final a in contact.values)
          item(a.key, a.icon, a.label, () => a.run(context)),
        item('copy', Icons.copy_outlined, 'Copy as text', () {
          Clipboard.setData(ClipboardData(text: _editing.recordText(r)));
          _say('Copied');
        }),
        item('link', Icons.link_rounded, 'Copy link', () {
          copyGridLink(_id, r.rec);
          _say(gridLinkCopied);
        }),
        if (mayShareToChat(ref))
          item(
            'share',
            AppIcons.share,
            'Share to a chat',
            () => _share(data, r),
          ),
        if (data.mayEdit)
          item(
            'duplicate',
            Icons.library_add_outlined,
            'Duplicate record',
            () async {
              final rec = await _editing.duplicate(r);
              if (rec != null && mounted) {
                unawaited(
                  showGridRecord(
                    context,
                    table: _id,
                    rec: rec,
                    editing: _editing,
                    among: _recsNow,
                  ),
                );
              }
            },
          ),
        if (data.mayDelete)
          item(
            'delete',
            Icons.delete_outline,
            'Delete record',
            () => _editing.delete(r),
            danger: true,
          )
        else if (data.fromAirtable && data.mayEdit)
          item(
            'delete-there',
            Icons.delete_outline,
            'Delete record…',
            () => _editing.tellDelete(context),
          ),
      ],
    );
    if (mounted) run?.call();
  }

  /// Taking back what was done to the records, and doing it again.
  Widget _undoButtons() {
    final undo = ref.watch(gridUndoProvider(_id));
    return ListenableBuilder(
      listenable: undo,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (key, icon, name, keys, step, run) in [
            ('undo', Icons.undo, 'Undo', 'Ctrl+Z', undo.last, _editing.undo),
            ('redo', Icons.redo, 'Redo', 'Ctrl+Y', undo.next, _editing.redo),
          ])
            IconButton(
              key: ValueKey('grid-$key'),
              tooltip: [
                step == null ? 'Nothing to ${name.toLowerCase()}' : name,
                if (step != null) ': ${step.label}',
                if (!gridTouch) ' ($keys)',
              ].join(),
              visualDensity: VisualDensity.compact,
              onPressed: step == null ? null : run,
              icon: Icon(icon, size: 18),
            ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  static Widget _airtablePill(bool edit) => Tooltip(
    message: edit
        ? 'What you change here is changed in Airtable straight away, and '
              'what is changed there shows here within minutes. Deleting '
              'records, files, options, and renaming or deleting fields, '
              'stay in Airtable.'
        : 'You can look at this table. An admin can let you change it.',
    child: edit
        ? const StatusPill('In Airtable too', tone: PillTone.accent)
        : const StatusPill('View only'),
  );

  static const _practicePill = Tooltip(
    message: 'Try anything here. It never reaches Airtable or the real table.',
    child: StatusPill('Practice copy', tone: PillTone.accent),
  );

  /// Admins: when it was copied from Airtable, and how that is going.
  Widget? _source(GridData? data) {
    final c = context.clarity;
    final airtable = data?.fromAirtable ?? widget.table.fromAirtable;
    if (!ref.watch(isAdminProvider)) return null;
    if (!airtable) return _moved();
    final status = (ref.watch(gridImportStatusProvider).value ?? const {})[_id];
    final wrong =
        status != null &&
        (status.error != null || (status.differences ?? 0) > 0);
    return Tooltip(
      message: 'How the copy from Airtable is doing',
      child: TextButton.icon(
        key: const ValueKey('grid-import-status'),
        onPressed: () => showGridImport(context, widget.table),
        // In line with the name above it.
        style: widget.phone
            ? TextButton.styleFrom(padding: const EdgeInsets.only(right: 8))
            : null,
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
    );
  }

  /// Admins: a table that was moved from Airtable, while what changes in it
  /// is still sent there.
  Widget? _moved() {
    if (widget.table.practiceOf != null) return null;
    final wrong = ref.watch(gridMovesProvider).value?[_id];
    if (wrong == null) return null;
    final c = context.clarity;
    return Tooltip(
      message: 'Changes here are still sent to Airtable',
      child: TextButton.icon(
        key: const ValueKey('grid-move-status'),
        onPressed: () => showGridMove(context, widget.table),
        style: widget.phone
            ? TextButton.styleFrom(padding: const EdgeInsets.only(right: 8))
            : null,
        icon: Icon(
          wrong ? Icons.warning_amber_rounded : Icons.check_rounded,
          size: 16,
          color: wrong ? c.warningFg : c.textMuted,
        ),
        label: Text(
          wrong ? 'Check the move' : 'Moved from Airtable',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: wrong ? c.warningFg : c.textMuted),
        ),
      ),
    );
  }

  String? _nameOf(String rec) {
    final data = _data, row = data?.rowByRec[rec];
    return row == null
        ? null
        : ref.read(gridWordsProvider(_id)).name(data!, row);
  }

  /// Shows the cell someone else is in, or the record when it isn't in this
  /// view.
  void _goToPerson(String rec, int? field) {
    final data = _data;
    if (data == null || !data.rowByRec.containsKey(rec)) return;
    final inSheet =
        !widget.phone &&
        _calendar(data) == null &&
        _board(data) == null &&
        (_shownNow?.rows.any((r) => r.rec == rec) ?? false);
    if (inSheet) return _link.goTo(rec, field ?? data.nameField!.id);
    showGridRecord(context, table: _id, rec: rec, editing: _editing);
  }

  Widget _refreshButton(GridData? data) => IconButton(
    key: const ValueKey('grid-refresh'),
    tooltip: 'Refresh',
    onPressed: _refreshing || data == null ? null : _refresh,
    icon: _refreshing
        ? const LogoLoading()
        : const Icon(Icons.refresh, size: 20),
  );

  /// Phones: the table's name, whether it can be changed here, and
  /// refreshing it.
  /// [more] is the ⋯ menu.
  Widget _title(GridData? data, {Widget? more}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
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
        child: Padding(
          // Level with the buttons beside it.
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                widget.table.name,
                key: const ValueKey('grid-title'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (data?.fromAirtable ?? widget.table.fromAirtable)
                _airtablePill(data?.mayEdit ?? widget.table.level >= 2),
              if (widget.table.practiceOf != null) _practicePill,
            ],
          ),
        ),
      ),
      GridHereFaces(
        table: _id,
        words: false,
        nameOf: _nameOf,
        onGo: _goToPerson,
      ),
      _refreshButton(data),
      ?more,
    ],
  );

  Widget _searchBox() => TextField(
    key: const ValueKey('grid-search'),
    controller: _search,
    focusNode: _searchFocus,
    onChanged: (_) => setState(_steps.clear),
    onSubmitted: (_) => _steps.cells.isEmpty ? _link.start() : _step(1),
    decoration: InputDecoration(
      isDense: true,
      hintText: 'Search this table',
      // As high as the buttons beside it.
      contentPadding: const EdgeInsets.symmetric(vertical: 9),
      prefixIcon: const Icon(Icons.search, size: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 40),
      suffixIconConstraints: const BoxConstraints(maxHeight: 36),
      suffixIcon: _search.text.isEmpty && widget.phone
          ? null
          : IconButton(
              key: const ValueKey('grid-search-clear'),
              tooltip: 'Clear',
              onPressed: _closeSearch,
              icon: const Icon(Icons.close, size: 16),
            ),
    ),
  );

  Widget _count(GridData data, List<GridRow> rows) {
    final number = NumberFormat.decimalPattern('en');
    final hidden =
        _foundHidden == 0 || _calendar(data) != null || _board(data) != null
        ? ''
        : ' · ${number.format(_foundHidden)} found in hidden fields';
    return Text(
      rows.length == data.rows.length
          ? '${number.format(rows.length)} '
                '${rows.length == 1 ? 'record' : 'records'}$hidden'
          : '${number.format(rows.length)} of '
                '${number.format(data.rows.length)} records$hidden',
      key: const ValueKey('grid-count'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: context.clarity.textMuted),
    );
  }

  /// The buttons in Airtable's order and words, each in its colour while
  /// it is doing something.
  List<Widget> _tools(
    GridData data,
    GridWords words,
    List<GridField> columns,
    List<GridRow> rows, {
    bool tight = false,
  }) {
    final c = context.clarity;
    int known(Iterable<int> ids) =>
        ids.toSet().where(data.fieldById.containsKey).length;
    // One by its name, more by how many there are.
    String fields(Iterable<int> ids) {
      final on = [for (final id in ids.toSet()) ?data.fieldById[id]];
      return on.length == 1 ? on.single.name : '${on.length} fields';
    }

    final complete = [
      for (final f in _config.filters)
        if (f.complete) f,
    ];
    final hidden = known(_config.hidden);
    final filters = known([for (final f in complete) f.field]);
    final group = known([?_config.group]);
    final sorts = known([for (final s in _config.sorts) s.field]);

    Widget tool({
      required String key,
      required IconData icon,
      required String label,
      required GridUse? use,
      required VoidCallback onPressed,
      List<String> about = const [],
    }) {
      final button = TextButton.icon(
        key: ValueKey(key),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: use == null ? c.textSecondary : c.text,
          backgroundColor: use == null ? null : gridUseFill(context, use),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          minimumSize: const Size(0, 34),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rSm),
          ),
          textStyle: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w500),
        ),
        icon: Icon(icon, size: 16),
        // A field may have a long name.
        label: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.textScalerOf(context).scale(200),
          ),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
      return KeyedSubtree(
        key: _toolKeys.putIfAbsent(key.substring(5), GlobalKey.new),
        child: about.isEmpty
            ? button
            : Tooltip(message: about.join('\n'), child: button),
      );
    }

    final mine = ref.watch(gridMineProvider(_id));
    final may = ref.watch(mayDoProvider(ActionRight.exportStudents));
    final admin = ref.watch(isAdminProvider);
    final maker = ref.watch(gridMakerProvider).value ?? const GridMaker();
    final practice = widget.practice;
    final undo = ref.watch(gridUndoProvider(_id));
    final grouped = _shownNow?.groups != null && _calendar(data) == null;
    Future<void> back(Future<String?> Function() run, String did) async {
      final what = await run();
      if (what != null && mounted) _say('$did: $what');
    }

    final star = starredTableRef(_id);
    final starred = ref
        .watch(favouriteRefsProvider(FavouriteKind.page))
        .contains(star);
    List<PhoneMenuItem> menu() => [
      if (ref.read(favouritesAvailableProvider))
        (
          key: const ValueKey('grid-star'),
          icon: starred ? Icons.star : Icons.star_border,
          label: starred ? 'Unstar this table' : 'Star this table',
          onTap: () => toggleStar(context, ref, FavouriteKind.page, star),
        ),
      // Without the Share button.
      if (widget.phone || tight)
        ...gridTableActions(context, ref, widget.table, short: true),
      if (widget.phone && widget.onBack != null)
        (
          key: const ValueKey('grid-search-all'),
          icon: Icons.manage_search,
          label: 'Search every table',
          onTap: () => showGridFind(context),
        ),
      // On a phone there are no buttons for it.
      if (widget.phone && data.mayEdit) ...[
        if (undo.last case final last?)
          (
            key: const ValueKey('grid-undo'),
            icon: Icons.undo,
            label: 'Undo: ${last.label}',
            onTap: () => back(_editing.undo, 'Undone'),
          ),
        if (undo.next case final next?)
          (
            key: const ValueKey('grid-redo'),
            icon: Icons.redo,
            label: 'Redo: ${next.label}',
            onTap: () => back(_editing.redo, 'Done again'),
          ),
      ],
      if (grouped) ...[
        (
          key: const ValueKey('grid-fold-groups'),
          icon: Icons.unfold_less,
          label: 'Collapse all groups',
          onTap: () => widget.phone ? _foldCards(true) : _link.foldAll(true),
        ),
        (
          key: const ValueKey('grid-unfold-groups'),
          icon: Icons.unfold_more,
          label: 'Expand all groups',
          onTap: () => widget.phone ? _foldCards(false) : _link.foldAll(false),
        ),
      ],
      if (may && rows.isNotEmpty) ...[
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
        (
          key: const ValueKey('grid-print-view'),
          icon: Icons.print_outlined,
          label: 'Print or save as PDF',
          onTap: () => _print(data, columns, rows, words),
        ),
      ],
      if (ref.read(gridMarksProvider(_id)).changed.isNotEmpty)
        (
          key: const ValueKey('grid-seen-all'),
          icon: Icons.done_all,
          label: 'Mark all as seen',
          onTap: () => ref.read(gridMarksProvider(_id).notifier).seenAll(),
        ),
      if (data.mayDelete)
        (
          key: const ValueKey('grid-deleted'),
          icon: Icons.restore_from_trash_outlined,
          label: 'Recently deleted',
          onTap: () => showGridDeleted(context, data, _editing),
        ),
      if (data.level >= 3)
        (
          key: const ValueKey('grid-fields'),
          icon: Icons.view_column_outlined,
          label: 'Fields',
          onTap: () => showGridFields(context, _id),
        ),
      if (admin || maker.share(_id))
        (
          key: const ValueKey('grid-access'),
          icon: Icons.group_outlined,
          label: 'Who has access',
          onTap: _access,
        ),
      if (maker.change(_id)) ...[
        (
          key: const ValueKey('grid-table-rename'),
          icon: Icons.edit_outlined,
          label: 'Rename the table',
          onTap: _rename,
        ),
        (
          key: const ValueKey('grid-table-delete'),
          icon: Icons.delete_outline,
          label: 'Delete the table',
          onTap: _deleteTable,
        ),
      ],
      if (admin && widget.table.practiceOf != null) ...[
        (
          key: const ValueKey('grid-practice-again'),
          icon: Icons.restart_alt,
          label: 'Start practice again',
          onTap: () => _practice(again: true),
        ),
        (
          key: const ValueKey('grid-practice-remove'),
          icon: Icons.delete_outline,
          label: 'Remove practice copy',
          onTap: _removePractice,
        ),
      ] else if (admin && practice != null)
        (
          key: const ValueKey('grid-practice-open'),
          icon: Icons.edit_note,
          label: 'Open practice copy',
          onTap: () => widget.onOpen(practice.id),
        )
      else if (admin)
        (
          key: const ValueKey('grid-practice'),
          icon: Icons.edit_note,
          label: 'Make a practice copy',
          onTap: _practice,
        ),
      if (!widget.phone && !gridTouch)
        (
          key: const ValueKey('grid-shortcuts'),
          icon: Icons.keyboard_outlined,
          label: 'Keyboard shortcuts',
          onTap: () => showShortcutsDialog(context),
        ),
    ];
    final colorBy = _colorBy(data);
    final choices = [
      for (final f in data.fields)
        if (f.type == GridType.choice) f,
    ];
    // A calendar has no columns, groups or order to choose, and a board no
    // columns or groups.
    final board = _board(data) != null;
    final sheet = _calendar(data) == null && !board;
    return [
      if (sheet)
        tool(
          key: 'grid-columns',
          icon: Icons.visibility_off_outlined,
          label: hidden == 0
              ? 'Hide fields'
              : tight
              ? '$hidden hidden'
              : hidden == 1
              ? '1 hidden field'
              : '$hidden hidden fields',
          use: hidden == 0 ? null : GridUse.hidden,
          onPressed: () => _columns(data),
        ),
      tool(
        key: 'grid-filter',
        icon: Icons.filter_list,
        label: filters == 0
            ? 'Filter'
            : tight
            ? 'Filter · $filters'
            : 'Filtered by ${fields([for (final f in complete) f.field])}',
        use: filters == 0 ? null : GridUse.filtered,
        about: [
          if (complete.length > 1)
            _config.matchAny ? 'Any of these:' : 'All of these:',
          for (final f in complete)
            if (data.fieldById[f.field] case final field?)
              _describe(field, f, words),
        ],
        onPressed: () => _filter(data),
      ),
      tool(
        key: 'grid-mine',
        icon: Icons.person_outline,
        label: tight ? 'Mine' : 'My records',
        use: mine == null ? null : GridUse.filtered,
        about: [
          if (mine == null)
            'Only the records that are yours'
          else ...[
            'Only the records with you as ${mine.whose}.',
            'Just for you, and never saved in a view.',
          ],
        ],
        onPressed: () => toggleGridMine(context, ref, _id),
      ),
      if (sheet)
        tool(
          key: 'grid-group',
          icon: Icons.splitscreen_outlined,
          // Its colour says it's on.
          label: group == 0 || tight
              ? 'Group'
              : 'Grouped by ${fields([?_config.group])}',
          use: group == 0 ? null : GridUse.grouped,
          onPressed: () async {
            final next = await showGridGrouping(
              context,
              data,
              _config,
              live: _live('group'),
            );
            if (next != null && mounted) _show(next);
          },
        ),
      if (sheet || board)
        tool(
          key: 'grid-sort',
          icon: Icons.swap_vert,
          label: sorts == 0
              ? 'Sort'
              : tight
              ? 'Sort · $sorts'
              : 'Sorted by ${fields([for (final s in _config.sorts) s.field])}',
          use: sorts == 0 ? null : GridUse.sorted,
          about: [
            for (final s in _config.sorts)
              if (data.fieldById[s.field] case final f?)
                '${f.name}, ${s.descending ? gridSortWays(f).$2 : gridSortWays(f).$1}',
          ],
          onPressed: () async {
            final next = await showGridSorting(
              context,
              data,
              _config,
              live: _live('sort'),
            );
            if (next != null && mounted) _show(next);
          },
        ),
      if ((sheet || board) && choices.isNotEmpty)
        Builder(
          builder: (context) => tool(
            key: 'grid-color',
            icon: Icons.format_color_fill,
            label: 'Color',
            use: colorBy == null ? null : GridUse.colored,
            onPressed: () => _pickColor(context, choices, colorBy),
          ),
        ),
      if (!widget.phone && sheet)
        PopupMenuButton<GridRowHeight>(
          key: const ValueKey('grid-height'),
          tooltip: 'Row height',
          position: PopupMenuPosition.under,
          icon: const Icon(Icons.format_line_spacing, size: 18),
          onSelected: (h) => _show(_config.copyWith(height: h)),
          itemBuilder: (_) => [
            for (final h in GridRowHeight.values)
              PopupMenuItem(
                key: ValueKey('grid-height-${h.name}'),
                value: h,
                height: Dt.menuRow,
                child: Row(
                  children: [
                    SizedBox(
                      width: 26,
                      child: h == _config.height
                          ? Icon(Icons.check, size: 16, color: c.accent)
                          : null,
                    ),
                    Text(h.label),
                  ],
                ),
              ),
          ],
        ),
      // Where there's little room, the ⋯ menu has all of it.
      if (!widget.phone && !tight)
        Builder(
          builder: (context) => tool(
            key: 'grid-share',
            icon: Icons.open_in_new,
            label: 'Share and sync',
            use: null,
            onPressed: () => showGridMenu(context, [
              (
                key: const ValueKey('grid-share-link'),
                icon: Icons.link_rounded,
                label: 'Copy a link to this table',
                onTap: () => copyGridTableLink(this.context, _id),
              ),
              if (admin || maker.share(_id))
                (
                  key: const ValueKey('grid-share-access'),
                  icon: Icons.group_outlined,
                  label: 'Who has access',
                  onTap: _access,
                ),
              if (may && rows.isNotEmpty) ...[
                (
                  key: const ValueKey('grid-share-excel'),
                  icon: Icons.download_outlined,
                  label: 'Download Excel',
                  onTap: () => _download(data, columns, rows, words),
                ),
                (
                  key: const ValueKey('grid-share-print'),
                  icon: Icons.print_outlined,
                  label: 'Print or save as PDF',
                  onTap: () => _print(data, columns, rows, words),
                ),
              ],
              (
                key: const ValueKey('grid-share-refresh'),
                icon: Icons.refresh,
                label: 'Get the latest changes',
                onTap: _refresh,
              ),
              if (admin && data.fromAirtable)
                (
                  key: const ValueKey('grid-share-airtable'),
                  icon: Icons.sync,
                  label: 'Sync with Airtable',
                  onTap: () => showGridImport(this.context, widget.table),
                ),
            ]),
          ),
        ),
      ListenableBuilder(
        listenable: undo,
        builder: (context, _) => switch (menu()) {
          [] => const SizedBox.shrink(),
          final items => PhoneMoreMenu(
            key: const ValueKey('grid-more'),
            items: items,
          ),
        },
      ),
    ];
  }

  /// Asks which of [choices] gives the records their colour, under the
  /// button [context] is.
  Future<void> _pickColor(
    BuildContext context,
    List<GridField> choices,
    GridField? now,
  ) async {
    final c = context.clarity;
    final box = context.findRenderObject()! as RenderBox;
    final over = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset(0, box.size.height), ancestor: over);
    PopupMenuItem<int> item(int id, String label, bool on) => PopupMenuItem(
      key: ValueKey('grid-color-by-$id'),
      value: id,
      height: Dt.menuRow,
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: on ? Icon(Icons.check, size: 16, color: c.accent) : null,
          ),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
    final picked = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(
        at & Size(box.size.width, 0),
        Offset.zero & over.size,
      ),
      items: [
        item(0, 'No color', now == null),
        const PopupMenuDivider(),
        for (final f in choices) item(f.id, 'Same as ${f.name}', f == now),
      ],
    );
    if (picked == null || !mounted) return;
    _show(_config.copyWith(color: () => picked == 0 ? null : picked));
  }

  static const _gridBlue =
          Color(0xFF166EE1), // style: Airtable's
      _calendarRed =
          Color(0xFFD54402), // style: Airtable's
      _boardGreen = Color(0xFF048A0E); // style: Airtable's

  Widget _viewIcon({bool calendar = false, bool board = false}) => calendar
      ? const Icon(Icons.calendar_month_outlined, size: 17, color: _calendarRed)
      : board
      ? const Icon(Icons.view_kanban_outlined, size: 17, color: _boardGreen)
      : const Icon(Icons.grid_on, size: 16, color: _gridBlue);

  /// The views down the side, as in Airtable.
  Widget _sideViews(GridData data) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final find = _findView.text.trim().toLowerCase();
    final shared = [
      for (final v in data.views)
        if (v.shared) v,
    ];
    final mine = [
      for (final v in data.views)
        if (!v.shared) v,
    ];
    bool has(String name) => name.toLowerCase().contains(find);
    final plain = shared.isEmpty ? 'Grid view' : 'All records';
    final open = data.views.any((v) => v.id == _view) ? _view : null;

    Widget view(int? id, String name, Widget icon, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 1),
          child: Material(
            color: id == open ? c.selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(Dt.rSm),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('grid-side-${id ?? 'all'}'),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 34),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      icon,
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: AppText.cell.fontSize,
                            color: c.text,
                            fontWeight: id == open ? FontWeight.w600 : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 5),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
      ),
    );
    Widget of(GridSavedView v) => view(
      v.id,
      v.name,
      _viewIcon(
        calendar: data.fieldById[v.config.calendar]?.type.isDate ?? false,
        board: data.fieldById[v.config.board]?.type == GridType.choice,
      ),
      () => _show(v.config, view: () => v.id),
    );
    final line = BorderSide(color: c.border);
    return DecoratedBox(
      key: const ValueKey('grid-side-views'),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: line, right: line),
      ),
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('grid-side-new'),
              style: TextButton.styleFrom(foregroundColor: c.text),
              onPressed: () => _saveView(data),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Create new view…'),
            ),
          ),
          const SizedBox(height: 4),
          TextField(
            key: const ValueKey('grid-side-find'),
            controller: _findView,
            onChanged: (_) => setState(() {}),
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: AppText.cell.fontSize,
            ),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Find a view',
              prefixIcon: Icon(Icons.search, size: 17),
            ),
          ),
          const SizedBox(height: 8),
          if (has(plain))
            view(
              null,
              plain,
              _viewIcon(),
              () => _show(GridViewConfig.standard, view: () => null),
            ),
          if (shared.any((v) => has(v.name))) ...[
            heading('For everyone'),
            for (final v in shared)
              if (has(v.name)) of(v),
          ],
          if (mine.any((v) => has(v.name))) ...[
            heading('Mine'),
            for (final v in mine)
              if (has(v.name)) of(v),
          ],
        ],
      ),
    );
  }

  /// The view open, the others, and saving or removing them.
  Widget _viewMenu(GridData data) {
    final view = data.views.where((v) => v.id == _view).firstOrNull;
    final changed = _config != (view?.config ?? GridViewConfig.standard);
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
    // Airtable's own first view is mostly called "Grid view" too.
    final plain = shared.isEmpty ? 'Grid view' : 'All records';
    final calendar = _calendar(data);
    // The first date shown, or else any.
    final date = [
      ..._config.columns(data.fields),
      ...data.fields,
    ].where((f) => f.type.isDate).firstOrNull;
    final board = _board(data);
    final choice = [
      ..._config.columns(data.fields),
      ...data.fields,
    ].where((f) => f.type == GridType.choice).firstOrNull;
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
          plain,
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
        if (calendar != null || board != null)
          item(
            'grid-view-sheet',
            Icons.grid_on,
            'Show as a grid',
            () => _show(
              _config.copyWith(calendar: () => null, board: () => null),
            ),
          ),
        if (calendar == null && date != null)
          item(
            'grid-view-calendar',
            Icons.calendar_month_outlined,
            'Show as a calendar',
            () => _show(
              _config.copyWith(calendar: () => date.id, board: () => null),
            ),
          ),
        if (board == null && choice != null)
          item(
            'grid-view-board',
            Icons.view_kanban_outlined,
            'Show as a board',
            () => _show(
              _config.copyWith(calendar: () => null, board: () => choice.id),
            ),
          ),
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
            () => _show(
              view?.config ?? GridViewConfig.standard,
              view: () => view?.id,
            ),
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
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _viewIcon(calendar: calendar != null, board: board != null),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  view?.name ??
                      (calendar != null
                          ? 'Calendar'
                          : board != null
                          ? 'Board'
                          : plain),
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
    required this.table,
    required this.row,
    required this.name,
    required this.columns,
    required this.words,
    required this.onTap,
    required this.onHold,
    this.color,
    this.found = false,
  });

  final Color? color;
  final int table;

  /// The one being looked at of those a search found.
  final bool found;
  final GridRow row;
  final String name;
  final List<GridField> columns;
  final GridWords words;
  final VoidCallback onTap;

  /// A finger held on it, and where.
  final ValueChanged<Offset> onHold;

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
      child: GridHereCard(
        table: table,
        rec: row.rec,
        radius: Dt.rMd,
        child: GestureDetector(
          onLongPressStart: (d) => onHold(d.globalPosition),
          child: ClarityCard(
            onTap: onTap,
            borderColor: found ? c.accent : null,
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (color case final color?) ...[
                    Container(
                      key: ValueKey('grid-color-${row.rec}'),
                      width: 4,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(Dt.rMark),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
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
                  GridCardMarks(table: table, rec: row.rec),
                  Icon(Icons.chevron_right, size: 20, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
