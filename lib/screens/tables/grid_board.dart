import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart' show clarityHPad;
import '../../widgets/motion.dart';
import 'grid_cells.dart';
import 'grid_editing.dart' show gridTouch, showGridNear;
import 'grid_here.dart' show GridHereCard;
import 'grid_talk.dart' show GridCardMarks;
import '../../l10n/words.dart';

/// A column of a board: the records with one choice, or with none.
class GridBoardColumn {
  const GridBoardColumn(this.choice, this.rows);

  /// Null: nothing chosen.
  final GridChoice? choice;
  final List<GridRow> rows;

  /// The option's id; '' without one.
  String get key => choice?.id ?? '';
  String get name => choice?.name.trim() ?? 'Empty';

  /// Whether a record can be put here: not under an option that was taken
  /// away.
  bool get open => !(choice?.gone ?? false);
}

/// [rows] in the columns of a board by [by]: those without a choice first,
/// as in Airtable, then the options in their order. An option that was
/// taken away only shows while records still have it.
List<GridBoardColumn> gridBoardColumns(
  GridField by,
  List<GridRow> rows, {
  bool hideEmpty = false,
}) {
  final byChoice = <String, List<GridRow>>{'': []};
  for (final id in by.choices.keys) {
    byChoice[id] = [];
  }
  for (final r in rows) {
    final id = '${r[by] ?? ''}';
    // (One that is still being made has its column already.)
    if (by.choice(id) != null) byChoice[id] ??= [];
    (byChoice[id] ?? byChoice['']!).add(r);
  }
  return [
    for (final MapEntry(key: id, value: list) in byChoice.entries)
      if (list.isNotEmpty || !hideEmpty && (id.isEmpty || !by.choice(id)!.gone))
        GridBoardColumn(id.isEmpty ? null : by.choice(id), list),
  ];
}

/// What the cards of a board say under the record's name: what was picked,
/// or else the first few columns the view shows.
List<GridField> gridBoardFields(
  GridData data,
  GridViewConfig config,
  GridField by,
) {
  bool fits(GridField f) => f != data.nameField && f != by;
  final picked = config.boardCards;
  if (picked == null) {
    return config.columns(data.fields).where(fits).take(4).toList();
  }
  return [
    for (final f in config.columns(data.fields, withHidden: true))
      if (picked.contains(f.id) && fits(f)) f,
  ];
}

/// The table's records as cards in a column for each choice. Wide: the
/// columns side by side, and a card is dragged from one to the next. On a
/// [phone]: one column at a time.
class GridBoard extends StatefulWidget {
  const GridBoard({
    super.key,
    required this.table,
    required this.data,
    required this.rows,
    required this.by,
    required this.config,
    required this.words,
    required this.onConfig,
    required this.onOpen,
    required this.onMenu,
    this.colorBy,
    this.onAdd,
    this.onMove,
    this.onAsk,
    this.phone = false,
    this.top,
    this.empty,
    this.footer,
  });

  /// Whose marks (comments, changes) the cards show.
  final int table;
  final GridData data;

  /// The records of the view: searched, filtered and sorted.
  final List<GridRow> rows;

  /// The choice column the board goes by.
  final GridField by;
  final GridViewConfig config;
  final GridWords words;
  final ValueChanged<GridViewConfig> onConfig;
  final ValueChanged<GridRow> onOpen;

  /// What can be done with a record, asked for at a place.
  final void Function(GridRow, Offset) onMenu;
  final GridField? colorBy;

  /// Adds a record under an option (null: without one).
  final ValueChanged<String?>? onAdd;

  /// A record was put under another option (null: none). Null: the person
  /// can't.
  final void Function(GridRow, String?)? onMove;

  /// Asks which column a record goes to, by the card's place.
  final void Function(GridRow, Rect)? onAsk;
  final bool phone;

  /// Above the cards (phones).
  final Widget? top;

  /// Instead of the columns, when nothing is found.
  final Widget? empty;

  /// Along the bottom (wide).
  final Widget? footer;

  @override
  State<GridBoard> createState() => _GridBoardState();
}

class _GridBoardState extends State<GridBoard> {
  static final _number = NumberFormat.decimalPattern('en');
  static const _gap = 10.0, _side = 14.0;

  final _across = ScrollController();
  final _boardKey = GlobalKey();
  final _down = <String, ScrollController>{};

  List<GridBoardColumn>? _columns;

  /// Phones: the column shown.
  String? _picked;

  /// The card being dragged, where the pointer is, and the column it's
  /// over.
  GridRow? _dragged;
  Offset _point = Offset.zero;
  final _over = ValueNotifier<String?>(null);
  Timer? _edges;
  double _width = 280;

  @override
  void didUpdateWidget(GridBoard old) {
    super.didUpdateWidget(old);
    if (old.rows != widget.rows ||
        old.by != widget.by ||
        old.config.boardHideEmpty != widget.config.boardHideEmpty) {
      _columns = null;
    }
  }

  @override
  void dispose() {
    _edges?.cancel();
    _across.dispose();
    for (final c in _down.values) {
      c.dispose();
    }
    _over.dispose();
    super.dispose();
  }

  List<GridBoardColumn> get _shown => _columns ??= gridBoardColumns(
    widget.by,
    widget.rows,
    hideEmpty: widget.config.boardHideEmpty,
  );

  // ---- Dragging ----------------------------------------------------------------

  void _start(GridRow r, Offset at) {
    _dragged = r;
    _point = at;
    // Near an edge it goes on by itself, also with the pointer still.
    _edges?.cancel();
    _edges = Timer.periodic(const Duration(milliseconds: 16), (_) => _roll());
  }

  /// The column under the pointer. Worked out here: the cards may move
  /// under it while it is still, and the card it began at may be gone.
  GridBoardColumn? _under() {
    final box = _boardKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final at = box.globalToLocal(_point);
    if (!(Offset.zero & box.size).contains(at)) return null;
    final x = at.dx + (_across.hasClients ? _across.offset : 0) - _side;
    // The gap beside a column, and the board's edge, count as that column.
    final i = x < 0 ? 0 : (x / (_width + _gap)).floor();
    if (i < _shown.length) return _shown[i];
    return x < _shown.length * (_width + _gap) + _side
        ? _shown.lastOrNull
        : null;
  }

  void _aim() {
    final column = _under();
    // One with an option nobody knows is under Empty already.
    final now = '${_dragged?[widget.by] ?? ''}';
    final from = widget.by.choice(now) != null ? now : '';
    _over.value = column == null || !column.open || column.key == from
        ? null
        : column.key;
  }

  void _roll() {
    final box = _boardKey.currentContext?.findRenderObject();
    if (_dragged == null || box is! RenderBox || !box.hasSize) return;
    final at = box.globalToLocal(_point);
    const near = 56.0;
    // Faster the closer to the edge.
    double pull(double at, double size) => at < near
        ? -((near - at) / near).clamp(0, 1) * 16
        : at > size - near
        ? ((at - size + near) / near).clamp(0, 1) * 16
        : 0;
    void move(ScrollController c, double by) {
      if (by == 0 || !c.hasClients) return;
      final p = c.position;
      final to = (p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (to != p.pixels) c.jumpTo(to);
    }

    move(_across, pull(at.dx, box.size.width));
    if (_under() case final column?) {
      if (_down[column.key] case final c?) {
        move(c, pull(at.dy, box.size.height));
      }
    }
    _aim();
  }

  void _stop() {
    _edges?.cancel();
    _edges = null;
    // Letting go is told to the board just after this.
    scheduleMicrotask(() {
      _dragged = null;
      if (mounted) _over.value = null;
    });
  }

  void _drop(GridRow r) {
    final to = _over.value;
    if (to != null) widget.onMove?.call(r, to.isEmpty ? null : to);
  }

  // ---- The bar -----------------------------------------------------------------

  Future<void> _pickFields(BuildContext button) async {
    final data = widget.data;
    final now = {
      for (final f in gridBoardFields(data, widget.config, widget.by)) f.id,
    };
    final all = [
      for (final f in widget.config.columns(data.fields, withHidden: true))
        if (f != data.nameField && f != widget.by) f,
    ];
    Widget list(BuildContext context, StateSetter set) => ListView.builder(
      key: const ValueKey('grid-board-fields-list'),
      shrinkWrap: true,
      itemCount: all.length,
      itemBuilder: (context, i) {
        final f = all[i];
        return CheckboxListTile(
          key: ValueKey('grid-board-field-${f.id}'),
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          value: now.contains(f.id),
          onChanged: (on) {
            set(() => on! ? now.add(f.id) : now.remove(f.id));
            if (mounted) {
              widget.onConfig(
                widget.config.copyWith(
                  boardCards: [
                    for (final f in all)
                      if (now.contains(f.id)) f.id,
                  ],
                ),
              );
            }
          },
          title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
      },
    );
    if (widget.phone) {
      await showAppDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: const Text('Fields on cards'),
          contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          content: SizedBox(width: 380, child: StatefulBuilder(builder: list)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const TrText('Done'),
            ),
          ],
        ),
      );
      return;
    }
    final box = button.findRenderObject()! as RenderBox;
    await showGridNear<void>(
      context,
      near: box.localToGlobal(Offset.zero) & box.size,
      builder: (_) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: StatefulBuilder(builder: list),
      ),
    );
  }

  Widget _bar() {
    final theme = Theme.of(context);
    final c = context.clarity;
    final choices = [
      for (final f in widget.data.fields)
        if (f.type == GridType.choice) f,
    ];
    final style = TextButton.styleFrom(
      foregroundColor: c.textSecondary,
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
    );
    final hide = widget.config.boardHideEmpty;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (choices.length > 1)
          SizedBox(
            width: 220,
            child: AppSelect<int>(
              key: const ValueKey('grid-board-by'),
              value: widget.by.id,
              isExpanded: true,
              isDense: true,
              menuMaxHeight: 420,
              items: [
                for (final f in choices)
                  DropdownMenuItem(
                    value: f.id,
                    child: Text(f.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) {
                if (id != null) {
                  widget.onConfig(widget.config.copyWith(board: () => id));
                }
              },
            ),
          )
        else
          Text(
            'By ${widget.by.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        Builder(
          builder: (button) => TextButton.icon(
            key: const ValueKey('grid-board-fields'),
            style: style,
            onPressed: () => _pickFields(button),
            icon: const Icon(Icons.list_alt, size: 16),
            label: const Text('Fields on cards'),
          ),
        ),
        TextButton.icon(
          key: const ValueKey('grid-board-hide'),
          style: style,
          onPressed: () =>
              widget.onConfig(widget.config.copyWith(boardHideEmpty: !hide)),
          icon: Icon(
            hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            size: 16,
          ),
          label: Text(hide ? 'Show empty columns' : 'Hide empty columns'),
        ),
      ],
    );
  }

  // ---- Columns -----------------------------------------------------------------

  Widget _name(GridBoardColumn column) => column.choice != null
      ? GridTag(column.choice!)
      : Text(
          'Empty',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: context.clarity.textSecondary),
        );

  Widget _heading(GridBoardColumn column) {
    final add = widget.onAdd;
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(child: _name(column)),
              const SizedBox(width: 8),
              Text(
                _number.format(column.rows.length),
                key: ValueKey('grid-board-count-${column.key}'),
                style: Dt.tab(Theme.of(context).textTheme.bodySmall!)
                    .copyWith(color: context.clarity.textMuted),
              ),
            ],
          ),
        ),
        if (add != null && column.open)
          IconButton(
            key: ValueKey('grid-board-add-${column.key}'),
            tooltip: column.choice == null
                ? 'Add a record'
                : 'Add a record in ${column.name}',
            visualDensity: gridTouch ? null : VisualDensity.compact,
            onPressed: () => add(column.choice?.id),
            icon: const Icon(Icons.add, size: 18),
          ),
      ],
    );
  }

  Widget _card(GridRow r, List<GridField> fields, {bool lifted = false}) =>
      _hereOn(
        r,
        lifted,
        _BoardCard(
          key: lifted ? null : ValueKey('grid-board-card-${r.rec}'),
          table: widget.table,
          row: r,
          name: widget.words.name(widget.data, r),
          fields: fields,
          words: widget.words,
          color: gridRowColor(widget.colorBy, r),
          lifted: lifted,
          onOpen: () => widget.onOpen(r),
          onMenu: (at) => widget.onMenu(r, at),
          hold: widget.phone,
          onAsk: widget.onAsk == null ? null : (at) => widget.onAsk!(r, at),
        ),
      );

  /// [card], framed while someone else is in [r].
  Widget _hereOn(GridRow r, bool lifted, Widget card) => lifted
      ? card
      : GridHereCard(
          table: widget.table,
          rec: r.rec,
          radius: Dt.rSm,
          margin: const EdgeInsets.only(bottom: 8),
          child: card,
        );

  Widget _draggable(GridRow r, List<GridField> fields) {
    final card = _card(r, fields);
    if (widget.onMove == null) return card;
    final feedback = LiftedDrag(
      width: _width - 16,
      child: Material(
        type: MaterialType.transparency,
        child: _card(r, fields, lifted: true),
      ),
    );
    final behind = Opacity(opacity: .35, child: card);
    void start() => _start(r, _point);
    return gridTouch
        ? LongPressDraggable<GridRow>(
            data: r,
            maxSimultaneousDrags: 1,
            onDragStarted: start,
            feedback: feedback,
            childWhenDragging: behind,
            child: card,
          )
        : Draggable<GridRow>(
            data: r,
            maxSimultaneousDrags: 1,
            onDragStarted: start,
            feedback: feedback,
            childWhenDragging: behind,
            child: card,
          );
  }

  Widget _column(GridBoardColumn column, List<GridField> fields) {
    final c = context.clarity;
    final scroll = _down.putIfAbsent(column.key, ScrollController.new);
    return ValueListenableBuilder(
      valueListenable: _over,
      builder: (context, over, child) => AnimatedContainer(
        key: ValueKey('grid-board-${column.key}'),
        duration: Motion.of(context, Motion.fast),
        width: _width,
        margin: const EdgeInsets.only(right: _gap),
        decoration: BoxDecoration(
          color: over == column.key ? c.selectedBg : c.chrome,
          borderRadius: BorderRadius.circular(Dt.rMd),
          border: Border.all(
            color: over == column.key ? c.accent : c.borderSubtle,
          ),
        ),
        child: child,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: _heading(column),
            ),
          ),
          Expanded(
            child: ListView.builder(
              key: ValueKey('grid-board-list-${column.key}'),
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              itemCount: column.rows.length,
              itemBuilder: (context, i) => _draggable(column.rows[i], fields),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fields = gridBoardFields(widget.data, widget.config, widget.by);
    return widget.phone ? _small(fields) : _wide(fields);
  }

  Widget _wide(List<GridField> fields) {
    final line = BorderSide(color: context.clarity.borderSubtle);
    final columns = _shown;
    return Column(
      key: const ValueKey('grid-board'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(_side, 0, _side, 10),
          child: _bar(),
        ),
        Expanded(
          child: widget.empty != null
              ? SingleChildScrollView(child: widget.empty)
              : LayoutBuilder(
                  builder: (context, box) {
                    _width = math.min(
                      MediaQuery.textScalerOf(context).scale(280),
                      box.maxWidth * .85,
                    );
                    return Listener(
                      key: _boardKey,
                      onPointerDown: (e) => _point = e.position,
                      onPointerMove: (e) {
                        _point = e.position;
                        if (_dragged != null) _aim();
                      },
                      onPointerUp: (e) {
                        if (_dragged == null) return;
                        _point = e.position;
                        _aim();
                        _stop();
                      },
                      onPointerCancel: (_) {
                        if (_dragged != null) _stop();
                      },
                      child: DragTarget<GridRow>(
                        onAcceptWithDetails: (d) => _drop(d.data),
                        builder: (context, _, _) => Scrollbar(
                          controller: _across,
                          child: ListView.builder(
                            key: const ValueKey('grid-board-across'),
                            controller: _across,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(
                              _side,
                              0,
                              _side - _gap,
                              10,
                            ),
                            itemExtent: _width + _gap,
                            itemCount: columns.length,
                            itemBuilder: (context, i) =>
                                _column(columns[i], fields),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (widget.footer != null)
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(border: Border(top: line)),
            child: widget.footer,
          ),
      ],
    );
  }

  // ---- Phones ------------------------------------------------------------------

  Widget _small(List<GridField> fields) {
    final c = context.clarity;
    final columns = _shown;
    final pad = clarityHPad(context);
    // The first with something in it, until one is picked.
    final column =
        columns.where((x) => x.key == _picked).firstOrNull ??
        columns.where((x) => x.rows.isNotEmpty).firstOrNull ??
        columns.firstOrNull;
    final rows = widget.empty == null && column != null
        ? column.rows
        : const <GridRow>[];
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?widget.top,
        _bar(),
        const SizedBox(height: 10),
        if (widget.empty != null)
          widget.empty!
        else if (column != null) ...[
          SingleChildScrollView(
            key: const ValueKey('grid-board-chips'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final x in columns)
                  Semantics(
                    button: true,
                    selected: x == column,
                    child: InkWell(
                      key: ValueKey('grid-board-chip-${x.key}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => setState(() => _picked = x.key),
                      child: Container(
                        constraints: const BoxConstraints(
                          minHeight: 48,
                          maxWidth: 240,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              width: 2,
                              color: x == column ? c.accent : c.borderSubtle,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: _name(x)),
                            const SizedBox(width: 6),
                            Text(
                              _number.format(x.rows.length),
                              style: Dt.tab(
                                Theme.of(context).textTheme.bodySmall!,
                              ).copyWith(color: c.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (widget.onAdd != null && column.open)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('grid-board-add-${column.key}'),
                onPressed: () => widget.onAdd!(column.choice?.id),
                icon: const Icon(Icons.add, size: 18),
                label: Text(
                  column.choice == null ? 'Add here' : 'Add in ${column.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          const SizedBox(height: 4),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No records here.',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: c.textMuted),
              ),
            ),
        ],
      ],
    );
    return ListView.builder(
      key: const ValueKey('grid-cards'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(pad, 4, pad, 88),
      itemCount: rows.length + 1,
      itemBuilder: (context, i) => i == 0 ? head : _card(rows[i - 1], fields),
    );
  }
}

/// A record on a board: its name and a few things about it.
class _BoardCard extends StatefulWidget {
  const _BoardCard({
    super.key,
    required this.table,
    required this.row,
    required this.name,
    required this.fields,
    required this.words,
    required this.onOpen,
    required this.onMenu,
    this.onAsk,
    this.color,
    this.lifted = false,
    this.hold = false,
  });

  final int table;
  final GridRow row;
  final String name;
  final List<GridField> fields;
  final GridWords words;
  final Color? color;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;

  /// Asks which column it goes to, given its place.
  final ValueChanged<Rect>? onAsk;

  /// Being dragged.
  final bool lifted;

  /// A finger held on it opens its menu (where it isn't dragged).
  final bool hold;

  @override
  State<_BoardCard> createState() => _BoardCardState();
}

class _BoardCardState extends State<_BoardCard> {
  bool _hover = false, _focused = false;

  Rect get _place {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final row = widget.row;
    final small = theme.textTheme.bodySmall!;
    final card = Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rSm),
        border: Border.all(
          color: _focused
              ? c.accent
              : _hover || widget.lifted
              ? c.borderStrong
              : c.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onOpen,
          onHover: (on) => setState(() => _hover = on),
          onFocusChange: (on) => setState(() => _focused = on),
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.color case final color?)
                  Container(
                    key: ValueKey('grid-color-${row.rec}'),
                    width: 4,
                    color: color,
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                widget.name,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            GridCardMarks(table: widget.table, rec: row.rec),
                          ],
                        ),
                        for (final f in widget.fields)
                          if (row[f] case final v?)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: _value(f, v, small, c),
                            ),
                      ],
                    ),
                  ),
                ),
                // Beside the name, wherever the pointer or finger is.
                SizedBox(
                  width: gridTouch ? 48 : 36,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ExcludeFocus(
                      child: Opacity(
                        opacity: gridTouch || _hover || _focused ? 1 : 0,
                        child: Builder(
                          builder: (context) => IconButton(
                            key: ValueKey('grid-board-more-${row.rec}'),
                            tooltip: 'Move and more',
                            visualDensity: gridTouch
                                ? null
                                : VisualDensity.compact,
                            onPressed: () {
                              final box =
                                  context.findRenderObject()! as RenderBox;
                              widget.onMenu(
                                box.localToGlobal(
                                  box.size.bottomRight(Offset.zero),
                                ),
                              );
                            },
                            icon: Icon(
                              Icons.more_horiz,
                              size: 18,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.lifted) return card;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyM): _MoveIntent(),
        SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(),
        SingleActivator(LogicalKeyboardKey.f10, shift: true): _MenuIntent(),
      },
      child: Actions(
        actions: {
          _MoveIntent: CallbackAction<_MoveIntent>(
            onInvoke: (_) => widget.onAsk?.call(_place),
          ),
          _MenuIntent: CallbackAction<_MenuIntent>(
            onInvoke: (_) => widget.onMenu(_place.center),
          ),
        },
        child: widget.hold
            ? GestureDetector(
                onLongPressStart: (d) => widget.onMenu(d.globalPosition),
                child: card,
              )
            : card,
      ),
    );
  }

  Widget _value(GridField f, Object v, TextStyle small, Clarity c) {
    if (f.type.isChoice) {
      final tags = GridWords.choicesOf(f, v);
      return Wrap(
        spacing: 5,
        runSpacing: 5,
        children: [
          for (final t in tags.take(4)) GridTag(t),
          if (tags.length > 4)
            Text(
              '+${tags.length - 4}',
              style: small.copyWith(color: c.textMuted),
            ),
        ],
      );
    }
    if (f.type == GridType.checkbox) {
      return Row(
        children: [
          Icon(Icons.check_box_outlined, size: 15, color: c.textMuted),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              f.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ),
        ],
      );
    }
    return Text.rich(
      TextSpan(
        text: '${f.name}  ',
        style: TextStyle(color: c.textMuted),
        children: [
          TextSpan(
            text: GridWords.oneLine(widget.words.text(f, v).trim()),
            style: TextStyle(color: c.text),
          ),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: small,
    );
  }
}

class _MoveIntent extends Intent {
  const _MoveIntent();
}

class _MenuIntent extends Intent {
  const _MenuIntent();
}
