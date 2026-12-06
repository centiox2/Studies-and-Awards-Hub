import 'package:flutter/material.dart';

/// The value behind a bar, a cell or a point of a chart, the same way on
/// every chart: on a computer it shows as soon as the pointer rests on it;
/// on a phone or tablet, press and hold. The look comes from the theme's
/// tooltip style, so all charts match.
class ChartTip extends StatelessWidget {
  const ChartTip({super.key, required this.message, required this.child});

  /// One line per fact ("Mon 1 Dec: 12 clients\n8 new · 4 existing").
  final String message;
  final Widget child;

  /// How long the pointer rests before the value shows.
  static const wait = Duration(milliseconds: 120);

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return child;
    return Tooltip(
      message: message,
      waitDuration: wait,
      showDuration: const Duration(seconds: 4),
      preferBelow: false,
      verticalOffset: 14,
      child: child,
    );
  }
}
