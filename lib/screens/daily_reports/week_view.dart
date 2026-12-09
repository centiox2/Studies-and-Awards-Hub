import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import 'report_ui.dart';

final _dayNum = DateFormat('EEE d');
final _weekOf = DateFormat('d MMM');
final _clock = DateFormat('HH:mm');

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
    return t.date ?? (s == null ? t.dueDate : DateTime(s.year, s.month, s.day));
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
    ]..sort(_order);
    final overdue = thisWeek
        ? ([
            for (final t in widget.tasks)
              if (_keep(t) && t.dueDate != null && t.dueDate!.isBefore(monday))
                t,
          ]..sort(_order))
        : const <ActivityReport>[];
    final unscheduled = [
      for (final t in widget.tasks)
        if (_keep(t) && t.dueDate == null) t,
    ]..sort(_order);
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
          today: d == _today,
          past: d.isBefore(_today),
          subtitle: d == _today && widget.meta.myDepartmentId != null
              ? 'Report due ${clockText(widget.meta.deadlineMinute)}'
              : null,
          count: on(d).length + (d == _today ? overdue.length : 0),
          overdue: d == _today ? overdue : const [],
          tasks: on(d),
          meta: widget.meta,
          onOpen: widget.onOpen,
          onAdd: d.isBefore(_today) ? null : () => widget.onAdd(d),
          canMove: widget.canMove,
          onDrop: d.isBefore(_today) ? null : (t) => widget.onMove(t, d),
        ),
    ];

    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 12.5);
    final header = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton.outlined(
          key: const ValueKey('week-prev'),
          tooltip: 'Week before',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _week--),
          icon: const Icon(Icons.chevron_left, size: 18),
        ),
        IconButton.outlined(
          key: const ValueKey('week-next'),
          tooltip: 'Week after',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _week++),
          icon: const Icon(Icons.chevron_right, size: 18),
        ),
        Text(
          thisWeek
              ? 'This week · ${_weekOf.format(monday)}–${_weekOf.format(_add(monday, 4))}'
              : 'Week of ${_weekOf.format(monday)}',
          key: const ValueKey('week-title'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (!thisWeek)
          TextButton(
            key: const ValueKey('week-today'),
            onPressed: () => setState(() => _week = 0),
            child: const Text('Back to this week'),
          ),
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
      children: [
        for (final s in WeekState.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: s.color(c),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(s.label, style: small?.copyWith(color: c.textSecondary)),
            ],
          ),
      ],
    );

    return Column(
      key: const ValueKey('week-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, box) {
            const minColumn = 170.0;
            final fits = box.maxWidth >= minColumn * columns.length;
            // Cards can be dragged (a LayoutBuilder each), so the columns
            // can't be measured to match: they share a tall minimum.
            Widget col(Widget w) => ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 340),
              child: w,
            );
            final row = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < columns.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  fits
                      ? Expanded(child: col(columns[i]))
                      : SizedBox(width: minColumn, child: col(columns[i])),
                ],
              ],
            );
            return fits
                ? row
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: row,
                  );
          },
        ),
        const SizedBox(height: 10),
        _WeekendStrip(
          open: _weekend,
          tasks: weekend,
          meta: widget.meta,
          label:
              '${DateFormat('EEE d').format(saturday)} – ${DateFormat('EEE d').format(sunday)}',
          onToggle: () => setState(() => _weekend = !_weekend),
          onOpen: widget.onOpen,
          canMove: widget.canMove,
          onDrop: saturday.isBefore(_today)
              ? null
              : (t) => widget.onMove(t, saturday),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: legend),
            Text(
              'Drag a card to another day to change when it’s due.',
              style: small?.copyWith(color: c.textMuted),
            ),
          ],
        ),
      ],
    );
  }
}

/// Urgent first, then by due time, then by title.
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
  });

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
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          decoration: BoxDecoration(
            color: hovering
                ? c.selectedBg
                : muted
                ? c.chrome
                : c.surface,
            borderRadius: BorderRadius.circular(Dt.rMd),
            border: Border.all(
              color: today ? c.accent : c.borderSubtle,
              width: today ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // The title (and Today's tag) take the room; the count
                  // sits at the end.
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: past ? c.textMuted : c.text,
                            ),
                          ),
                        ),
                        if (today) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: c.accent,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'TODAY',
                              style: microLabel(theme, color: c.onAccent),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (count > 0)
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
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      color: c.textMuted,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              if (overdue.isNotEmpty) ...[
                Text('OVERDUE', style: microLabel(theme, color: c.negativeFg)),
                const SizedBox(height: 6),
                for (final t in overdue)
                  WeekCard(
                    task: t,
                    meta: meta,
                    onOpen: onOpen,
                    draggable: canMove(t),
                    overdue: true,
                  ),
                if (tasks.isNotEmpty) const SizedBox(height: 6),
              ],
              for (final t in tasks)
                WeekCard(
                  task: t,
                  meta: meta,
                  onOpen: onOpen,
                  draggable: canMove(t),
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
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add'),
                  ),
                ),
            ],
          ),
        );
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
    return LayoutBuilder(
      builder: (context, box) => Draggable<ActivityReport>(
        data: task,
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: box.maxWidth,
            child: Opacity(opacity: 0.92, child: _face(context, lifted: true)),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: card),
        child: card,
      ),
    );
  }

  Widget _face(BuildContext context, {bool lifted = false}) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final state = WeekState.of(t);
    final small = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      color: c.textMuted,
    );
    final student = TaskRefs.parse(t.reference).tracker.trim();
    final bits = <Widget>[
      if (t.urgency == TaskUrgency.urgent || t.urgency == TaskUrgency.high)
        UrgencyIcon(t.urgency, labelled: false, size: 14),
      if (overdue && t.dueDate != null)
        Text(
          'Was due ${DateFormat('EEE d').format(t.dueDate!)}',
          style: small?.copyWith(color: c.negativeFg),
        )
      else if (t.isOpen && t.dueMinute != null)
        Text('By ${dueTimeText(t.dueMinute!)}', style: small),
      if (t.checklist.isNotEmpty)
        Text('${t.checkedCount}/${t.checklist.length}', style: small),
      if (student.isNotEmpty)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(
            student,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
        ),
      if (t.isAssigned && t.assignedBy != meta.myId)
        Text('from ${_first(t.assignedByName)}', style: small),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: c.surfaceRaised,
        elevation: lifted ? 6 : 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rSm),
          side: BorderSide(color: c.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('week-card-${t.id ?? t.description}'),
          onTap: () => onOpen(t),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 3, color: state.color(c)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            decoration: state == WeekState.approved
                                ? TextDecoration.lineThrough
                                : null,
                            color: state == WeekState.approved
                                ? c.textMuted
                                : c.text,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              state.label,
                              style: small?.copyWith(
                                color: state.color(c),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for (final b in bits) ...[
                              Text(' · ', style: small),
                              b,
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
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
      return s != null && DateTime(s.year, s.month, s.day) == today;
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
    final now = DateTime.now();
    final late =
        firstSent == null &&
        now.hour * 60 + now.minute > meta.deadlineMinute &&
        DateTime(now.year, now.month, now.day) == today;
    final state = firstSent != null
        ? 'sent ${_clock.format(firstSent)}'
        : late
        ? 'late'
        : 'not sent yet';
    Widget chip(String text, Color dot) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Today’s report',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          [
            'Due ${clockText(meta.deadlineMinute)}',
            if (reviewer != null) 'goes to ${meta.nameOf(reviewer)}',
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
        chip('${doneToday.length} done', WeekState.review.color(c)),
        chip('$doing in progress', WeekState.doing.color(c)),
        if (stuck > 0) chip('$stuck blocked', WeekState.blocked.color(c)),
      ],
    );
    final send = FilledButton(
      key: const ValueKey('today-report-send'),
      onPressed: onSend,
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: c.chrome,
        borderRadius: BorderRadius.circular(Dt.rMd),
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
                  info,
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

/// My week on a phone: a strip of days with dots, then the chosen day's
/// tasks (and, today, what's overdue and not scheduled).
class PhoneWeek extends StatefulWidget {
  const PhoneWeek({
    super.key,
    required this.meta,
    required this.tasks,
    required this.sent,
    required this.onOpen,
  });

  final ReportsMeta meta;
  final List<ActivityReport> tasks;
  final List<ActivityReport> sent;
  final void Function(ActivityReport) onOpen;

  @override
  State<PhoneWeek> createState() => _PhoneWeekState();
}

class _PhoneWeekState extends State<PhoneWeek> {
  late DateTime _day = widget.meta.today.weekday >= DateTime.saturday
      ? _add(mondayOf(widget.meta.today), 7)
      : widget.meta.today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final today = widget.meta.today;
    final monday = mondayOf(_day);
    final days = [for (var i = 0; i < 5; i++) _add(monday, i)];
    final all = [
      ...widget.tasks,
      ...widget.sent.where((t) => t.review != ReviewState.approved),
    ];
    List<ActivityReport> on(DateTime d) => [
      for (final t in all)
        if (weekDayOf(t) == d) t,
    ]..sort(_order);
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
    Widget section(String label, List<ActivityReport> list, {Color? color}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 8),
              child: Text(
                label,
                style: microLabel(theme, color: color ?? c.textMuted),
              ),
            ),
            for (final t in list)
              WeekCard(
                task: t,
                meta: widget.meta,
                onOpen: widget.onOpen,
                overdue: color != null,
              ),
          ],
        );
    final dayTasks = on(_day);
    return Column(
      key: const ValueKey('phone-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              key: const ValueKey('phone-week-prev'),
              tooltip: 'Week before',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _day = _add(monday, -7)),
              icon: const Icon(Icons.chevron_left, size: 20),
            ),
            for (final d in days)
              Expanded(
                child: _StripDay(
                  day: d,
                  selected: d == _day,
                  today: d == today,
                  dot: on(d).isNotEmpty,
                  onTap: () => setState(() => _day = d),
                ),
              ),
            IconButton(
              key: const ValueKey('phone-week-next'),
              tooltip: 'Week after',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _day = _add(monday, 7)),
              icon: const Icon(Icons.chevron_right, size: 20),
            ),
          ],
        ),
        if (overdue.isNotEmpty)
          section('OVERDUE', overdue, color: c.negativeFg),
        section(
          isToday
              ? 'TODAY'
              : DateFormat('EEEE d MMMM').format(_day).toUpperCase(),
          dayTasks,
        ),
        if (dayTasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nothing due this day.',
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ),
        if (loose.isNotEmpty) section('NOT SCHEDULED', loose),
      ],
    );
  }
}

class _StripDay extends StatelessWidget {
  const _StripDay({
    required this.day,
    required this.selected,
    required this.today,
    required this.dot,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final bool today;
  final bool dot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final fg = selected ? c.onAccent : c.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: selected ? c.accent : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rMd),
          side: BorderSide(
            color: today && !selected ? c.borderStrong : Colors.transparent,
          ),
        ),
        child: InkWell(
          key: ValueKey('phone-day-${dateKey(day)}'),
          borderRadius: BorderRadius.circular(Dt.rMd),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                Text(
                  DateFormat('EEE').format(day),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? fg : c.textMuted,
                  ),
                ),
                Text(
                  '${day.day}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: dot
                        ? (selected ? c.onAccent : c.seriesNew)
                        : Colors.transparent,
                    shape: BoxShape.circle,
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
