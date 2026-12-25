import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import 'grid_editing.dart' show gridSay;

/// A cell to read in full: where it is on the screen, and what it says.
typedef GridPeeked = ({Rect at, String title, String text});

/// All of what a cell says, beside it, when the mouse rests on one that is
/// cut off. It goes away with a click, a key, scrolling, or the mouse
/// leaving both; what it says can be picked and copied.
class GridPeek {
  GridPeek(this._context, this._look);

  /// The sheet's.
  final BuildContext _context;

  /// The cell under a point of the screen, if it's cut off.
  final GridPeeked? Function(Offset at) _look;

  static const _rest = Duration(milliseconds: 600);
  static const _leave = Duration(milliseconds: 250);

  /// Moving this little is still resting.
  static const _still = 4.0;

  Timer? _resting;
  Timer? _leaving;
  Offset? _at;
  OverlayEntry? _entry;
  final _box = GlobalKey();

  /// The cell last read (or clicked on): not opened again until the mouse
  /// has been elsewhere.
  Rect? _done;
  Rect? _open;
  bool _listening = false;

  bool get showing => _entry != null;

  /// The mouse moved over the records.
  void hover(PointerHoverEvent e) {
    if (e.kind != PointerDeviceKind.mouse) return;
    if (_done?.contains(e.position) ?? false) return;
    if (!showing) _done = null;
    final at = _at;
    if (_resting != null &&
        at != null &&
        (e.position - at).distance <= _still) {
      return;
    }
    _at = e.position;
    _resting?.cancel();
    _resting = Timer(_rest, _rested);
    _listen(true);
  }

  /// A click on the records: it isn't in the way of what's done there.
  void pressed(Offset at) {
    close();
    _done = Rect.fromCircle(center: at, radius: 24);
  }

  void _rested() {
    _resting = null;
    final at = _at;
    if (at == null || !_context.mounted) return;
    final found = _look(at);
    if (found == null) {
      if (!showing) _listen(false);
      return;
    }
    if (showing) close();
    _show(found);
  }

  void _show(GridPeeked p) {
    final overlay = Overlay.maybeOf(_context);
    final page = overlay?.context.findRenderObject();
    if (overlay == null || page is! RenderBox || !page.hasSize) return;
    final cell = page.globalToLocal(p.at.topLeft) & p.at.size;
    final themes = InheritedTheme.capture(from: _context, to: overlay.context);
    final media = MediaQuery.of(_context);
    _open = _done = p.at;
    final entry = OverlayEntry(
      builder: (_) => CustomSingleChildLayout(
        delegate: _Beside(cell),
        child: themes.wrap(
          MediaQuery(
            data: media,
            child: _PeekBox(
              key: _box,
              title: p.title,
              text: p.text,
              onCopy: () {
                Clipboard.setData(ClipboardData(text: p.text));
                close();
                if (_context.mounted) gridSay(_context, 'Copied');
              },
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    _entry = entry;
    _listen(true);
    HardwareKeyboard.instance.addHandler(_key);
  }

  void close() {
    _resting?.cancel();
    _resting = null;
    _hide();
  }

  /// The mouse may be resting on another cell already: that one is next.
  void _hide() {
    _leaving?.cancel();
    _leaving = null;
    if (_resting == null) _listen(false);
    final entry = _entry;
    if (entry == null) return;
    _entry = null;
    _open = null;
    HardwareKeyboard.instance.removeHandler(_key);
    entry
      ..remove()
      ..dispose();
  }

  void dispose() => close();

  void _listen(bool on) {
    if (on == _listening) return;
    _listening = on;
    final router = GestureBinding.instance.pointerRouter;
    on ? router.addGlobalRoute(_pointer) : router.removeGlobalRoute(_pointer);
  }

  bool _inBox(Offset at) {
    final box = _box.currentContext?.findRenderObject();
    return box is RenderBox &&
        box.hasSize &&
        (box.localToGlobal(Offset.zero) & box.size).inflate(10).contains(at);
  }

  /// Everything the mouse does, wherever it is.
  void _pointer(PointerEvent e) {
    if (e is PointerDownEvent ||
        e is PointerSignalEvent ||
        e is PointerPanZoomStartEvent) {
      if (!showing || !_inBox(e.position)) close();
      return;
    }
    if (e is! PointerHoverEvent) return;
    // Over the records, [hover] was told of it before this.
    if (_resting != null && (e.position - _at!).distance > _still) {
      _resting?.cancel();
      _resting = null;
    }
    if (!showing) return;
    if ((_open?.contains(e.position) ?? false) || _inBox(e.position)) {
      _leaving?.cancel();
      _leaving = null;
    } else {
      _leaving ??= Timer(_leave, _hide);
    }
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    // Copying what's picked in it.
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        e.logicalKey == LogicalKeyboardKey.shiftLeft ||
        e.logicalKey == LogicalKeyboardKey.shiftRight) {
      return false;
    }
    close();
    return e.logicalKey == LogicalKeyboardKey.escape;
  }
}

/// Whether what's drawn in [cell] is less than all of it: words ending in
/// "…", or "+3" in place of the other options.
bool gridCutOff(Element cell, GridField f) {
  var cut = false;
  void look(RenderObject o) {
    if (cut) return;
    if (o is RenderParagraph) {
      cut =
          o.didExceedMaxLines ||
          (f.type.isChoice || f.type == GridType.links) &&
              RegExp(r'^\+\d+$').hasMatch(o.text.toPlainText());
    }
    if (!cut) o.visitChildren(look);
  }

  if (cell.findRenderObject() case final box?) look(box);
  return cut;
}

/// What a cell says when all of it is read: a line for each option, link
/// or file.
String gridPeekText(GridField f, Object? v, GridWords words) {
  final parts = f.type.isChoice
      ? [for (final o in GridWords.choicesOf(f, v ?? const [])) o.name.trim()]
      : f.type == GridType.files
      ? [for (final x in GridFile.of(v)) x.name]
      : words.linked(f, v)?.map((r) => r.name).toList();
  return (parts?.join('\n') ?? words.text(f, v)).trim();
}

/// Puts the box beside [cell]: at its right, else its left, else under or
/// over it.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.cell);
  final Rect cell;
  static const _gap = 6.0, _edge = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(
    maxWidth: math.min(380, box.maxWidth - 2 * _edge),
    maxHeight: math.min(340, box.maxHeight - 2 * _edge),
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double fit(double v, double room, double own) =>
        v.clamp(_edge, math.max(_edge, room - own - _edge));
    final y = fit(cell.top, size.height, child.height);
    if (cell.right + _gap + child.width + _edge <= size.width) {
      return Offset(cell.right + _gap, y);
    }
    if (cell.left - _gap - child.width >= _edge) {
      return Offset(cell.left - _gap - child.width, y);
    }
    final x = fit(cell.left, size.width, child.width);
    return cell.bottom + _gap + child.height + _edge <= size.height
        ? Offset(x, cell.bottom + _gap)
        : Offset(
            x,
            fit(cell.top - _gap - child.height, size.height, child.height),
          );
  }

  @override
  bool shouldRelayout(_Beside old) => old.cell != cell;
}

class _PeekBox extends StatelessWidget {
  const _PeekBox({
    super.key,
    required this.title,
    required this.text,
    required this.onCopy,
  });

  final String title;
  final String text;
  final VoidCallback onCopy;

  /// More than anyone reads here, and slow to draw.
  static const _most = 20000;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Material(
      key: const ValueKey('grid-peek'),
      color: c.surfaceRaised,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: .35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rMd),
        side: BorderSide(color: c.border),
      ),
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('grid-peek-copy'),
                    tooltip: 'Copy',
                    visualDensity: VisualDensity.compact,
                    onPressed: onCopy,
                    icon: Icon(
                      Icons.copy_outlined,
                      size: 15,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: SelectableText(
                  text.length > _most
                      ? '${text.substring(0, _most)}…\n\nOpen the record to '
                            'read the rest.'
                      : text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.text,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
