import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'week_view.dart' show mondayOf;

DateTime _add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

enum InsightPeriod { week, month }

/// Insights: how reporting went over a week or a month: the figures, who
/// reported each day, and how each department kept to the deadline.
class ReportInsights extends ConsumerStatefulWidget {
  const ReportInsights({super.key, required this.meta});

  final ReportsMeta meta;

  @override
  ConsumerState<ReportInsights> createState() => _ReportInsightsState();
}

class _ReportInsightsState extends ConsumerState<ReportInsights> {
  InsightPeriod _period = InsightPeriod.month;
  int _shift = 0;
  int? _department;
  ReportDays? _days;
  Object? _error;
  bool _loading = true;
  DateTime? _picked;
  int _asked = 0;

  DateTime get _today => widget.meta.today;

  (DateTime, DateTime) get _range {
    if (_period == InsightPeriod.week) {
      final m = _add(mondayOf(_today), 7 * _shift);
      return (m, _add(m, 4));
    }
    final first = DateTime(_today.year, _today.month + _shift);
    return (first, DateTime(first.year, first.month + 1, 0));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ask = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    final (from, to) = _range;
    try {
      final days = await ref
          .read(dailyReportsProvider)
          .days(
            from,
            to.isAfter(_today) ? _today : to,
            departmentId: _department,
          );
      if (!mounted || ask != _asked) return;
      setState(() {
        _days = days;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || ask != _asked) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _go(void Function() change) {
    setState(() {
      change();
      _picked = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final (from, to) = _range;
    final departments = [
      for (final d in widget.meta.departments)
        if (d.active) d,
    ];
    final title = _period == InsightPeriod.month
        ? DateFormat('MMMM y').format(from)
        : '${DateFormat('d MMM').format(from)} – ${DateFormat('d MMM y').format(to)}';

    final controls = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<InsightPeriod>(
          key: const ValueKey('insights-period'),
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
          ),
          segments: const [
            ButtonSegment(value: InsightPeriod.week, label: Text('Week')),
            ButtonSegment(value: InsightPeriod.month, label: Text('Month')),
          ],
          selected: {_period},
          onSelectionChanged: (v) => _go(() {
            _period = v.single;
            _shift = 0;
          }),
        ),
        IconButton.outlined(
          key: const ValueKey('insights-prev'),
          tooltip: 'Before',
          visualDensity: VisualDensity.compact,
          onPressed: () => _go(() => _shift--),
          icon: const Icon(Icons.chevron_left, size: 18),
        ),
        IconButton.outlined(
          key: const ValueKey('insights-next'),
          tooltip: 'After',
          visualDensity: VisualDensity.compact,
          onPressed: _shift >= 0 ? null : () => _go(() => _shift++),
          icon: const Icon(Icons.chevron_right, size: 18),
        ),
        Text(
          title,
          key: const ValueKey('insights-title'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (departments.length > 1 && widget.meta.scope == ReportScope.all)
          PopupMenuButton<int?>(
            key: const ValueKey('insights-department'),
            tooltip: 'Department',
            position: PopupMenuPosition.under,
            onSelected: (d) => _go(() => _department = d),
            itemBuilder: (_) => [
              const PopupMenuItem(value: null, child: Text('All departments')),
              for (final d in departments)
                PopupMenuItem(value: d.id, child: Text(d.name)),
            ],
            child: Chip(
              avatar: const Icon(Icons.apartment_outlined, size: 16),
              label: Text(
                _department == null
                    ? 'All departments'
                    : widget.meta.department(_department)?.name ?? '',
              ),
            ),
          ),
        if (_loading)
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    );

    final days = _days;
    if (days == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          controls,
          const SizedBox(height: 24),
          if (_error != null)
            Text(
              describeReportError(_error!),
              key: const ValueKey('insights-error'),
              style: theme.textTheme.bodyMedium?.copyWith(color: c.negativeFg),
            ),
        ],
      );
    }

    final share = days.onTimeShare;
    final kpis = [
      ('insights-sent', 'Reports sent', '${days.sent}'),
      (
        'insights-on-time',
        'On time',
        share == null ? '–' : '${(share * 100).round()}%',
      ),
      ('insights-approved', 'Approved', '${days.approved}'),
      ('insights-returned', 'Returned', '${days.returned}'),
      ('insights-missed', 'Missed days', '${days.missed}'),
    ];

    return Column(
      key: const ValueKey('insights'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        controls,
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            final perRow = box.maxWidth >= 760
                ? 5
                : box.maxWidth >= 420
                ? 3
                : 2;
            final w = (box.maxWidth - 12 * (perRow - 1)) / perRow;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (key, label, value) in kpis)
                  SizedBox(
                    width: w,
                    child: _Kpi(key: ValueKey(key), label: label, value: value),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            final calendar = _Panel(
              title: 'Who reported each day',
              hint:
                  'Click a day to see who reported, who was late and who '
                  'missed it.',
              child: _Calendar(
                days: days,
                from: from,
                to: to,
                today: _today,
                picked: _picked,
                onPick: (d) =>
                    setState(() => _picked = _picked == d ? null : d),
              ),
            );
            final departmentsPanel = _Panel(
              title: 'Sent on time, by department',
              child: _DepartmentBars(days: days),
            );
            final dayPanel = _picked == null
                ? null
                : _DayDetail(days: days, day: _picked!, today: _today);
            if (box.maxWidth < 900) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  calendar,
                  if (dayPanel != null) ...[
                    const SizedBox(height: 12),
                    dayPanel,
                  ],
                  const SizedBox(height: 12),
                  departmentsPanel,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: calendar),
                const SizedBox(width: 16),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?dayPanel,
                      if (dayPanel != null) const SizedBox(height: 12),
                      departmentsPanel,
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: microLabel(theme)),
          const SizedBox(height: 6),
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.hint});

  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                hint!,
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// Monday to Friday, a row a week; each day shaded by how many reported.
class _Calendar extends StatelessWidget {
  const _Calendar({
    required this.days,
    required this.from,
    required this.to,
    required this.today,
    required this.picked,
    required this.onPick,
  });

  final ReportDays days;
  final DateTime from;
  final DateTime to;
  final DateTime today;
  final DateTime? picked;
  final void Function(DateTime) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final weeks = <List<DateTime>>[];
    for (var m = mondayOf(from); !m.isAfter(to); m = _add(m, 7)) {
      weeks.add([for (var i = 0; i < 5; i++) _add(m, i)]);
    }
    Widget cell(DateTime d) {
      if (d.isBefore(from) || d.isAfter(to)) return const SizedBox(height: 58);
      final future = d.isAfter(today);
      final n = days.countOn(d);
      final ratio = n.expected == 0 ? null : n.reported / n.expected;
      final bg = future || ratio == null
          ? c.chrome
          : Color.lerp(c.surface, c.positiveFg, 0.12 + 0.5 * ratio)!;
      final strong = ratio != null && ratio > 0.6 && !future;
      final fg = strong ? Colors.white : c.text;
      final selected = picked == d;
      return Padding(
        padding: const EdgeInsets.all(3),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rSm),
            side: BorderSide(
              color: selected
                  ? c.accent
                  : d == today
                  ? c.borderStrong
                  : Colors.transparent,
              width: selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            key: ValueKey('insights-day-${dateKey(d)}'),
            borderRadius: BorderRadius.circular(Dt.rSm),
            onTap: future || n.expected == 0 ? null : () => onPick(d),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${d.day}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: future ? c.textMuted : fg,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (!future && n.expected > 0)
                      Text(
                        d == today
                            ? '${n.reported} of ${n.expected} so far'
                            : '${n.reported} of ${n.expected}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: strong
                              ? Colors.white.withValues(alpha: 0.9)
                              : c.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('insights-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final w in const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 4),
                  child: Text(w, style: microLabel(theme)),
                ),
              ),
          ],
        ),
        for (final w in weeks)
          Row(children: [for (final d in w) Expanded(child: cell(d))]),
      ],
    );
  }
}

/// Who sent on the picked day, who was late, who missed it.
class _DayDetail extends StatelessWidget {
  const _DayDetail({
    required this.days,
    required this.day,
    required this.today,
  });

  final ReportDays days;
  final DateTime day;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final groups = <DayState, List<(PersonDays, TeamReportDay)>>{};
    for (final p in days.people) {
      final d = p.on(day);
      if (d != null) groups.putIfAbsent(d.state, () => []).add((p, d));
    }
    const order = [
      DayState.notYet,
      DayState.missed,
      DayState.late,
      DayState.sent,
      DayState.off,
    ];
    return _Panel(
      title: DateFormat('EEEE d MMMM').format(day),
      child: Column(
        key: const ValueKey('insights-day-detail'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in order)
            if (groups[s] case final list?) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Text(
                  '${s.label.toUpperCase()} · ${list.length}',
                  style: microLabel(
                    theme,
                    color: switch (s) {
                      DayState.missed => c.negativeFg,
                      DayState.late => c.warningFg,
                      DayState.sent => c.positiveFg,
                      _ => c.textMuted,
                    },
                  ),
                ),
              ),
              for (final (p, d)
                  in list..sort((a, b) => a.$1.name.compareTo(b.$1.name)))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      if (d.at != null)
                        Text(
                          DateFormat('HH:mm').format(d.at!),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
        ],
      ),
    );
  }
}

/// Each department's share of expected days sent by the deadline.
class _DepartmentBars extends StatelessWidget {
  const _DepartmentBars({required this.days});

  final ReportDays days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final byDept = <String, ({int onTime, int expected})>{};
    for (final p in days.people) {
      final name = p.departmentName.isEmpty
          ? 'No department'
          : p.departmentName;
      final was = byDept[name] ?? (onTime: 0, expected: 0);
      final onTime = p.days.where((d) => d.state == DayState.sent).length;
      final expected = p.days
          .where((d) => d.state != DayState.off && d.state != DayState.notYet)
          .length;
      byDept[name] = (
        onTime: was.onTime + onTime,
        expected: was.expected + expected,
      );
    }
    final rows = byDept.entries.where((e) => e.value.expected > 0).toList()
      ..sort((a, b) {
        double s(({int onTime, int expected}) v) => v.onTime / v.expected;
        return s(b.value).compareTo(s(a.value));
      });
    if (rows.isEmpty) {
      return Text(
        'No working days to show yet.',
        style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
      );
    }
    return Column(
      key: const ValueKey('insights-departments'),
      children: [
        for (final e in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    Text(
                      '${(100 * e.value.onTime / e.value.expected).round()}%',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: e.value.onTime / e.value.expected,
                    minHeight: 8,
                    backgroundColor: c.track,
                    color: c.positiveFg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${e.value.onTime} of ${e.value.expected} days on time',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
