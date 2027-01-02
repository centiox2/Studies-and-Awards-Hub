import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import 'insight_charts.dart';

/// One day (or week) of a [TrendChart].
typedef TrendPoint = ({String label, String day, num value, num? before});

/// One measure over time as a line on a soft fill, with the days before as
/// a quiet grey line. Pointing at it (or a finger on it) shows the day.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.points,
    required this.said,
    required this.says,
    required this.axis,
    required this.now,
    required this.earlier,
    this.height = 220,
  });

  final List<TrendPoint> points;

  /// What it shows, for a screen reader.
  final String said;

  /// A value in words ("12 people"), and short on the axis.
  final String Function(num v) says;
  final String Function(num v) axis;

  /// What the two lines are ("These 30 days", "The 30 days before").
  final String now;
  final String earlier;
  final double height;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? _at;

  static const _tipWidth = 190.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final points = widget.points;
    final small = Dt.tab(theme.textTheme.labelSmall!)
        .copyWith(color: c.textMuted, fontWeight: FontWeight.w400);
    final compared = points.any((p) => p.before != null);
    final high = BarsChart.top(
      points.fold<num>(
        0,
        (m, p) => math.max(m, math.max(p.value, p.before ?? 0)),
      ),
    );
    final scale = MediaQuery.textScalerOf(context);
    final left = scale.scale(44);
    final height = widget.height;
    return Semantics(
      label: widget.said,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final width = math.max(1.0, box.maxWidth - left);
              // (The first and the last on the edges.)
              double x(int i) => points.length < 2
                  ? width / 2
                  : width * i / (points.length - 1);
              void point(Offset at) {
                final i = points.length < 2
                    ? 0
                    : ((at.dx - left) / width * (points.length - 1))
                          .round()
                          .clamp(0, points.length - 1);
                if (i != _at) setState(() => _at = i);
              }

              final at = _at != null && _at! < points.length ? _at : null;
              // As many dates as there is room for, from today back.
              final every = points.length < 2
                  ? 1
                  : math.max(
                      1,
                      (scale.scale(58) / (width / (points.length - 1))).ceil(),
                    );
              return MouseRegion(
                onHover: (e) => point(e.localPosition),
                onExit: (_) => setState(() => _at = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => point(d.localPosition),
                  onHorizontalDragUpdate: (d) => point(d.localPosition),
                  onHorizontalDragEnd: (_) => setState(() => _at = null),
                  child: Column(
                    children: [
                      SizedBox(
                        height: height,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (final part in const [0, 0.5, 1])
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: (height - 1) * part,
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: left,
                                      height: 1,
                                      child: OverflowBox(
                                        maxHeight: 24,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          widget.axis(high * part),
                                          maxLines: 1,
                                          style: small,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: ColoredBox(
                                        color: part == 0
                                            ? c.border
                                            : c.gridline,
                                        child: const SizedBox(height: 1),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Positioned.fill(
                              left: left,
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(begin: 0, end: 1),
                                duration: Motion.of(context, Motion.slow),
                                curve: Motion.curve,
                                builder: (context, shown, _) => CustomPaint(
                                  painter: _Lines(
                                    points: points,
                                    high: high,
                                    color: c.seriesExisting,
                                    quiet: c.control,
                                    surface: c.surface,
                                    guide: c.border,
                                    at: at,
                                    shown: shown,
                                  ),
                                ),
                              ),
                            ),
                            if (at != null)
                              Positioned(
                                left:
                                    (left + x(at) + 12 + _tipWidth) >
                                        box.maxWidth
                                    ? math.max(0, left + x(at) - 12 - _tipWidth)
                                    : left + x(at) + 12,
                                top: 0,
                                width: _tipWidth,
                                child: IgnorePointer(
                                  child: _Tip(points[at], widget.says),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: Dt.s8),
                      SizedBox(
                        height: scale.scale(16),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (final (i, p) in points.indexed)
                              if ((points.length - 1 - i) % every == 0)
                                Positioned(
                                  // (The last ends at the edge; the others
                                  // stand under their day.)
                                  left: i == points.length - 1
                                      ? null
                                      : left + x(i) - 40,
                                  right: i == points.length - 1 ? 0 : null,
                                  width: i == points.length - 1 ? null : 80,
                                  child: Text(
                                    i == 0 && x(0) + left < 40 ? '' : p.label,
                                    maxLines: 1,
                                    textAlign: TextAlign.center,
                                    style: small,
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (compared) ...[
            const SizedBox(height: Dt.s12),
            Wrap(
              spacing: Dt.s16,
              runSpacing: Dt.s4,
              children: [
                _Line(c.seriesExisting, widget.now),
                _Line(c.control, widget.earlier),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// What a line is.
class _Line extends StatelessWidget {
  const _Line(this.color, this.name);

  final Color color;
  final String name;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 2,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(Dt.rPill),
        ),
      ),
      const SizedBox(width: Dt.s6),
      Flexible(
        child: Text(name, style: Theme.of(context).textTheme.labelMedium),
      ),
    ],
  );
}

/// The day pointed at, and the one it is compared with.
class _Tip extends StatelessWidget {
  const _Tip(this.p, this.says);

  final TrendPoint p;
  final String Function(num v) says;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    Widget line(Color color, String text, {bool strong = false}) => Padding(
      padding: const EdgeInsets.only(top: Dt.s4),
      child: Row(
        children: [
          MeaningDot(color, size: 8),
          const SizedBox(width: Dt.s8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Dt.tab(theme.textTheme.bodySmall!).copyWith(
                color: strong ? c.text : c.textMuted,
                fontWeight: strong ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Dt.s12, vertical: Dt.s8),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rSm),
        boxShadow: c.shadowFloat,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(p.day, style: theme.textTheme.labelMedium),
          line(c.seriesExisting, says(p.value), strong: true),
          if (p.before case final before?)
            line(c.control, '${says(before)} before'),
        ],
      ),
    );
  }
}

class _Lines extends CustomPainter {
  const _Lines({
    required this.points,
    required this.high,
    required this.color,
    required this.quiet,
    required this.surface,
    required this.guide,
    required this.at,
    required this.shown,
  });

  final List<TrendPoint> points;
  final double high;
  final Color color;
  final Color quiet;
  final Color surface;
  final Color guide;
  final int? at;
  final double shown;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    Offset spot(int i, num v) => Offset(
      points.length < 2 ? size.width / 2 : size.width * i / (points.length - 1),
      // (Half a line inside, so the highest isn't cut.)
      size.height - 1 - (size.height - 2) * (v / high),
    );
    Paint pen(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..save()
      // (Room for the round ends.)
      ..clipRect(
        Rect.fromLTRB(-6, -6, (size.width + 12) * shown - 6, size.height),
      );
    final before = <Offset>[
      for (final (i, p) in points.indexed)
        if (p.before case final v?) spot(i, v),
    ];
    if (before.length > 1) {
      canvas.drawPath(Path()..addPolygon(before, false), pen(quiet, 1.5));
    }
    final now = [for (final (i, p) in points.indexed) spot(i, p.value)];
    if (now.length > 1) {
      canvas
        ..drawPath(
          Path()..addPolygon([
            Offset(now.first.dx, size.height),
            ...now,
            Offset(now.last.dx, size.height),
          ], true),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.2),
                color.withValues(alpha: 0),
              ],
            ).createShader(Offset.zero & size),
        )
        ..drawPath(Path()..addPolygon(now, false), pen(color, 2));
    }
    canvas.restore();
    void dot(Offset o, Color color) => canvas
      ..drawCircle(o, 6, Paint()..color = surface)
      ..drawCircle(o, 4, Paint()..color = color);
    if (at case final i?) {
      final o = now[i];
      canvas.drawLine(
        Offset(o.dx, 0),
        Offset(o.dx, size.height),
        Paint()
          ..color = guide
          ..strokeWidth = 1,
      );
      if (points[i].before case final v?) dot(spot(i, v), quiet);
      dot(o, color);
    } else if (shown == 1 || now.length == 1) {
      dot(now.last, color);
    }
  }

  @override
  bool shouldRepaint(_Lines old) =>
      old.at != at ||
      old.shown != shown ||
      old.points != points ||
      old.color != color;
}

/// A line of a [ShareTable]: a name with a soft bar behind it for its share,
/// and its figures.
typedef ShareRow = ({
  String name,
  IconData? icon,
  double share,
  List<String> figures,

  /// In hundredths, against the days before (null: nothing to compare).
  int? change,

  /// Said under the name where there's no room for the other figures.
  String more,
  VoidCallback? onTap,
});

/// Names with their figures in columns, the longest bar first: the first
/// figure is what the bar is for.
class ShareTable extends StatelessWidget {
  const ShareTable({
    super.key,
    required this.name,
    required this.heads,
    required this.rows,
    this.changes = false,
  });

  /// Over the names.
  final String name;
  final List<String> heads;
  final List<ShareRow> rows;

  /// With a column for what changed.
  final bool changes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, box) {
        final column = 84.0 * math.max(1.0, scale);
        final changed = changes ? 68.0 * math.max(1.0, scale) : 0.0;
        // The name keeps at least 190; the last figures go first.
        final fit = ((box.maxWidth - 190 * scale - changed) / column)
            .floor()
            .clamp(1, heads.length);
        final less = fit < heads.length;
        final head = microLabel(theme);
        Widget cell(String text, TextStyle? style) => SizedBox(
          width: column,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: style,
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Dt.s8),
              child: Row(
                children: [
                  Expanded(child: Text(name, style: head)),
                  for (final h in heads.take(fit)) cell(h, head),
                  if (changes) SizedBox(width: changed),
                ],
              ),
            ),
            for (final (i, r) in rows.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: Dt.s4),
                child: InkWell(
                  onTap: r.onTap,
                  borderRadius: BorderRadius.circular(Dt.rInner),
                  child: Row(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: GrowIn(
                                axis: Axis.horizontal,
                                index: i,
                                child: FractionallySizedBox(
                                  alignment: AlignmentDirectional.centerStart,
                                  widthFactor: r.share.clamp(0.012, 1),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: c.tone(Tone.blue).bg,
                                      borderRadius: BorderRadius.circular(
                                        Dt.rInner,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: context.sizes.isTouch ? 44 : 34,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Dt.s8,
                                  vertical: Dt.s6,
                                ),
                                child: Row(
                                  children: [
                                    if (r.icon case final icon?) ...[
                                      Icon(icon, size: 16, color: c.textMuted),
                                      const SizedBox(width: Dt.s8),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            r.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w500,
                                                ),
                                          ),
                                          if (less && r.more.isNotEmpty)
                                            Text(
                                              r.more,
                                              style: theme.textTheme.bodySmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final (i, f) in r.figures.take(fit).indexed)
                        cell(
                          f,
                          Dt.tab(theme.textTheme.bodyMedium!).copyWith(
                            fontWeight: i == 0 ? FontWeight.w600 : null,
                            color: i == 0 ? c.text : c.textSecondary,
                          ),
                        ),
                      if (changes)
                        SizedBox(
                          width: changed,
                          child: r.change == null
                              ? null
                              : ChangeWord(r.change!),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// "↑ 12%" in green, "↓ 8%" in amber, and grey when it is as before.
class ChangeWord extends StatelessWidget {
  const ChangeWord(this.change, {super.key});

  /// In hundredths.
  final int change;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Text(
      change == 0 ? '=' : '${change > 0 ? '↑' : '↓'} ${change.abs()}%',
      maxLines: 1,
      textAlign: TextAlign.end,
      semanticsLabel: change == 0
          ? 'as before'
          : '${change.abs()}% ${change > 0 ? 'more' : 'less'} than before',
      style: Dt.tab(Theme.of(context).textTheme.labelMedium!).copyWith(
        color: change == 0
            ? c.textMuted
            : c.tone(change > 0 ? Tone.green : Tone.amber).fg,
      ),
    );
  }
}

/// How much [now] is over [before], in hundredths; null when there was
/// nothing before.
int? changeOf(num now, num before) =>
    before <= 0 ? null : ((now - before) * 100 / before).round();
