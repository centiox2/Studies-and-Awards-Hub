import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/news_service.dart';

/// A small flag for a News country, drawn in code: Windows shows flag
/// emoji as two letters, and drawing needs no image files. Simplified, as
/// flags this small always are. International stories get a globe.
class CountryFlag extends StatelessWidget {
  const CountryFlag(this.country, {super.key, this.height = 12});

  final NewsCountry country;
  final double height;

  @override
  Widget build(BuildContext context) {
    final width = height * 1.5;
    final Widget flag = country == NewsCountry.international
        ? Icon(
            Icons.public,
            size: height + 2,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          )
        : _framed(height, _FlagPainter(country));
    return Semantics(
      label: '${country.label} flag',
      image: true,
      child: SizedBox(
        key: ValueKey('news-flag-${country.id}'),
        width: country == NewsCountry.international ? height + 2 : width,
        height: country == NewsCountry.international ? height + 2 : height,
        child: Center(child: flag),
      ),
    );
  }
}

/// A flag on its own thin edge, so white parts end somewhere.
Widget _framed(double height, CustomPainter painter) => DecoratedBox(
  position: DecorationPosition.foreground,
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(height * 0.15),
    border: Border.all(color: const Color(0x33000000), width: 0.5),
  ),
  child: ClipRRect(
    borderRadius: BorderRadius.circular(height * 0.15),
    child: CustomPaint(size: Size(height * 1.5, height), painter: painter),
  ),
);

/// The flag of the euro: twelve gold stars on blue.
class EuroFlag extends StatelessWidget {
  const EuroFlag({super.key, this.height = 12});

  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'European Union flag',
    image: true,
    child: _framed(height, const _EuroPainter()),
  );
}

class _EuroPainter extends CustomPainter {
  const _EuroPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF003399), // style: the flag's blue
    );
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      _FlagPainter._star(
        canvas,
        size.center(Offset.zero) +
            Offset(math.cos(a), math.sin(a)) * size.height * .33,
        size.height * .08,
        5,
        const Color(0xFFFFCC00), // style: the flag's gold
      );
    }
  }

  @override
  bool shouldRepaint(_EuroPainter old) => false;
}

const _navy = Color(0xFF012169);
const _red = Color(0xFFC8102E);
const _white = Color(0xFFFFFFFF);

class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.country);
  final NewsCountry country;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final all = Offset.zero & size;
    final fill = Paint()..isAntiAlias = true;
    void rect(Rect r, Color color) => canvas.drawRect(r, fill..color = color);

    switch (country) {
      case NewsCountry.uk:
        _unionJack(canvas, all);
      case NewsCountry.australia:
        rect(all, _navy);
        _unionJack(canvas, Rect.fromLTWH(0, 0, w / 2, h / 2));
        _star(canvas, Offset(w * .25, h * .75), h * .15, 7, _white);
        for (final (x, y, r) in const [
          (.75, .83, .075),
          (.60, .45, .075),
          (.75, .17, .075),
          (.88, .38, .075),
          (.80, .57, .045),
        ]) {
          _star(canvas, Offset(w * x, h * y), h * r, 5, _white);
        }
      case NewsCountry.newZealand:
        rect(all, _navy);
        _unionJack(canvas, Rect.fromLTWH(0, 0, w / 2, h / 2));
        for (final (x, y) in const [
          (.75, .80),
          (.63, .42),
          (.75, .18),
          (.87, .38),
        ]) {
          _star(canvas, Offset(w * x, h * y), h * .095, 5, _white);
          _star(canvas, Offset(w * x, h * y), h * .065, 5, _red);
        }
      case NewsCountry.germany:
        rect(Rect.fromLTWH(0, 0, w, h / 3), const Color(0xFF000000));
        rect(Rect.fromLTWH(0, h / 3, w, h / 3), const Color(0xFFDD0000));
        rect(Rect.fromLTWH(0, h * 2 / 3, w, h / 3), const Color(0xFFFFCE00));
      case NewsCountry.ireland:
        rect(Rect.fromLTWH(0, 0, w / 3, h), const Color(0xFF169B62));
        rect(Rect.fromLTWH(w / 3, 0, w / 3, h), _white);
        rect(Rect.fromLTWH(w * 2 / 3, 0, w / 3, h), const Color(0xFFFF883E));
      case NewsCountry.canada:
        const red = Color(0xFFD52B1E);
        rect(all, _white);
        rect(Rect.fromLTWH(0, 0, w / 4, h), red);
        rect(Rect.fromLTWH(w * 3 / 4, 0, w / 4, h), red);
        _mapleLeaf(canvas, Offset(w / 2, h / 2), h * .38, red);
      case NewsCountry.kenya:
        const green = Color(0xFF006600);
        const kRed = Color(0xFFBB0000);
        rect(Rect.fromLTWH(0, 0, w, h * .3), const Color(0xFF000000));
        rect(Rect.fromLTWH(0, h * .3, w, h * .4), _white);
        rect(Rect.fromLTWH(0, h * .35, w, h * .3), kRed);
        rect(Rect.fromLTWH(0, h * .7, w, h * .3), green);
        final shield = Rect.fromCenter(
          center: Offset(w / 2, h / 2),
          width: h * .42,
          height: h * .86,
        );
        canvas.drawOval(shield, fill..color = const Color(0xFF000000));
        canvas.drawOval(
          Rect.fromCenter(
            center: shield.center,
            width: shield.width * .5,
            height: shield.height * .96,
          ),
          fill..color = kRed,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: shield.center,
            width: shield.width * .16,
            height: shield.height * .34,
          ),
          fill..color = _white,
        );
      case NewsCountry.international:
        break;
    }
  }

  /// The Union Jack, simplified (the red saltire is not offset).
  static void _unionJack(Canvas canvas, Rect r) {
    canvas.save();
    canvas.clipRect(r);
    canvas.drawRect(r, Paint()..color = _navy);
    final h = r.height;
    final line = Paint()
      ..isAntiAlias = true
      ..strokeCap = StrokeCap.square;
    void diagonals(double width, Color color) {
      line
        ..strokeWidth = width
        ..color = color;
      canvas.drawLine(r.topLeft, r.bottomRight, line);
      canvas.drawLine(r.bottomLeft, r.topRight, line);
    }

    diagonals(h * .2, _white);
    diagonals(h * .07, _red);
    final fill = Paint()..isAntiAlias = true;
    canvas.drawRect(
      Rect.fromCenter(center: r.center, width: r.width, height: h / 3),
      fill..color = _white,
    );
    canvas.drawRect(
      Rect.fromCenter(center: r.center, width: h / 3, height: h),
      fill,
    );
    canvas.drawRect(
      Rect.fromCenter(center: r.center, width: r.width, height: h / 5),
      fill..color = _red,
    );
    canvas.drawRect(
      Rect.fromCenter(center: r.center, width: h / 5, height: h),
      fill,
    );
    canvas.restore();
  }

  static void _star(
    Canvas canvas,
    Offset centre,
    double radius,
    int points,
    Color color,
  ) {
    final path = Path();
    final inner = radius * (points == 7 ? .48 : .42);
    for (var i = 0; i < points * 2; i++) {
      final r = i.isEven ? radius : inner;
      final angle = -math.pi / 2 + i * math.pi / points;
      final p = centre + Offset(math.cos(angle) * r, math.sin(angle) * r);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..isAntiAlias = true
        ..color = color,
    );
  }

  /// A simplified maple leaf: the right half's outline, mirrored.
  static void _mapleLeaf(
    Canvas canvas,
    Offset centre,
    double size,
    Color color,
  ) {
    const right = [
      (0.0, -1.0),
      (0.14, -0.72),
      (0.32, -0.80),
      (0.24, -0.32),
      (0.56, -0.58),
      (0.50, -0.40),
      (0.84, -0.46),
      (0.70, -0.18),
      (0.86, -0.08),
      (0.44, 0.24),
      (0.50, 0.40),
      (0.06, 0.32),
      (0.06, 0.80),
    ];
    final points = [
      for (final (x, y) in right) Offset(x, y),
      for (final (x, y) in right.reversed) Offset(-x, y),
    ];
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final p = centre + points[i] * size;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..isAntiAlias = true
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_FlagPainter old) => old.country != country;
}
