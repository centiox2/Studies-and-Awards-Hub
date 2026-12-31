import 'package:flutter/material.dart';

import '../../../design/app_theme.dart';

/// One, two or three ticks: a message was sent, has reached the others'
/// app, was seen. Drawn, as the icons go no further than two.
class ChatTicks extends StatelessWidget {
  const ChatTicks(
    this.count, {
    super.key,
    required this.color,
    this.size = 16,
    this.label,
  }) : assert(count > 0 && count < 4);

  final int count;
  final Color? color;

  /// The height; it's wider with each tick ([widthOf]).
  final double size;
  final String? label;

  static double widthOf(int count, double size) =>
      size * (.68 + (count - 1) * .3);

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    image: true,
    child: CustomPaint(
      size: Size(widthOf(count, size), size),
      painter: _TicksPainter(count, color ?? context.clarity.textMuted),
    ),
  );
}

class _TicksPainter extends CustomPainter {
  const _TicksPainter(this.count, this.color);

  final int count;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.height;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * .1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < count; i++) {
      final x = i * s * .3;
      // The ones behind show only their long side, clear of the one before.
      if (i == 0) {
        path
          ..moveTo(x + s * .07, s * .54)
          ..lineTo(x + s * .25, s * .72);
      } else {
        path.moveTo(x + s * .25, s * .72);
      }
      path.lineTo(x + s * .61, s * .3);
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(_TicksPainter old) =>
      old.count != count || old.color != color;
}
