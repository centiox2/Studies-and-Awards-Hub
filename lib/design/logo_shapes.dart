import 'dart:math' as math;
import 'dart:ui';

// The company's logo as shapes, for what moves or is drawn very large
// (the loader, Settings › Updates). Pictures of it are in assets/branding.

/// The size the shapes are drawn at.
const logoWidth = 290.0;
const logoHeight = 189.0;

/// The shapes with their curves smooth: through the middle of each side,
/// but straight to a real corner.
Path _outline(List<List<double>> shapes) {
  final path = Path();
  for (final s in shapes) {
    final points = [
      for (var i = 0; i < s.length; i += 2) Offset(s[i], s[i + 1]),
    ];
    final n = points.length;
    Offset middle(int i) => (points[i % n] + points[(i + 1) % n]) / 2;
    path.moveTo(middle(n - 1).dx, middle(n - 1).dy);
    for (var i = 0; i < n; i++) {
      final at = points[i];
      final to = middle(i);
      final before = (at - points[(i + n - 1) % n]).direction;
      var turn = ((points[(i + 1) % n] - at).direction - before).abs();
      if (turn > math.pi) turn = 2 * math.pi - turn;
      if (turn > .7) {
        path
          ..lineTo(at.dx, at.dy)
          ..lineTo(to.dx, to.dy);
      } else {
        path.quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
      }
    }
    path.close();
  }
  return path;
}

// Traced from assets/branding/logo-mark.png. x, y, x, y…
/// The s and the a.
final logoLetters = _outline(const [
  // dart format off
    [63.7, 0, 49.4, 1.6, 36.2, 6, 25.8, 12.5, 18.8, 19.4, 11.9, 30.5, 8.7,
    39.8, 7.3, 53.6, 8.6, 63.6, 11.8, 72.3, 15.4, 78.2, 19.8, 83.4, 28.1,
    90.3, 34.6, 94.3, 46.2, 99.3, 72.8, 107, 82, 110.5, 90.9, 116.5, 98.8,
    125.2, 101, 122.9, 116, 97.6, 117.1, 94.5, 116.5, 93, 107, 84.9, 95.4,
    78.7, 82.6, 74.6, 64.9, 70.7, 56.4, 67.6, 51.8, 65.1, 46.5, 61.1, 42.9,
    56.2, 41.3, 50.5, 41.6, 44.4, 42.9, 40.5, 45, 37.4, 50.9, 33, 55, 31.6,
    61.3, 30.7, 70.7, 31.2, 79.4, 33.9, 86.5, 38.1, 104.9, 54.2, 107.6, 52.7,
    122.4, 38, 123.9, 36.1, 123.9, 34.4, 119, 26.8, 111.2, 18.2, 99.3, 9.1,
    91.6, 5.2, 82.8, 2.2, 73.1, 0.5],
    [264.6, 13.2, 263.5, 13.7, 263.1, 15.5, 262.9, 28.1, 262.2, 31.2, 251.7,
    24.1, 243, 19.6, 231.7, 15.6, 229.2, 15.3, 228.3, 16.2, 228, 42.2, 228.5,
    46.1, 241, 53.9, 250, 63.1, 256.7, 74.9, 260.6, 88.7, 261.2, 102.8, 259,
    116.4, 254.5, 128.2, 247.6, 138.4, 238.2, 146.6, 227.2, 151.6, 221.5,
    152.8, 214.9, 153.1, 208.9, 152.5, 203.1, 151, 192.9, 145.5, 184.4, 137.2,
    178.1, 126.9, 172.5, 111.7, 170.3, 114.3, 155.3, 142.7, 155.4, 145.6,
    158.6, 150.8, 163.9, 157.8, 171.4, 165.8, 183.7, 175.6, 197.5, 182.9, 206,
    185.7, 214.7, 187.3, 222.3, 187.5, 229.4, 186.7, 237.3, 184.6, 244.8,
    181.3, 254.5, 175.1, 262.3, 168.5, 263.2, 178.6, 264.1, 180.7, 284.8,
    181.1, 288.3, 180.7, 289.2, 179.6, 289.3, 15.4, 288.6, 13.5, 286.4, 13],
  // dart format on
]);

/// The gold line through them, from the left end to the right.
final logoLine = _outline(const [
  // dart format off
    [210.9, 13.9, 196.8, 17.1, 184.2, 22.8, 171.8, 31.2, 162.5, 40.4, 154.2,
    51.6, 144.8, 67.9, 123.3, 113.4, 114.6, 129, 104.3, 142.5, 95.8, 149.7,
    85.4, 155, 76.7, 156.4, 65.5, 155.7, 54.1, 151.6, 45.3, 145.8, 37.5,
    137.7, 31.8, 128.8, 26.7, 115, 25.4, 113.4, 22.2, 114.2, 3.6, 122.9, 0.7,
    125.2, 2, 132.4, 5.9, 143, 9.4, 150, 15.4, 159.5, 26.2, 171.4, 38.6,
    180.5, 48.1, 184.8, 59.7, 187.7, 68.5, 188.4, 77, 187.9, 88, 185.8, 101.7,
    181, 115.2, 173.5, 125.1, 165.2, 132.2, 157.1, 137, 150.2, 143.6, 138.5,
    165.3, 93.4, 176.5, 73, 182.2, 64.6, 188.5, 57.3, 196.4, 51.3, 203.1,
    48.2, 211.8, 46.1, 213.8, 44.9, 214.2, 16.7, 213.4, 14.3],
  // dart format on
]);

/// The middle of the gold line, from just before its left end to just after
/// its right: what it's drawn along.
final _lineMiddle = () {
  const at = [
    Offset(9.6, 114),
    Offset(14.6, 124.4),
    Offset(21.8, 140.6),
    Offset(33.3, 155.8),
    Offset(46, 165.5),
    Offset(58.9, 170.7),
    Offset(70, 172.1),
    Offset(81.7, 171.2),
    Offset(93.9, 167.6),
    Offset(106, 160.9),
    Offset(117.8, 150),
    Offset(129.8, 132.3),
    Offset(141.9, 108.3),
    Offset(153.9, 83.4),
    Offset(165.8, 62.1),
    Offset(178, 46.5),
    Offset(189.4, 37.8),
    Offset(200.6, 32.7),
    Offset(209.8, 30.3),
    Offset(218, 29),
  ];
  final path = Path()..moveTo(at.first.dx, at.first.dy);
  for (var i = 1; i < at.length - 1; i++) {
    final to = (at[i] + at[i + 1]) / 2;
    path.quadraticBezierTo(at[i].dx, at[i].dy, to.dx, to.dy);
  }
  path.lineTo(at.last.dx, at.last.dy);
  return path.computeMetrics().first;
}();

/// Draws the gold line from [from] to [to] of its length (0: its left end,
/// 1: its right). It follows the line's bends, and ends square across it as
/// the line itself does.
void paintLogoLine(
  Canvas canvas,
  Color color, {
  double from = 0,
  double to = 1,
}) {
  if (to <= from) return;
  final paint = Paint()..color = color;
  if (from <= 0 && to >= 1) {
    canvas.drawPath(logoLine, paint);
    return;
  }
  final long = _lineMiddle.length;
  canvas
    ..save()
    ..clipPath(logoLine)
    ..drawPath(
      _lineMiddle.extractPath(from * long, to * long),
      paint
        ..style = PaintingStyle.stroke
        // (Wider than the line is anywhere.)
        ..strokeWidth = 46,
    )
    ..restore();
}
