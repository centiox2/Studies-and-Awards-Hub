import 'package:flutter/material.dart';

import 'motion.dart';

/// Draws the mark of the chosen one of several things side by side (the line
/// under a tab, the raised part of a switch) behind [child], and slides it
/// to the next one when another is chosen, so the eye follows it there.
///
/// Where each thing is comes from its key in [keys], read as it's drawn: the
/// mark is right from the first frame, at any text size, and follows when
/// the row is laid out again. Moving it draws only the mark: nothing is
/// built or laid out for it.
class SlidingMark extends StatefulWidget {
  const SlidingMark({
    super.key,
    required this.keys,
    required this.selected,
    required this.paint,
    required this.child,
    this.cameFrom,
    this.duration = Motion.medium,
  });

  /// One for each thing, in order, on a widget inside [child].
  final List<GlobalKey> keys;

  /// Which has the mark; none when it's outside [keys].
  final int selected;

  /// Draws the mark for something at [Rect].
  final void Function(Canvas canvas, Rect at) paint;
  final Widget child;

  /// Set when this row takes over from the same row on another page, whose
  /// chosen one was this: the mark slides here from there, once.
  final int? cameFrom;
  final Duration duration;

  @override
  State<SlidingMark> createState() => _SlidingMarkState();
}

class _SlidingMarkState extends State<SlidingMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide = AnimationController(
    vsync: this,
    value: 1,
  );
  late final CurvedAnimation _eased = CurvedAnimation(
    parent: _slide,
    curve: Motion.curve,
  );
  final _area = GlobalKey();

  /// Where it set off from (where it was, also halfway to another).
  Rect? _from;

  /// The same, by which one, when the row has just come in.
  int? _fromIndex;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ready) _arrive(null);
    _ready = true;
  }

  bool _ready = false;

  void _arrive(int? before) {
    final from = widget.cameFrom;
    if (from == null || from == before || from == widget.selected) return;
    final time = Motion.of(context, widget.duration);
    if (time == Duration.zero) return;
    _from = null;
    _fromIndex = from;
    _slide
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void didUpdateWidget(SlidingMark old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected) return _arrive(old.cameFrom);
    // From where it is now. (Before this frame's layout: the places are
    // still those last drawn.)
    final now = _shown(old.keys, old.selected);
    final time = Motion.of(context, widget.duration);
    _fromIndex = null;
    if (now == null || time == Duration.zero) {
      _from = null;
      _slide.value = 1;
      return;
    }
    _from = now;
    _slide
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _eased.dispose();
    _slide.dispose();
    super.dispose();
  }

  Rect? _place(List<GlobalKey> keys, int i) {
    if (i < 0 || i >= keys.length) return null;
    final area = _area.currentContext?.findRenderObject();
    final box = keys[i].currentContext?.findRenderObject();
    if (area is! RenderBox ||
        box is! RenderBox ||
        !box.attached ||
        !area.attached ||
        !box.hasSize) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(area),
      Offset.zero & box.size,
    );
  }

  Rect? _shown(List<GlobalKey> keys, int selected) {
    final to = _place(keys, selected);
    if (to == null) return null;
    final from =
        _from ?? (_fromIndex == null ? null : _place(keys, _fromIndex!));
    return from == null || _slide.value == 1
        ? to
        : Rect.lerp(from, to, _eased.value);
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: _area,
    painter: _MarkPainter(
      place: () => _shown(widget.keys, widget.selected),
      mark: widget.paint,
      moving: _slide,
    ),
    child: widget.child,
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({
    required this.place,
    required this.mark,
    required Listenable moving,
  }) : super(repaint: moving);

  final Rect? Function() place;
  final void Function(Canvas canvas, Rect at) mark;

  @override
  void paint(Canvas canvas, Size size) {
    if (place() case final at?) mark(canvas, at);
  }

  // Built again: the chosen one, the colours or the size may have changed.
  @override
  bool shouldRepaint(_MarkPainter old) => true;
}
