import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import 'grid_cells.dart';
import 'grid_editing.dart';

/// A table as a sheet, laid out as in Airtable: the record's name stays in
/// place while the other columns scroll sideways, each heading has a menu,
/// the columns sorted, grouped or filtered by are tinted, and the number of
/// records runs along the bottom.
///
/// With [editing], cells are changed as there too: a click picks a cell, a
/// second one (or Enter, or typing) changes it, the arrows and Tab move
/// about, Delete empties, and Ctrl+C, V and Z copy, paste and undo.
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

const _picked = Color(0xFF166EE1);

class _GridSheetState extends State<GridSheet> {
  final _across = ScrollController();
  final _down = ScrollController();

  /// Groups folded away.
  final _folded = <String>{};

  /// The column being made wider or narrower, and how wide it is now.
  (int, double)? _dragging;

  static const _numberWidth = 54.0;

  /// The cell picked: the record's id and the column's.
  (String, int)? _at;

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
  double Function(Object item) _heightOf = (_) => 0;
  Map<int, double> _widths = const {};
  double _pinnedWidth = 0;

  @override
  void initState() {
    super.initState();
    _textFocus.addListener(() {
      // Left by a click elsewhere: saved.
      if (!_textFocus.hasFocus && _typing != null) _finish();
    });
  }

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
    setState(() => _at = (r.rec, f.id));
    _keys.requestFocus();
  }

  void _tap(GridRow r, GridField f) =>
      _at == (r.rec, f.id) ? _change(r, f) : _pick(r, f);

  /// Starts changing a cell, with [typed] in place of what it holds.
  Future<void> _change(GridRow r, GridField f, {String? typed}) async {
    final editing = widget.editing;
    if (editing == null) return;
    if (gridTyped(f) &&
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
        _typing = (row: r, field: f);
      });
      _textFocus.requestFocus();
      return;
    }
    await editing.ask(context, r, f, near: _cellRect(r, f));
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
        if (_finish(stay: true)) _move(down: back ? -1 : 1);
      case LogicalKeyboardKey.tab:
        if (_finish(stay: true)) _move(right: back ? -1 : 1);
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
    if (ctrl && key == LogicalKeyboardKey.keyZ) {
      editing.undo();
      return KeyEventResult.handled;
    }
    final at = _picking;
    if (at == null) {
      // Come to with Tab: the arrows start at the top.
      final first = _items.whereType<GridRow>().firstOrNull;
      if (key != LogicalKeyboardKey.arrowDown || first == null) {
        return KeyEventResult.ignored;
      }
      _pick(first, widget.columns.first);
      _reveal();
      return KeyEventResult.handled;
    }
    final (row, field) = at;
    if (ctrl) {
      if (key == LogicalKeyboardKey.keyC) {
        Clipboard.setData(
          ClipboardData(text: editing.words.text(field, row[field])),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV && event is KeyDownEvent) {
        _paste(row, field);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final shift = keyboard.isShiftPressed;
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        _move(down: 1);
      case LogicalKeyboardKey.arrowUp:
        _move(down: -1);
      case LogicalKeyboardKey.arrowRight:
        _move(right: 1);
      case LogicalKeyboardKey.arrowLeft:
        _move(right: -1);
      case LogicalKeyboardKey.tab:
        // Out of the sheet at its ends.
        if (!_move(right: shift ? -1 : 1)) return KeyEventResult.ignored;
      case _ when event is! KeyDownEvent:
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.escape:
        setState(() => _at = null);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.f2:
        _change(row, field);
      case LogicalKeyboardKey.space:
        widget.onOpen(row);
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        if (gridCanEdit(field)) editing.save(row, {field: null});
      default:
        final typed = event.character;
        if (typed == null ||
            typed.isEmpty ||
            typed.codeUnitAt(0) < 0x20 ||
            !gridTyped(field) ||
            !gridCanEdit(field) ||
            field.type == GridType.longText) {
          return KeyEventResult.ignored;
        }
        _change(row, field, typed: typed);
    }
    return KeyEventResult.handled;
  }

  Future<void> _paste(GridRow row, GridField field) async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    if (!gridCanEdit(field)) {
      widget.editing?.say('This can’t be pasted into.');
      return;
    }
    try {
      // A cell copied from a spreadsheet ends with a new line.
      final value = gridParse(field, text.replaceFirst(RegExp(r'\r?\n$'), ''));
      widget.editing?.save(row, {field: value});
    } on FormatException catch (e) {
      widget.editing?.say(e.message);
    }
  }

  /// Picks the next cell that way. False at the edge.
  bool _move({int down = 0, int right = 0}) {
    final at = _at;
    _keys.requestFocus();
    if (at == null) return false;
    final rows = [
      for (final x in _items)
        if (x is GridRow) x,
    ];
    final y = rows.indexWhere((r) => r.rec == at.$1);
    final x = widget.columns.indexWhere((f) => f.id == at.$2);
    if (y < 0 || x < 0) return false;
    final ny = y + down, nx = x + right;
    if (ny < 0 || ny >= rows.length || nx < 0 || nx >= widget.columns.length) {
      return false;
    }
    setState(() => _at = (rows[ny].rec, widget.columns[nx].id));
    _reveal();
    return true;
  }

  /// Scrolls just enough to see the picked cell.
  void _reveal() {
    final at = _picking;
    if (at == null) return;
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
      if (x is GridRow && x.rec == at.$1.rec) {
        into(_down, top, top + _heightOf(x), 0);
        break;
      }
      top += _heightOf(x);
    }
    // The name is always in sight.
    if (at.$2.id == widget.columns.first.id) return;
    var left = _pinnedWidth;
    for (final f in widget.columns.skip(1)) {
      final w = _widths[f.id] ?? 0;
      if (f.id == at.$2.id) {
        into(_across, left, left + w, _pinnedWidth);
        return;
      }
      left += w;
    }
  }

  /// Adds a record and starts on its name.
  Future<void> _addTo(GridGroup? group) async {
    final rec = await widget.onAdd?.call(group);
    if (rec == null || !mounted) return;
    if (group != null) setState(() => _folded.remove(group.key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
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

  @override
  void dispose() {
    _text.dispose();
    _textFocus.dispose();
    _keys.dispose();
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
    final plus = widget.onAddField == null ? 0.0 : 48 * grow;
    final width = rest.fold<double>(
      pinnedWidth + plus,
      (s, f) => s + widthOf(f),
    );
    final small = theme.textTheme.labelSmall!;

    final lines = config.height.lines;
    final rowHeight = math.max(
      lines * scaler.scale(18) + (lines == 1 ? 14 : 18),
      // A finger needs more than a pointer.
      gridTouch ? 42.0 : 0.0,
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

    final editing = widget.editing;
    Widget cell(GridField f, GridRow r, Widget child, {Color? colour}) {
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
            fontSize: 13,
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
      } else if (wide && editing != null && gridCanEdit(f) && r[f] == null) {
        child = Icon(
          Icons.check_box_outline_blank,
          size: 17,
          color: c.textMuted.withValues(alpha: .55),
          semanticLabel: 'Not ticked',
        );
      }
      final box = Container(
        key: picked ? _cellKey : null,
        width: widthOf(f),
        height: double.infinity,
        color: typing ? c.surface : colour,
        foregroundDecoration: picked
            ? BoxDecoration(border: Border.all(color: _picked, width: 2))
            : identical(f, name)
            ? null
            : down,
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
      if (editing == null) return box;
      return GestureDetector(
        key: ValueKey('grid-cell-${r.rec}-${f.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: typing ? null : () => _tap(r, f),
        child: box,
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
          if (!_folded.contains(g.key)) ...[
            ...g.rows,
            if (widget.onAdd != null) _Add(g),
          ],
        ]
      else ...[...widget.rows, if (widget.onAdd != null) const _Add(null)],
    ];
    double heightOf(Object item) => switch (item) {
      GridGroup() => groupHeight,
      _Gap() => gap,
      _ => rowHeight,
    };
    _items = items;
    _heightOf = heightOf;
    _widths = widths;
    _pinnedWidth = pinnedWidth;
    // Records are numbered as they're shown, past the headings.
    final numberOf = <GridRow, int>{
      for (final (i, r) in widget.rows.indexed) r: i + 1,
    };

    Widget record(GridRow r) => _HoverRow(
      key: ValueKey('grid-row-${r.rec}'),
      // Changed here: a click picks a cell, and the number opens it.
      onTap: editing == null ? () => widget.onOpen(r) : null,
      builder: (over) {
        final opens = over || editing != null && _at?.$1 == r.rec;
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
                      r,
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
                        child: GestureDetector(
                          key: ValueKey('grid-open-${r.rec}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: editing == null
                              ? null
                              : () => widget.onOpen(r),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: lines == 1 ? 0 : 8,
                                ),
                                child: Align(
                                  alignment: lines == 1
                                      ? Alignment.center
                                      : Alignment.topCenter,
                                  // Under the pointer: it opens.
                                  child: opens
                                      ? Icon(
                                          Icons.open_in_full,
                                          size: 14,
                                          color: c.textMuted,
                                          semanticLabel: 'Open the record',
                                        )
                                      : Text(
                                          '${numberOf[r]}',
                                          maxLines: 1,
                                          style: Dt.tab(small)
                                              .copyWith(color: c.textMuted),
                                        ),
                                ),
                              ),
                              if (gridRowColor(widget.colorBy, r)
                                  case final color?)
                                Positioned(
                                  key: ValueKey('grid-color-${r.rec}'),
                                  right: 3,
                                  top: 5,
                                  bottom: 5,
                                  width: 4,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: color,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                            ],
                          ),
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
                          fontSize: 13,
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
                              child: Focus(
                                focusNode: _keys,
                                canRequestFocus: editing != null,
                                onKeyEvent: _sheetKey,
                                child: ListView.builder(
                                  key: const ValueKey('grid-rows'),
                                  controller: _down,
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  itemExtentBuilder: (i, _) => i >= items.length
                                      ? null
                                      : heightOf(items[i]),
                                  // Clear of the sideways scrollbar.
                                  padding: const EdgeInsets.only(bottom: 14),
                                  itemCount: items.length,
                                  itemBuilder: (context, i) =>
                                      switch (items[i]) {
                                        final GridGroup g => group(g),
                                        final GridRow r => record(r),
                                        final _Add a => addRow(a),
                                        _ => Container(
                                          decoration: BoxDecoration(
                                            color: groupColour,
                                            border: Border(bottom: line),
                                          ),
                                        ),
                                      },
                                ),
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
