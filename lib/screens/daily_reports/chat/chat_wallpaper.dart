import 'dart:async';
import 'dart:math' show pi;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'chat_style.dart';

/// The conversation's wallpaper: small line drawings of the office's work
/// (caps, passports, planes, certificates) and its mark, repeated.
///
/// They are drawn once into one small picture, which is then repeated: that
/// costs next to nothing while messages scroll over it, and the picture goes
/// with the conversation.
class ChatWallpaper extends StatefulWidget {
  const ChatWallpaper({super.key, required this.child});

  final Widget child;

  @override
  State<ChatWallpaper> createState() => _ChatWallpaperState();
}

class _ChatWallpaperState extends State<ChatWallpaper> {
  ui.Image? _tile;
  double _tileRatio = 1;

  /// What the picture was last asked for.
  (ChatColors, double)? _asked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = ChatColors.of(context);
    // Twice as sharp is enough for faint lines; more only takes memory.
    final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    if (_asked == (c, ratio)) return;
    _asked = (c, ratio);
    unawaited(_draw(c, ratio));
  }

  Future<void> _draw(ChatColors c, double ratio) async {
    final recorder = ui.PictureRecorder();
    final width = (wallpaperTile.width * ratio).round();
    final height = (wallpaperTile.height * ratio).round();
    paintWallpaperTile(
      Canvas(recorder)
        ..scale(width / wallpaperTile.width, height / wallpaperTile.height),
      line: c.wallLine,
      gold: c.wallGold,
    );
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
    } catch (_) {
      // The plain paper stays.
    } finally {
      picture.dispose();
    }
    if (image == null) return;
    if (!mounted || _asked != (c, ratio)) {
      image.dispose();
      return;
    }
    final old = _tile;
    setState(() {
      _tile = image;
      _tileRatio = ratio;
    });
    old?.dispose();
  }

  @override
  void dispose() {
    _tile?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = ChatColors.of(context).paper;
    // Whoever asks their device for more contrast gets plain paper.
    final tile = MediaQuery.highContrastOf(context) ? null : _tile;
    return CustomPaint(
      painter: _WallPainter(paper, tile, _tileRatio),
      child: widget.child,
    );
  }
}

/// The picture a [ChatWallpaper] repeats, once it's drawn.
@visibleForTesting
ui.Image? wallpaperTileOf(State state) => (state as _ChatWallpaperState)._tile;

class _WallPainter extends CustomPainter {
  const _WallPainter(this.paper, this.tile, this.ratio);

  final Color paper;
  final ui.Image? tile;
  final double ratio;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = paper);
    final tile = this.tile;
    if (tile == null) return;
    final shader = ui.ImageShader(
      tile,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.diagonal3Values(1 / ratio, 1 / ratio, 1).storage,
      filterQuality: FilterQuality.low,
    );
    canvas.drawRect(all, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  bool shouldRepaint(_WallPainter old) =>
      old.paper != paper || old.tile != tile || old.ratio != ratio;
}

/// The part that repeats.
const wallpaperTile = Size(320, 420);

/// Draws the part that repeats. What crosses an edge comes back in on the
/// other side, so no seam shows.
void paintWallpaperTile(
  Canvas canvas, {
  required Color line,
  required Color gold,
}) {
  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;
  final paths = {
    for (final MapEntry(:key, :value) in wallpaperDrawings.entries)
      key: wallpaperPath(value),
  };
  final (w, h) = (wallpaperTile.width, wallpaperTile.height);
  // The widest drawing reaches this far from its middle.
  const reach = 40.0;
  for (final (name, x, y, turn) in wallpaperPlaces) {
    for (final dx in [-w, 0.0, w]) {
      for (final dy in [-h, 0.0, h]) {
        final at = Offset(x + dx, y + dy);
        if (!(Offset.zero & wallpaperTile).inflate(reach).contains(at)) {
          continue;
        }
        canvas
          ..save()
          ..translate(at.dx, at.dy)
          ..rotate(turn * pi / 180)
          ..scale(.92)
          ..translate(-24, -24)
          ..drawPath(paths[name]!, pen..color = line);
        if (name == 'mark') {
          canvas.drawPath(paths['swoosh']!, pen..color = gold);
        }
        canvas.restore();
      }
    }
  }
}

/// A drawing from its text: M, L, C, Q and Z as in SVG; O is a circle
/// (middle, radius), E an oval (middle, two radii) and B a rounded box
/// (left, top, width, height, corner).
Path wallpaperPath(String text) {
  final path = Path();
  for (final m in RegExp('([MLCQZOEB])([^MLCQZOEB]*)').allMatches(text)) {
    final v = [
      for (final n in m[2]!.split(' '))
        if (n.isNotEmpty) double.parse(n),
    ];
    switch (m[1]!) {
      case 'M':
        path.moveTo(v[0], v[1]);
      case 'L':
        path.lineTo(v[0], v[1]);
      case 'C':
        path.cubicTo(v[0], v[1], v[2], v[3], v[4], v[5]);
      case 'Q':
        path.quadraticBezierTo(v[0], v[1], v[2], v[3]);
      case 'Z':
        path.close();
      case 'O':
        path.addOval(Rect.fromCircle(center: Offset(v[0], v[1]), radius: v[2]));
      case 'E':
        path.addOval(
          Rect.fromCenter(
            center: Offset(v[0], v[1]),
            width: v[2] * 2,
            height: v[3] * 2,
          ),
        );
      case 'B':
        path.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(v[0], v[1], v[2], v[3]),
            Radius.circular(v[4]),
          ),
        );
    }
  }
  return path;
}

/// Each on a sheet of 48 by 48 (the mark is a little wider).
const wallpaperDrawings = {
  'cap':
      'M24 10 L45 19 L24 28 L3 19 Z M12 23 L12 33 C16 39 32 39 36 33 L36 '
      '23 M45 19 L45 31 O45 33.5 2.5',
  'paper': 'M4 22 L44 5 L32 42 L21 28 Z M44 5 L21 28 L20 40 L26.5 34.5',
  'jet':
      'M24 3 C27 3 28 8 28 12 L28 18 L45 28 L45 32 L28 27 L28 37 L33 41 '
      'L33 44 L24 41.5 L15 44 L15 41 L20 37 L20 27 L3 32 L3 28 L20 18 L20 '
      '12 C20 8 21 3 24 3 Z',
  'passport':
      'B9 4 30 40 4 O24 20 8.5 E24 20 3.7 8.5 M15.5 20 L32.5 20 M17 36 '
      'L31 36',
  'globe':
      'O24 19 15 E24 19 6.5 15 M9 19 L39 19 M12 10.5 Q24 16 36 10.5 M12 '
      '27.5 Q24 22 36 27.5 M24 34 L24 42 M15 43 L33 43',
  'book':
      'M24 13 C19 8 11 8 4 10 L4 37 C11 35 19 35 24 40 C29 35 37 35 44 37 '
      'L44 10 C37 8 29 8 24 13 Z M24 13 L24 40 M10 17 Q15 16 19 18 M10 24 '
      'Q15 23 19 25 M29 18 Q33 16 38 17 M29 25 Q33 23 38 24',
  'medal':
      'O24 30 13 O24 30 8.5 M20 30 L23 33 L28.5 27 M16.5 19 L10 4 L19 4 '
      'L24 16 L29 4 L38 4 L31.5 19',
  'trophy':
      'M14 5 L34 5 L34 17 C34 25 30 29 24 29 C18 29 14 25 14 17 Z M14 9 '
      'L5 9 C5 17 8 21 15 21 M34 9 L43 9 C43 17 40 21 33 21 M24 29 L24 35 '
      'M15 43 L33 43 M18 43 C18 38 21 35 24 35 C27 35 30 38 30 43',
  'diploma':
      'M28 34 L8 34 Q5 34 5 31 L5 12 Q5 9 8 9 L40 9 Q43 9 43 12 L43 29 '
      'M12 16 L36 16 M12 22 L28 22 O35 29 6 M31.5 34 L30.5 44 L35 41 '
      'L39.5 44 L38.5 34',
  'case':
      'B5 14 38 28 4 M17 14 L17 9 Q17 6 20 6 L28 6 Q31 6 31 9 L31 14 M13 '
      '14 L13 42 M35 14 L35 42',
  'uni':
      'M4 18 L24 5 L44 18 Z O24 13 2 M10 18 L10 36 M19 18 L19 36 M29 18 '
      'L29 36 M38 18 L38 36 M7 36 L41 36 M4 42 L44 42',
  'pencil':
      'M7 41 L10.5 30 L33 7.5 Q35 5.5 37 7.5 L40.5 11 Q42.5 13 40.5 15 '
      'L18 37.5 Z M29 11.5 L36.5 19 M10.5 30 L18 37.5',
  'mail': 'B4 10 40 28 4 M5.5 13 L24 27 L42.5 13',
  'pin':
      'M24 44 C14 32 10 25 10 18 C10 10 16 4 24 4 C32 4 38 10 38 18 C38 '
      '25 34 32 24 44 Z O24 18 5.5',
  'bulb':
      'M18 33 C18 28 11 25 11 17 C11 9 17 4 24 4 C31 4 37 9 37 17 C37 25 '
      '30 28 30 33 Z M19 38 L29 38 M21.5 43 L26.5 43 M24 33 L24 22 M20 18 '
      'L24 22 L28 18',
  'talk':
      'M9 7 L39 7 Q44 7 44 12 L44 29 Q44 34 39 34 L22 34 L12 43 L12 34 L9 '
      '34 Q4 34 4 29 L4 12 Q4 7 9 7 Z O15 20.5 1.3 O24 20.5 1.3 O33 20.5 '
      '1.3',
  'day':
      'B5 8 38 35 4 M5 18 L43 18 M15 4 L15 12 M33 4 L33 12 M17 30 L22 35 '
      'L32 25',
  'compass': 'O24 24 19 O24 24 1.5 M33 15 L28 28 L15 33 L20 20 Z',
  'mug':
      'M8 15 L33 15 L33 33 Q33 42 24 42 L17 42 Q8 42 8 33 Z M33 20 Q43 19 '
      '43 26.5 Q43 34 33 33 M16 4 Q12.5 7 16 10 M25 4 Q21.5 7 25 10',
  'star':
      'M24 12 Q25.5 22.5 36 24 Q25.5 25.5 24 36 Q22.5 25.5 12 24 Q22.5 '
      '22.5 24 12 Z',
  'plus': 'M24 18 L24 30 M18 24 L30 24',
  'ring': 'O24 24 4.5',
  'dot': 'O24 24 1.6',
  'trail': 'M10 28 Q13 22 17 21 M22 20.5 Q26 21 28 24 M31 27.5 Q34 30 38 28',
  // The office’s own mark, from assets/branding/logo-mark.png.
  'mark':
      'M6 4.3 L10 4.3 L13.6 5.3 L16.8 7.3 L20 11.1 L16.2 15.3 L12.4 11.9 '
      'L9.2 10.5 L5.4 10.7 L3.4 12.7 L3.4 15.3 L4.8 17.1 L7.8 18.5 L14.6 '
      '20.1 L18.6 22.9 L15 29.5 L14.4 29.3 L13 27.3 L11.4 26.3 L5.4 24.7 '
      'L1.2 22.9 L-2 20.1 L-3 18.3 L-3.6 13.5 L-2.2 9.3 L1.2 5.9 Z M47.6 '
      '6.9 L53 6.9 L53 40.5 L47.6 40.5 L47.4 37.9 L45.4 39.9 L42.2 41.5 '
      'L38 41.9 L35.2 41.3 L30.2 38.5 L27.6 35.9 L25.8 33.1 L29.4 26.5 '
      'L31.6 31.5 L33.8 33.7 L35.4 34.5 L39.6 34.9 L42.4 33.9 L44.4 32.3 '
      'L46.8 27.9 L47.2 22.1 L46.6 19.7 L44.8 16.5 L42.6 14.5 L40.6 13.7 '
      'L40.6 7.3 L43.2 7.9 L47.6 10.7 Z',
  'swoosh':
      'M36.4 7.1 L37.8 7.1 L37.8 13.5 L34.2 14.5 L31.2 17.3 L28.6 21.7 '
      'L23.2 33.3 L19.2 38.3 L13.6 41.3 L8 42.1 L3.4 40.9 L0.4 38.9 L-2 '
      '36.3 L-4.2 32.3 L-5 29.3 L-0.2 26.9 L0.4 27.1 L0.8 29.1 L2.4 31.9 '
      'L4.4 33.9 L6.6 35.1 L10.8 35.7 L13 35.1 L14.6 34.1 L18 30.3 L24.6 '
      '16.5 L27.6 12.1 L31.6 8.9 Z',
};

/// Which drawing is where (its middle) and how far it's turned, in degrees.
const wallpaperPlaces = <(String, double, double, double)>[
  ('mark', 73, 7, -1),
  ('cap', 126, 54, -17),
  ('jet', 16, 176, 48),
  ('passport', 307, 314, 22),
  ('globe', 232, 124, -8),
  ('book', 145, 115, -24),
  ('medal', 20, 57, -22),
  ('trophy', 81, 356, -16),
  ('diploma', 237, 312, 14),
  ('case', 271, 72, -7),
  ('uni', 97, 268, -10),
  ('pencil', 205, 374, -19),
  ('mail', 292, 10, 23),
  ('pin', 182, 276, -4),
  ('bulb', 195, 61, -14),
  ('talk', 159, 419, -21),
  ('day', 20, 379, -21),
  ('compass', 183, 166, -16),
  ('mug', 297, 242, 8),
  ('paper', 270, 369, -17),
  ('cap', 131, 205, -22),
  ('mark', 229, 221, 0),
  ('globe', 62, 123, -12),
  ('star', 243, 8, 24),
  ('plus', 15, 257, -18),
  ('ring', 64, 213, 0),
  ('dot', 148, 153, 0),
  ('trail', 312, 97, 1),
  ('star', 102, 106, 13),
  ('dot', 197, 102, 0),
  ('plus', 114, 314, -4),
  ('ring', 130, 245, 0),
  ('dot', 303, 53, 0),
  ('star', 20, 102, 23),
  ('trail', 256, 268, -1),
  ('dot', 78, 157, 0),
  ('plus', 57, 193, -12),
  ('star', 24, 285, -4),
  ('ring', 302, 392, 0),
  ('dot', 237, 408, 0),
  ('dot', 7, 125, 0),
  ('plus', 28, 328, -22),
  ('star', 126, 389, -4),
  ('trail', 185, 330, -12),
  ('ring', 88, 90, 0),
];

/// How strong a drawing is at [x] of a panel this [wide] with words on its
/// left: faint behind them, in full on the right.
double softBeside(double x, double wide) =>
    .3 + .7 * Curves.easeInOut.transform((x / wide * 2 - .5).clamp(0.0, 1.0));

/// The panel's colour with the conversations' drawings faintly on it.
class NavyPanel extends CustomPainter {
  const NavyPanel(
    this.color, {
    required this.line,
    required this.gold,
    this.soft = false,
  });

  final Color color;
  final Color line;
  final Color gold;

  /// Fainter on the left ([softBeside]).
  final bool soft;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = color)
      ..clipRect(Offset.zero & size);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final paths = {
      for (final MapEntry(:key, :value) in wallpaperDrawings.entries)
        key: wallpaperPath(value),
    };
    final (w, h) = (wallpaperTile.width, wallpaperTile.height);
    // The widest drawing reaches this far from its middle.
    const reach = 40.0;
    for (final (name, x, y, turn) in wallpaperPlaces) {
      // (One near an edge also comes in from the other side.)
      for (var dx = x - w; dx < size.width + reach; dx += w) {
        for (var dy = y - h; dy < size.height + reach; dy += h) {
          if (dx < -reach || dy < -reach) continue;
          final strong = soft ? softBeside(dx, size.width) : 1.0;
          canvas
            ..save()
            ..translate(dx, dy)
            ..rotate(turn * pi / 180)
            ..scale(.92)
            ..translate(-24, -24)
            ..drawPath(
              paths[name]!,
              pen..color = line.withValues(alpha: line.a * strong),
            );
          if (name == 'mark') {
            canvas.drawPath(
              paths['swoosh']!,
              pen..color = gold.withValues(alpha: gold.a * strong),
            );
          }
          canvas.restore();
        }
      }
    }
  }

  @override
  bool shouldRepaint(NavyPanel old) =>
      old.color != color ||
      old.line != line ||
      old.gold != gold ||
      old.soft != soft;
}
