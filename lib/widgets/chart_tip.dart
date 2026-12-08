import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The value behind a bar, a cell or a point of a chart, the same way on
/// every chart: on a computer it shows as soon as the pointer rests on it
/// (and a click does what the bar does, [onTap]); on a phone or tablet a
/// tap shows it, and a second tap while it shows does what the bar does.
/// The look comes from the theme's tooltip style, so all charts match.
class ChartTip extends StatefulWidget {
  const ChartTip({
    super.key,
    required this.message,
    required this.child,
    this.onTap,
    this.tapToShow = true,
  });

  /// One line per fact ("Mon 1 Dec: 12 clients\n8 new · 4 existing").
  final String message;
  final Widget child;

  /// What the bar opens, if anything.
  final VoidCallback? onTap;

  /// False where the value is written next to it already (a list row that
  /// opens on tap): there a long press shows it.
  final bool tapToShow;

  /// How long the pointer rests before the value shows.
  static const wait = Duration(milliseconds: 120);

  /// Phones and tablets: tap for the value.
  static bool get byTouch => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.fuchsia => true,
    _ => false,
  };

  @override
  State<ChartTip> createState() => _ChartTipState();
}

class _ChartTipState extends State<ChartTip> {
  final _tip = GlobalKey<TooltipState>();

  /// Until when the value shows after a tap. Kept here: the tooltip hides
  /// itself on any touch, before the tap arrives, so it can't say.
  DateTime? _showingUntil;

  void _tap() {
    if (!ChartTip.byTouch || !widget.tapToShow) {
      widget.onTap?.call();
      return;
    }
    final until = _showingUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      _showingUntil = null;
      widget.onTap?.call();
      return;
    }
    _tip.currentState?.ensureTooltipVisible();
    _showingUntil = DateTime.now().add(const Duration(seconds: 5));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.message.isEmpty) {
      return widget.onTap == null
          ? widget.child
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: widget.child,
            );
    }
    final touch = ChartTip.byTouch && widget.tapToShow;
    final tip = Tooltip(
      key: _tip,
      message: touch && widget.onTap != null
          ? '${widget.message}\nTap again to open'
          : widget.message,
      waitDuration: ChartTip.wait,
      showDuration: Duration(seconds: touch ? 5 : 4),
      preferBelow: false,
      verticalOffset: 14,
      // The tap below shows it; a long press still does too.
      triggerMode: touch ? TooltipTriggerMode.longPress : null,
      child: widget.child,
    );
    if (!touch && widget.onTap == null) return tip;
    return TapRegion(
      // A touch anywhere else hides the value, so the next tap shows it.
      onTapOutside: (_) => _showingUntil = null,
      child: MouseRegion(
        cursor: widget.onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
          child: tip,
        ),
      ),
    );
  }
}
