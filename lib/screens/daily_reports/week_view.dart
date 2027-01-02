import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/detail_pane.dart' show isTouchDevice;
import 'report_style.dart';
import 'report_ui.dart';
import 'task_slip.dart';
import '../../l10n/words.dart';
import '../../widgets/motion.dart';
import '../../models/dates.dart';

final _dayNum = Dates.weekdayDay;
final _weekday = Dates.weekday;
final _weekOf = Dates.dayMonth;
final _clock = Dates.time;
final _month = Dates.longMonth;

DateTime _add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

DateTime mondayOf(DateTime d) => _add(d, 1 - d.weekday);

/// "17:30" for a minute of the day.
String clockText(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

/// Where a task stands, as one word and a colour, for the week and its
/// legend.
enum WeekState {
  toDo('To do'),
  doing('Doing'),
  waiting('Waiting'),
  blocked('Blocked'),
  review('In review'),
  approved('Approved');

  const WeekState(this.label);
  final String label;

  static WeekState of(ActivityReport t) {
    if (t.review == ReviewState.approved) return approved;
    if (t.review == ReviewState.submitted) return review;
    return switch (t.status) {
      ReportStatus.inProgress => doing,
      ReportStatus.waiting => waiting,
      ReportStatus.blocked => blocked,
      _ => toDo,
    };
  }

  StateMark get mark => switch (this) {
    toDo => StateMark.toDo,
    doing => StateMark.doing,
    waiting => StateMark.waiting,
    blocked => StateMark.blocked,
    review => StateMark.review,
    approved => StateMark.approved,
  };

  Color color(Clarity c) => switch (this) {
    toDo => c.textMuted,
    doing => c.seriesNew,
    waiting => c.warningFg,
    blocked => c.negativeFg,
    review => c.seriesThird,
    approved => c.positiveFg,
  };
}

/// The day a task belongs to in the week: when it's due, or (sent) the
/// day it was reported for.
DateTime? weekDayOf(ActivityReport t) {
  if (!t.isOpen) {
    final s = t.submittedAt?.toLocal();
    return t.date ?? (s == null ? t.dueDate : midnightOf(s));
  }
  return t.dueDate;
}

/// Your week: what's not scheduled, then Monday to Friday, with today
/// outlined; a card dragged to another day is due that day.
class WeekView extends StatefulWidget {
  const WeekView({
    super.key,
    required this.meta,
    required this.tasks,
    required this.sent,
    required this.onOpen,
    required this.onAdd,
    required this.onMove,
    required this.canMove,
  });

  final ReportsMeta meta;

  /// Your open tasks.
  final List<ActivityReport> tasks;

  /// What you sent (in review or approved).
  final List<ActivityReport> sent;
  final void Function(ActivityReport t) onOpen;

  /// Adds a task due [day] (null: not scheduled).
  final void Function(DateTime? day) onAdd;
  final void Function(ActivityReport t, DateTime? day) onMove;
  final bool Function(ActivityReport t) canMove;

  @override
  State<WeekView> createState() => _WeekViewState();
}

class _WeekViewState extends State<WeekView> {
  int _week = 0;
  bool _approved = false;
  bool _urgent = false;
  bool _weekend = false;

  DateTime get _today => widget.meta.today;

  /// At the weekend the week that counts is the next one.
  int get _home => _today.weekday >= DateTime.saturday ? 1 : 0;

  DateTime get _monday => _add(mondayOf(_today), 7 * (_week + _home));

  bool _keep(ActivityReport t) =>
      (!_urgent ||
          t.urgency == TaskUrgency.urgent ||
          t.urgency == TaskUrgency.high) &&
      (_approved || t.review != ReviewState.approved);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final monday = _monday;
    final days = [for (var i = 0; i < 5; i++) _add(monday, i)];
    final saturday = _add(monday, 5);
    final sunday = _add(monday, 6);
    final thisWeek = _week == 0;

    final all = [...widget.tasks, ...widget.sent].where(_keep).toList();
    List<ActivityReport> on(DateTime d) => [
      for (final t in all)
        if (weekDayOf(t) == d) t,
    ]..sort(taskDayOrder);
    // Due before this week: shown on today, or at the weekend (when the
    // week shown is the next one) on its Monday. Only what was due before
    // today is overdue; this weekend's work is just carried over.
    final carried = thisWeek
        ? ([
            for (final t in widget.tasks)
              if (_keep(t) && t.dueDate != null && t.dueDate!.isBefore(monday))
                t,
          ]..sort(taskDayOrder))
        : const <ActivityReport>[];
    final overdue = [
      for (final t in carried)
        if (t.dueDate!.isBefore(_today)) t,
    ];
    final thisWeekend = [
      for (final t in carried)
        if (!t.dueDate!.isBefore(_today)) t,
    ];
    final carriedTo = days.contains(_today) ? _today : days.first;
    final unscheduled = [
      for (final t in widget.tasks)
        if (_keep(t) && t.dueDate == null) t,
    ]..sort(taskDayOrder);
    final weekend = [...on(saturday), ...on(sunday)];

    final columns = <Widget>[
      _DayColumn(
        key: const ValueKey('week-col-none'),
        title: 'Not scheduled',
        subtitle: unscheduled.isEmpty ? 'Nothing waiting' : null,
        count: unscheduled.length,
        tasks: unscheduled,
        meta: widget.meta,
        onOpen: widget.onOpen,
        onAdd: () => widget.onAdd(null),
        canMove: widget.canMove,
        onDrop: (t) => widget.onMove(t, null),
        muted: true,
      ),
      for (final d in days)
        _DayColumn(
          key: ValueKey('week-col-${dateKey(d)}'),
          title: _dayNum.format(d),
          day: d,
          today: d == _today,
          past: d.isBefore(_today),
          subtitle: d == _today && widget.meta.myDepartmentId != null
              ? 'Report due ${clockText(widget.meta.deadlineMinute)}'
              : null,
          count: on(d).length + (d == carriedTo ? carried.length : 0),
          overdue: d == carriedTo ? overdue : const [],
          tasks: d == carriedTo ? [...thisWeekend, ...on(d)] : on(d),
          meta: widget.meta,
          onOpen: widget.onOpen,
          onAdd: d.isBefore(_today) ? null : () => widget.onAdd(d),
          canMove: widget.canMove,
          onDrop: d.isBefore(_today) ? null : (t) => widget.onMove(t, d),
        ),
    ];

    final small = theme.textTheme.bodySmall;
    final sunday0 = _add(monday, 6);
    final range = monday.month == sunday0.month
        ? '${monday.day} – ${sunday0.day} ${_month.format(monday)}'
        : '${_weekOf.format(monday)} – ${_weekOf.format(sunday0)}';
    final nav = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton(
          key: const ValueKey('week-today'),
          style: quietOutline(theme),
          onPressed: thisWeek ? null : () => setState(() => _week = 0),
          child: const TrText('Today'),
        ),
        const SizedBox(width: 6),
        IconButton(
          key: const ValueKey('week-prev'),
          tooltip: 'Week before',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _week--),
          icon: const Icon(Icons.chevron_left, size: 20),
        ),
        Text(
          range,
          key: const ValueKey('week-title'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        IconButton(
          key: const ValueKey('week-next'),
          tooltip: 'Week after',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _week++),
          icon: const Icon(Icons.chevron_right, size: 20),
        ),
      ],
    );
    final header = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        nav,
        const SizedBox(width: 8),
        FilterPill(
          key: const ValueKey('week-show-approved'),
          label: 'Show approved',
          selected: _approved,
          onTap: () => setState(() => _approved = !_approved),
        ),
        FilterPill(
          key: const ValueKey('week-only-urgent'),
          label: 'Only urgent',
          selected: _urgent,
          onTap: () => setState(() => _urgent = !_urgent),
        ),
      ],
    );
    final legend = Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final s in WeekState.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StateIcon(s.mark, size: 12),
              const SizedBox(width: 6),
              Text(s.label, style: small?.copyWith(color: c.textSecondary)),
            ],
          ),
        TrText(
          'Drag a card to another day to change when it’s due.',
          style: small?.copyWith(color: c.textMuted),
        ),
      ],
    );

    return Column(
      key: const ValueKey('week-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 10,
          children: [header, legend],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            const minColumn = 170.0;
            const slim = 44.0;
            final fits = box.maxWidth >= minColumn * columns.length + slim;
            // Cards can be dragged (a LayoutBuilder each), so the columns
            // can't be measured to match: they share a tall minimum.
            Widget col(Widget w) => ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 420),
              child: w,
            );
            final weekendLabel =
                '${Dates.weekdayDay.format(saturday)} – ${Dates.weekdayDay.format(sunday)}';
            // Nothing planned at the weekend: a slim column at the end.
            final slimWeekend = fits && weekend.isEmpty;
            final row = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < columns.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  fits
                      ? Expanded(child: col(columns[i]))
                      : SizedBox(width: minColumn, child: col(columns[i])),
                ],
                if (slimWeekend) ...[
                  const SizedBox(width: 10),
                  Container(
                    key: const ValueKey('week-weekend'),
                    width: slim,
                    constraints: const BoxConstraints(minHeight: 420),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    alignment: Alignment.topCenter,
                    decoration: BoxDecoration(
                      color: c.chrome,
                      borderRadius: BorderRadius.circular(Dt.rLg),
                      border: Border.all(color: c.borderSubtle),
                    ),
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: Text(
                        '$weekendLabel · nothing planned',
                        maxLines: 1,
                        style: small?.copyWith(color: c.textMuted),
                      ),
                    ),
                  ),
                ],
              ],
            );
            // Too narrow for one line of days (a tablet held upright): the
            // days go on rows of as many as fit, so none is cut off.
            final perRow = ((box.maxWidth + 10) / (minColumn + 10)).floor();
            Widget rows() => Column(
              key: const ValueKey('week-rows'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var r = 0; r < columns.length; r += perRow) ...[
                  if (r > 0) const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = r; i < r + perRow; i++) ...[
                        if (i > r) const SizedBox(width: 10),
                        Expanded(
                          child: i < columns.length
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 260,
                                  ),
                                  child: columns[i],
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            );
            final grid = fits
                ? row
                : perRow >= 2
                ? rows()
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: row,
                  );
            if (slimWeekend) return grid;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                grid,
                const SizedBox(height: 10),
                _WeekendStrip(
                  open: _weekend,
                  tasks: weekend,
                  meta: widget.meta,
                  label: weekendLabel,
                  onToggle: () => setState(() => _weekend = !_weekend),
                  onOpen: widget.onOpen,
                  canMove: widget.canMove,
                  onDrop: saturday.isBefore(_today)
                      ? null
                      : (t) => widget.onMove(t, saturday),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Urgent first, then by due time, then by title.
int taskDayOrder(ActivityReport a, ActivityReport b) {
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

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    super.key,
    required this.title,
    required this.count,
    required this.tasks,
    required this.meta,
    required this.onOpen,
    required this.canMove,
    this.subtitle,
    this.overdue = const [],
    this.onAdd,
    this.onDrop,
    this.today = false,
    this.past = false,
    this.muted = false,
    this.day,
  });

  /// The day this column is for (null: Not scheduled).
  final DateTime? day;
  final String title;
  final String? subtitle;
  final int count;
  final List<ActivityReport> tasks;
  final List<ActivityReport> overdue;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;
  final bool Function(ActivityReport) canMove;
  final VoidCallback? onAdd;
  final void Function(ActivityReport)? onDrop;
  final bool today;
  final bool past;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return DragTarget<ActivityReport>(
      onWillAcceptWithDetails: (d) =>
          onDrop != null && _keyOf(weekDayOf(d.data)) != _dayOfTitle,
      onAcceptWithDetails: (d) => onDrop?.call(d.data),
      builder: (context, candidates, _) {
        final hovering = candidates.isNotEmpty;
        final heading = day == null
            ? Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${day!.day}',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: past ? c.textMuted : c.text,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _weekday.format(day!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              );
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: heading),
                if (today)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Dt.brandGold,
                      borderRadius: BorderRadius.circular(Dt.rTag),
                    ),
                    child: TrText(
                      'Today',
                      style: microLabel(theme, color: Clarity.onGold),
                    ),
                  )
                else if (count > 0)
                  Text(
                    '$count',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: today
                      ? ToneTag(subtitle!, tone: Tone.amber)
                      : Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                ),
              ),
            const SizedBox(height: 10),
            if (overdue.isNotEmpty) ...[
              for (final t in overdue)
                WeekCard(
                  task: t,
                  meta: meta,
                  onOpen: onOpen,
                  draggable: canMove(t),
                  overdue: true,
                ),
            ],
            if (hovering && day != null)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                child: DashedBorder(
                  color: StateColors.doing(theme),
                  radius: Dt.rMd,
                  width: 1.5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    alignment: Alignment.center,
                    child: Text(
                      'Drop to move to ${_dayNum.format(day!)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: StateColors.doing(theme),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            for (final t in tasks)
              WeekCard(
                task: t,
                meta: meta,
                onOpen: onOpen,
                draggable: canMove(t),
                // Due on a day gone by and still open: overdue, as on the
                // phone (not only what was due before this week).
                overdue: past && t.isOpen,
              ),
            if (onAdd != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: ValueKey('week-add-${_dayOfTitle ?? 'none'}'),
                  style: TextButton.styleFrom(
                    foregroundColor: c.textMuted,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 15),
                  label: const TrText('Add task'),
                ),
              ),
          ],
        );
        final box = AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          decoration: BoxDecoration(
            color: muted
                ? (hovering ? c.selectedBg : Colors.transparent)
                : today
                ? c.surface
                : hovering
                ? c.selectedBg
                : c.chrome,
            borderRadius: BorderRadius.circular(Dt.rLg),
            border: muted
                ? null
                : Border.all(
                    color: today ? c.text : c.borderSubtle,
                    width: today ? 2 : 1,
                  ),
          ),
          child: body,
        );
        return muted
            ? DashedBorder(color: c.border, radius: Dt.rLg, child: box)
            : box;
      },
    );
  }

  static String? _keyOf(DateTime? d) => d == null ? null : dateKey(d);

  /// The day this column is for, from its key (null: Not scheduled).
  String? get _dayOfTitle {
    final k = (key as ValueKey<String>?)?.value ?? '';
    return k.startsWith('week-col-') && k != 'week-col-none'
        ? k.substring('week-col-'.length)
        : null;
  }
}

/// Saturday and Sunday, folded away unless something is planned.
class _WeekendStrip extends StatelessWidget {
  const _WeekendStrip({
    required this.open,
    required this.tasks,
    required this.meta,
    required this.label,
    required this.onToggle,
    required this.onOpen,
    required this.canMove,
    this.onDrop,
  });

  final bool open;
  final List<ActivityReport> tasks;
  final ReportsMeta meta;
  final String label;
  final VoidCallback onToggle;
  final void Function(ActivityReport) onOpen;
  final bool Function(ActivityReport) canMove;
  final void Function(ActivityReport)? onDrop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final n = tasks.length;
    return DragTarget<ActivityReport>(
      onWillAcceptWithDetails: (_) => onDrop != null,
      onAcceptWithDetails: (d) => onDrop?.call(d.data),
      builder: (context, candidates, _) => Container(
        decoration: BoxDecoration(
          color: candidates.isNotEmpty ? c.selectedBg : c.chrome,
          borderRadius: BorderRadius.circular(Dt.rMd),
          border: Border.all(color: c.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const ValueKey('week-weekend'),
              borderRadius: BorderRadius.circular(Dt.rMd),
              onTap: n == 0 ? null : onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      n == 0
                          ? Icons.weekend_outlined
                          : open
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 18,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$label · ${n == 0 ? 'nothing planned' : '$n task${n == 1 ? '' : 's'}'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (open && n > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 0,
                  children: [
                    for (final t in tasks)
                      SizedBox(
                        width: 240,
                        child: WeekCard(
                          task: t,
                          meta: meta,
                          onOpen: onOpen,
                          draggable: canMove(t),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A task in the week: a coloured edge for where it stands, its title,
/// and what matters about it.
class WeekCard extends StatelessWidget {
  const WeekCard({
    super.key,
    required this.task,
    required this.meta,
    required this.onOpen,
    this.draggable = false,
    this.overdue = false,
  });

  final ActivityReport task;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;
  final bool draggable;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    final card = _face(context);
    if (!draggable) return card;
    // Touch (a tablet): held first, so a swipe still scrolls the page.
    final touch = isTouchDevice;
    return LayoutBuilder(
      builder: (context, box) {
        final feedback = Material(
          color: Colors.transparent,
          child: SizedBox(
            width: box.maxWidth,
            child: Opacity(opacity: 0.92, child: _face(context, lifted: true)),
          ),
        );
        final left = Opacity(opacity: 0.35, child: card);
        return touch
            ? LongPressDraggable<ActivityReport>(
                data: task,
                feedback: feedback,
                childWhenDragging: left,
                child: card,
              )
            : Draggable<ActivityReport>(
                data: task,
                feedback: feedback,
                childWhenDragging: left,
                child: card,
              );
      },
    );
  }

  Widget _face(BuildContext context, {bool lifted = false}) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final state = WeekState.of(t);
    final student = TaskRefs.parse(t.reference).short;
    final reason = t.blocker.trim();
    final who = t.reviewerName.trim().isNotEmpty
        ? t.reviewerName
        : t.assignedByName;
    final tags = <Widget>[
      if (overdue && t.dueDate != null)
        ToneTag(
          'Overdue · was ${Dates.weekdayDay.format(t.dueDate!)}',
          tone: Tone.red,
        ),
      if (state == WeekState.waiting)
        ToneTag(
          reason.isEmpty ? 'Waiting' : 'Waiting on $reason',
          tone: Tone.blue,
        ),
      if (state == WeekState.blocked)
        ToneTag(
          reason.isEmpty ? 'Blocked' : 'Blocked: $reason',
          tone: Tone.red,
        ),
      if (state == WeekState.review)
        ToneTag(
          who.trim().isEmpty ? 'In review' : 'With ${_first(who)}',
          tone: Tone.purple,
        ),
      if (state == WeekState.approved)
        const ToneTag('Approved', tone: Tone.green),
      if (t.isOpen && t.dueMinute != null)
        ToneTag('By ${dueTimeText(t.dueMinute!)}'),
      if (t.checklist.isNotEmpty)
        ToneTag('${t.checkedCount}/${t.checklist.length} steps'),
      if (student.isNotEmpty) ToneTag(student),
      if (t.repeat != null)
        ToneTag(
          t.repeat == TaskRepeat.weekly ? 'Repeats weekly' : 'Repeats monthly',
        ),
      if (t.isAssigned && t.assignedBy != meta.myId && t.userId == meta.myId)
        ToneTag('From ${_first(t.assignedByName)}'),
      if (t.isHelper(meta.myId) && t.userId != meta.myId)
        ToneTag('Helping ${_first(t.userName)}', tone: Tone.green),
      if (t.helpers.isNotEmpty && !t.isHelper(meta.myId))
        ToneTag(
          t.helpers.length == 1
              ? 'With ${_first(t.helpers.single.fullName)}'
              : 'With ${t.helpers.length} helpers',
        ),
    ];
    final details = t.details.trim();
    final urgent =
        t.urgency == TaskUrgency.urgent || t.urgency == TaskUrgency.high;
    final done = state == WeekState.approved;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: c.surface,
        elevation: lifted ? 8 : 0,
        shadowColor: theme.colorScheme.shadow.withValues(alpha: .26),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rMd + 2),
          side: BorderSide(
            color: overdue
                ? StateColors.blocked(theme).withValues(alpha: 0.6)
                : lifted
                ? StateColors.doing(theme)
                : c.borderSubtle,
            width: lifted ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('week-card-${t.id ?? t.description}'),
          onTap: () => onOpen(t),
          // A narrow day (the sidebar open, a smaller window): the
          // urgency mark moves under the title, so a long word isn't
          // broken in two. Its number goes with it, sooner: it takes more
          // of the line.
          child: LayoutBuilder(
            builder: (context, box) => Consumer(
              builder: (context, ref, _) {
                final narrow = box.maxWidth < 150;
                final news = TaskNews.of(ref, t.id) > 0;
                final under = narrow || news && box.maxWidth < 200;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    narrow ? 10 : 12,
                    11,
                    narrow ? 8 : 12,
                    11,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Tooltip(
                              message: state.label,
                              child: StateIcon(state.mark, size: 13),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.description,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                                color: done ? c.textMuted : c.text,
                              ),
                            ),
                          ),
                          if (!under) TaskNews(t.id, left: 6),
                          if (urgent && !under) ...[
                            const SizedBox(width: 6),
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: UrgencyIcon(t.urgency, size: 15),
                            ),
                          ],
                        ],
                      ),
                      if (under && (urgent || news))
                        Padding(
                          padding: const EdgeInsets.only(left: 21, top: 4),
                          child: Row(
                            children: [
                              TaskNews(t.id, right: 6),
                              if (urgent) ...[
                                UrgencyIcon(t.urgency, size: 13),
                                const SizedBox(width: 4),
                                Text(
                                  t.urgency.label,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (details.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 21, top: 4),
                          child: Text(
                            details.replaceAll(RegExp(r'\s+'), ' '),
                            key: ValueKey('week-card-details-${t.id}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                              height: 1.35,
                            ),
                          ),
                        ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(spacing: 6, runSpacing: 6, children: tags),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static String _first(String name) => name.trim().split(' ').first;
}

/// Today's report, at the foot of the week: when it's due, who it goes
/// to, how the day stands, and a way to send it.
class TodayReportBar extends StatelessWidget {
  const TodayReportBar({
    super.key,
    required this.meta,
    required this.tasks,
    required this.sent,
    required this.onSend,
  });

  final ReportsMeta meta;
  final List<ActivityReport> tasks;
  final List<ActivityReport> sent;

  /// Opens Wrap up (null: nothing open to send).
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final today = meta.today;
    bool sentToday(ActivityReport t) {
      final s = t.submittedAt?.toLocal();
      return s != null && midnightOf(s) == today;
    }

    final doneToday = sent.where(sentToday).toList();
    final doing = tasks
        .where((t) => t.status == ReportStatus.inProgress)
        .length;
    final stuck = tasks.where((t) => t.status.needsReason).length;
    final reviewer = meta.defaultReviewer(owner: meta.myId);
    final firstSent = doneToday
        .map((t) => t.submittedAt!.toLocal())
        .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    // The deadline is Kenya time, whatever this device's clock zone.
    final now = nairobiNow();
    final late =
        firstSent == null &&
        now.hour * 60 + now.minute > meta.deadlineMinute &&
        nairobiToday() == today;
    final state = firstSent != null
        ? 'sent ${_clock.format(firstSent)}'
        : late
        ? 'late'
        : 'not sent yet';
    Widget chip(String text, Tone tone) {
      final colors = toneColors(tone, theme);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: colors.bg,
          borderRadius: BorderRadius.circular(Dt.rPill),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.fg,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TrText(
          'Today’s report',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          [
            'Due ${clockText(meta.deadlineMinute)}',
            'goes to ${reviewer == null ? 'management' : meta.nameOf(reviewer)}',
            state,
          ].join(' · '),
          key: const ValueKey('today-report-state'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: late ? c.negativeFg : c.textMuted,
          ),
        ),
      ],
    );
    final chips = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        chip('${doneToday.length} done', Tone.green),
        chip('$doing in progress', Tone.blue),
        if (stuck > 0) chip('$stuck blocked', Tone.red),
      ],
    );
    final send = FilledButton(
      key: const ValueKey('today-report-send'),
      style: inkButton(theme, big: true),
      onPressed: onSend,
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: TrText(
              'Review and send',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(width: 6),
          Icon(Icons.arrow_forward, size: 16),
        ],
      ),
    );
    return Container(
      key: const ValueKey('today-report'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 640
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  info,
                  const SizedBox(height: 10),
                  chips,
                  const SizedBox(height: 10),
                  send,
                ],
              )
            : Row(
                children: [
                  Flexible(flex: 2, child: info),
                  const SizedBox(width: 24),
                  Expanded(child: chips),
                  const SizedBox(width: 12),
                  send,
                ],
              ),
      ),
    );
  }
}

/// My week on a phone: a strip of the week's days, today's report, then
/// the chosen day's tasks (and, today, what's overdue and not scheduled).
class PhoneWeek extends StatefulWidget {
  const PhoneWeek({
    super.key,
    required this.meta,
    required this.tasks,
    required this.sent,
    required this.onOpen,
    this.report,
  });

  final ReportsMeta meta;
  final List<ActivityReport> tasks;
  final List<ActivityReport> sent;
  final void Function(ActivityReport) onOpen;

  /// Today's report, under the strip.
  final Widget? report;

  @override
  State<PhoneWeek> createState() => _PhoneWeekState();
}

class _PhoneWeekState extends State<PhoneWeek> {
  late DateTime _day = widget.meta.today;

  @override
  void didUpdateWidget(PhoneWeek old) {
    super.didUpdateWidget(old);
    // Left open overnight on today: the new today.
    if (old.meta.today != widget.meta.today && _day == old.meta.today) {
      _day = widget.meta.today;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final today = widget.meta.today;
    final monday = mondayOf(_day);
    final days = [for (var i = 0; i < 7; i++) _add(monday, i)];
    final all = [
      ...widget.tasks,
      ...widget.sent.where((t) => t.review != ReviewState.approved),
    ];
    List<ActivityReport> on(DateTime d) => [
      for (final t in all)
        if (weekDayOf(t) == d) t,
    ]..sort(taskDayOrder);
    final isToday = _day == today;
    final overdue = isToday
        ? [
            for (final t in widget.tasks)
              if (t.dueDate != null && t.dueDate!.isBefore(today)) t,
          ]
        : const <ActivityReport>[];
    final loose = isToday
        ? [
            for (final t in widget.tasks)
              if (t.dueDate == null) t,
          ]
        : const <ActivityReport>[];
    Widget section(
      String label,
      List<ActivityReport> list, {
      bool late = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 10),
          child: Text(
            label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: late ? StateColors.blocked(theme) : c.textSecondary,
            ),
          ),
        ),
        for (final t in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _PhoneRow(
              task: t,
              meta: widget.meta,
              overdue: late,
              onOpen: widget.onOpen,
            ),
          ),
      ],
    );
    final dayTasks = on(_day);
    final n = dayTasks.length;
    return Column(
      key: const ValueKey('phone-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          // Swipe for the week before or after.
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() < 200) return;
            setState(() => _day = _add(_day, v < 0 ? 7 : -7));
          },
          child: Row(
            children: [
              for (final d in days)
                Expanded(
                  child: _StripDay(
                    day: d,
                    selected: d == _day,
                    today: d == today,
                    dots: on(d).length.clamp(0, 3),
                    onTap: () => setState(() => _day = d),
                  ),
                ),
            ],
          ),
        ),
        if (widget.report != null) ...[
          const SizedBox(height: 16),
          widget.report!,
        ],
        section(
          '${DateFormat('EEEE d').format(_day)} · '
          '${n == 0 ? 'nothing due' : '$n task${n == 1 ? '' : 's'}'}',
          dayTasks,
        ),
        if (overdue.isNotEmpty)
          section('Overdue · ${overdue.length}', overdue, late: true),
        if (loose.isNotEmpty) section('Not scheduled · ${loose.length}', loose),
      ],
    );
  }
}

/// A task in the phone's list.
class _PhoneRow extends StatelessWidget {
  const _PhoneRow({
    required this.task,
    required this.meta,
    required this.onOpen,
    this.overdue = false,
  });

  final ActivityReport task;
  final ReportsMeta meta;
  final void Function(ActivityReport) onOpen;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final state = WeekState.of(t);
    final student = TaskRefs.parse(t.reference).short;
    final reason = t.blocker.trim();
    final who = t.reviewerName.trim().isNotEmpty
        ? t.reviewerName.trim().split(' ').first
        : '';
    final late = overdue && t.dueDate != null;
    final (tone, word, said) = switch (state) {
      WeekState.review => (
        Tone.purple,
        '',
        who.isEmpty ? 'In review' : 'With $who for review',
      ),
      WeekState.approved => (Tone.green, state.label, ''),
      WeekState.blocked => (Tone.red, state.label, ''),
      WeekState.waiting => (Tone.purple, state.label, ''),
      WeekState.doing => (Tone.blue, state.label, ''),
      WeekState.toDo => (Tone.neutral, late ? '' : state.label, ''),
    };
    final line = [
      if (reason.isNotEmpty && state == WeekState.blocked)
        reason
      else if (reason.isNotEmpty && state == WeekState.waiting)
        'On $reason'
      else if (t.checklist.isNotEmpty)
        '${t.checkedCount} of ${t.checklist.length} steps'
      else if (student.isNotEmpty)
        student,
    ].firstOrNull;
    return TaskSlip(
      tapKey: ValueKey('week-card-${t.id ?? t.description}'),
      onTap: () => onOpen(t),
      tone: late ? Tone.red : tone,
      mark: state.mark,
      state: word,
      when: late
          ? 'Was due ${Dates.weekdayDayMonth.format(t.dueDate!)}'
          : said.isEmpty && state != WeekState.approved && t.dueMinute != null
          ? 'by ${dueTimeText(t.dueMinute!)}'
          : said,
      news: TaskNews(t.id, right: Dt.s8),
      trailing: [
        if (t.urgency == TaskUrgency.urgent || t.urgency == TaskUrgency.high)
          Padding(
            padding: const EdgeInsets.only(right: Dt.s12),
            child: UrgencyIcon(t.urgency, size: 16),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    color: c.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StripDay extends StatelessWidget {
  const _StripDay({
    required this.day,
    required this.selected,
    required this.today,
    required this.dots,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final bool today;
  final int dots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final fg = selected ? c.surface : c.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: selected ? c.text : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rLg),
          side: BorderSide(
            color: today && !selected ? Dt.brandGold : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: InkWell(
          key: ValueKey('phone-day-${dateKey(day)}'),
          borderRadius: BorderRadius.circular(Dt.rLg),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              children: [
                Text(
                  Dates.weekday.format(day),
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? fg : c.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${day.day}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 5,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < dots; i++)
                        Container(
                          width: 4,
                          height: 4,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            color: selected ? c.surface : c.textMuted,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
