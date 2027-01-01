import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import 'grid_editing.dart' show gridTouch;

/// Going through what a search inside a table found, one after another:
/// Enter or F3 for the next, with Shift for the one before.
class GridStepper {
  /// The cells found, in the order they show (one for each record on a
  /// phone).
  List<(String, int)> get cells => _cells;
  List<(String, int)> _cells = const [];

  /// The one being looked at.
  (String, int)? get at => _index < 0 ? null : _at;
  (String, int)? _at;
  int _index = -1;

  /// Where [at] was before it was changed so that it's no longer found.
  int _left = -1;

  int get index => _index;

  void found(List<(String, int)> cells) {
    _cells = cells;
    final at = _at;
    if (at == null) return;
    final index = cells.indexOf(at);
    if (index < 0 && _index >= 0) _left = _index;
    _index = index;
  }

  /// Another search: from the top again.
  void clear() {
    _at = null;
    _index = _left = -1;
  }

  /// Goes to the next ([by] 1) or the one before (-1), round the ends.
  (String, int)? go(int by) {
    final n = _cells.length;
    if (n == 0) return null;
    final to = _index >= 0
        ? _index + by
        : _left >= 0
        // What came after it has taken its place.
        ? (by > 0 ? _left : _left - 1)
        : (by > 0 ? 0 : n - 1);
    _index = to % n;
    _left = -1;
    return _at = _cells[_index];
  }
}

/// "3 of 12", and going to the next one or the one before.
class GridSteps extends StatelessWidget {
  const GridSteps({super.key, required this.stepper, required this.onStep});

  final GridStepper stepper;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final number = NumberFormat.decimalPattern('en');
    final n = stepper.cells.length;
    final text = stepper.index >= 0
        ? '${number.format(stepper.index + 1)} of ${number.format(n)}'
        : n == 1
        ? '1 match'
        : '${number.format(n)} matches';
    return Row(
      key: const ValueKey('grid-steps'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            key: const ValueKey('grid-steps-text'),
            maxLines: 1,
            style: Dt.tab(Theme.of(context).textTheme.bodySmall!)
                .copyWith(color: n == 0 ? c.textMuted : c.text),
          ),
        ),
        const SizedBox(width: 2),
        for (final (key, icon, tip, keys, by) in const [
          (
            'prev',
            Icons.keyboard_arrow_up,
            'Match before',
            'Shift+Enter, Shift+F3',
            -1,
          ),
          ('next', Icons.keyboard_arrow_down, 'Next match', 'Enter, F3', 1),
        ])
          IconButton(
            key: ValueKey('grid-steps-$key'),
            tooltip: gridTouch ? tip : '$tip ($keys)',
            visualDensity: gridTouch ? null : VisualDensity.compact,
            onPressed: n == 0 ? null : () => onStep(by),
            icon: Icon(icon, size: 20),
          ),
      ],
    );
  }
}

/// Phones: [steps] over the cards, at the bottom left.
class GridStepsOver extends StatelessWidget {
  const GridStepsOver({super.key, required this.child, this.steps});

  final Widget child;
  final Widget? steps;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    // The same shape with and without: the cards stay where they are.
    return Stack(
      children: [
        Positioned.fill(child: child),
        if (steps case final steps?)
          PositionedDirectional(
            start: 16,
            // Clear of the button that adds a record, in the other corner.
            bottom: 84,
            child: Material(
              color: c.surfaceRaised,
              elevation: 3,
              shadowColor: Theme.of(context).colorScheme.shadow
                  .withValues(alpha: .3),
              shape: StadiumBorder(side: BorderSide(color: c.border)),
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: steps,
              ),
            ),
          ),
      ],
    );
  }
}

/// Brings the item numbered [index] of the list under [key] into sight,
/// near the top. The items are of all heights and only those in sight are
/// made, so it gets there in a few steps.
Future<void> gridShowItem(BuildContext page, Key key, int index) async {
  ScrollableState? scroll;
  RenderSliverMultiBoxAdaptor? list;
  void look(Element e) {
    if (list != null) return;
    if (e is StatefulElement && e.state is ScrollableState) {
      scroll ??= e.state as ScrollableState;
    }
    if (e is RenderObjectElement &&
        e.renderObject is RenderSliverMultiBoxAdaptor) {
      list = e.renderObject as RenderSliverMultiBoxAdaptor;
      return;
    }
    e.visitChildren(look);
  }

  void find(Element e) => e.widget.key == key ? look(e) : e.visitChildren(find);
  page.visitChildElements(find);
  final position = scroll?.position, sliver = list;
  if (position == null || sliver == null) return;

  void jump(double to) => position.jumpTo(
    to.clamp(position.minScrollExtent, position.maxScrollExtent),
  );
  for (var tries = 0; tries < 60; tries++) {
    if (!page.mounted || !sliver.attached) return;
    final first = sliver.firstChild, last = sliver.lastChild;
    if (first == null || last == null) return;
    for (RenderBox? x = first; x != null; x = sliver.childAfter(x)) {
      if (sliver.indexOf(x) != index) continue;
      final before = sliver.constraints.precedingScrollExtent;
      return jump(
        before +
            (sliver.childScrollOffset(x) ?? 0) -
            position.viewportDimension * .12,
      );
    }
    final from = sliver.indexOf(first), to = sliver.indexOf(last);
    final high =
        ((sliver.childScrollOffset(last) ?? 0) -
            (sliver.childScrollOffset(first) ?? 0)) /
        math.max(1, to - from);
    final was = position.pixels;
    final step = (index > to ? index - to : index - from) * math.max(40, high);
    jump(was + step);
    if (position.pixels == was) return;
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
  }
}
