import 'dart:math' show min;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/motion.dart';

/// The pages of the bottom bar, then those under More, in one list to drag
/// in: within the bar, out of it, or into it. What's passed makes way at
/// once, and [onChanged] tells it while the finger still moves. A page
/// dragged into a full bar sends the last one to More.
///
/// By the grip with a finger or the mouse, anywhere on the row with the
/// mouse or when held; the arrow keys on the grip and a screen reader's
/// actions do the same.
class BarOrder extends StatefulWidget {
  const BarOrder({
    super.key,
    required this.menu,
    required this.bar,
    required this.onChanged,
    required this.onHeld,
  });

  /// All their pages, in the menu's order.
  final List<MenuEntry> menu;

  /// Those in the bar, in its order.
  final List<MenuEntry> bar;
  final ValueChanged<List<MenuEntry>> onChanged;

  /// The page being dragged; null once it's let go.
  final ValueChanged<MenuPage?> onHeld;

  @override
  State<BarOrder> createState() => _BarOrderState();
}

class _BarOrderState extends State<BarOrder> {
  final _area = GlobalKey();
  EdgeDraggingAutoScroller? _scroller;

  MenuEntry? _held;

  /// The bar as it was, without the one that's held.
  List<MenuEntry> _others = const [];
  Offset _finger = Offset.zero;

  /// How far down its row it was taken hold of.
  double _grab = 0;

  /// The last one held: over the others until it has settled.
  MenuPage? _top;

  // As last built.
  double _row = 52;
  double _gap = 48;

  List<MenuEntry> get _bar => widget.bar;
  List<MenuEntry> get _rest => [
    for (final e in widget.menu)
      if (!_bar.any((b) => b.page == e.page)) e,
  ];
  int get _slots => min(MobileNavigationNotifier.maxPinned, widget.menu.length);
  double get _barEnd => _slots * _row;

  double _topOf(MenuEntry e) {
    final i = _bar.indexWhere((b) => b.page == e.page);
    if (i >= 0) return i * _row;
    return _barEnd + _gap + _rest.indexWhere((r) => r.page == e.page) * _row;
  }

  RenderBox? get _box => _area.currentContext?.findRenderObject() as RenderBox?;

  /// Where the held row is: under the finger, and never outside the list.
  double get _heldTop {
    final box = _box;
    if (box == null) return 0;
    final top = box.globalToLocal(_finger).dy - _grab;
    final last = _rest.isEmpty ? 1 : _rest.length;
    return top.clamp(0, _barEnd + _gap + (last - 1) * _row);
  }

  void _start(MenuEntry e, Offset at) {
    final box = _box;
    if (_held != null || box == null) return;
    final scrollable = Scrollable.maybeOf(context);
    _scroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(
            scrollable,
            velocityScalar: 20,
            onScrollViewScrolled: _follow,
          );
    tickFelt(context);
    setState(() {
      _finger = at;
      _grab = (box.globalToLocal(at).dy - _topOf(e)).clamp(0, _row);
      _others = [
        for (final b in _bar)
          if (b.page != e.page) b,
      ];
      _held = e;
      _top = e.page;
    });
    widget.onHeld(e.page);
  }

  void _move(Offset at) {
    if (_held == null) return;
    _finger = at;
    _follow();
  }

  /// The held row goes with the finger (and with the list scrolling under
  /// it), and the others make way.
  void _follow() {
    final held = _held;
    final box = _box;
    if (!mounted || held == null || box == null) return;
    final top = _heldTop;
    // The bar keeps one page at least.
    final inBar = _others.isEmpty || top + _row / 2 < _barEnd + _gap / 2;
    final next = [..._others];
    if (inBar) {
      next.insert(
        (top / _row).round().clamp(0, min(_others.length, _slots - 1)),
        held,
      );
    }
    _change(next.take(_slots).toList());
    setState(() {});
    _scroller?.startAutoScrollIfNecessary(
      box.localToGlobal(Offset(0, top)) & Size(box.size.width, _row),
    );
  }

  void _end() {
    if (_held == null) return;
    _scroller?.stopAutoScroll();
    setState(() => _held = null);
    widget.onHeld(null);
  }

  void _change(List<MenuEntry> next) {
    if (next.length == _bar.length &&
        [for (final (i, e) in next.indexed) e.page == _bar[i].page]
            .every((same) => same)) {
      return;
    }
    tickFelt(context);
    widget.onChanged(next);
  }

  /// Without dragging: one place up or down, in or out of the bar at its end.
  /// Null when there's nowhere to go.
  VoidCallback? _step(MenuEntry e, int by) {
    final i = _bar.indexWhere((b) => b.page == e.page);
    final next = [..._bar];
    if (i < 0) {
      if (by > 0 || _bar.length >= _slots) return null;
      next.add(e);
    } else {
      final to = i + by;
      if (to < 0 || to == _bar.length && _bar.length == 1) return null;
      next.removeAt(i);
      if (to <= next.length) next.insert(to, e);
    }
    return () => _change(next);
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final text = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context);
    // Every row as high as the others: where each one goes is a sum.
    _row = (scale.scale(20) + 24).clamp(52, double.infinity);
    _gap = scale.scale(20) + Dt.s16 + Dt.s8;
    final rest = _rest;
    final held = _held;
    final entries = [
      for (final e in widget.menu)
        if (e.page != _top) e,
      for (final e in widget.menu)
        if (e.page == _top) e,
    ];
    return Listener(
      onPointerCancel: (_) => _end(),
      child: SizedBox(
        height: _barEnd + (rest.isEmpty ? 0 : _gap + rest.length * _row),
        child: Stack(
          key: _area,
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _Places(
                count: _slots,
                row: _row,
                // What can still go in is said where it would.
                filled: _bar.length,
                lit: held == null
                    ? -1
                    : _bar.indexWhere((e) => e.page == held.page),
              ),
            ),
            if (rest.isNotEmpty) ...[
              Positioned(
                top: _barEnd,
                left: 0,
                right: 0,
                height: _gap,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: Dt.s8),
                    child: TrText(
                      'Under more',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: c.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: _barEnd + _gap,
                left: 0,
                right: 0,
                child: _Places(
                  count: rest.length,
                  row: _row,
                  filled: rest.length,
                  lit: held == null
                      ? -1
                      : rest.indexWhere((e) => e.page == held.page),
                ),
              ),
            ],
            for (final e in entries)
              AnimatedPositioned(
                key: ValueKey('bar-page-${e.lead.name}'),
                duration: e.page == held?.page
                    ? Duration.zero
                    : Motion.of(context, Motion.medium),
                curve: Motion.curve,
                top: e.page == held?.page ? _heldTop : _topOf(e),
                left: 0,
                right: 0,
                height: _row,
                child: _pageRow(e, held: e.page == held?.page),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageRow(MenuEntry e, {required bool held}) {
    final inBar = _bar.any((b) => b.page == e.page);
    final up = _step(e, -1);
    final down = _step(e, 1);
    return Semantics(
      container: true,
      customSemanticsActions: {
        if (up != null)
          CustomSemanticsAction(
            label: inBar ? 'Move ${e.label} earlier' : 'Put ${e.label} last',
          ): up,
        if (down != null)
          CustomSemanticsAction(label: 'Move ${e.label} later'): down,
      },
      child: GestureDetector(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
        excludeFromSemantics: true,
        onLongPressStart: (d) => _start(e, d.globalPosition),
        onLongPressMoveUpdate: (d) => _move(d.globalPosition),
        onLongPressEnd: (_) => _end(),
        child: _DragArea(
          devices: const {PointerDeviceKind.mouse},
          onStart: (at) => _start(e, at),
          onMove: _move,
          onEnd: _end,
          child: _PageRow(
            entry: e,
            inBar: inBar,
            held: held,
            grip: _DragArea(
              key: ValueKey('nav-move-${e.lead.name}'),
              onStart: (at) => _start(e, at),
              onMove: _move,
              onEnd: _end,
              child: _Grip(held: held, onUp: up, onDown: down),
            ),
            onPressed: inBar
                ? _bar.length == 1
                      ? null
                      : () => _change([
                          for (final b in _bar)
                            if (b.page != e.page) b,
                        ])
                : _bar.length >= _slots
                ? null
                : () => _change([..._bar, e]),
          ),
        ),
      ),
    );
  }
}

/// Dragging up and down from here.
class _DragArea extends StatelessWidget {
  const _DragArea({
    super.key,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.child,
    this.devices,
  });

  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;
  final Widget child;
  final Set<PointerDeviceKind>? devices;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    supportedDevices: devices,
    excludeFromSemantics: true,
    // From where it was taken hold of: the row doesn't jump.
    dragStartBehavior: DragStartBehavior.down,
    onVerticalDragStart: (d) => onStart(d.globalPosition),
    onVerticalDragUpdate: (d) => onMove(d.globalPosition),
    onVerticalDragEnd: (_) => onEnd(),
    child: child,
  );
}

/// The box the rows lie in, with a line between each and words where there's
/// still room.
class _Places extends StatelessWidget {
  const _Places({
    required this.count,
    required this.row,
    required this.filled,
    required this.lit,
  });

  final int count;
  final double row;
  final int filled;

  /// Where the one that's held would go.
  final int lit;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Dt.rMd)),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        children: [
          for (var i = 0; i < count; i++)
            Container(
              height: row,
              padding: const EdgeInsets.symmetric(horizontal: Dt.s12),
              decoration: BoxDecoration(
                color: i == lit ? c.fill : null,
                border: i == 0
                    ? null
                    : Border(top: BorderSide(color: c.borderSubtle)),
              ),
              child: i < filled
                  ? null
                  : Row(
                      children: [
                        Icon(Icons.add, size: 18, color: c.faint),
                        const SizedBox(width: Dt.s12),
                        Expanded(
                          child: TrText(
                            'Drag a page here',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: c.textMuted),
                          ),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }
}

/// One page: the grip, its icon and name, then taking it out or adding it.
class _PageRow extends StatelessWidget {
  const _PageRow({
    required this.entry,
    required this.inBar,
    required this.held,
    required this.grip,
    required this.onPressed,
  });

  final MenuEntry entry;
  final bool inBar;
  final bool held;
  final Widget grip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final text = Theme.of(context).textTheme;
    final id = entry.lead.name;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      decoration: BoxDecoration(
        color: held ? c.surfaceRaised : c.surfaceRaised.withValues(alpha: 0),
        border: Border.all(
          color: held ? c.borderStrong : c.borderStrong.withValues(alpha: 0),
        ),
        borderRadius: BorderRadius.circular(Dt.rMd),
        boxShadow: held ? c.shadowFloat : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            grip,
            Icon(
              entry.icon,
              size: 20,
              color: inBar || held ? c.text : c.textMuted,
            ),
            const SizedBox(width: Dt.s12),
            Expanded(
              child: TrText(
                entry.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: inBar || held ? c.text : c.textSecondary,
                ),
              ),
            ),
            if (inBar)
              IconButton(
                key: ValueKey('nav-remove-$id'),
                tooltip: onPressed == null
                    ? 'The bar needs at least one page'
                    : 'Remove ${entry.label} from the bar',
                style: IconButton.styleFrom(foregroundColor: c.textSecondary),
                onPressed: onPressed,
                icon: const Icon(Icons.close, size: 18),
              )
            else
              // (None in a full bar: one dragged in takes a place.)
              Visibility.maintain(
                visible: onPressed != null,
                child: IconButton(
                  key: ValueKey('nav-add-$id'),
                  tooltip: 'Add ${entry.label} to the bar',
                  style: IconButton.styleFrom(foregroundColor: c.textSecondary),
                  onPressed: onPressed,
                  icon: const Icon(Icons.add, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What a row is dragged by; the arrow keys move it too.
class _Grip extends StatefulWidget {
  const _Grip({required this.held, required this.onUp, required this.onDown});

  final bool held;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  State<_Grip> createState() => _GripState();
}

class _GripState extends State<_Grip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return CallbackShortcuts(
      bindings: {
        // (Taken also when there's nowhere to go: the focus stays here.)
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            widget.onUp?.call(),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            widget.onDown?.call(),
      },
      child: Focus(
        onFocusChange: (on) => setState(() => _focused = on),
        child: MouseRegion(
          cursor: widget.held
              ? SystemMouseCursors.grabbing
              : SystemMouseCursors.grab,
          child: SizedBox(
            width: 44,
            height: double.infinity,
            child: Center(
              child: Container(
                width: 28,
                height: 32,
                decoration: BoxDecoration(
                  border: Border.all(
                    width: 2,
                    color: _focused ? c.accent : Colors.transparent,
                  ),
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
                child: Icon(
                  Icons.drag_indicator,
                  size: 18,
                  color: widget.held ? c.text : c.textMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
