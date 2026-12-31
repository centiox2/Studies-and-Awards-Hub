import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;

import '../../design/app_theme.dart';
import '../../services/exchange_rates.dart';
import '../../widgets/motion.dart';

/// Small rates need their digits: "0.0119", "84.35".
String rateText(double r) =>
    NumberFormat(r >= 1 ? '#,##0.00' : '0.0000', 'en').format(r);

/// Round values between [low] and [high] for a chart's lines, about [count]
/// of them: 84, 86, 88.
List<double> niceSteps(double low, double high, {int count = 4}) {
  final span = high - low;
  if (!(span > 0) || !span.isFinite) return [low];
  final raw = span / count;
  final power = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final step =
      power *
      [
        1,
        2,
        2.5,
        5,
        10,
      ].firstWhere((s) => s * power >= raw * .999, orElse: () => 10);
  return [for (var n = (low / step).ceil(); n * step <= high; n++) n * step];
}

/// A rate over time: a line over a soft tint, with the day and the rate
/// wherever the pointer or a finger is.
class RateChart extends StatefulWidget {
  const RateChart({
    super.key,
    required this.points,
    required this.unit,
    required this.name,
    this.height = 240,
  });

  /// At least two, the oldest first.
  final List<RatePoint> points;

  /// Before each rate ("KSh").
  final String unit;

  /// Read out: "1 AUD in KSh, the last month".
  final String name;
  final double height;

  @override
  State<RateChart> createState() => _RateChartState();
}

class _RateChartState extends State<RateChart> {
  int? _at;

  @override
  void didUpdateWidget(RateChart old) {
    super.didUpdateWidget(old);
    if (old.points.length != widget.points.length) _at = null;
  }

  void _point(double x, _Frame f) {
    final i = f.nearest(x);
    if (i != _at) setState(() => _at = i);
  }

  void _leave() {
    if (_at != null) setState(() => _at = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final points = widget.points;
    final scaler = MediaQuery.textScalerOf(context);
    final small = theme.textTheme.labelSmall!.copyWith(color: c.textMuted);
    final rates = [for (final p in points) p.rate];
    final low = rates.reduce(math.min);
    final high = rates.reduce(math.max);
    return Semantics(
      image: true,
      label:
          '${widget.name}: from ${rateText(rates.first)} to '
          '${rateText(rates.last)}, lowest ${rateText(low)}, '
          'highest ${rateText(high)}',
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, box) {
            final frame = _Frame(
              points: points,
              low: low,
              high: high,
              size: Size(box.maxWidth, widget.height),
              label: Dt.tab(small),
              scaler: scaler,
            );
            final at = _at;
            return MouseRegion(
              cursor: SystemMouseCursors.precise,
              onHover: (e) => _point(e.localPosition.dx, frame),
              onExit: (_) => _leave(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _point(d.localPosition.dx, frame),
                onHorizontalDragStart: (d) => _point(d.localPosition.dx, frame),
                onHorizontalDragUpdate: (d) =>
                    _point(d.localPosition.dx, frame),
                onHorizontalDragEnd: (_) => _leave(),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      // The line draws itself, once for each new graph.
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey('${widget.name} ${points.length}'),
                        tween: Tween(begin: 0, end: 1),
                        duration: Motion.of(context, Motion.slow * 2),
                        curve: Motion.curve,
                        builder: (context, t, _) => CustomPaint(
                          painter: _RatePainter(
                            frame,
                            line: Dt.money(theme.brightness),
                            grid: c.gridline,
                            ground: c.surface,
                            mark: c.borderStrong,
                            shown: t,
                            at: at,
                          ),
                        ),
                      ),
                    ),
                    if (at != null && at < points.length)
                      _Tip(
                        key: const ValueKey('rate-tip'),
                        at: frame.place(at),
                        width: box.maxWidth,
                        rate: '${widget.unit} ${rateText(points[at].rate)}',
                        day: DateFormat('EEE d MMM yyyy')
                            .format(points[at].day),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The day and rate under the pointer, on the side with room.
class _Tip extends StatelessWidget {
  const _Tip({
    super.key,
    required this.at,
    required this.width,
    required this.rate,
    required this.day,
  });

  final Offset at;
  final double width;
  final String rate;
  final String day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final right = at.dx > width / 2;
    return Positioned(
      top: 0,
      left: right ? null : at.dx + Dt.s12,
      right: right ? width - at.dx + Dt.s12 : null,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: Dt.s12,
            vertical: Dt.s8,
          ),
          decoration: BoxDecoration(
            color: c.tipBg,
            borderRadius: BorderRadius.circular(Dt.rSm),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                rate,
                style: Dt.tab(theme.textTheme.titleSmall!)
                    .copyWith(color: c.tipFg),
              ),
              Text(
                day,
                style: theme.textTheme.bodySmall?.copyWith(color: c.tipFg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where everything of the chart goes.
class _Frame {
  _Frame({
    required this.points,
    required double low,
    required double high,
    required this.size,
    required this.label,
    required this.scaler,
  }) {
    // A rate that didn't move is a line in the middle.
    final span = high - low;
    final room = span > 0 ? span * .12 : high * .01;
    bottom = low - room;
    top = high + room;
    lines = niceSteps(bottom, top);
    var widest = 0.0;
    for (final v in lines) {
      final words = _words(rateText(v));
      widest = math.max(widest, words.width);
      words.paint.dispose();
    }
    final line = scaler.scale(label.fontSize!) * label.height!;
    plot = Rect.fromLTRB(
      0,
      line / 2,
      math.max(1, size.width - widest - Dt.s12),
      math.max(line, size.height - line - Dt.s8),
    );
  }

  final List<RatePoint> points;
  final Size size;
  final TextStyle label;
  final TextScaler scaler;
  late final double bottom;
  late final double top;
  late final List<double> lines;
  late final Rect plot;

  late final int _first = points.first.day.millisecondsSinceEpoch;
  late final int _span = math.max(
    1,
    points.last.day.millisecondsSinceEpoch - _first,
  );

  double x(DateTime day) =>
      plot.left + plot.width * (day.millisecondsSinceEpoch - _first) / _span;

  double y(double rate) =>
      plot.bottom - plot.height * (rate - bottom) / (top - bottom);

  Offset place(int i) => Offset(x(points[i].day), y(points[i].rate));

  int nearest(double at) {
    var best = 0;
    for (var i = 1; i < points.length; i++) {
      if ((x(points[i].day) - at).abs() < (x(points[best].day) - at).abs()) {
        best = i;
      }
    }
    return best;
  }

  ({TextPainter paint, double width, double height}) _words(String text) {
    final p = TextPainter(
      text: TextSpan(text: text, style: label),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    return (paint: p, width: p.width, height: p.height);
  }

  void write(
    Canvas canvas,
    String text,
    Offset Function(double w, double h) to,
  ) {
    final (:paint, :width, :height) = _words(text);
    paint.paint(canvas, to(width, height));
    paint.dispose();
  }

  /// The days written under the chart: as many as fit, evenly apart.
  List<DateTime> get marks {
    final wide = scaler.scale(label.fontSize!) * 7;
    final n = (plot.width / wide).floor().clamp(2, 6);
    return [
      for (var i = 0; i < n; i++)
        DateTime.fromMillisecondsSinceEpoch(
          _first + _span * i ~/ (n - 1),
          isUtc: true,
        ),
    ];
  }

  /// "4 Dec", or "Dec 2026" over years.
  String dayText(DateTime d) => DateFormat(
    _span > const Duration(days: 300).inMilliseconds ? 'MMM yyyy' : 'd MMM',
  ).format(d);
}

class _RatePainter extends CustomPainter {
  const _RatePainter(
    this.f, {
    required this.line,
    required this.grid,
    required this.ground,
    required this.mark,
    required this.shown,
    required this.at,
  });

  final _Frame f;
  final Color line;
  final Color grid;
  final Color ground;
  final Color mark;

  /// How much of the line is drawn yet, from 0 to 1.
  final double shown;
  final int? at;

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in f.lines) {
      final y = f.y(v);
      canvas.drawLine(Offset(f.plot.left, y), Offset(f.plot.right, y), rule);
      f.write(canvas, rateText(v), (w, h) => Offset(size.width - w, y - h / 2));
    }
    final marks = f.marks;
    for (final (i, d) in marks.indexed) {
      f.write(canvas, f.dayText(d), (w, h) {
        // The first and last stay inside.
        final x = f.x(d);
        final left = i == 0
            ? x
            : i == marks.length - 1
            ? x - w
            : x - w / 2;
        return Offset(left, size.height - h);
      });
    }

    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(
        f.plot.left - 2,
        0,
        f.plot.left + (f.plot.width + 8) * shown,
        size.height,
      ),
    );
    final path = ratePath([
      for (var i = 0; i < f.points.length; i++) f.place(i),
    ]);
    final under = Path.from(path)
      ..lineTo(f.plot.right, f.plot.bottom)
      ..lineTo(f.plot.left, f.plot.bottom)
      ..close();
    canvas.drawPath(
      under,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [line.withValues(alpha: .20), line.withValues(alpha: 0)],
        ).createShader(f.plot),
    );
    canvas.drawPath(path, rateStroke(line, 2));
    canvas.restore();

    final spot = at != null && at! < f.points.length ? at! : null;
    if (spot != null) {
      final x = f.place(spot).dx;
      canvas.drawLine(
        Offset(x, f.plot.top),
        Offset(x, f.plot.bottom),
        Paint()
          ..color = mark
          ..strokeWidth = 1,
      );
    }
    if (spot != null || shown == 1) {
      final o = f.place(spot ?? f.points.length - 1);
      canvas.drawCircle(o, 6, Paint()..color = ground);
      canvas.drawCircle(o, 4, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(_RatePainter old) =>
      old.f.points != f.points ||
      old.f.size != f.size ||
      old.f.label != f.label ||
      old.f.scaler != f.scaler ||
      old.shown != shown ||
      old.at != at ||
      old.line != line ||
      old.ground != ground;
}

Path ratePath(List<Offset> places) {
  final path = Path()..moveTo(places.first.dx, places.first.dy);
  for (final p in places.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  return path;
}

Paint rateStroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// The line by itself, beside a figure. It only repeats what's written.
class RateSpark extends StatelessWidget {
  const RateSpark(this.points, {super.key, required this.color});

  final List<RatePoint> points;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      painter: _SparkPainter(points, color),
      size: Size.infinite,
    ),
  );
}

class _SparkPainter extends CustomPainter {
  const _SparkPainter(this.points, this.color);
  final List<RatePoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final rates = [for (final p in points) p.rate];
    final low = rates.reduce(math.min);
    final span = rates.reduce(math.max) - low;
    final h = size.height - 4;
    canvas.drawPath(
      ratePath([
        for (final (i, r) in rates.indexed)
          Offset(
            size.width * i / (rates.length - 1),
            span == 0 ? size.height / 2 : 2 + h * (1 - (r - low) / span),
          ),
      ]),
      rateStroke(color, 1.5),
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.points != points || old.color != color;
}
