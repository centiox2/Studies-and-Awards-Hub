import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/airtable_tags.dart' show gridFoundTint;
import '../../design/app_theme.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_summary.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/menu_row.dart';
import 'grid_cells.dart';
import 'grid_change.dart';
import 'grid_contact.dart';
import 'grid_editing.dart';
import 'grid_here.dart';
import 'grid_talk.dart';
import 'grid_peek.dart';
import 'grid_totals.dart';
import '../../l10n/words.dart';

/// Lets the page around a sheet reach into it.
class GridSheetLink {
  VoidCallback? _start;
  VoidCallback? _resume;
  ValueChanged<bool>? _fold;
  void Function(String rec, int field)? _go;

  /// Picks the first cell, to go on with the keyboard.
  void start() => _start?.call();

  /// The keyboard goes on from the cell picked, or the first one.
  void resume() => _resume?.call();

  /// Folds every group away, or opens them all.
  void foldAll(bool folded) => _fold?.call(folded);

  /// Brings a cell into sight, opening its group, and picks it; whoever has
  /// the keyboard keeps it.
  void goTo(String rec, int field) => _go?.call(rec, field);
}

/// A table as a sheet, laid out as in Airtable: the record's name stays in
/// place while the other columns scroll sideways, each heading has a menu,
/// the columns sorted, grouped or filtered by are tinted, and the number of
/// records runs along the bottom.
///
/// With [editing], cells are changed as there too: a click picks a cell, a
/// second one (or Enter, or typing) changes it, the arrows and Tab move
/// about, Delete empties, and Ctrl+C, X, V and D copy, cut, paste and fill
/// down (undoing is the page's: it works beside the sheet too).
/// Dragging (or Shift) picks several cells, the small square at their
/// corner fills them down, a tick box is ticked by a click on it, records
/// are ticked by their number, and a right click (or holding a finger on a
/// cell) says what can be done.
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
    this.colorBy,
    this.editing,
    this.onAdd,
    this.onAddField,
    this.onMove,
    this.onSummary,
    this.onCopy,
    this.mayDelete = false,
    this.inAirtable = false,
    this.onAirtable,
    this.onShare,
    this.terms = const [],
    this.found,
    this.link,
    this.table,
    this.onFit,
    this.onOpenLinked,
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

  /// The choice column whose colour each record has beside its number.
  final GridField? colorBy;

  /// The records can be changed here.
  final GridEditing? editing;

  /// Adds a record (in a group) and returns its id, or null when it was
  /// opened by itself.
  final Future<String?> Function(GridGroup?)? onAdd;

  /// Adds a column: a + after the last heading.
  final VoidCallback? onAddField;

  /// A column was dragged to before another (null: to the end).
  final void Function(GridField, GridField? before)? onMove;

  /// What a column says under the sheet was picked (null: nothing).
  final void Function(GridField, GridSum?)? onSummary;

  /// Copies whole records. None: the person may only copy one at a time.
  final ValueChanged<List<GridRow>>? onCopy;

  final bool mayDelete;

  /// The table is in Airtable too: records are deleted there.
  final bool inAirtable;

  /// The words searched for: cells holding one stand out.
  final List<String> terms;

  /// The one of them being looked at: it stands out more.
  final (String, int)? found;

  /// Opens a record in Airtable.
  final ValueChanged<GridRow>? onAirtable;

  /// Shares a record to a chat of the Inbox.
  final ValueChanged<GridRow>? onShare;

  final GridSheetLink? link;

  /// The table, for its marks (new changes, comments) and links to records.
  final int? table;

  /// Makes a column as wide as what it holds.
  final ValueChanged<GridField>? onFit;

  /// Opens a record a cell of a column links to.
  final void Function(GridField, String rec)? onOpenLinked;

  @override
  State<GridSheet> createState() => _GridSheetState();
}

/// The space between one group and the next.
class _Gap {
  const _Gap();
}

/// "+ Add record", under the records or those of [group].
class _Add {
  const _Add(this.group);
  final GridGroup? group;
}

const _picked = Color(0xFF166EE1); // style: Airtable's chosen cell
const _edge = BorderSide(color: _picked, width: 2);

class _GridSheetState extends State<GridSheet> {
  final _across = ScrollController();
  final _down = ScrollController();

  /// Groups folded away.
  final _folded = <String>{};

  /// The column being made wider or narrower, and how wide it is now.
  (int, double)? _dragging;

  /// The heading being dragged to another place, and how far it has come.
  ({int field, double from, double by})? _moving;

  /// The number (or its tick box), then the arrows that open the record.
  static const _numberWidth = 76.0, _openWidth = 30.0;

  /// The cell picked: the record's id and the column's.
  (String, int)? _at;

  /// The other corner, when several cells are picked.
  (String, int)? _to;

  /// Records ticked by their number, and the last one that was.
  final _ticked = <String>{};
  String? _lastTicked;

  /// The mouse is down on this cell (row, column), and whether it has
  /// moved to another since; [fill]: on the small square, to the row
  /// [fillTo].
  ({int row, int column, bool fill})? _press;
  bool _dragged = false;
  int? _fillTo;

  /// The picked cells from the last layout, by row and column, and what
  /// they were picked with.
  ({int top, int bottom, int left, int right})? _range;
  ((String, int)?, (String, int)?) _rangeOf = (null, null);

  /// Where the picked cell was when its record left the sheet (it no
  /// longer fits the filter): the arrows go on from there.
  (int, int)? _left;

  /// The cell being typed in.
  ({GridRow row, GridField field})? _typing;
  final _text = TextEditingController();
  late final _textFocus = FocusNode(
    debugLabel: 'grid cell',
    onKeyEvent: _textKey,
  );
  final _keys = FocusNode(debugLabel: 'grid');

  // As last laid out, for moving about with the keyboard.
  List<Object> _items = const [];
  List<GridRow> _rowsNow = const [];
  Map<String, int> _rowAt = const {};
  List<int> _columnsNow = const [];
  double _numbers = 0;
  double Function(Object item) _heightOf = (_) => 0;
  Map<int, double> _widths = const {};
  double _pinnedWidth = 0;

  /// What [_items], [_rowsNow], [_rowAt] and [_numberOf] were made of: they
  /// are made again only when that changes, not with every cell picked.
  (List<GridRow>, List<GridGroup>?, bool)? _itemsOf;
  Set<String> _foldedThen = const {};

  /// Records are numbered as they're shown, past the headings.
  Map<GridRow, int> _numberOf = const {};

  void _layOut() {
    final of = (widget.rows, widget.groups, widget.onAdd != null);
    if (_itemsOf == of && setEquals(_foldedThen, _folded)) return;
    _itemsOf = of;
    _foldedThen = {..._folded};
    // Group headings and records, one list.
    _items = <Object>[
      if (widget.rows.isEmpty) ...[
        if (widget.onAdd != null) const _Add(null),
      ] else if (widget.groups case final groups?)
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) const _Gap(),
          g,
          if (!_folded.contains(g.key)) ...[
            ...g.rows,
            if (widget.onAdd != null) _Add(g),
          ],
        ]
      else ...[...widget.rows, if (widget.onAdd != null) const _Add(null)],
    ];
    _rowsNow = [
      for (final x in _items)
        if (x is GridRow) x,
    ];
    _rowAt = {for (final (i, r) in _rowsNow.indexed) r.rec: i};
    _numberOf = {for (final (i, r) in widget.rows.indexed) r: i + 1};
  }

  /// The summaries of [_sumsOf]'s records, as they were last worked out.
  final _sums = <(GridSum, GridField, List<GridRow>), String>{};
  (List<GridRow>, GridWords)? _sumsOf;

  String _sum(GridSum sum, GridField f, List<GridRow> rows) {
    final of = (widget.rows, widget.words);
    if (_sumsOf != of) {
      _sumsOf = of;
      _sums.clear();
    }
    return _sums[(sum, f, rows)] ??= gridSummary(sum, f, rows, widget.words);
  }

  /// The page is this wide, as last laid out.
  double _room = 0;

  /// The columns (past the name) the rows were last made with, and what
  /// tells them that others came in sight.
  (int, int) _seen = (0, -1);
  final _seenChanged = _Bell();

  /// Made a little before they come in sight.
  static const _ahead = 400.0;

  /// The columns past the name that are in sight sideways: the rows only
  /// make these. Tables have up to thirty, and the page has room for ten.
  (int, int) _inSight() {
    final x = _across.hasClients ? math.max(0.0, _across.position.pixels) : 0.0;
    var first = -1, last = -1;
    var left = _pinnedWidth;
    for (final (i, f) in widget.columns.skip(1).indexed) {
      final right = left + (_widths[f.id] ?? 0);
      if (right >= x + _pinnedWidth - _ahead && left <= x + _room + _ahead) {
        if (first < 0) first = i;
        last = i;
      }
      left = right;
    }
    return (math.max(first, 0), last);
  }

  /// What each record, heading and summary was last drawn as. One that says
  /// the same again is given back as it is, and isn't drawn anew: picking a
  /// cell redraws the records it touches, not the whole page. Kept for as
  /// long as [_drawnFor], what all of them depend on, stays the same.
  final _drawn = Map<Object, (Object?, Widget)>.identity();
  Object? _drawnFor;

  /// [item] as it was drawn for the same [state], or by [draw].
  Widget _keep(Object item, Object? state, Widget Function() draw) {
    final was = _drawn[item];
    if (was != null && was.$1 == state) return was.$2;
    final now = draw();
    _drawn[item] = (state, now);
    return now;
  }

  /// Opening, this many records are made in every picture drawn, and the rest
  /// stay empty until the next: a full page of them would hold up the click.
  static const _madeAtOnce = 10;
  bool _opening = true;
  int _madeNow = 0;

  /// Whether it is a later picture's turn to make [item].
  bool _later(Object item) {
    if (!_opening || _drawn.containsKey(item)) return false;
    if (_madeNow == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final more = _madeNow > _madeAtOnce;
        _madeNow = 0;
        if (!mounted) return;
        more ? setState(() {}) : _opening = false;
      });
    }
    return ++_madeNow > _madeAtOnce;
  }

  void _lookAcross() {
    final now = _inSight();
    if (now == _seen) return;
    _seen = now;
    _seenChanged.ring();
  }

  @override
  void initState() {
    super.initState();
    _across.addListener(_lookAcross);
    _textFocus.addListener(() {
      // Left by a click elsewhere: saved.
      if (!_textFocus.hasFocus && _typing != null && !gridAway) _finish();
    });
    widget.link
      ?.._start = _start
      .._resume = _resume
      .._fold = _foldAll
      .._go = _goToCell;
    _across.addListener(_peek.close);
    _down.addListener(_peek.close);
  }

  /// All of what a cell cut off says, once the mouse rests on it.
  late final _peek = GridPeek(context, _peekAt);

  GridPeeked? _peekAt(Offset at) {
    final rows = _keys.context;
    final box = rows?.findRenderObject();
    if (rows == null || box is! RenderBox || _typing != null) return null;
    final hit = _cellAt(box.globalToLocal(at));
    if (hit == null) return null;
    final r = _rowsNow[hit.$1], f = widget.columns[hit.$2];
    final key = ValueKey('grid-cell-${r.rec}-${f.id}');
    Element? cell;
    void look(Element e) {
      if (cell != null) return;
      e.widget.key == key ? cell = e : e.visitChildren(look);
    }

    (rows as Element).visitChildren(look);
    final seen = cell?.findRenderObject();
    if (seen is! RenderBox || !gridCutOff(cell!, f)) return null;
    return (
      at: seen.localToGlobal(Offset.zero) & seen.size,
      title: f.name,
      text: gridPeekText(f, r[f], widget.words),
    );
  }

  @override
  void didUpdateWidget(GridSheet old) {
    super.didUpdateWidget(old);
    // What it says may have changed, or moved.
    if (!identical(old.rows, widget.rows)) _peek.close();
  }

  void _goToCell(String rec, int field) {
    if (_typing != null) _finish();
    final folded = widget.groups
        ?.where(
          (g) => _folded.contains(g.key) && g.rows.any((r) => r.rec == rec),
        )
        .firstOrNull;
    setState(() {
      if (folded != null) _folded.remove(folded.key);
      if (widget.editing != null) {
        _at = (rec, field);
        _to = null;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final y = _rowAt[rec], x = _columnAt(field);
      if (y != null && x >= 0) _show(y, x);
    });
  }

  void _start() {
    if (widget.editing == null || _rowsNow.isEmpty) return;
    _pick(_rowsNow.first, widget.columns.first);
    _reveal();
  }

  void _resume() {
    if (_picking == null) return _start();
    _keys.requestFocus();
    _reveal();
  }

  void _foldAll(bool folded) => setState(() {
    _folded.clear();
    if (folded) {
      _folded.addAll([
        for (final g in widget.groups ?? const <GridGroup>[]) g.key,
      ]);
    }
  });

  // ---- Picking and changing cells ----------------------------------------------

  GridField? _field(int id) =>
      widget.columns.where((f) => f.id == id).firstOrNull;

  GridRow? _row(String rec) =>
      widget.rows.where((r) => r.rec == rec).firstOrNull;

  /// The picked cell, while it's on the sheet.
  (GridRow, GridField)? get _picking {
    final at = _at;
    if (at == null) return null;
    final row = _row(at.$1), field = _field(at.$2);
    return row == null || field == null ? null : (row, field);
  }

  void _pick(GridRow r, GridField f) {
    if (_typing != null) _finish();
    setState(() {
      _at = (r.rec, f.id);
      _to = null;
    });
    _keys.requestFocus();
  }

  void _tap(GridRow r, GridField f) {
    // The end of a drag over several cells isn't a click.
    if (_dragged) return;
    if (HardwareKeyboard.instance.isShiftPressed && _picking != null) {
      setState(() => _to = (r.rec, f.id));
      _keys.requestFocus();
      return;
    }
    _at == (r.rec, f.id) && _to == null ? _change(r, f) : _pick(r, f);
  }

  /// A tick box is ticked by a click on the box itself. With a finger, only
  /// once its cell is picked: a slip while scrolling changes nothing.
  void _tapBox(GridRow r, GridField f) {
    if (gridTouch && _at != (r.rec, f.id) || _dragged) return _tap(r, f);
    _pick(r, f);
    widget.editing?.save(r, {f: r[f] == true ? null : true});
  }

  // ---- Several cells -------------------------------------------------------------

  int _columnAt(int id) => widget.columns.indexWhere((f) => f.id == id);

  /// The records and columns of [a], as last laid out.
  List<Object> _pickedNow(({int top, int bottom, int left, int right})? a) =>
      a == null || a.bottom >= _rowsNow.length || a.right >= _columnsNow.length
      ? const []
      : [
          for (final r in _rowsNow.sublist(a.top, a.bottom + 1)) r.rec,
          ..._columnsNow.sublist(a.left, a.right + 1),
        ];

  /// The picked cells, by where they are now.
  ({int top, int bottom, int left, int right})? _rangeNow() {
    final at = _at;
    if (at == null) return null;
    final y = _rowAt[at.$1], x = _columnAt(at.$2);
    if (y == null || x < 0) return null;
    final to = _to ?? at;
    final y2 = _rowAt[to.$1] ?? y;
    final x2 = switch (_columnAt(to.$2)) {
      < 0 => x,
      final i => i,
    };
    return (
      top: math.min(y, y2),
      bottom: math.max(y, y2),
      left: math.min(x, x2),
      right: math.max(x, x2),
    );
  }

  List<GridRow> _rowsOf(({int top, int bottom, int left, int right}) a) =>
      _rowsNow.sublist(a.top, a.bottom + 1);

  List<GridField> _fieldsOf(({int top, int bottom, int left, int right}) a) =>
      widget.columns.sublist(a.left, a.right + 1);

  /// The cell at [p] in the rows' box; the nearest with [near]. Null: on a
  /// record's number, a heading or nothing.
  (int, int)? _cellAt(Offset p, {bool near = false}) {
    if (_rowsNow.isEmpty) return null;
    final across = _across.hasClients
        ? math.max(0.0, _across.position.pixels)
        : 0.0;
    final x = p.dx - across;
    int? column;
    if (x < _numbers) {
      if (near) column = 0;
    } else if (x < _pinnedWidth) {
      column = 0;
    } else {
      var left = _pinnedWidth;
      for (final (i, f) in widget.columns.indexed.skip(1)) {
        left += _widths[f.id] ?? 0;
        if (p.dx < left) {
          column = i;
          break;
        }
      }
      if (near) column ??= widget.columns.length - 1;
    }
    if (column == null) return null;
    final y = p.dy + (_down.hasClients ? _down.position.pixels : 0);
    var top = 0.0;
    int? last;
    for (final item in _items) {
      final row = item is GridRow ? _rowAt[item.rec] : null;
      top += _heightOf(item);
      if (y < top) {
        if (row != null) return (row, column);
        return near ? (last ?? 0, column) : null;
      }
      last = row ?? last;
    }
    return near && last != null ? (last, column) : null;
  }

  /// Whether [p] is on the small square at the picked cells' corner.
  bool _onSquare(Offset p) {
    final a = _range;
    if (a == null || !_mayFill(a)) return false;
    var right = _pinnedWidth;
    if (a.right == 0) {
      right += _across.hasClients ? math.max(0, _across.position.pixels) : 0;
    } else {
      for (final f in widget.columns.take(a.right + 1).skip(1)) {
        right += _widths[f.id] ?? 0;
      }
    }
    var bottom = _down.hasClients ? -_down.position.pixels : 0.0;
    final last = _rowsNow[a.bottom].rec;
    for (final item in _items) {
      bottom += _heightOf(item);
      if (item is GridRow && item.rec == last) break;
    }
    return Rect.fromLTRB(right - 11, bottom - 11, right, bottom).contains(p);
  }

  bool _mayFill(({int top, int bottom, int left, int right}) a) =>
      widget.editing != null &&
      !gridTouch &&
      _typing == null &&
      _fieldsOf(a).any((f) => gridCanEdit(f) && f.type != GridType.files);

  void _pointerDown(PointerDownEvent e) {
    _peek.pressed(e.position);
    _dragged = false;
    _press = null;
    if (widget.editing == null ||
        e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryButton) {
      return;
    }
    if (_onSquare(e.localPosition)) {
      _press = (row: _range!.bottom, column: _range!.right, fill: true);
      _dragged = true;
      return;
    }
    final hit = _cellAt(e.localPosition);
    if (hit == null) return;
    final t = _typing;
    // In the box being typed in, the mouse picks letters.
    if (t != null &&
        _rowAt[t.row.rec] == hit.$1 &&
        _columnAt(t.field.id) == hit.$2) {
      return;
    }
    _press = (row: hit.$1, column: hit.$2, fill: false);
  }

  void _pointerMove(PointerMoveEvent e) {
    final from = _press;
    if (from == null) return;
    final hit = _cellAt(e.localPosition, near: true);
    if (hit == null) return;
    if (from.fill) {
      if (hit.$1 != _fillTo) setState(() => _fillTo = hit.$1);
      _show(hit.$1, from.column);
      return;
    }
    if (!_dragged && hit == (from.row, from.column)) return;
    if (from.row >= _rowsNow.length || from.column >= widget.columns.length) {
      return;
    }
    final to = (_rowsNow[hit.$1].rec, widget.columns[hit.$2].id);
    if (_dragged && _to == to) return;
    _dragged = true;
    if (!_keys.hasPrimaryFocus) _keys.requestFocus();
    setState(() {
      _at = (_rowsNow[from.row].rec, widget.columns[from.column].id);
      _to = to;
    });
    _show(hit.$1, hit.$2);
  }

  void _pointerUp(PointerEvent e) {
    final from = _press, to = _fillTo, a = _range;
    _press = null;
    if (from == null || !from.fill) return;
    if (_fillTo != null) setState(() => _fillTo = null);
    if (e is! PointerUpEvent || to == null || a == null) return;
    _fill(a, to);
  }

  /// Repeats the picked cells down (or up) to row [to].
  void _fill(({int top, int bottom, int left, int right}) a, int to) {
    if (to >= a.top && to <= a.bottom) return;
    final from = _rowsOf(a), fields = _fieldsOf(a);
    final n = from.length;
    final rows = to > a.bottom
        ? [for (var y = a.bottom + 1; y <= to; y++) (y, from[(y - a.top) % n])]
        : [
            for (var y = a.top - 1; y >= to; y--)
              (y, from[n - 1 - (a.top - 1 - y) % n]),
          ];
    widget.editing?.saveMany([
      for (final (y, r) in rows)
        (
          _rowsNow[y],
          {
            for (final f in fields)
              if (gridCanEdit(f) && f.type != GridType.files) f: r[f],
          },
        ),
    ]);
    setState(() {
      _at = (_rowsNow[math.min(a.top, to)].rec, widget.columns[a.left].id);
      _to = (_rowsNow[math.max(a.bottom, to)].rec, widget.columns[a.right].id);
    });
  }

  /// False: the person may not copy that much.
  bool _copyCells(({int top, int bottom, int left, int right}) a) {
    if (a.bottom > a.top && widget.onCopy == null) {
      widget.editing?.say('You can copy one record at a time here.');
      return false;
    }
    widget.editing?.copy(_rowsOf(a), _fieldsOf(a));
    return true;
  }

  /// The columns of [a] that can be emptied or filled.
  List<GridField> _changeable(({int top, int bottom, int left, int right}) a) =>
      [
        for (final f in _fieldsOf(a))
          if (gridCanEdit(f) && f.type != GridType.files) f,
      ];

  /// More than this many records are only emptied after asking.
  static const _many = 20;

  Future<void> _empty(({int top, int bottom, int left, int right}) a) async {
    final editing = widget.editing;
    final fields = _changeable(a), rows = _rowsOf(a);
    if (fields.isEmpty || editing == null) return;
    if (rows.length > GridEditing.most) {
      return editing.say(
        'That’s ${rows.length} records. Change up to ${GridEditing.most} at a '
        'time.',
      );
    }
    if (rows.length > _many) {
      final yes = await editing.sure(
        'Empty the cells of ${rows.length} records?',
        [
          fields.length == 1
              ? 'This empties ${fields.single.name}.'
              : 'This empties ${fields.length} fields.',
          if (widget.inAirtable) 'They are emptied in Airtable too.',
          'You can undo it.',
        ].join(' '),
        'Empty',
      );
      if (!yes || !mounted) return;
      _keys.requestFocus();
    }
    await editing.saveMany([
      for (final r in rows) (r, {for (final f in fields) f: null}),
    ]);
  }

  /// The first of the picked cells goes in those under it; a single one
  /// takes what the cell over it holds.
  void _fillDown(({int top, int bottom, int left, int right}) a) {
    final from = a.top == a.bottom ? a.top - 1 : a.top;
    if (from < 0) return;
    final fields = _changeable(a), source = _rowsNow[from];
    if (fields.isEmpty) return;
    widget.editing?.saveMany([
      for (var y = from + 1; y <= a.bottom; y++)
        (_rowsNow[y], {for (final f in fields) f: source[f]}),
    ]);
  }

  // ---- Ticked records ------------------------------------------------------------

  /// The ticked records that show, in their order.
  List<GridRow> get _tickedNow => _ticked.isEmpty
      ? const []
      : [
          for (final r in widget.rows)
            if (_ticked.contains(r.rec)) r,
        ];

  void _tick(GridRow r) {
    final last = _rowAt[_lastTicked], here = _rowAt[r.rec];
    setState(() {
      _at = _to = null;
      final on = !_ticked.contains(r.rec);
      if (HardwareKeyboard.instance.isShiftPressed &&
          last != null &&
          here != null) {
        // From the one before to this one.
        for (final x in _rowsNow.sublist(
          math.min(last, here),
          math.max(last, here) + 1,
        )) {
          on ? _ticked.add(x.rec) : _ticked.remove(x.rec);
        }
      } else {
        on ? _ticked.add(r.rec) : _ticked.remove(r.rec);
      }
      _lastTicked = r.rec;
    });
    _keys.requestFocus();
  }

  /// Ticks the records of the picked cells, which stay picked.
  void _tickPicked(({int top, int bottom, int left, int right}) a) {
    final recs = [for (final r in _rowsOf(a)) r.rec];
    setState(() {
      _ticked.containsAll(recs)
          ? _ticked.removeAll(recs)
          : _ticked.addAll(recs);
      _lastTicked = recs.last;
    });
  }

  Future<void> _changeTicked(List<GridRow> rows) async {
    final editing = widget.editing;
    if (editing == null) return;
    await showGridChange(
      context,
      columns: widget.columns,
      rows: rows,
      editing: editing,
      inAirtable: widget.inAirtable,
    );
  }

  Future<void> _deleteTicked(List<GridRow> rows) async {
    if (await widget.editing?.deleteMany(rows) ?? false) {
      if (mounted) setState(_ticked.clear);
    }
  }

  /// A finger held on a cell, or on a record's number.
  void _held(LongPressStartDetails d) {
    var hit = _cellAt(d.localPosition);
    final cell = hit != null;
    // The number is beside the name.
    hit ??= _cellAt(d.localPosition + Offset(_numbers, 0));
    if (hit == null || _typing != null) return;
    Feedback.forLongPress(context);
    _menu(
      _rowsNow[hit.$1],
      cell ? widget.columns[hit.$2] : null,
      d.globalPosition,
    );
  }

  /// What can be done with a record (or the ticked ones, when it's one of
  /// them), by the pointer at [at].
  Future<void> _menu(GridRow r, GridField? f, Offset at) async {
    final editing = widget.editing;
    final ticked = _tickedNow;
    final many = ticked.length > 1 && _ticked.contains(r.rec);
    if (!many && f != null && editing != null) {
      final a = _range, y = _rowAt[r.rec], x = _columnAt(f.id);
      // On cells already picked: those stay.
      if (a == null ||
          y == null ||
          y < a.top ||
          y > a.bottom ||
          x < a.left ||
          x > a.right) {
        _pick(r, f);
      }
    }
    PopupMenuItem<VoidCallback> item(
      String key,
      IconData icon,
      String label,
      VoidCallback run, {
      bool danger = false,
    }) => PopupMenuItem(
      key: ValueKey(key),
      value: run,
      height: Dt.menuRow,
      child: MenuRow(icon, label, danger: danger),
    );
    final linked = f != null && f.type == GridType.links
        ? widget.words.linked(f, r[f]) ?? const []
        : const <({String rec, String name})>[];
    final area = editing == null || f == null ? null : _rangeNow();
    final cells = area == null
        ? 0
        : (area.bottom - area.top + 1) * _changeable(area).length;
    final n = ticked.length;
    final items = <PopupMenuEntry<VoidCallback>>[
      if (many) ...[
        if (widget.onCopy case final copy?)
          item(
            'grid-do-copy-rows',
            Icons.copy_outlined,
            'Copy $n records',
            () => copy(ticked),
          ),
        if (editing != null)
          item(
            'grid-do-change',
            Icons.edit_note,
            'Change a field…',
            () => _changeTicked(ticked),
          ),
        item(
          'grid-do-untick',
          Icons.check_box_outline_blank,
          'Untick all',
          () => setState(_ticked.clear),
        ),
        if (widget.mayDelete && editing != null) ...[
          const PopupMenuDivider(),
          item(
            'grid-do-delete',
            Icons.delete_outline,
            'Delete $n records',
            () => _deleteTicked(ticked),
            danger: true,
          ),
        ],
      ] else ...[
        item(
          'grid-do-open',
          Icons.open_in_full,
          'Expand record',
          () => widget.onOpen(r),
        ),
        if (widget.onAirtable case final there?)
          item(
            'grid-do-airtable',
            Icons.open_in_new,
            'Open in Airtable',
            () => there(r),
          ),
        if (f != null)
          for (final a in gridActions(f, r[f]))
            item('grid-do-${a.key}', a.icon, a.label, () => a.run(context)),
        if (widget.onOpenLinked case final open? when f != null)
          for (final to in linked.take(3))
            item(
              'grid-do-open-${to.rec}',
              Icons.link,
              'Open “${to.name}”',
              () => open(f, to.rec),
            ),
        // Only looked at: still copied from.
        if (editing == null && f != null && r[f] != null)
          item('grid-do-copy', Icons.copy_outlined, 'Copy', () {
            Clipboard.setData(ClipboardData(text: widget.words.text(f, r[f])));
          }),
        if (widget.table case final table?)
          item('grid-do-link', Icons.link_rounded, 'Copy link', () {
            copyGridLink(table, r.rec);
            gridSay(context, gridLinkCopied);
          }),
        if (widget.onShare case final share?)
          item(
            'grid-do-share',
            AppIcons.share,
            'Share to a chat',
            () => share(r),
          ),
        if (editing != null) ...[
          item(
            'grid-do-duplicate',
            Icons.library_add_outlined,
            'Duplicate record',
            () async {
              final rec = await editing.duplicate(r);
              if (rec != null && mounted) _goTo(rec);
            },
          ),
          if (f != null) ...[
            const PopupMenuDivider(),
            item('grid-do-copy', Icons.copy_outlined, 'Copy', () {
              if (_rangeNow() case final a?) _copyCells(a);
            }),
            item('grid-do-paste', Icons.content_paste, 'Paste', _paste),
            if (cells > 0)
              item(
                'grid-do-clear',
                Icons.backspace_outlined,
                cells == 1 ? 'Clear cell' : 'Clear $cells cells',
                () {
                  if (_rangeNow() case final a?) _empty(a);
                },
              ),
            const PopupMenuDivider(),
          ],
        ],
        item(
          'grid-do-tick',
          Icons.check_box_outlined,
          _ticked.contains(r.rec) ? 'Untick record' : 'Tick record',
          () => _tick(r),
        ),
        if (widget.mayDelete && editing != null) ...[
          const PopupMenuDivider(),
          item(
            'grid-do-delete',
            Icons.delete_outline,
            'Delete record',
            () => editing.delete(r),
            danger: true,
          ),
        ] else if (widget.inAirtable && editing != null)
          item(
            'grid-do-delete-there',
            Icons.delete_outline,
            'Delete record…',
            () => editing.tellDelete(context),
          ),
      ],
    ];
    final over = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final run = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(
        over.globalToLocal(at) & Size.zero,
        Offset.zero & over.size,
      ),
      items: items,
    );
    if (mounted) run?.call();
  }

  /// Folding all the groups, by the pointer at [at].
  Future<void> _groupMenu(Offset at) async {
    final over = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final folded = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        over.globalToLocal(at) & Size.zero,
        Offset.zero & over.size,
      ),
      items: const [
        PopupMenuItem(
          key: ValueKey('grid-fold-all'),
          value: true,
          height: Dt.menuRow,
          child: MenuRow(Icons.unfold_less, 'Collapse all groups'),
        ),
        PopupMenuItem(
          key: ValueKey('grid-unfold-all'),
          value: false,
          height: Dt.menuRow,
          child: MenuRow(Icons.unfold_more, 'Expand all groups'),
        ),
      ],
    );
    if (folded != null && mounted) _foldAll(folded);
  }

  /// Picks the name of [rec], once it's on the sheet.
  void _goTo(String rec) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final row = mounted ? _row(rec) : null;
    if (row == null) return;
    _pick(row, widget.columns.first);
    _reveal();
  });

  /// Starts changing a cell, with [typed] in place of what it holds.
  Future<void> _change(GridRow r, GridField f, {String? typed}) async {
    final editing = widget.editing;
    if (editing == null) return;
    // Another cell, still being typed in: saved, not written over.
    if (_typing != null) _finish();
    if ((gridTyped(f) || f.type.isDate && typed != null) &&
        gridCanEdit(f) &&
        f.type != GridType.longText &&
        !gridTouch) {
      _text.text = typed ?? gridEditText(f, r[f]);
      _text.selection = TextSelection(
        baseOffset: typed == null ? 0 : _text.text.length,
        extentOffset: _text.text.length,
      );
      setState(() {
        _at = (r.rec, f.id);
        _to = null;
        _typing = (row: r, field: f);
      });
      // Changed a moment ago, it may have moved out of sight.
      _reveal();
      _textFocus.requestFocus();
      return;
    }
    await editing.ask(context, r, f, near: _cellRect(r, f), typed: typed);
    if (mounted && _at == (r.rec, f.id)) _keys.requestFocus();
  }

  /// Where the cell is on the screen.
  Rect? _cellRect(GridRow r, GridField f) {
    final box = _cellKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize && _at == (r.rec, f.id)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  /// On the picked cell only.
  final _cellKey = GlobalKey();

  /// Saves what was typed. False: it doesn't fit, and [stay] keeps it
  /// open to be put right.
  bool _finish({bool stay = false}) {
    final t = _typing;
    if (t == null) return true;
    final Object? value;
    try {
      value = gridParse(t.field, _text.text);
    } on FormatException catch (e) {
      widget.editing?.say(e.message);
      if (!stay && mounted) setState(() => _typing = null);
      return false;
    }
    setState(() => _typing = null);
    // Not touched: "1,250.50" isn't rounded by looking at it.
    if (_text.text != gridEditText(t.field, t.row[t.field])) {
      widget.editing?.save(t.row, {t.field: value});
    }
    return true;
  }

  KeyEventResult _textKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // Still choosing a letter (Chinese, accents…): the keyboard's own.
    if (_text.value.composing.isValid && !_text.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final back = HardwareKeyboard.instance.isShiftPressed;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        setState(() => _typing = null);
        _keys.requestFocus();
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (_finish(stay: true)) {
          _move(down: back ? -1 : 1);
          _revealNext();
        }
      case LogicalKeyboardKey.tab:
        if (_finish(stay: true)) {
          _move(right: back ? -1 : 1);
          _revealNext();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _sheetKey(FocusNode node, KeyEvent event) {
    final editing = widget.editing;
    if (event is KeyUpEvent || _typing != null || editing == null) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final ctrl = keyboard.isControlPressed || keyboard.isMetaPressed;
    final ticked = _tickedNow;
    if (ticked.isNotEmpty && _at == null) {
      if (ctrl && key == LogicalKeyboardKey.keyC && widget.onCopy != null) {
        widget.onCopy!(ticked);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        setState(_ticked.clear);
        return KeyEventResult.handled;
      }
    }
    final at = _picking, a = _rangeNow();
    if (at == null || a == null) {
      final left = _at == null ? null : _left;
      final moves =
          key == LogicalKeyboardKey.arrowDown ||
          left != null &&
              (key == LogicalKeyboardKey.arrowUp ||
                  key == LogicalKeyboardKey.arrowLeft ||
                  key == LogicalKeyboardKey.arrowRight);
      if (!moves || _rowsNow.isEmpty) return KeyEventResult.ignored;
      // Beside where it was; come to with Tab, from the top.
      final (y, x) = left ?? (0, 0);
      _pick(
        _rowsNow[math.min(y, _rowsNow.length - 1)],
        widget.columns[math.min(x, widget.columns.length - 1)],
      );
      _reveal();
      return KeyEventResult.handled;
    }
    final (row, field) = at;
    final arrow = switch (key) {
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowRight => (0, 1),
      LogicalKeyboardKey.arrowLeft => (0, -1),
      _ => null,
    };
    if (arrow case (final down, final right)) {
      // To the edge with Ctrl, taking the cells along with Shift.
      final far = ctrl ? _far : 1;
      _move(
        down: down * far,
        right: right * far,
        extend: keyboard.isShiftPressed,
      );
      if (ctrl && right < 0) _toStart();
      return KeyEventResult.handled;
    }
    final shift = keyboard.isShiftPressed;
    final jump = switch (key) {
      LogicalKeyboardKey.home => (ctrl ? -_far : 0, -_far),
      LogicalKeyboardKey.end => (ctrl ? _far : 0, _far),
      LogicalKeyboardKey.pageUp => (-_page, 0),
      LogicalKeyboardKey.pageDown => (_page, 0),
      _ => null,
    };
    if (jump case (final down, final right)) {
      _move(down: down, right: right, extend: shift);
      if (right < 0) _toStart();
      return KeyEventResult.handled;
    }
    if (ctrl) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      switch (key) {
        case LogicalKeyboardKey.keyC:
          _copyCells(a);
        case LogicalKeyboardKey.keyX:
          if (_copyCells(a)) _empty(a);
        case LogicalKeyboardKey.keyV:
          _paste();
        case LogicalKeyboardKey.keyD:
          _fillDown(a);
        case LogicalKeyboardKey.keyA:
          setState(() {
            _at = (_rowsNow.first.rec, widget.columns.first.id);
            _to = (_rowsNow.last.rec, widget.columns.last.id);
          });
        default:
          return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    switch (key) {
      case LogicalKeyboardKey.tab:
        // Out of the sheet at its ends.
        if (!_move(right: shift ? -1 : 1)) return KeyEventResult.ignored;
      case _ when event is! KeyDownEvent:
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.escape:
        setState(() => _to == null ? _at = null : _to = null);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when shift && widget.onAdd != null:
        // Another record, beside this one when they're grouped.
        _addTo(widget.groups?.where((g) => g.rows.contains(row)).firstOrNull);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.f2:
        _change(row, field);
      case LogicalKeyboardKey.space when shift:
        _tickPicked(a);
      case LogicalKeyboardKey.space:
        widget.onOpen(row);
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        _empty(a);
      default:
        final typed = event.character;
        if (typed == null ||
            typed.isEmpty ||
            typed.codeUnitAt(0) < 0x20 ||
            keyboard.isAltPressed) {
          return KeyEventResult.ignored;
        }
        // The rest of the app has its own use for some letters: not while a
        // cell is picked, whatever it is.
        if (gridTyped(field) ||
            field.type.isDate ||
            field.type.isChoice ||
            field.type == GridType.links) {
          _change(row, field, typed: typed);
        }
    }
    return KeyEventResult.handled;
  }

  /// Past the last row or column there can be.
  static const _far = 1 << 30;

  /// The records seen at once, less one to go on from.
  int get _page {
    if (!_down.hasClients || _rowsNow.isEmpty) return 1;
    return math.max(
      1,
      _down.position.viewportDimension ~/ _heightOf(_rowsNow.first) - 1,
    );
  }

  void _paste() {
    final a = _rangeNow();
    if (a == null) return;
    widget.editing?.paste(
      _rowsNow.sublist(a.top),
      widget.columns.sublist(a.left),
      high: a.bottom - a.top + 1,
      wide: a.right - a.left + 1,
    );
  }

  /// Picks the next cell that way (or, with [extend], the cells up to it).
  /// False at the edge.
  bool _move({int down = 0, int right = 0, bool extend = false}) {
    final at = extend ? _to ?? _at : _at;
    _keys.requestFocus();
    if (at == null) return false;
    final y = _rowAt[at.$1];
    final x = _columnAt(at.$2);
    if (y == null || x < 0) return false;
    final ny = (y + down).clamp(0, _rowsNow.length - 1);
    final nx = (x + right).clamp(0, widget.columns.length - 1);
    if (ny == y && nx == x) {
      if (!extend && _to != null) setState(() => _to = null);
      return false;
    }
    final to = (_rowsNow[ny].rec, widget.columns[nx].id);
    setState(() {
      if (extend) {
        _to = to;
      } else {
        _at = to;
        _to = null;
      }
    });
    _show(ny, nx);
    return true;
  }

  /// To the first columns: the name being always in sight, going to it
  /// wouldn't scroll there.
  void _toStart() {
    if (_across.hasClients) _across.jumpTo(_across.position.minScrollExtent);
  }

  /// The same once what was just saved shows: it may put the record
  /// somewhere else.
  void _revealNext() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _reveal();
  });

  /// Scrolls just enough to see the picked cell.
  void _reveal() {
    final at = _at;
    if (at == null) return;
    final y = _rowAt[at.$1], x = _columnAt(at.$2);
    if (y != null && x >= 0) _show(y, x);
  }

  /// Scrolls just enough to see the cell in row [y], column [x].
  void _show(int y, int x) {
    final row = _rowsNow[y], field = widget.columns[x];
    void into(ScrollController c, double from, double to, double hidden) {
      if (!c.hasClients) return;
      final p = c.position;
      final start = p.pixels + hidden, end = p.pixels + p.viewportDimension;
      final next = from < start
          ? from - hidden
          : to > end
          ? to - p.viewportDimension
          : p.pixels;
      if (next != p.pixels) {
        c.jumpTo(next.clamp(p.minScrollExtent, p.maxScrollExtent));
      }
    }

    var top = 0.0;
    for (final x in _items) {
      if (x is GridRow && x.rec == row.rec) {
        into(_down, top, top + _heightOf(x), 0);
        break;
      }
      top += _heightOf(x);
    }
    // The name is always in sight.
    if (field.id == widget.columns.first.id) return;
    var left = _pinnedWidth;
    for (final f in widget.columns.skip(1)) {
      final w = _widths[f.id] ?? 0;
      if (f.id == field.id) {
        into(_across, left, left + w, _pinnedWidth);
        return;
      }
      left += w;
    }
  }

  /// Adds a record and starts on its name.
  Future<void> _addTo(GridGroup? group) async {
    if (_typing != null) _finish();
    final at = _at;
    final rec = await widget.onAdd?.call(group);
    // It may have been made in Airtable first. Working on another cell
    // meanwhile: left at it.
    if (rec == null || !mounted || _typing != null || _at != at) return;
    if (group != null) setState(() => _folded.remove(group.key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _typing != null || _at != at) return;
      final row = _row(rec);
      if (row == null) return;
      final name = widget.columns.first;
      _pick(row, name);
      _reveal();
      if (gridTyped(name) && gridCanEdit(name) && !gridTouch) {
        _change(row, name);
      }
    });
  }

  /// The box over the numbers: ticks every record that shows.
  Widget _tickAll(Clarity c) {
    final n = _tickedNow.length;
    final all = n > 0 && n == widget.rows.length;
    return InkWell(
      key: const ValueKey('grid-tick-all'),
      onTap: () => setState(() {
        _at = _to = null;
        all
            ? _ticked.clear()
            : _ticked.addAll([for (final r in widget.rows) r.rec]);
      }),
      child: Center(
        child: _TickBox(
          on: all,
          some: n > 0 && !all,
          label: all ? 'Untick all records' : 'Tick all records',
        ),
      ),
    );
  }

  /// In place of the footer while records are ticked.
  Widget _tickedBar(Clarity c, ThemeData theme) {
    final rows = _tickedNow;
    return Wrap(
      key: const ValueKey('grid-ticked'),
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Text(
            '${rows.length} ${rows.length == 1 ? 'record' : 'records'} ticked',
            style: theme.textTheme.bodySmall?.copyWith(
              color: c.text,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (widget.onCopy case final copy?)
          TextButton.icon(
            key: const ValueKey('grid-ticked-copy'),
            onPressed: () => copy(rows),
            icon: const Icon(Icons.copy_outlined, size: 15),
            label: const TrText('Copy'),
          ),
        if (widget.editing != null)
          TextButton.icon(
            key: const ValueKey('grid-ticked-change'),
            onPressed: () => _changeTicked(rows),
            icon: const Icon(Icons.edit_note, size: 17),
            label: const Text('Change a field'),
          ),
        if (widget.mayDelete && widget.editing != null)
          TextButton.icon(
            key: const ValueKey('grid-ticked-delete'),
            style: TextButton.styleFrom(foregroundColor: c.negativeFg),
            onPressed: () => _deleteTicked(rows),
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const TrText('Delete'),
          ),
        TextButton(
          key: const ValueKey('grid-ticked-clear'),
          onPressed: () => setState(_ticked.clear),
          child: const Text('Untick'),
        ),
      ],
    );
  }

  // ---- Moving columns ------------------------------------------------------------

  /// The column the dragged one would land before (-1: after the last;
  /// null: where it is).
  int? get _landing {
    final m = _moving;
    if (m == null) return null;
    final before = _before(m);
    final i = _columnAt(m.field);
    if (before == m.field ||
        before ==
            (i + 1 < widget.columns.length ? widget.columns[i + 1].id : -1)) {
      return null;
    }
    return before;
  }

  int _before(({int field, double from, double by}) m) {
    final x = m.from + m.by;
    var left = _pinnedWidth;
    for (final f in widget.columns.skip(1)) {
      final w = _widths[f.id] ?? 0;
      if (x < left + w / 2) return f.id;
      left += w;
    }
    return -1;
  }

  /// A heading's right click, and dragging it to another place with a
  /// mouse (a finger scrolls the sheet).
  Widget _headingGestures(
    GridField f, {
    required bool first,
    required Widget child,
  }) => Builder(
    builder: (context) => GestureDetector(
      key: ValueKey('grid-move-${f.id}'),
      behavior: HitTestBehavior.opaque,
      supportedDevices: const {PointerDeviceKind.mouse},
      onSecondaryTap: () => context
          .findAncestorStateOfType<PopupMenuButtonState<VoidCallback>>()
          ?.showButtonMenu(),
      onHorizontalDragStart: first || widget.onMove == null
          ? null
          : (d) {
              var left = _pinnedWidth;
              for (final x in widget.columns.skip(1)) {
                if (x.id == f.id) break;
                left += _widths[x.id] ?? 0;
              }
              setState(
                () => _moving = (
                  field: f.id,
                  from: left + d.localPosition.dx,
                  by: 0,
                ),
              );
            },
      onHorizontalDragUpdate: (d) {
        final m = _moving;
        if (m == null) return;
        setState(
          () => _moving = (field: m.field, from: m.from, by: m.by + d.delta.dx),
        );
      },
      onHorizontalDragCancel: () {
        if (_moving != null) setState(() => _moving = null);
      },
      onHorizontalDragEnd: (_) {
        final to = _landing;
        setState(() => _moving = null);
        if (to != null) widget.onMove?.call(f, to < 0 ? null : _field(to));
      },
      child: child,
    ),
  );

  @override
  void dispose() {
    // Another sheet may have taken its place already.
    if (widget.link case final link? when link._start == _start) {
      link
        .._start = null
        .._resume = null
        .._fold = null
        .._go = null;
    }
    _peek.dispose();
    _text.dispose();
    _textFocus.dispose();
    _keys.dispose();
    _seenChanged.dispose();
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  /// [first] stays at the left edge as the sheet scrolls across, with a
  /// stronger line at its right once others pass under it.
  /// [framed]: a picked cell's outline is there instead.
  Widget _pinned(Widget first, Color colour, {bool framed = false}) {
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
            foregroundDecoration: framed
                ? null
                : BoxDecoration(
                    border: Border(
                      right: BorderSide(
                        color: x > 0
                            ? c.textMuted.withValues(alpha: .5)
                            : c.border,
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

  /// The sheet, [width] wide or as wide as the page if that's more, with
  /// the scrollbar for its records at the page's right edge, between the
  /// headings ([top]) and the summaries ([bottom]).
  Widget _scrolls({
    required double room,
    required double top,
    required double bottom,
    required double width,
    required Widget Function(double page) builder,
  }) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      // What a scrollbar keeps clear of.
      data: media.copyWith(
        padding: EdgeInsets.only(top: top, bottom: bottom),
      ),
      child: Scrollbar(
        key: const ValueKey('grid-down-bar'),
        controller: _down,
        thumbVisibility: true,
        // The records' list, inside what scrolls sideways.
        notificationPredicate: (n) =>
            n.depth == 1 && n.metrics.axis == Axis.vertical,
        child: MediaQuery(
          data: media,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            // The last column can be moved clear of the scrollbar.
            child: builder(math.max(room, width + _barRoom)),
          ),
        ),
      ),
    );
  }

  static const _barRoom = 12.0;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _sheet(context, box.maxWidth));

  /// What the others were last told of where the person is.
  ((String, int)?, bool) _told = (null, false);

  void _tell() {
    final now = (_at, _typing != null);
    if (now == _told) return;
    _told = now;
    widget.editing?.here(_at?.$1, _at?.$2, editing: now.$2);
  }

  /// The sheet in a page [room] wide.
  Widget _sheet(BuildContext context, double room) {
    _tell();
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
    final touch = gridTouch;
    final numbers = _numberWidth * grow, opening = _openWidth * grow;
    // It stays in place: however wide it was made, the others need room.
    widths[name.id] = math.min(
      widths[name.id]!,
      math.max(gridMinWidth * grow, room * .6 - numbers),
    );
    double widthOf(GridField f) => widths[f.id]!;
    final pinnedWidth = numbers + widthOf(name);
    final plus = widget.onAddField == null ? 0.0 : 48 * grow;
    final width = rest.fold<double>(
      pinnedWidth + plus,
      (s, f) => s + widthOf(f),
    );
    // Where each column is, for whoever else is in it.
    final spots = <int, (double, double)>{};
    final shownColumns = {for (final f in rest) f.id};
    var left = pinnedWidth;
    for (final f in rest) {
      spots[f.id] = (left, widthOf(f));
      left += widthOf(f);
    }
    final small = theme.textTheme.labelSmall!;

    final lines = config.height.lines;
    final rowHeight = math.max(
      lines * scaler.scale(18) + (lines == 1 ? 14 : 18),
      // A finger needs more than a pointer.
      gridTouch ? 42.0 : 0.0,
    );
    final groupHeight = scaler.scale(34) + 17;
    // One line, however tall the records are.
    final addHeight = math.max(scaler.scale(18) + 14, gridTouch ? 42.0 : 0.0);
    const gap = 8.0;

    final groupColour = dark ? c.neutralBg : c.fill;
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
    // Under each cell by itself, so it doesn't run over a picked one's edge.
    final under = BoxDecoration(border: Border(bottom: line));
    final downUnder = BoxDecoration(
      border: Border(right: line, bottom: line),
    );
    final down = BoxDecoration(border: Border(right: line));

    double heightOf(Object item) => switch (item) {
      GridGroup() => groupHeight,
      _Gap() => gap,
      _Add() => addHeight,
      _ => rowHeight,
    };
    _heightOf = heightOf;
    _widths = widths;
    _pinnedWidth = pinnedWidth;
    _numbers = numbers;
    _room = room;
    final sight = _inSight();
    // (Scrolling tells the records by itself; this is a change it didn't.)
    final otherColumns = sight != _seen;
    _seen = sight;
    // A narrower sheet may have moved back by itself.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _lookAcross();
    });
    final before = _pickedNow(_range), was = _range;
    _layOut();
    final items = _items;
    // All as tall: where each one is needn't be added up.
    final even =
        widget.groups == null &&
        (widget.onAdd == null || addHeight == rowHeight);
    final columnOf = {for (final (i, f) in widget.columns.indexed) f.id: i};
    if (_at case (final rec, _)?) {
      if (_rowAt.containsKey(rec)) {
        _left = null;
      } else if (was != null && _rangeOf == (_at, _to)) {
        _left = (was.top, was.left);
      }
    }
    _columnsNow = [for (final f in widget.columns) f.id];
    var picked = _rangeNow();
    // Rows moved between the corners, or away: only the first cell stays
    // picked, so Delete or a paste never reaches others.
    if (_to != null &&
        _rangeOf == (_at, _to) &&
        !listEquals(before, _pickedNow(picked))) {
      _to = null;
      picked = _rangeNow();
    }
    final range = _range = picked;
    _rangeOf = (_at, _to);
    final several =
        range != null &&
        (range.top != range.bottom || range.left != range.right);
    final square = range != null && _mayFill(range);
    final fillTo = _fillTo;
    final drawnFor = (
      (widget, theme, scaler, room, touch),
      (_dragging, _rowAt),
    );
    if (otherColumns || _drawnFor != drawnFor) {
      _drawnFor = drawnFor;
      _drawn.clear();
    }

    final editing = widget.editing;
    bool filled(int y) =>
        range != null &&
        fillTo != null &&
        (y > range.bottom && y <= fillTo || y < range.top && y >= fillTo);

    // All that a record shows of what is picked, ticked and typed in.
    Object stateOf(GridRow r) {
      final y = _rowAt[r.rec]!;
      return (
        _ticked.contains(r.rec),
        _at?.$1 == r.rec ? _at!.$2 : null,
        _typing?.row.rec == r.rec ? _typing!.field.id : null,
        range == null || y < range.top || y > range.bottom
            ? null
            : (
                range.left,
                range.right,
                y == range.top,
                y == range.bottom,
                several,
                square,
              ),
        range != null && filled(y) ? (range.left, range.right) : null,
      );
    }

    // The columns in sight past the name, as [make] draws them; [kept] is
    // always there, and [after] comes after the last one.
    Widget inSight(
      Widget Function(GridField f) make, {
      int? kept,
      List<Widget> after = const [],
    }) {
      // Kept: a column coming in sight leaves the others as they are.
      final made = List<Widget?>.filled(rest.length, null);
      return ListenableBuilder(
        listenable: _seenChanged,
        builder: (context, _) {
          final (first, last) = _inSight();
          final shown = <Widget>[];
          var space = pinnedWidth;
          for (final (i, f) in rest.indexed) {
            if (i >= first && i <= last || f.id == kept) {
              if (space > 0) shown.add(SizedBox(width: space));
              shown.add(made[i] ??= make(f));
              space = 0;
            } else {
              space += widthOf(f);
            }
          }
          return Row(
            children: [
              ...shown,
              SizedBox(width: space),
              ...after,
            ],
          );
        },
      );
    }

    Widget cell(
      GridField f,
      GridRow r,
      Widget child, {
      Color? colour,
      bool over = false,
    }) {
      final y = _rowAt[r.rec]!, x = columnOf[f.id]!;
      final inside =
          range != null &&
          y >= range.top &&
          y <= range.bottom &&
          x >= range.left &&
          x <= range.right;
      final filling =
          range != null && x >= range.left && x <= range.right && filled(y);
      if (gridCellHas(f, r[f], widget.terms, widget.words)) {
        colour = Color.alphaBlend(
          gridFoundTint.withValues(
            alpha: widget.found == (r.rec, f.id)
                ? (dark ? .55 : .85)
                : (dark ? .24 : .34),
          ),
          colour ?? c.surface,
        );
      }
      if (several && inside && _at != (r.rec, f.id) || filling) {
        colour = Color.alphaBlend(
          _picked.withValues(alpha: .1),
          colour ?? c.surface,
        );
      }
      final wide = f.type == GridType.checkbox;
      final picked = editing != null && _at == (r.rec, f.id);
      final typing =
          picked && _typing?.row.rec == r.rec && _typing?.field.id == f.id;
      if (typing) {
        child = TextField(
          key: const ValueKey('grid-cell-text'),
          controller: _text,
          focusNode: _textFocus,
          keyboardType: gridKeyboard(f),
          textAlign: f.type.isNumber ? TextAlign.right : TextAlign.left,
          style: theme.textTheme.bodySmall?.copyWith(
            color: c.text,
            fontSize: AppText.cell.fontSize,
            height: 1.35,
          ),
          // Picked in full, or not (typed over), as it was opened.
          selectAllOnFocus: false,
          // The cell's own outline is enough.
          decoration: const InputDecoration(
            isCollapsed: true,
            contentPadding: EdgeInsets.zero,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
          onSubmitted: (_) => _finish(stay: true),
        );
      } else if (wide && editing != null && gridCanEdit(f)) {
        // As there: a box only on the record pointed at, else just the tick.
        final on = r[f] == true;
        final boxed = over || picked || touch;
        child = Semantics(
          checked: on,
          label: on ? 'Ticked' : 'Not ticked',
          excludeSemantics: true,
          child: GestureDetector(
            key: ValueKey('grid-tick-${r.rec}-${f.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _tapBox(r, f),
            child: Container(
              width: 22,
              height: 22,
              decoration: boxed
                  ? BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(Dt.rTag),
                      border: Border.all(color: c.border),
                    )
                  : null,
              alignment: Alignment.center,
              child: on ? child : null,
            ),
          ),
        );
      }
      // A list opens from the picked cell: a click anywhere on it does that.
      if (picked &&
          !several &&
          gridCanEdit(f) &&
          (f.type.isChoice ||
              f.type == GridType.links && editing.opens(f.linkTable)) &&
          widthOf(f) >= 80 * grow) {
        child = Row(
          crossAxisAlignment: lines == 1
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: lines == 1
                    ? Alignment.centerLeft
                    : Alignment.topLeft,
                heightFactor: 1,
                child: child,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.expand_more,
              key: const ValueKey('grid-cell-arrow'),
              size: 18,
              color: c.text,
            ),
          ],
        );
      }
      Widget box = Container(
        key: picked ? _cellKey : null,
        width: widthOf(f),
        height: double.infinity,
        color: typing ? c.surface : colour,
        foregroundDecoration: picked && !several
            ? BoxDecoration(border: Border.all(color: _picked, width: 2))
            : inside
            ? BoxDecoration(
                border: Border(
                  top: y == range.top ? _edge : BorderSide.none,
                  bottom: y == range.bottom ? _edge : line,
                  left: x == range.left ? _edge : BorderSide.none,
                  right: x == range.right ? _edge : line,
                ),
              )
            : identical(f, name)
            ? under
            : downUnder,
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
      if (editing == null) {
        // A click opens the record; the other button says what can be done.
        return GestureDetector(
          key: ValueKey('grid-cell-${r.rec}-${f.id}'),
          onSecondaryTapUp: (d) => _menu(r, f, d.globalPosition),
          child: box,
        );
      }
      if (square && y == range.bottom && x == range.right) {
        box = Stack(
          children: [
            box,
            Positioned(
              right: 0,
              bottom: 0,
              child: MouseRegion(
                cursor: SystemMouseCursors.precise,
                child: Container(
                  key: const ValueKey('grid-fill'),
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: c.surface,
                    border: Border.all(color: _picked, width: 1.5),
                    borderRadius: BorderRadius.circular(Dt.rMark),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return GestureDetector(
        key: ValueKey('grid-cell-${r.rec}-${f.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: typing ? null : () => _tap(r, f),
        onSecondaryTapUp: typing ? null : (d) => _menu(r, f, d.globalPosition),
        child: box,
      );
    }

    Widget heading(GridField f) {
      final sort = config.sorts.where((s) => s.field == f.id).firstOrNull;
      final use = uses[f.id];
      final base = widthOf(f) / grow;
      final first = identical(f, name);
      final moving = _moving?.field == f.id;
      return Container(
        key: ValueKey(('heading', f.id)),
        foregroundDecoration: _landing == f.id
            ? const BoxDecoration(
                border: Border(left: BorderSide(color: _picked, width: 3)),
              )
            : null,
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
                  color: moving
                      ? Color.alphaBlend(
                          _picked.withValues(alpha: .12),
                          c.surface,
                        )
                      : use == null
                      ? null
                      : gridUseTint(
                          context,
                          use,
                          c.surface,
                        ).withValues(alpha: .5),
                  border: identical(f, name) ? null : Border(right: line),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: _headingGestures(
                  f,
                  first: first,
                  child: Row(
                    children: [
                      // Too narrow for all of it: its name first.
                      if (base >= 90) ...[
                        Icon(
                          f.sensitive
                              ? Icons.lock_outline
                              : gridTypeIcon(f.type),
                          size: 15,
                          color: c.textMuted,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          f.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: small.copyWith(
                            color: c.text,
                            fontSize: AppText.cell.fontSize,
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
                  onDoubleTap: widget.onFit == null
                      ? null
                      : () => widget.onFit!(f),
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

    final headerHeight = scaler.scale(32) + 12;
    // The sideways scrollbar runs under it.
    final summaryHeight = widget.onSummary == null
        ? 0.0
        : scaler.scale(18) + 24;
    final ticks = _tickedNow.length;
    final header = _keep(
      #header,
      (_moving, _landing, ticks == 0, ticks == widget.rows.length),
      () => Material(
        color: c.surface,
        child: Container(
          height: headerHeight,
          foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
          child: Stack(
            children: [
              inSight(
                heading,
                kept: _moving?.field ?? _dragging?.$1,
                after: [
                  // Dropped here: after the last one.
                  if (_landing == -1) Container(width: 3, color: _picked),
                  if (widget.onAddField case final add?)
                    SizedBox(
                      width: plus,
                      height: double.infinity,
                      child: Tooltip(
                        message: 'Add a field',
                        child: InkWell(
                          key: const ValueKey('grid-add-field'),
                          onTap: add,
                          child: Icon(Icons.add, size: 18, color: c.textMuted),
                        ),
                      ),
                    ),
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
                        SizedBox(
                          width: numbers,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: SizedBox(
                              width: numbers - opening - 6,
                              child: _tickAll(c),
                            ),
                          ),
                        ),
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
      ),
    );

    Widget record(GridRow r) => _HoverRow(
      key: ValueKey('grid-row-${r.rec}'),
      // Changed here: a click picks a cell, and the number opens it.
      onTap: editing == null ? () => widget.onOpen(r) : null,
      builder: (over) {
        final ticked = _ticked.contains(r.rec);
        final here = over || editing != null && _at?.$1 == r.rec;
        Color colour(GridField f) {
          final base = tints[f.id] ?? c.surface;
          return ticked
              ? Color.alphaBlend(_picked.withValues(alpha: .09), base)
              : over
              ? Color.alphaBlend(c.text.withValues(alpha: .04), base)
              : base;
        }

        final plain = ticked
            ? Color.alphaBlend(_picked.withValues(alpha: .09), c.surface)
            : over
            ? Color.alphaBlend(c.text.withValues(alpha: .04), c.surface)
            : c.surface;
        final up = lines == 1 ? Alignment.center : Alignment.topCenter;
        final room = EdgeInsets.only(top: lines == 1 ? 0 : 7);
        final y = _rowAt[r.rec]!;
        final framed =
            editing != null &&
            range != null &&
            y >= range.top &&
            y <= range.bottom &&
            range.left == 0 &&
            range.right == 0;
        return Stack(
          children: [
            inSight(
              (f) => cell(
                f,
                r,
                GridCell(
                  field: f,
                  value: r[f],
                  words: widget.words,
                  lines: lines,
                ),
                colour: colour(f),
                over: over,
              ),
              // The picked cell is always there: it may be being typed in.
              kept: _at?.$1 == r.rec ? _at!.$2 : null,
              after: [
                if (plus > 0)
                  Container(width: plus, foregroundDecoration: under),
              ],
            ),
            Positioned.fill(
              child: GridHereRow(table: widget.table, rec: r.rec, spots: spots),
            ),
            _pinned(
              SizedBox(
                width: pinnedWidth,
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: numbers,
                          height: double.infinity,
                          foregroundDecoration: under,
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  key: ValueKey('grid-number-${r.rec}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _tick(r),
                                  onSecondaryTapUp: (d) =>
                                      _menu(r, null, d.globalPosition),
                                  child: GridRowDot(
                                    table: widget.table,
                                    rec: r.rec,
                                    padding: room,
                                    alignment: up,
                                    long: _numberOf[r]! > 99,
                                    child: Align(
                                      alignment: up,
                                      // Under the pointer: a box to tick.
                                      child: ticked || over && !touch
                                          ? _TickBox(
                                              on: ticked,
                                              label: 'Tick record',
                                            )
                                          : Text(
                                              '${_numberOf[r]}',
                                              maxLines: 1,
                                              style: Dt.tab(small)
                                                  .copyWith(color: c.textMuted),
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 6,
                                child: switch (gridRowColor(
                                  widget.colorBy,
                                  r,
                                )) {
                                  final color? => Padding(
                                    key: ValueKey('grid-color-${r.rec}'),
                                    padding: const EdgeInsets.fromLTRB(
                                      1,
                                      5,
                                      1,
                                      5,
                                    ),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: color,
                                        borderRadius: BorderRadius.circular(
                                          Dt.rMark,
                                        ),
                                      ),
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                  null => null,
                                },
                              ),
                              Tooltip(
                                message: 'Expand record',
                                waitDuration: const Duration(milliseconds: 600),
                                child: GestureDetector(
                                  key: ValueKey('grid-open-${r.rec}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => widget.onOpen(r),
                                  child: SizedBox(
                                    width: opening,
                                    height: double.infinity,
                                    child: Padding(
                                      padding: room,
                                      child: Align(
                                        alignment: up,
                                        child: GridRowCount(
                                          // Pointed at: how to open it instead.
                                          table: over && !touch
                                              ? null
                                              : widget.table,
                                          rec: r.rec,
                                          child: here || touch
                                              ? Icon(
                                                  Icons.open_in_full,
                                                  size: 14,
                                                  color: here
                                                      ? _picked
                                                      : c.textMuted.withValues(
                                                          alpha: .7,
                                                        ),
                                                  semanticLabel:
                                                      'Open the record',
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        cell(
                          name,
                          r,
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
                          over: over,
                        ),
                      ],
                    ),
                    Positioned.fill(
                      child: GridHereRow(
                        table: widget.table,
                        rec: r.rec,
                        spots: const {},
                        // Also whoever is in the record, or in a column that
                        // isn't in this view.
                        others: (
                          spot: (numbers, widthOf(name)),
                          all: shownColumns,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              plain,
              framed: framed,
            ),
          ],
        );
      },
    );

    GridSum? sumOf(GridField f) =>
        switch (GridSum.named(config.summary[f.id])) {
          final sum? when GridSum.of(f.type).contains(sum) => sum,
          _ => null,
        };
    Widget sumText(GridSum sum, GridField f, List<GridRow> rows) {
      final value = _sum(sum, f, rows);
      final style = Dt.tab(small);
      TextSpan text(bool named) => TextSpan(
        text: named ? '${sum.label}  ' : '',
        style: style.copyWith(color: c.textMuted),
        children: [
          TextSpan(
            text: value,
            style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
          ),
        ],
      );
      return Semantics(
        label: '${sum.label} $value',
        excludeSemantics: true,
        child: LayoutBuilder(
          builder: (context, box) {
            // No room for both: the figure, not its name.
            final both = TextPainter(
              text: text(true),
              textDirection: Directionality.of(context),
              textScaler: scaler,
            )..layout();
            final fits = both.width <= box.maxWidth;
            both.dispose();
            return Text.rich(
              text(fits),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
      );
    }

    Widget summary(GridField f) {
      final sum = sumOf(f);
      return SizedBox(
        key: ValueKey(('summary', f.id)),
        width: widthOf(f),
        height: double.infinity,
        child: PopupMenuButton<GridSum?>(
          key: ValueKey('grid-sum-${f.id}'),
          tooltip: sum == null
              ? 'Summary of ${f.name}'
              : '${sum.label}: ${_sum(sum, f, widget.rows)}',
          position: PopupMenuPosition.over,
          enabled: widget.onSummary != null,
          // A null answer is the menu being closed: "None" runs by itself.
          onSelected: (s) => widget.onSummary?.call(f, s),
          itemBuilder: (_) => [
            PopupMenuItem(
              key: const ValueKey('grid-sum-none'),
              height: Dt.menuRow,
              onTap: () => widget.onSummary?.call(f, null),
              child: const Text('None'),
            ),
            for (final s in GridSum.of(f.type))
              PopupMenuItem(
                key: ValueKey('grid-sum-${s.name}'),
                value: s,
                height: Dt.menuRow,
                child: Row(
                  children: [
                    Expanded(child: Text(s.label)),
                    if (s == sum) Icon(Icons.check, size: 16, color: c.accent),
                  ],
                ),
              ),
          ],
          child: _HoverText(
            hint: 'Summary',
            child: sum == null ? null : sumText(sum, f, widget.rows),
          ),
        ),
      );
    }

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
            onSecondaryTapUp: (d) => _groupMenu(d.globalPosition),
            child: Container(
              foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
              child: Stack(
                children: [
                  inSight(
                    (f) => Container(
                      width: widthOf(f),
                      foregroundDecoration: down,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.centerRight,
                      child: switch (sumOf(f)) {
                        final sum? => sumText(sum, f, g.rows),
                        null => null,
                      },
                    ),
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
                                      groupedBy,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: small.copyWith(
                                        color: c.textMuted,
                                        fontSize: AppText.smallest.fontSize,
                                        height: 1.2,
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
                                                  fontSize:
                                                      AppText.cell.fontSize,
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

    Widget addRow(_Add add) => Material(
      color: c.surface,
      child: InkWell(
        key: ValueKey('grid-add-${add.group?.key ?? 'end'}'),
        onTap: () => _addTo(add.group),
        child: Container(
          foregroundDecoration: BoxDecoration(border: Border(bottom: line)),
          alignment: Alignment.centerLeft,
          child: _pinned(
            SizedBox(
              width: pinnedWidth,
              height: double.infinity,
              child: Row(
                children: [
                  SizedBox(
                    width: numbers,
                    child: Icon(Icons.add, size: 17, color: c.textMuted),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'Add record',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                          fontSize: AppText.cell.fontSize,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Colors.transparent,
          ),
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: line),
      ),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: _scrolls(
                    room: room,
                    top: headerHeight,
                    bottom: summaryHeight,
                    width: width,
                    builder: (page) => Scrollbar(
                      controller: _across,
                      thumbVisibility: true,
                      notificationPredicate: (n) => n.depth == 0,
                      child: SingleChildScrollView(
                        key: const ValueKey('grid-across'),
                        controller: _across,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: page,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              header,
                              Expanded(
                                child: Focus(
                                  focusNode: _keys,
                                  canRequestFocus: editing != null,
                                  onKeyEvent: _sheetKey,
                                  child: Listener(
                                    onPointerDown: _pointerDown,
                                    onPointerMove: _pointerMove,
                                    onPointerUp: _pointerUp,
                                    onPointerCancel: _pointerUp,
                                    onPointerHover: _peek.hover,
                                    child: GestureDetector(
                                      // A mouse has its right button, and
                                      // picks cells while it is held.
                                      supportedDevices: const {
                                        PointerDeviceKind.touch,
                                        PointerDeviceKind.stylus,
                                      },
                                      onLongPressStart: _held,
                                      child: ListView.builder(
                                        key: const ValueKey('grid-rows'),
                                        controller: _down,
                                        physics:
                                            const AlwaysScrollableScrollPhysics(),
                                        itemExtent: even ? rowHeight : null,
                                        itemExtentBuilder: even
                                            ? null
                                            : (i, _) => i >= items.length
                                                  ? null
                                                  : heightOf(items[i]),
                                        // Clear of the sideways scrollbar.
                                        padding: EdgeInsets.only(
                                          bottom: widget.onSummary == null
                                              ? 14
                                              : 0,
                                        ),
                                        itemCount: items.length,
                                        itemBuilder: (context, i) =>
                                            _later(items[i])
                                            ? const SizedBox.expand()
                                            : _keep(
                                                items[i],
                                                switch (items[i]) {
                                                  final GridRow r => stateOf(r),
                                                  _ => null,
                                                },
                                                // Its lines end with the columns.
                                                () => Align(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: SizedBox(
                                                    width: width,
                                                    height: double.infinity,
                                                    child: switch (items[i]) {
                                                      final GridGroup g =>
                                                        group(g),
                                                      final GridRow r => record(
                                                        r,
                                                      ),
                                                      final _Add a => addRow(a),
                                                      _ => Container(
                                                        decoration:
                                                            BoxDecoration(
                                                              color:
                                                                  groupColour,
                                                              border: Border(
                                                                bottom: line,
                                                              ),
                                                            ),
                                                      ),
                                                    },
                                                  ),
                                                ),
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (widget.onSummary != null)
                                _keep(
                                  #summary,
                                  null,
                                  () => Container(
                                    key: const ValueKey('grid-summary'),
                                    height: summaryHeight,
                                    padding: const EdgeInsets.only(bottom: 12),
                                    decoration: BoxDecoration(
                                      color: c.surface,
                                      border: Border(top: line),
                                    ),
                                    child: Stack(
                                      children: [
                                        inSight(summary),
                                        _pinned(
                                          Material(
                                            color: c.surface,
                                            child: SizedBox(
                                              width: pinnedWidth,
                                              child: Row(
                                                children: [
                                                  SizedBox(width: numbers),
                                                  summary(name),
                                                ],
                                              ),
                                            ),
                                          ),
                                          c.surface,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Under the headings, which stay.
                if (widget.rows.isEmpty)
                  Positioned.fill(
                    top: headerHeight + (widget.onAdd == null ? 0 : addHeight),
                    bottom: summaryHeight,
                    child: Center(
                      child: SingleChildScrollView(child: widget.empty),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            constraints: BoxConstraints(minHeight: scaler.scale(18) + 18),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(border: Border(top: line)),
            child: _tickedNow.isNotEmpty
                ? _tickedBar(c, theme)
                : several
                ? GridTotalsBar(
                    rows: _rowsNow,
                    top: range.top,
                    bottom: range.bottom,
                    fields: _fieldsOf(range),
                    words: widget.words,
                    footer: widget.footer,
                  )
                : widget.footer,
          ),
        ],
      ),
    );
  }
}

class _Bell extends ChangeNotifier {
  void ring() => notifyListeners();
}

/// A record's row: shaded under the pointer, the name that stays in place
/// included.
class _HoverRow extends StatefulWidget {
  const _HoverRow({super.key, required this.onTap, required this.builder});

  /// None: its cells take the clicks.
  final VoidCallback? onTap;
  final Widget Function(bool over) builder;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => Material(
    color: context.clarity.surface,
    child: widget.onTap == null
        ? MouseRegion(
            onEnter: (_) => setState(() => _on = true),
            onExit: (_) => setState(() => _on = false),
            child: widget.builder(_on),
          )
        : InkWell(
            onTap: widget.onTap,
            onHover: (on) => setState(() => _on = on),
            onFocusChange: (on) => setState(() => _on = on),
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            child: widget.builder(_on),
          ),
  );
}

/// A small box to tick, as Airtable draws one.
class _TickBox extends StatelessWidget {
  const _TickBox({required this.on, required this.label, this.some = false});
  final bool on;

  /// Some, but not all.
  final bool some;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Semantics(
      checked: on,
      label: label,
      child: Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          color: on || some ? _picked : c.surface,
          borderRadius: BorderRadius.circular(Dt.rMark),
          border: on || some
              ? null
              : Border.all(color: c.textMuted.withValues(alpha: .6)),
        ),
        child: on || some
            ? Icon(on ? Icons.check : Icons.remove, size: 13, color: c.onAccent)
            : null,
      ),
    );
  }
}

/// What a column says under the sheet, or [hint] under the pointer.
class _HoverText extends StatefulWidget {
  const _HoverText({required this.hint, this.child});
  final String hint;
  final Widget? child;

  @override
  State<_HoverText> createState() => _HoverTextState();
}

class _HoverTextState extends State<_HoverText> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _on = true),
    onExit: (_) => setState(() => _on = false),
    child: Container(
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.centerRight,
      child:
          widget.child ??
          (_on
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Text(
                        widget.hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: context.clarity.textMuted),
                      ),
                    ),
                    Icon(
                      Icons.expand_more,
                      size: 14,
                      color: context.clarity.textMuted,
                    ),
                  ],
                )
              : null),
    ),
  );
}
