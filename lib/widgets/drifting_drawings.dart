import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'office_drawings.dart';

/// [child] on [color], with the office's small drawings floating behind it:
/// all of them drift slowly across, each sways on its own, and the stars
/// twinkle.
///
/// The drawings are made once, into one small picture, and put in their
/// places with a single call each time: that is next to no work, and no
/// more than a megabyte or so. They stand still with less motion asked for,
/// and while the app isn't the one being used.
///
/// After a while they slow down and stop, and from then on nothing is
/// drawn: soon on a page that's open all day ([rests]), else once nobody has
/// touched them for a minute. They set off again when the page is come back
/// to, or they are pointed at.
class DriftingDrawings extends StatefulWidget {
  const DriftingDrawings(
    this.color, {
    super.key,
    required this.line,
    required this.gold,
    this.soft = false,
    this.rests = false,
    required this.child,
  });

  /// As the office's navy panels are: fainter behind the words on the left,
  /// and coming to rest.
  const DriftingDrawings.panel(
    this.color, {
    super.key,
    required this.line,
    required this.gold,
    required this.child,
  }) : soft = true,
       rests = true;

  final Color color;
  final Color line;
  final Color gold;

  /// Fainter on the left, where the words are.
  final bool soft;

  /// Whether they rest soon, also with someone there.
  final bool rests;
  final Widget child;

  /// Whether they move at all (the real app only: a test that waits for
  /// everything to settle would wait forever).
  static bool moves = false;

  /// How long they move before they come to rest.
  static const restsAfter = Duration(seconds: 24);
  static const leftAfter = Duration(minutes: 1);

  @override
  State<DriftingDrawings> createState() => _DriftingDrawingsState();
}

class _DriftingDrawingsState extends State<DriftingDrawings>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final AppLifecycleListener _life;

  /// How long they have been moving, in seconds.
  final _time = ValueNotifier<double>(0);
  Duration _last = Duration.zero;
  bool _used = true;

  /// Whether the page they're on is the one showing.
  bool _showing = true;

  /// How long since they were set off, and how fast they go by now: 0
  /// (still) to 1. They never start or stop with a jerk.
  double _awake = 0;
  double _speed = 0;

  ui.Image? _sheet;
  double _ratio = 1;
  (Color, Color, double)? _asked;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    final now = SchedulerBinding.instance.lifecycleState;
    _used = now == null || now == AppLifecycleState.resumed;
    _life = AppLifecycleListener(
      onStateChange: (s) {
        final used = s == AppLifecycleState.resumed;
        if (used && !_used) _awake = 0;
        _used = used;
        _startOrStop();
      },
    );
  }

  /// Thirty times a second is smooth for something this slow.
  void _tick(Duration t) {
    // (After a pause, on from where they were.)
    final gone = math.min((t - _last).inMicroseconds / 1e6, .1);
    if (gone < 1 / 31) return;
    _last = t;
    _awake += gone;
    final tired = _tired;
    // Two seconds to come to rest, one to set off.
    _speed = (_speed + (tired ? -gone / 2 : gone)).clamp(0.0, 1.0);
    _time.value += gone * Curves.easeInOut.transform(_speed);
    if (tired && _speed == 0) _ticker.stop();
  }

  bool get _tired =>
      _awake >
      (widget.rests ? DriftingDrawings.restsAfter : DriftingDrawings.leftAfter)
          .inSeconds;

  /// Sets them off again, or keeps them going.
  void _wake() {
    _awake = 0;
    _startOrStop();
  }

  void _startOrStop() {
    final go =
        mounted &&
        DriftingDrawings.moves &&
        _used &&
        _showing &&
        _sheet != null &&
        !(_speed == 0 && _tired) &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (go == _ticker.isActive) return;
    if (go) {
      _last = Duration.zero;
      _ticker.start();
    } else {
      _ticker.stop();
      _speed = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final showing = TickerMode.valuesOf(context).enabled;
    if (showing && !_showing) _awake = 0;
    _showing = showing;
    _make();
  }

  @override
  void didUpdateWidget(DriftingDrawings old) {
    super.didUpdateWidget(old);
    _make();
  }

  void _make() {
    final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    final wanted = (widget.line, widget.gold, ratio);
    if (!DriftingDrawings.moves || _asked == wanted) return _startOrStop();
    _asked = wanted;
    unawaited(_draw(wanted));
  }

  Future<void> _draw((Color, Color, double) wanted) async {
    final (line, gold, ratio) = wanted;
    ui.Image? image;
    try {
      image = await drawingsSheet(line: line, gold: gold, ratio: ratio);
    } catch (_) {
      // They stay where they are.
    }
    if (image == null) return;
    if (!mounted || _asked != wanted) return image.dispose();
    final old = _sheet;
    setState(() {
      _sheet = image;
      _ratio = ratio;
    });
    old?.dispose();
    _startOrStop();
  }

  @override
  void dispose() {
    _life.dispose();
    _ticker.dispose();
    _time.dispose();
    _sheet?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    final all = Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          // By itself: what's over it isn't drawn again with it.
          child: RepaintBoundary(
            child: CustomPaint(
              painter: sheet == null
                  ? NavyPanel(
                      widget.color,
                      line: widget.line,
                      gold: widget.gold,
                      soft: widget.soft,
                    )
                  : _DriftPainter(
                      _time,
                      sheet,
                      _ratio,
                      widget.color,
                      widget.gold.a,
                      soft: widget.soft,
                    ),
            ),
          ),
        ),
        widget.child,
      ],
    );
    return MouseRegion(
      onEnter: (_) => _wake(),
      onHover: widget.rests ? null : (_) => _wake(),
      child: Listener(onPointerDown: (_) => _wake(), child: all),
    );
  }
}

/// A drawing's own square on the sheet. (The mark is the widest.)
const _cell = 64.0;
const _across = 5;
final _kinds = [
  for (final k in wallpaperDrawings.keys)
    if (k != 'swoosh') k,
];

/// Every drawing once, on one picture. The gold is solid on it and the
/// lines as much fainter as they are to be: it's put down at [gold]'s
/// strength.
@visibleForTesting
Future<ui.Image> drawingsSheet({
  required Color line,
  required Color gold,
  required double ratio,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(ratio);
  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final faint = line.withValues(alpha: (line.a / gold.a).clamp(0.0, 1.0));
  for (final (i, kind) in _kinds.indexed) {
    canvas
      ..save()
      ..translate((i % _across + .5) * _cell, (i ~/ _across + .5) * _cell)
      ..scale(.92)
      ..translate(-24, -24)
      ..drawPath(wallpaperPath(wallpaperDrawings[kind]!), pen..color = faint);
    if (kind == 'mark') {
      canvas.drawPath(
        wallpaperPath(wallpaperDrawings['swoosh']!),
        pen..color = gold.withValues(alpha: 1),
      );
    }
    canvas.restore();
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(
      (_across * _cell * ratio).ceil(),
      ((_kinds.length / _across).ceil() * _cell * ratio).ceil(),
    );
  } finally {
    picture.dispose();
  }
}

/// Where a drawing is [t] seconds in: how far from its place, how far it's
/// turned (radians), and how strong. At 0 it's in its place exactly, so the
/// first picture goes over into this one unseen.
@visibleForTesting
(Offset, double, double) drawingSway(String kind, int seed, double t) {
  final random = math.Random(seed);
  double wave(double seconds) {
    final phase = random.nextDouble() * 2 * math.pi;
    return math.sin(t * 2 * math.pi / seconds + phase);
  }

  final x = wave(9 + random.nextDouble() * 6);
  final y = wave(6 + random.nextDouble() * 5);
  final turn = wave(8 + random.nextDouble() * 6);
  final shine = wave(3 + random.nextDouble() * 3);
  final on = Curves.easeInOut.transform((t / 3).clamp(0.0, 1.0));
  // What flies goes further than what stands.
  final far = switch (kind) {
    'jet' || 'paper' => 12.0,
    'dot' || 'ring' || 'plus' => 7.0,
    'star' => 3.0,
    _ => 5.0,
  };
  return (
    Offset(x * far, y * far) * on,
    turn * (kind == 'star' ? .3 : .1) * on,
    kind == 'star' ? 1 + (.9 + shine) * .9 * on : 1,
  );
}

class _DriftPainter extends CustomPainter {
  _DriftPainter(
    this.time,
    this.sheet,
    this.ratio,
    this.color,
    this.strength, {
    required this.soft,
  }) : super(repaint: time);

  final ValueNotifier<double> time;
  final ui.Image sheet;
  final double ratio;
  final Color color;
  final double strength;
  final bool soft;

  /// How far all of them go in a second.
  static const _drift = Offset(-5, -3.5);

  static final _kindOf = [
    for (final p in wallpaperPlaces) _kinds.indexOf(p.$1),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = color);
    final t = time.value;
    final gone = _drift * t;
    final Size(width: w, height: h) = wallpaperTile;
    const reach = _cell / 2 + 12;
    final cell = _cell * ratio;
    final puts = <double>[];
    final from = <double>[];
    final strong = <int>[];
    for (final (i, (kind, x, y, turned)) in wallpaperPlaces.indexed) {
      // Every repeat of it that's in sight. A repeat keeps its number as it
      // goes across, and with it its own way of swaying.
      final x0 = x + gone.dx, y0 = y + gone.dy;
      for (
        var c = ((-reach - x0) / w).ceil();
        x0 + c * w < size.width + reach;
        c++
      ) {
        for (
          var r = ((-reach - y0) / h).ceil();
          y0 + r * h < size.height + reach;
          r++
        ) {
          final (off, sway, shine) = drawingSway(
            kind,
            i * 7919 + c * 104729 + r * 1299709,
            t,
          );
          final a = turned * math.pi / 180 + sway;
          final cos = math.cos(a) / ratio, sin = math.sin(a) / ratio;
          final half = cell / 2;
          puts
            ..add(cos)
            ..add(sin)
            ..add(x0 + c * w + off.dx - (cos - sin) * half)
            ..add(y0 + r * h + off.dy - (sin + cos) * half);
          final k = _kindOf[i];
          final left = k % _across * cell, top = k ~/ _across * cell;
          from
            ..add(left)
            ..add(top)
            ..add(left + cell)
            ..add(top + cell);
          final beside = soft
              ? softBeside(x0 + c * w + off.dx, size.width)
              : 1.0;
          final alpha = (strength * shine * beside * 255).round().clamp(0, 255);
          strong.add((alpha << 24) | 0xFFFFFF);
        }
      }
    }
    canvas.drawRawAtlas(
      sheet,
      Float32List.fromList(puts),
      Float32List.fromList(from),
      Int32List.fromList(strong),
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_DriftPainter old) =>
      old.sheet != sheet ||
      old.ratio != ratio ||
      old.color != color ||
      old.strength != strength ||
      old.soft != soft;
}
