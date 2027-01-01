import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/insights_service.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';

/// "45 s", "12 min", "3 h 20 min".
String spell(int seconds) {
  if (seconds < 60) return '$seconds s';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return h >= 20 || m == 0 ? '${count(h)} h' : '$h h $m min';
}

String count(int n) => NumberFormat.decimalPattern('en').format(n);

/// "1 person", "3 people".
String many(int n, String one, [String? more]) =>
    '${count(n)} ${n == 1 ? one : more ?? '${one}s'}';

/// 0–23 as "6 am".
String hourName(int h) =>
    '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'am' : 'pm'}';

/// One bar of a [BarsChart].
typedef ChartBar = ({String label, String tip, num value});

/// One measure over time: a bar a day (or a week), with the value of the one
/// pointed at, and faint guides with their number at the left.
class BarsChart extends StatelessWidget {
  const BarsChart({
    super.key,
    required this.bars,
    required this.said,
    this.axis = _plain,
    this.height = 170,
  });

  final List<ChartBar> bars;

  /// What it shows, for a screen reader.
  final String said;

  /// A value on the axis in words.
  final String Function(num v) axis;
  final double height;

  static String _plain(num v) => count(v.round());

  /// A round number at or over [max], so that half of it is round too.
  static double top(num max) {
    if (max <= 2) return 2;
    final size = math.pow(10, (math.log(max) / math.ln10).floor()).toDouble();
    for (final s in const [1, 2, 4, 6, 8, 10]) {
      if (size * s >= max) return size * s;
    }
    return size * 10;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final small = Dt.tab(theme.textTheme.labelSmall!)
        .copyWith(color: c.textMuted, fontWeight: FontWeight.w400);
    final high = top(bars.fold<num>(0, (m, b) => math.max(m, b.value)));
    final scale = MediaQuery.textScalerOf(context);
    final left = scale.scale(38);
    return Semantics(
      label: said,
      container: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final each = (box.maxWidth - left) / math.max(1, bars.length);
          // As many dates as there is room for, counted from today back.
          final every = math.max(1, (scale.scale(46) / each).ceil());
          return Column(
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
                                  axis(high * part),
                                  maxLines: 1,
                                  style: small,
                                ),
                              ),
                            ),
                            Expanded(
                              child: ColoredBox(
                                color: part == 0 ? c.border : c.gridline,
                                child: const SizedBox(height: 1),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Positioned.fill(
                      left: left,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, b) in bars.indexed)
                            Expanded(
                              child: ChartTip(
                                message: b.tip,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: b.value <= 0
                                      ? const SizedBox(width: double.infinity)
                                      : GrowIn(
                                          index: i,
                                          child: Container(
                                            width: (each * 0.62).clamp(3, 32),
                                            height: math.max(
                                              2,
                                              height * b.value / high,
                                            ),
                                            decoration: BoxDecoration(
                                              color: c.accent,
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                    top: Radius.circular(
                                                      Dt.rMark,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Dt.s6),
              Row(
                children: [
                  SizedBox(width: left),
                  for (final (i, b) in bars.indexed)
                    Expanded(
                      child: (bars.length - 1 - i) % every != 0
                          ? const SizedBox.shrink()
                          : SizedBox(
                              height: scale.scale(16),
                              child: OverflowBox(
                                maxWidth: each * every,
                                child: Text(
                                  b.label,
                                  maxLines: 1,
                                  textAlign: TextAlign.center,
                                  style: small,
                                ),
                              ),
                            ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// When the app is used: the days down, the hours across, darker the longer.
class HoursChart extends StatelessWidget {
  const HoursChart({super.key, required this.hours});

  /// Seconds by (weekday 1–7, hour).
  final Map<(int, int), int> hours;

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final small = Dt.tab(theme.textTheme.labelSmall!)
        .copyWith(color: c.textMuted, fontWeight: FontWeight.w400);
    // Office hours always; earlier and later only when there was something.
    final used = [
      for (final MapEntry(key: (_, h), value: s) in hours.entries)
        if (s > 0) h,
    ];
    final from = used.fold(7, math.min), to = used.fold(18, math.max);
    final max = hours.values.fold(0, math.max);
    final left = MediaQuery.textScalerOf(context).scale(34);
    MapEntry<(int, int), int>? busiest;
    for (final e in hours.entries) {
      if (e.value > (busiest?.value ?? 0)) busiest = e;
    }
    return Semantics(
      container: true,
      label: busiest == null
          ? 'When it is used: nothing yet'
          : 'When it is used: most on ${_days[busiest.key.$1 - 1]} at '
                '${hourName(busiest.key.$2)}',
      child: Column(
        children: [
          for (var d = 1; d <= 7; d++)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: left,
                    child: Text(_days[d - 1], maxLines: 1, style: small),
                  ),
                  for (var h = from; h <= to; h++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: ChartTip(
                          message:
                              '${_days[d - 1]}, ${hourName(h)}\n'
                              '${(hours[(d, h)] ?? 0) == 0 ? 'Not used' : spell(hours[(d, h)]!)}',
                          child: AnimatedContainer(
                            duration: Motion.of(context, Motion.medium),
                            height: 20,
                            decoration: BoxDecoration(
                              color: _shade(c, hours[(d, h)] ?? 0, max),
                              borderRadius: BorderRadius.circular(Dt.rMark),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: Dt.s4),
          Row(
            children: [
              SizedBox(width: left),
              for (var h = from; h <= to; h++)
                Expanded(
                  child: (h - from) % 3 != 0
                      ? const SizedBox.shrink()
                      : SizedBox(
                          height: MediaQuery.textScalerOf(context).scale(16),
                          child: OverflowBox(
                            maxWidth: 60,
                            child: Text(hourName(h), maxLines: 1, style: small),
                          ),
                        ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static Color _shade(Clarity c, int seconds, int max) => seconds <= 0
      ? c.track
      // (A little is still seen: from a sixth up.)
      : Color.lerp(c.track, c.accent, 0.16 + 0.84 * seconds / max)!;
}

/// A name with its figures, and a bar for its share of the longest.
class RankRow extends StatelessWidget {
  const RankRow({
    super.key,
    required this.name,
    required this.says,
    required this.share,
    this.second,
    this.icon,
    this.color,
  });

  final String name;

  /// The figure the bar is for.
  final String says;
  final double share;

  /// Other facts, under it.
  final String? second;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Dt.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: c.textMuted),
                const SizedBox(width: Dt.s8),
              ],
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: Dt.s12),
              Text(
                says,
                style: Dt.tab(theme.textTheme.bodyMedium!)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: Dt.s6),
          GrowIn(
            axis: Axis.horizontal,
            child: FilledBar(share: share, color: color ?? c.accent),
          ),
          if (second != null) ...[
            const SizedBox(height: Dt.s4),
            Text(
              second!,
              style: Dt.tab(theme.textTheme.bodySmall!)
                  .copyWith(color: c.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Where people came from to a page and where they went, as bands as thick
/// as how often: the page in the middle.
class FlowChart extends StatelessWidget {
  const FlowChart({
    super.key,
    required this.page,
    required this.icon,
    required this.from,
    required this.to,
    required this.onPick,
  });

  final String page;
  final IconData icon;

  /// (code, name, times), most first.
  final List<(String, String, int)> from;
  final List<(String, String, int)> to;
  final ValueChanged<String> onPick;

  static const _row = 46.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final row = _row * math.max(1, scale);
    final rows = math.max(3, math.max(from.length, to.length));
    final height = rows * row;
    final side = theme.textTheme.bodyMedium!;
    Widget names(
      List<(String, String, int)> all,
      CrossAxisAlignment align,
    ) => SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: align,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (all.isEmpty)
            Text(
              align == CrossAxisAlignment.end ? 'Opened first' : 'Nowhere else',
              style: side.copyWith(color: c.textMuted),
            ),
          for (final (code, name, n) in all)
            SizedBox(
              height: row,
              child: InkWell(
                key: ValueKey(
                  'insights-${align == CrossAxisAlignment.end ? 'from' : 'to'}-$code',
                ),
                borderRadius: BorderRadius.circular(Dt.rInner),
                onTap: () => onPick(code),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Dt.s6),
                  child: Column(
                    crossAxisAlignment: align,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: side.copyWith(fontWeight: FontWeight.w500),
                      ),
                      Text(
                        many(n, 'time'),
                        maxLines: 1,
                        style: Dt.tab(theme.textTheme.bodySmall!)
                            .copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    Widget bands(List<(String, String, int)> all, {required bool left}) =>
        Expanded(
          flex: 2,
          child: ExcludeSemantics(
            child: TweenAnimationBuilder<double>(
              key: ValueKey('$page-$left'),
              tween: Tween(begin: 0, end: 1),
              duration: Motion.of(context, Motion.slow),
              curve: Motion.curve,
              builder: (context, t, _) => CustomPaint(
                size: Size(double.infinity, height),
                painter: _Bands(
                  times: [for (final (_, _, n) in all) n],
                  color: left ? c.seriesExisting : c.accent,
                  row: row,
                  left: left,
                  shown: t,
                ),
              ),
            ),
          ),
        );
    return Semantics(
      container: true,
      label:
          '$page: came from ${[for (final (_, n, t) in from) '$n $t'].join(', ')}; '
          'went to ${[for (final (_, n, t) in to) '$n $t'].join(', ')}',
      child: Row(
        children: [
          Expanded(flex: 3, child: names(from, CrossAxisAlignment.end)),
          bands(from, left: true),
          Container(
            width: math.max(104, 104 * scale),
            padding: const EdgeInsets.symmetric(
              horizontal: Dt.s8,
              vertical: Dt.s16,
            ),
            decoration: BoxDecoration(
              color: c.selectedBg,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22, color: c.text),
                const SizedBox(height: Dt.s6),
                Text(
                  page,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
          ),
          bands(to, left: false),
          Expanded(flex: 3, child: names(to, CrossAxisAlignment.start)),
        ],
      ),
    );
  }
}

class _Bands extends CustomPainter {
  const _Bands({
    required this.times,
    required this.color,
    required this.row,
    required this.left,
    required this.shown,
  });

  final List<int> times;
  final Color color;
  final double row;
  final bool left;
  final double shown;

  @override
  void paint(Canvas canvas, Size size) {
    final total = times.fold(0, (a, b) => a + b);
    if (total == 0) return;
    // At the page they stand on each other; at their names, apart.
    const middle = 64.0;
    final thick = [for (final t in times) math.max(1.5, middle * t / total)];
    var at = size.height / 2 - thick.fold(0.0, (a, b) => a + b) / 2;
    final first = size.height / 2 - times.length * row / 2;
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * shown, size.height));
    for (final (i, h) in thick.indexed) {
      final name = first + row * (i + 0.5) - h / 2;
      final (a, b) = left ? (name, at) : (at, name);
      final mid = size.width / 2;
      canvas.drawPath(
        Path()
          ..moveTo(0, a)
          ..cubicTo(mid, a, mid, b, size.width, b)
          ..lineTo(size.width, b + h)
          ..cubicTo(mid, b + h, mid, a + h, 0, a + h)
          ..close(),
        Paint()..color = color.withValues(alpha: 0.34),
      );
      at += h;
    }
  }

  @override
  bool shouldRepaint(_Bands old) =>
      old.shown != shown ||
      old.color != color ||
      old.row != row ||
      old.times != times;
}
