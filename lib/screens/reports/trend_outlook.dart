part of 'reports_screen.dart';

// Trends for clients, applications and revenue month by month, with where
// the current month is heading and what the recent months suggest for the
// next. Estimates are simple and say how they were made.

/// Monday–Friday days from [from] to [to] without holidays, inclusive.
int _workingDays(DateTime from, DateTime to) {
  var n = 0;
  for (var d = from; !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1)) {
    if (HolidayBook.isWorkday(d)) n++;
  }
  return n;
}

/// One measure, month by month (oldest first), the last month possibly
/// still in progress.
class TrendSeries {
  /// [since]: when records of this measure began. Earlier months are left
  /// out (they'd read as zero), and a month that began part way through
  /// doesn't count as a whole one.
  factory TrendSeries({
    required List<DateTime> months,
    required List<double> values,
    required DateTime today,
    DateTime? since,
  }) {
    assert(months.length == values.length);
    if (since == null) return TrendSeries._(months, values, today, false);
    final start = DateTime(since.year, since.month);
    final keep = [
      for (var i = 0; i < months.length; i++)
        if (!months[i].isBefore(start)) i,
    ];
    var firstWorking = start;
    while (firstWorking.weekday > DateTime.friday) {
      firstWorking = firstWorking.add(const Duration(days: 1));
    }
    final partial = DateTime(
      since.year,
      since.month,
      since.day,
    ).isAfter(firstWorking);
    return TrendSeries._(
      [for (final i in keep) months[i]],
      [for (final i in keep) values[i]],
      today,
      partial && keep.isNotEmpty && months[keep.first] == start,
    );
  }

  TrendSeries._(this.months, this.values, this.today, this._partialFirst);

  final List<DateTime> months;
  final List<double> values;
  final DateTime today;

  /// The first month began part way through: not a whole month to compare.
  final bool _partialFirst;

  bool get _lastIsCurrent =>
      months.isNotEmpty &&
      months.last.year == today.year &&
      months.last.month == today.month;

  /// Whole months that are over.
  List<double> get complete {
    final end = _lastIsCurrent ? values.length - 1 : values.length;
    final start = _partialFirst ? 1 : 0;
    return start >= end ? const [] : values.sublist(start, end);
  }

  /// So far this month (null when the current month isn't in the range).
  double? get soFar => _lastIsCurrent ? values.last : null;

  /// Where this month ends at its pace so far: the total so far over the
  /// working days gone, times the month's working days. Null in the first
  /// two working days (too early to say) or without the current month.
  double? get projected {
    final sofar = soFar;
    if (sofar == null) return null;
    final first = DateTime(today.year, today.month, 1);
    final last = DateTime(today.year, today.month + 1, 0);
    final gone = _workingDays(first, today);
    if (gone < 2) return null;
    return sofar * _workingDays(first, last) / gone;
  }

  /// The change per month over the last (up to six) complete months, by a
  /// least-squares line. Null with fewer than three.
  double? get slope {
    final ys = complete.length > 6
        ? complete.sublist(complete.length - 6)
        : complete;
    if (ys.length < 3) return null;
    final n = ys.length;
    final mx = (n - 1) / 2;
    final my = ys.reduce((a, b) => a + b) / n;
    var num = 0.0, den = 0.0;
    for (var i = 0; i < n; i++) {
      num += (i - mx) * (ys[i] - my);
      den += (i - mx) * (i - mx);
    }
    return den == 0 ? 0 : num / den;
  }

  /// Average of the last (up to three) complete months.
  double? get recentAverage {
    final ys = complete.length > 3
        ? complete.sublist(complete.length - 3)
        : complete;
    if (ys.isEmpty) return null;
    return ys.reduce((a, b) => a + b) / ys.length;
  }

  /// Next month: the recent average moved along the trend, never below 0.
  /// Null without three complete months.
  double? get nextEstimate {
    final s = slope;
    final avg = recentAverage;
    if (s == null || avg == null) return null;
    // The average sits about a month behind the latest complete month,
    // which is itself a month (or this month) behind the next one.
    final ahead = _lastIsCurrent ? 2.0 : 1.5;
    final v = avg + s * (ahead + 1);
    return v < 0 ? 0 : v;
  }

  /// The month before this one (or the latest complete one).
  double? get lastComplete => complete.isEmpty ? null : complete.last;

  /// "up", "down" or "steady": a change of under 5% of the recent average
  /// a month counts as steady.
  String get direction {
    final s = slope;
    final avg = recentAverage;
    if (s == null || avg == null || avg == 0) return 'steady';
    if (s.abs() < avg * 0.05) return 'steady';
    return s > 0 ? 'up' : 'down';
  }
}

/// A month-by-month chart of one measure, with this month's pace and next
/// month's estimate drawn as outlines, and a sentence on where it's going.
class _TrendMetricPanel extends StatelessWidget {
  const _TrendMetricPanel({
    super.key,
    required this.title,
    required this.icon,
    required this.series,
    required this.format,
    required this.unit,
    required this.color,
  });

  final String title;
  final IconData icon;
  final TrendSeries series;
  final String Function(double) format;

  /// What is counted, plural ("clients", "offer letters").
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = series;
    final dense = s.months.length > 12;
    final projected = s.projected;
    final next = s.nextEstimate;
    String month(DateTime m) => DateFormat(dense ? 'MMM\nyy' : 'MMM').format(m);
    final bars = <_ValueBar>[
      for (var i = 0; i < s.months.length; i++)
        if (i == s.months.length - 1 && projected != null)
          _ValueBar(
            '${month(s.months[i])}*',
            projected,
            text: format(projected),
            tooltip:
                '${DateFormat('MMMM y').format(s.months[i])}: '
                '${format(s.values[i])} so far, on pace for '
                '${format(projected)}',
            projected: true,
          )
        else
          _ValueBar(
            month(s.months[i]),
            s.values[i],
            text: format(s.values[i]),
            tooltip:
                '${DateFormat('MMMM y').format(s.months[i])}: '
                '${format(s.values[i])} $unit',
          ),
      if (next != null)
        _ValueBar(
          '${month(DateTime(s.today.year, s.today.month + 1))}†',
          next,
          text: format(next),
          tooltip: 'Next month, estimated: about ${format(next)} $unit',
          projected: true,
        ),
    ];

    final lines = <String>[
      if (projected != null)
        'On pace for about ${format(projected)} $unit this month '
            '(${format(s.soFar!)} so far)'
            '${s.lastComplete == null ? '' : ', against ${format(s.lastComplete!)} last month'}.',
      if (s.slope != null)
        switch (s.direction) {
          'up' =>
            'Rising: about ${format(s.slope!.abs())} more a month over the '
                'last ${s.complete.length.clamp(3, 6)} months.',
          'down' =>
            'Falling: about ${format(s.slope!.abs())} fewer a month over '
                'the last ${s.complete.length.clamp(3, 6)} months.',
          _ => 'Steady over the last ${s.complete.length.clamp(3, 6)} months.',
        },
      if (next != null) 'Next month: about ${format(next)} if the trend holds.',
      if (s.slope == null) 'Three complete months are needed to show a trend.',
    ];

    return _Panel(
      title: title,
      icon: icon,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ValueBars(bars: bars, color: color, height: 170, axisFormat: format),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final l in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      l,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The trends that matter most, in plain sentences, at the top of Trends.
class _OutlookPanel extends StatelessWidget {
  const _OutlookPanel({required this.items});

  /// (measure, series, format)
  final List<(String, TrendSeries, String Function(double))> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final rows = <(IconData, Color, String)>[];
    for (final (name, s, format) in items) {
      final projected = s.projected;
      final last = s.lastComplete;
      if (projected != null && last != null && last > 0) {
        final change = (projected - last) / last;
        final pct = (change.abs() * 100).round();
        rows.add((
          change >= 0 ? Icons.trending_up : Icons.trending_down,
          change >= 0.05
              ? c.positiveFg
              : change <= -0.05
              ? c.negativeFg
              : c.textMuted,
          pct < 5
              ? '$name: on course to match last month '
                    '(about ${format(projected)}).'
              : '$name: on course for about ${format(projected)}, '
                    '$pct% ${change > 0 ? 'more' : 'less'} than last month.',
        ));
      } else if (s.slope != null) {
        rows.add((
          s.direction == 'down' ? Icons.trending_down : Icons.trending_up,
          s.direction == 'up'
              ? c.positiveFg
              : s.direction == 'down'
              ? c.negativeFg
              : c.textMuted,
          '$name: ${s.direction} over recent months.',
        ));
      }
    }
    return _Panel(
      title: 'Outlook',
      icon: Icons.insights_outlined,
      trailing: 'at this month’s pace',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: rows.isEmpty
            ? const _Note('Not enough history yet to see where things go.')
            : Column(
                key: const ValueKey('trends-outlook'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (icon, color, text) in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 18, color: color),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              text,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    '* this month at its pace so far (per working day). '
                    '† next month: the last three months’ average moved '
                    'along the last six months’ trend. Estimates, not '
                    'promises.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
