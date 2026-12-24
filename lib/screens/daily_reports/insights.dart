import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_style.dart';
import 'week_view.dart' show clockText, mondayOf;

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
  /// The choices and figures from the last visit, shown straight away.
  late final Map<String, Object?> _memo = ref.read(reportMemoProvider);
  late InsightPeriod _period =
      _memo['insights-period'] as InsightPeriod? ?? InsightPeriod.month;
  late int _shift = _memo['insights-shift'] as int? ?? 0;
  late int? _department = _memo['insights-department'] as int?;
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

  @override
  void didUpdateWidget(ReportInsights old) {
    super.didUpdateWidget(old);
    // Left open overnight: up to the new day.
    if (old.meta.today != widget.meta.today) _load();
  }

  Future<void> _load() async {
    final ask = ++_asked;
    final (from, to) = _range;
    final key = 'insights:${dateKey(from)}:${dateKey(to)}:$_department';
    _memo
      ..['insights-period'] = _period
      ..['insights-shift'] = _shift
      ..['insights-department'] = _department;
    final known = _memo[key] as ReportDays?;
    setState(() {
      _loading = true;
      _error = null;
      if (known != null) _days = known;
    });
    try {
      final days = await ref
          .read(dailyReportsProvider)
          .days(
            from,
            to.isAfter(_today) ? _today : to,
            departmentId: _department,
          );
      _memo[key] = days;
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
        // Never another period's figures under this one's name.
        _days = known;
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
        SoftSegments<InsightPeriod>(
          key: const ValueKey('insights-period'),
          options: const [
            (InsightPeriod.week, 'Week', null),
            (InsightPeriod.month, 'Month', null),
          ],
          selected: _period,
          onChanged: (v) => _go(() {
            _period = v;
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
          // "All departments" is -1 here: a menu's null means "closed
          // without a choice", so it couldn't be picked again.
          PopupMenuButton<int>(
            key: const ValueKey('insights-department'),
            tooltip: 'Department',
            position: PopupMenuPosition.under,
            onSelected: (d) => _go(() => _department = d < 0 ? null : d),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                key: const ValueKey('insights-department-all'),
                value: -1,
                checked: _department == null,
                child: const Text('All departments'),
              ),
              for (final d in departments)
                CheckedPopupMenuItem(
                  key: ValueKey('insights-department-${d.id}'),
                  value: d.id,
                  checked: _department == d.id,
                  child: Text(d.name),
                ),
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
    final span = _period == InsightPeriod.month ? 'month' : 'week';
    final current = _shift == 0;
    final kpis = [
      (
        'insights-sent',
        'Reports sent',
        '${days.sent}',
        'Reports this $span${current ? ' so far' : ''}',
      ),
      (
        'insights-on-time',
        'On time',
        share == null ? '–' : '${(share * 100).round()}%',
        'Sent before ${clockText(days.deadlineMinute)}',
      ),
      (
        'insights-approved',
        'Approved',
        '${days.approved}',
        'Accepted by a reviewer',
      ),
      (
        'insights-returned',
        'Returned',
        '${days.returned}',
        'Sent back with a note',
      ),
      (
        'insights-missed',
        'Missed days',
        '${days.missed}',
        'A task was due and wasn’t sent that day',
      ),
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
                for (final (key, label, value, note) in kpis)
                  SizedBox(
                    width: w,
                    child: _Kpi(
                      key: ValueKey(key),
                      label: label,
                      value: value,
                      note: note,
                    ),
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
              trailing: const _Legend(),
              footer:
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
  const _Kpi({
    super.key,
    required this.label,
    required this.value,
    required this.note,
  });

  final String label;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontSize: 32,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Fewer ▢▢▢▢ All: what the calendar's shades mean.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final small = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Fewer', style: small),
        const SizedBox(width: 6),
        for (final r in const [0.2, 0.6, 0.85, 1.0]) ...[
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: _shade(theme, r).$1,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 3),
        ],
        const SizedBox(width: 3),
        Text('All', style: small),
      ],
    );
  }
}

/// A day's background and text colour for the share who reported.
(Color, Color) _shade(ThemeData theme, double ratio) {
  final dark = theme.brightness == Brightness.dark;
  final c = Clarity.of(theme);
  if (ratio >= 1) {
    return (
      dark ? const Color(0xFF16803D) : const Color(0xFF16A34A),
      Colors.white,
    );
  }
  if (ratio >= 0.85) {
    return (
      dark ? const Color(0xFF1F6B3A) : const Color(0xFF86EFAC),
      dark ? Colors.white : const Color(0xFF14532D),
    );
  }
  if (ratio >= 0.6) {
    return (
      dark ? const Color(0xFF173D27) : const Color(0xFFDCFCE7),
      dark ? const Color(0xFF86EFAC) : const Color(0xFF166534),
    );
  }
  return (
    dark ? const Color(0xFF3A1B1E) : const Color(0xFFFDE8E8),
    dark ? const Color(0xFFFFB4B4) : c.text,
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.child,
    this.trailing,
    this.footer,
  });

  final String title;
  final Widget? trailing;
  final String? footer;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 14),
          child,
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                footer!,
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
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
      final outside = d.isBefore(from) || d.isAfter(to);
      final future = d.isAfter(today);
      final n = days.countOn(d);
      final isToday = d == today;
      final ratio = n.expected == 0 || outside ? null : n.reported / n.expected;
      final (shadeBg, shadeFg) = ratio == null || future || isToday
          ? (c.chrome, c.text)
          : _shade(theme, ratio);
      final bg = isToday ? c.surface : shadeBg;
      final fg = outside || future ? c.textMuted : shadeFg;
      final selected = picked == d;
      return Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: outside ? c.chrome.withValues(alpha: 0.5) : bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rMd),
            side: BorderSide(
              color: selected || isToday ? c.text : Colors.transparent,
              width: 2,
            ),
          ),
          child: InkWell(
            key: outside ? null : ValueKey('insights-day-${dateKey(d)}'),
            borderRadius: BorderRadius.circular(Dt.rMd),
            onTap: outside || future || n.expected == 0
                ? null
                : () => onPick(d),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 78),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${d.day}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (!outside && !future && n.expected > 0)
                      Text(
                        d == today
                            ? '${n.reported} of ${n.expected} so far'
                            : '${n.reported} of ${n.expected}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          color: fg,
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
                  padding: const EdgeInsets.only(left: 6, bottom: 6),
                  child: Text(
                    w,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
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
      DayState.none,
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
          .where((d) => d.state.expected && d.state != DayState.notYet)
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
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: e.value.onTime / e.value.expected,
                    minHeight: 6,
                    backgroundColor: c.track,
                    // Green from 90%, grey from 80%, orange below.
                    color: switch (e.value.onTime / e.value.expected) {
                      >= 0.9 => StateColors.approved(theme),
                      >= 0.8 => c.textMuted,
                      _ => const Color(0xFFEA580C),
                    },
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
