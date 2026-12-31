import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/error_reporter.dart';
import '../../services/leave_service.dart';
import '../../state/app_state.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'week_view.dart';
import '../../l10n/words.dart';

final _monthTitle = DateFormat('MMMM y');
final _dayTitle = DateFormat('EEEE d MMMM');
final _weekdayShort = DateFormat('EEE');

DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// The days a month's grid shows: from the Monday on or before the 1st to
/// the Sunday on or after its last day (whole weeks, Monday first).
List<DateTime> monthGridDays(DateTime month) {
  final first = DateTime(month.year, month.month);
  final last = DateTime(month.year, month.month + 1, 0);
  final start = mondayOf(first);
  final end = _addDays(last, DateTime.sunday - last.weekday);
  return [for (var d = start; !d.isAfter(end); d = _addDays(d, 1)) d];
}

/// Your tasks by the day they're due, [tasks] and [sent] together, each
/// day's in order (urgent first, then by due time, then by title). Not
/// scheduled ones are left out; approved ones only with [approved].
Map<DateTime, List<ActivityReport>> tasksByDay(
  List<ActivityReport> tasks,
  List<ActivityReport> sent, {
  bool approved = false,
}) {
  final out = <DateTime, List<ActivityReport>>{};
  for (final t in [...tasks, ...sent]) {
    if (!approved && t.review == ReviewState.approved) continue;
    final d = weekDayOf(t);
    if (d == null) continue;
    (out[DateTime(d.year, d.month, d.day)] ??= []).add(t);
  }
  for (final l in out.values) {
    l.sort(_order);
  }
  return out;
}

int _order(ActivityReport a, ActivityReport b) {
  int rank(TaskUrgency u) => switch (u) {
    TaskUrgency.urgent => 0,
    TaskUrgency.high => 1,
    _ => 2,
  };
  final u = rank(a.urgency).compareTo(rank(b.urgency));
  if (u != 0) return u;
  final m = (a.dueMinute ?? 24 * 60).compareTo(b.dueMinute ?? 24 * 60);
  return m != 0 ? m : a.description.compareTo(b.description);
}

/// The team's approved leave from the first day to the last (a grid's
/// days, so a month is read once). Empty without a personal
/// account, or when it can't be read: the calendar works without it.
final _monthLeaveProvider = FutureProvider.autoDispose
    .family<List<LeaveRequest>, (DateTime, DateTime)>((ref, range) async {
      ref.watch(leaveVersionProvider);
      if (!ref.watch(leaveAvailableProvider)) return const [];
      try {
        final o = await ref
            .read(leaveServiceProvider)
            .list(from: range.$1, to: range.$2);
        return o.team;
      } catch (e) {
        ErrorReporter.shown('leave', e);
        return const [];
      }
    });

/// Your month: a calendar of tasks by the day they're due, Monday first,
/// with today outlined. Tap a task to open it, a day for its tasks. On a
/// phone ([agenda]), the month's days with tasks as a list instead.
class MonthView extends ConsumerStatefulWidget {
  const MonthView({
    super.key,
    required this.meta,
    required this.tasks,
    required this.sent,
    required this.onOpen,
    this.onAdd,
    this.agenda = false,
  });

  final ReportsMeta meta;

  /// Your open tasks.
  final List<ActivityReport> tasks;

  /// What you sent (in review or approved).
  final List<ActivityReport> sent;
  final void Function(ActivityReport t) onOpen;

  /// Adds a task due on a day (today or later).
  final void Function(DateTime day)? onAdd;

  /// A list by day (phones) rather than the grid.
  final bool agenda;

  @override
  ConsumerState<MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends ConsumerState<MonthView> {
  late DateTime _month = DateTime(_today.year, _today.month);
  late DateTime? _picked = _today;
  bool _approved = false;

  DateTime get _today => widget.meta.today;
  bool get _thisMonth =>
      _month.year == _today.year && _month.month == _today.month;

  @override
  void didUpdateWidget(MonthView old) {
    super.didUpdateWidget(old);
    // Left open overnight on today: the new today, and its month.
    final was = old.meta.today;
    if (was != _today && _picked == was) {
      _month = DateTime(_today.year, _today.month);
      _picked = _today;
    }
  }

  void _go(int months) => setState(() {
    _month = DateTime(_month.year, _month.month + months);
    _picked = _thisMonth ? _today : null;
  });

  void _goToday() => setState(() {
    _month = DateTime(_today.year, _today.month);
    _picked = _today;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final byDay = tasksByDay(widget.tasks, widget.sent, approved: _approved);
    final days = monthGridDays(_month);
    final leave =
        ref.watch(_monthLeaveProvider((days.first, days.last))).value ??
        const <LeaveRequest>[];
    List<String> awayOn(DateTime d) => [
      for (final l in leave)
        if (l.covers(d)) l.userId == widget.meta.myId ? 'You' : l.name,
    ];

    final nav = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton(
          key: const ValueKey('month-today'),
          style: quietOutline(theme).copyWith(
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: widget.agenda ? 10 : 16),
            ),
          ),
          onPressed: _thisMonth ? null : _goToday,
          child: const TrText('Today'),
        ),
        const SizedBox(width: 6),
        IconButton(
          key: const ValueKey('month-prev'),
          tooltip: 'Month before',
          visualDensity: VisualDensity.compact,
          onPressed: () => _go(-1),
          icon: const Icon(Icons.chevron_left, size: 20),
        ),
        Flexible(
          child: Text(
            _monthTitle.format(_month),
            key: const ValueKey('month-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 15,
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('month-next'),
          tooltip: 'Month after',
          visualDensity: VisualDensity.compact,
          onPressed: () => _go(1),
          icon: const Icon(Icons.chevron_right, size: 20),
        ),
      ],
    );
    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 12.5);
    // Work sent for review is read for the last 60 days only, so a month
    // before that shows open tasks but not what was finished then.
    final older = DateTime(
      _month.year,
      _month.month + 1,
    ).isBefore(_today.subtract(const Duration(days: 60)));
    final olderNote = older
        ? Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TrText(
              'Finished work shows here for the last 60 days only.',
              key: const ValueKey('month-older-note'),
              style: small?.copyWith(color: c.textMuted),
            ),
          )
        : null;
    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 10,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            nav,
            FilterPill(
              key: const ValueKey('month-show-approved'),
              label: 'Show approved',
              selected: _approved,
              onTap: () => setState(() => _approved = !_approved),
            ),
          ],
        ),
        if (!widget.agenda)
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final s in WeekState.values)
                if (_approved || s != WeekState.approved)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StateIcon(s.mark, size: 12),
                      const SizedBox(width: 6),
                      Text(
                        s.label,
                        style: small?.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ),
            ],
          ),
      ],
    );

    if (widget.agenda) {
      return Column(
        key: const ValueKey('month-agenda'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          ?olderNote,
          const SizedBox(height: 8),
          ..._agenda(theme, c, byDay, awayOn),
        ],
      );
    }

    final picked = _picked;
    final pickedTasks = picked == null
        ? const <ActivityReport>[]
        : byDay[picked] ?? const <ActivityReport>[];
    return Column(
      key: const ValueKey('month-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        ?olderNote,
        const SizedBox(height: 16),
        _grid(theme, c, days, byDay, awayOn),
        if (picked != null) ...[
          const SizedBox(height: 16),
          _DayPanel(
            key: ValueKey('month-day-panel-${dateKey(picked)}'),
            day: picked,
            today: _today,
            tasks: pickedTasks,
            away: awayOn(picked),
            meta: widget.meta,
            onOpen: widget.onOpen,
            onAdd: widget.onAdd == null || picked.isBefore(_today)
                ? null
                : () => widget.onAdd!(picked),
            onClose: () => setState(() => _picked = null),
          ),
        ],
      ],
    );
  }

  Widget _grid(
    ThemeData theme,
    Clarity c,
    List<DateTime> days,
    Map<DateTime, List<ActivityReport>> byDay,
    List<String> Function(DateTime) awayOn,
  ) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    const shown = 3;
    final rowHeight = (34 + shown * 23) * scale + 8;
    final weeks = [
      for (var i = 0; i < days.length; i += 7) days.sublist(i, i + 7),
    ];
    final head = theme.textTheme.labelMedium?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
    );
    return Container(
      key: const ValueKey('month-grid'),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            color: c.chrome,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                for (final d in weeks.first)
                  Expanded(
                    child: Text(
                      _weekdayShort.format(d),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: head,
                    ),
                  ),
              ],
            ),
          ),
          for (final (w, week) in weeks.indexed)
            Container(
              height: rowHeight,
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.borderSubtle)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, d) in week.indexed)
                    Expanded(
                      child: _DayCell(
                        key: ValueKey('month-day-${dateKey(d)}'),
                        day: d,
                        inMonth: d.month == _month.month,
                        today: d == _today,
                        picked: d == _picked,
                        weekend: d.weekday >= DateTime.saturday,
                        last: i == 6,
                        bottom: w == weeks.length - 1,
                        tasks: byDay[d] ?? const [],
                        shown: shown,
                        away: awayOn(d),
                        meta: widget.meta,
                        onOpen: widget.onOpen,
                        onTap: () =>
                            setState(() => _picked = _picked == d ? null : d),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _agenda(
    ThemeData theme,
    Clarity c,
    Map<DateTime, List<ActivityReport>> byDay,
    List<String> Function(DateTime) awayOn,
  ) {
    final first = DateTime(_month.year, _month.month);
    final last = DateTime(_month.year, _month.month + 1, 0);
    final days = [
      for (var d = first; !d.isAfter(last); d = _addDays(d, 1))
        if ((byDay[d] ?? const []).isNotEmpty || d == _today) d,
    ];
    if (days.isEmpty) {
      return [
        Padding(
          key: const ValueKey('month-agenda-empty'),
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'Nothing due in ${DateFormat('MMMM').format(_month)}.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
          ),
        ),
      ];
    }
    return [
      for (final d in days)
        _AgendaDay(
          key: ValueKey('month-agenda-${dateKey(d)}'),
          day: d,
          today: _today,
          tasks: byDay[d] ?? const [],
          away: awayOn(d),
          meta: widget.meta,
          onOpen: widget.onOpen,
        ),
    ];
  }
}

/// The colour a task's chip is tinted with, by where it stands; overdue
/// open work in red.
Color _chipColor(ActivityReport t, DateTime today, ThemeData theme) {
  if (t.isOpen && t.dueDate != null && t.dueDate!.isBefore(today)) {
    return StateColors.blocked(theme);
  }
  return switch (WeekState.of(t)) {
    WeekState.toDo => Clarity.of(theme).textSecondary,
    WeekState.doing => StateColors.doing(theme),
    WeekState.waiting => Clarity.of(theme).warningFg,
    WeekState.blocked => StateColors.blocked(theme),
    WeekState.review => StateColors.review(theme),
    WeekState.approved => StateColors.approved(theme),
  };
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.day,
    required this.inMonth,
    required this.today,
    required this.picked,
    required this.weekend,
    required this.last,
    required this.bottom,
    required this.tasks,
    required this.shown,
    required this.away,
    required this.meta,
    required this.onOpen,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool today;
  final bool picked;
  final bool weekend;
  final bool last;
  final bool bottom;
  final List<ActivityReport> tasks;
  final int shown;
  final List<String> away;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    // More than fit: one line less, and "+N more" in its place.
    final fits = tasks.length <= shown;
    final visible = fits ? tasks : tasks.take(shown - 1).toList();
    final more = tasks.length - visible.length;
    final number = Container(
      constraints: const BoxConstraints(minWidth: 24),
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: today
          ? BoxDecoration(
              color: Dt.brandGold,
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Text(
        '${day.day}',
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: today ? FontWeight.w600 : FontWeight.w600,
          color: today
              ? Clarity.onGold
              : inMonth
              ? c.text
              : c.textMuted.withValues(alpha: .6),
        ),
      ),
    );
    return Material(
      color: picked
          ? c.selectedBg
          : weekend || !inMonth
          ? c.chrome.withValues(alpha: .55)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 5, 6, 4),
          decoration: BoxDecoration(
            border: Border(
              right: last ? BorderSide.none : BorderSide(color: c.borderSubtle),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  number,
                  const Spacer(),
                  if (away.isNotEmpty)
                    Tooltip(
                      message: 'Away: ${away.join(', ')}',
                      child: Icon(
                        key: ValueKey('month-away-${dateKey(day)}'),
                        Icons.beach_access_outlined,
                        size: 14,
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              for (final t in visible)
                _Chip(task: t, today: meta.today, onOpen: onOpen),
              if (more > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 4, top: 1),
                  child: Text(
                    '+$more more',
                    key: ValueKey('month-more-${dateKey(day)}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A task in a day's cell: a small tinted line, coloured by where it
/// stands.
class _Chip extends StatelessWidget {
  const _Chip({required this.task, required this.today, required this.onOpen});

  final ActivityReport task;
  final DateTime today;
  final void Function(ActivityReport) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final color = _chipColor(task, today, theme);
    final dark = theme.brightness == Brightness.dark;
    final done = task.review == ReviewState.approved;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Tooltip(
        message: task.description,
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: color.withValues(alpha: dark ? .2 : .1),
          borderRadius: BorderRadius.circular(5),
          child: InkWell(
            key: ValueKey('month-chip-${task.id ?? task.description}'),
            borderRadius: BorderRadius.circular(5),
            onTap: () => onOpen(task),
            child: Container(
              padding: const EdgeInsets.fromLTRB(0, 2, 5, 2),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 14,
                    margin: const EdgeInsets.only(right: 5),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(2),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      task.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: done ? c.textMuted : c.text,
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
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
}

/// "Today", "Due 10:00", "With Grace for review": the line under a task in
/// a day's list.
(String?, Color?) _taskLine(ActivityReport t, DateTime today, ThemeData theme) {
  final state = WeekState.of(t);
  final reason = t.blocker.trim();
  if (t.isOpen && t.dueDate != null && t.dueDate!.isBefore(today)) {
    return ('Overdue', StateColors.blocked(theme));
  }
  return switch (state) {
    WeekState.review => ('In review', StateColors.review(theme)),
    WeekState.approved => ('Approved', StateColors.approved(theme)),
    WeekState.blocked => (
      reason.isEmpty ? 'Blocked' : 'Blocked: $reason',
      StateColors.blocked(theme),
    ),
    WeekState.waiting => (
      reason.isEmpty ? 'Waiting' : 'Waiting on $reason',
      Clarity.of(theme).warningFg,
    ),
    _ when t.dueMinute != null => ('Due by ${clockText(t.dueMinute!)}', null),
    _ when t.checklist.isNotEmpty => (
      '${t.checkedCount} of ${t.checklist.length} steps',
      null,
    ),
    _ => (null, null),
  };
}

/// A task as a row in a day's list.
class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.today,
    required this.onOpen,
    this.divider = true,
  });

  final ActivityReport task;
  final DateTime today;
  final void Function(ActivityReport) onOpen;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final (line, color) = _taskLine(t, today, theme);
    return InkWell(
      key: ValueKey('month-row-${t.id ?? t.description}'),
      onTap: () => onOpen(t),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        decoration: BoxDecoration(
          border: divider
              ? Border(bottom: BorderSide(color: c.borderSubtle))
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: StateIcon(WeekState.of(t).mark, size: 15),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.description,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (line != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        line,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color ?? c.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (t.urgency == TaskUrgency.urgent ||
                t.urgency == TaskUrgency.high)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 2),
                child: UrgencyIcon(t.urgency, size: 16),
              ),
          ],
        ),
      ),
    );
  }
}

/// The day picked in the grid: its tasks, and Add task from today on.
class _DayPanel extends StatelessWidget {
  const _DayPanel({
    super.key,
    required this.day,
    required this.today,
    required this.tasks,
    required this.away,
    required this.meta,
    required this.onOpen,
    required this.onClose,
    this.onAdd,
  });

  final DateTime day;
  final DateTime today;
  final List<ActivityReport> tasks;
  final List<String> away;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;
  final VoidCallback? onAdd;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final n = tasks.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        _dayTitle.format(day),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (day == today)
                      const ToneTag('Today', tone: Tone.amber)
                    else
                      Text(
                        n == 0 ? 'Nothing due' : '$n task${n == 1 ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (onAdd != null)
                TextButton.icon(
                  key: const ValueKey('month-add'),
                  style: TextButton.styleFrom(
                    foregroundColor: c.textSecondary,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 16),
                  label: const TrText('Add task'),
                ),
              IconButton(
                key: const ValueKey('month-day-close'),
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          if (away.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 4),
              child: Text(
                'Away: ${away.join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: TrText(
                'Nothing due this day.',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          for (final (i, t) in tasks.indexed)
            _TaskRow(
              task: t,
              today: today,
              onOpen: onOpen,
              divider: i < tasks.length - 1,
            ),
        ],
      ),
    );
  }
}

/// A day in the phone's list: its heading, then its tasks.
class _AgendaDay extends StatelessWidget {
  const _AgendaDay({
    super.key,
    required this.day,
    required this.today,
    required this.tasks,
    required this.away,
    required this.meta,
    required this.onOpen,
  });

  final DateTime day;
  final DateTime today;
  final List<ActivityReport> tasks;
  final List<String> away;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final past = day.isBefore(today);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  DateFormat('EEEE d MMM').format(day),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: past ? c.textMuted : c.textSecondary,
                  ),
                ),
              ),
              if (day == today) ...[
                const SizedBox(width: 8),
                const ToneTag('Today', tone: Tone.amber),
              ],
              const Spacer(),
              if (away.isNotEmpty)
                Tooltip(
                  message: 'Away: ${away.join(', ')}',
                  child: Icon(
                    Icons.beach_access_outlined,
                    size: 15,
                    color: c.textMuted,
                  ),
                ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: TrText(
              'Nothing due today.',
              style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
            ),
          ),
        for (final t in tasks) _TaskRow(task: t, today: today, onOpen: onOpen),
      ],
    );
  }
}
