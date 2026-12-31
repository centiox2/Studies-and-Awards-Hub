import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/app_theme.dart';

/// Wraps a text field: what's being typed lists what it could be, by the
/// field. ↑ ↓ pick, Enter or Tab puts it in, Esc closes; a click works too.
class SuggestBox<T> extends StatefulWidget {
  const SuggestBox({
    super.key,
    required this.controller,
    required this.matches,
    required this.insert,
    required this.idOf,
    required this.row,
    required this.keyPrefix,
    required this.child,
    this.version,
  });

  final TextEditingController controller;

  /// What the words before the cursor could be; none: no list.
  final List<T> Function(TextEditingController c) matches;
  final void Function(TextEditingController c, T choice) insert;

  /// Each choice's key: `<keyPrefix>-<id>`.
  final String Function(T choice) idOf;
  final Widget Function(BuildContext context, T choice, double width) row;
  final String keyPrefix;
  final Widget child;

  /// Changes when there's more to choose from: looked at again.
  final Object? version;

  @override
  State<SuggestBox<T>> createState() => _SuggestBoxState<T>();
}

class _SuggestBoxState<T> extends State<SuggestBox<T>> {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  List<T> _matches = const [];
  int _at = 0;
  final _scroll = ScrollController();

  /// How high the list grows before it scrolls.
  static const _high = 252.0;

  /// Closed with Esc: stays closed until the text changes.
  String? _dismissedFor;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
  }

  @override
  void didUpdateWidget(SuggestBox<T> old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
    if (old.version != widget.version) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _update());
    }
  }

  double get _row =>
      MediaQuery.textScalerOf(context).scale(40).clamp(40.0, 60.0);

  void _move(int by) {
    setState(() => _at = (_at + by) % _matches.length);
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final top = _at * _row;
    if (top < p.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _row > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(top + _row - p.viewportDimension);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    final text = widget.controller.text;
    final next = _dismissedFor == text
        ? <T>[]
        : widget.matches(widget.controller);
    if (_dismissedFor != text) _dismissedFor = null;
    if (next.isEmpty && _matches.isEmpty) return;
    setState(() {
      _matches = next;
      if (_at >= next.length) _at = 0;
    });
    next.isEmpty ? _portal.hide() : _portal.show();
  }

  void _close() {
    _portal.hide();
    setState(() => _matches = const []);
  }

  void _pick(T choice) {
    widget.insert(widget.controller, choice);
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final open = _matches.isNotEmpty;
    return CallbackShortcuts(
      bindings: open
          ? {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _move(-1),
              const SingleActivator(LogicalKeyboardKey.enter): () =>
                  _pick(_matches[_at]),
              const SingleActivator(LogicalKeyboardKey.tab): () =>
                  _pick(_matches[_at]),
              const SingleActivator(LogicalKeyboardKey.escape): () {
                _dismissedFor = widget.controller.text;
                _close();
              },
            }
          : const {},
      child: CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => _list(context),
          child: widget.child,
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final c = context.clarity;
    final box = this.context.findRenderObject() as RenderBox?;
    final sized = box?.hasSize ?? false;
    final width = (sized ? box!.size.width : 320.0).clamp(240.0, 420.0);
    // Opens upwards when there isn't room for it below (a comment box at
    // the bottom of the screen).
    var up = false;
    // A narrow field at the edge: moved in, so all of it is on the screen.
    var side = 0.0;
    final rows = min(_matches.length * _row, _high);
    if (sized) {
      // (The keyboard's height from the screen itself: the page may have
      // made room for it already, and then says there's none.)
      final view = View.of(context);
      final screen =
          (view.physicalSize.height - view.viewInsets.bottom) /
          view.devicePixelRatio;
      final Offset(dx: left, dy: top) = box!.localToGlobal(Offset.zero);
      final wide = view.physicalSize.width / view.devicePixelRatio;
      side = min(0, wide - Dt.s8 - left - width);
      final below = screen - (top + box.size.height);
      final needed = rows + 16;
      up = below < needed && top > below;
    }
    return Positioned(
      width: width,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: up ? Alignment.topLeft : Alignment.bottomLeft,
        followerAnchor: up ? Alignment.bottomLeft : Alignment.topLeft,
        offset: Offset(side, up ? -4 : 4),
        child: TapRegion(
          groupId: EditableText,
          child: Material(
            key: ValueKey('${widget.keyPrefix}-list'),
            color: c.surfaceRaised,
            elevation: 6,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: SizedBox(
                height: rows,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.zero,
                  itemExtent: _row,
                  itemCount: _matches.length,
                  itemBuilder: (context, i) {
                    final choice = _matches[i];
                    return InkWell(
                      key: ValueKey(
                        '${widget.keyPrefix}-${widget.idOf(choice)}',
                      ),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => _pick(choice),
                      onHover: (on) {
                        if (on) setState(() => _at = i);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: i == _at ? c.selectedBg : null,
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                        child: widget.row(context, choice, width),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
