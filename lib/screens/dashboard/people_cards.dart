import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import '../daily_reports/task_detail.dart';
import '../students/students_screen.dart' show showStudentDetails;
import 'overview_cards.dart' show OverviewViewAll;
import '../../models/dates.dart';

// The follow-up rule lives with the students, for Student tracker too.
export '../../services/students_service.dart'
    show needsFollowUp, studentFollowUpDays;

/// Loads the Student tracker for Overview when nothing has been read yet
/// this session (the Student tracker page fills the same memory, so
/// opening Overview after it costs nothing).
final overviewStudentsProvider = FutureProvider<void>((ref) async {
  ref.watch(currentUserProvider.select((u) => u?.id));
  if (!ref.watch(cloudSyncProvider.select((s) => s.phase == SyncPhase.live))) {
    return;
  }
  if (ref.read(studentsCacheProvider) != null) return;
  final data = await ref.read(studentsProvider).read();
  ref.read(studentsCacheProvider.notifier).put(data);
});

/// Today, Monday-based dates only.
DateTime _today() => midnightOf(DateTime.now());

class _Line extends StatelessWidget {
  const _Line({
    required this.title,
    this.detail,
    this.warn = false,
    required this.onTap,
  });

  final String title;
  final String? detail;
  final bool warn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (detail != null) ...[
              const SizedBox(width: 10),
              Text(
                detail!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: warn ? c.warningFg : c.textMuted,
                  fontWeight: warn ? FontWeight.w600 : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A section heading inside a card: its name and how many.
class _Heading extends StatelessWidget {
  const _Heading(this.label, this.count, {this.first = false});
  final String label;
  final String count;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Container(
      margin: EdgeInsets.only(top: first ? 0 : 10),
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: c.borderSubtle)),
            ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            count,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

String _due(DateTime? due, DateTime today) {
  if (due == null) return '';
  final d = midnightOf(due);
  if (d.isBefore(today)) return 'Overdue';
  if (d == today) return 'Today';
  return Dates.dayMonth.format(d);
}

/// "3:30 pm", "5 pm".
String _clock(DateTime t) =>
    DateFormat(t.minute == 0 ? 'h a' : 'h:mm a').format(t).toLowerCase();

/// A task's due time on My day: "Overdue", "Due 3 pm" (today, with a time
/// set), "Today", or its date.
String myDayTaskDue(ActivityReport t, DateTime now) {
  final at = t.dueAt;
  if (at == null) return '';
  final today = midnightOf(now);
  final day = midnightOf(at);
  if (day.isBefore(today) || (t.dueMinute != null && at.isBefore(now))) {
    return 'Overdue';
  }
  if (day == today) return t.dueMinute == null ? 'Today' : 'Due ${_clock(at)}';
  return Dates.dayMonth.format(day);
}

/// A to-do's due time on My day: "Overdue", "Due 3 pm", or none.
String? myDayTodoDue(TodoItem t) {
  if (t.overdue) return 'Overdue';
  final due = t.due;
  if (due == null || !t.dueTime) return null;
  return DateUtils.isSameDay(due, DateTime.now()) ? 'Due ${_clock(due)}' : null;
}

/// Up to [shown] of [items], then "+ N more".
List<Widget> _some<T>(
  BuildContext context,
  List<T> items,
  Widget Function(T) line, {
  int shown = 3,
  VoidCallback? onMore,
}) => [
  for (final i in items.take(shown)) line(i),
  if (items.length > shown)
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: onMore,
        child: Text('${items.length - shown} more'),
      ),
    ),
];

/// "My day" (on everyone's Overview, hidden from Cards): the person's tasks due, their
/// students who need a follow-up, and their to-dos for today.
class MyDayPanel extends ConsumerWidget {
  const MyDayPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = ref.watch(availableAppTabsProvider);
    final today = _today();
    void go(AppTab tab) => ref.read(appActionsProvider).selectTab(tab);

    final start = ref.watch(reportStartProvider);
    final now = DateTime.now();
    // Due today or before, soonest first (overdue at the top).
    final tasks = [
      for (final t in start?.tasks ?? const <ActivityReport>[])
        // (Snoozed ones are off the board until their day, and off this.)
        if (t.isOpen &&
            !t.isSnoozedOn(today) &&
            !t.startsLater &&
            t.dueDate != null &&
            !midnightOf(t.dueDate!).isAfter(today))
          t,
    ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

    final showStudents = allowed.contains(AppTab.students);
    if (showStudents) ref.watch(overviewStudentsProvider);
    final data = showStudents ? ref.watch(studentsCacheProvider) : null;
    final students = [
      for (final s in data?.mine ?? const <Student>[])
        if (needsFollowUp(s, today)) s,
    ];

    final showTodo = allowed.contains(AppTab.todo);
    final todos = showTodo
        ? [
            for (final t in ref.watch(todoListProvider))
              if (!t.deleted &&
                  !t.archived &&
                  !t.done &&
                  (t.overdue ||
                      (t.planned != null && !t.planned!.isAfter(today))))
                t,
          ]
        : const <TodoItem>[];

    final sections = <Widget>[];
    void section(String label, String count, List<Widget> lines) {
      sections
        ..add(_Heading(label, count, first: sections.isEmpty))
        ..addAll(lines);
    }

    if (start != null) {
      section(
        'Tasks due',
        tasks.isEmpty ? 'None' : '${tasks.length}',
        _some(
          context,
          tasks,
          (t) => _Line(
            title: t.description,
            detail: myDayTaskDue(t, now),
            warn: myDayTaskDue(t, now) == 'Overdue',
            onTap: () =>
                showReportDetails(context, meta: start.meta, report: t),
          ),
          onMore: () => go(AppTab.dailyReports),
        ),
      );
    }
    if (data != null) {
      section(
        'Students to follow up',
        students.isEmpty ? 'None' : '${students.length}',
        _some(
          context,
          students,
          (s) => _Line(
            title: s.name,
            detail: s.noteDate == null
                ? 'No dated note'
                : 'Last note ${Dates.dayMonth.format(s.noteDate!)}',
            onTap: () => showStudentDetails(context, s, data),
          ),
          onMore: () => go(AppTab.students),
        ),
      );
    }
    if (showTodo) {
      section(
        'To-dos for today',
        todos.isEmpty ? 'None' : '${todos.length}',
        _some(
          context,
          todos,
          (t) => _Line(
            title: t.title,
            detail: myDayTodoDue(t),
            warn: t.overdue,
            onTap: () => go(AppTab.todo),
          ),
          onMore: () => go(AppTab.todo),
        ),
      );
    }

    final total = tasks.length + students.length + todos.length;
    final late =
        tasks.where((t) => myDayTaskDue(t, now) == 'Overdue').length +
        todos.where((t) => t.overdue).length;
    return AppPanel(
      key: const ValueKey('overview-my-day'),
      title: 'My day',
      icon: Icons.wb_sunny_outlined,
      trailing: sections.isEmpty
          ? null
          : total == 0
          ? 'All clear'
          : late > 0
          ? '$total to do · $late overdue'
          : '$total to do',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: sections.isEmpty
            ? const InlineEmpty(
                'Your tasks, students and to-dos show here once they’ve '
                'loaded.',
                icon: Icons.wb_sunny_outlined,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: sections,
              ),
      ),
    );
  }
}

/// The Student tracker at a glance: how many are at each stage (your own,
/// or everyone's when you see every student) and who has gone quiet.
class StudentsOverviewPanel extends ConsumerWidget {
  const StudentsOverviewPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final load = ref.watch(overviewStudentsProvider);
    final data = ref.watch(studentsCacheProvider);
    final today = _today();
    void open() => ref.read(appActionsProvider).selectTab(AppTab.students);

    Widget body;
    if (data == null) {
      body = load.hasError
          ? const InlineEmpty(
              'The students couldn’t be read. Open Students to try again.',
              icon: Icons.cloud_off_outlined,
            )
          : const InlineEmpty(
              'Students show here when you’re online.',
              icon: Icons.person_search_outlined,
            );
    } else {
      final list = [
        for (final s in data.seesAll ? data.students : data.mine)
          if (!s.finished) s,
      ];
      final counts = {
        for (final st in StudentStage.values)
          st: list.where((s) => s.stage == st).length,
      };
      final quiet = [
        for (final s in list)
          if (needsFollowUp(s, today)) s,
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            data.seesAll ? 'Everyone’s students' : 'Your students',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final st in StudentStage.values)
                Expanded(
                  child: Column(
                    key: ValueKey('overview-students-${st.name}'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${counts[st]}',
                        style: Dt.tab(theme.textTheme.titleLarge!)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        st.label,
                        maxLines: 2,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          _Heading(
            'No note in $studentFollowUpDays days',
            quiet.isEmpty ? 'None' : '${quiet.length}',
          ),
          ..._some(
            context,
            quiet,
            (s) => _Line(
              title: s.name,
              detail: s.noteDate == null
                  ? 'No dated note'
                  : Dates.dayMonth.format(s.noteDate!),
              onTap: () => showStudentDetails(context, s, data),
            ),
            onMore: open,
          ),
        ],
      );
    }

    return AppPanel(
      key: const ValueKey('overview-students'),
      title: 'Students',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-students'),
        tooltip: 'Open Students',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: body,
      ),
    );
  }
}

/// The person's department today (online): who has reported, open and
/// overdue tasks, and the department's students.
final departmentTodayProvider = FutureProvider.autoDispose<ReportSummary?>((
  ref,
) async {
  ref.watch(reportsChangedProvider);
  final dept = ref.watch(currentUserProvider.select((u) => u?.departmentId));
  final live = ref.watch(
    cloudSyncProvider.select((s) => s.phase == SyncPhase.live),
  );
  if (dept == null || !live) return null;
  final today = _today();
  return ref
      .read(dailyReportsProvider)
      .summary(today, today, departmentId: dept);
});

/// "Department" (the admin gives it to heads): their department today.
class DepartmentPanel extends ConsumerWidget {
  const DepartmentPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final user = ref.watch(currentUserProvider);
    final meta = ref.watch(reportStartProvider)?.meta;
    final summary = ref.watch(departmentTodayProvider);
    final today = _today();
    void go(AppTab tab) => ref.read(appActionsProvider).selectTab(tab);
    final deptName = meta?.departments
        .where((d) => d.id == user?.departmentId)
        .firstOrNull
        ?.name;

    final allowed = ref.watch(availableAppTabsProvider);
    if (allowed.contains(AppTab.students)) ref.watch(overviewStudentsProvider);
    final data = allowed.contains(AppTab.students)
        ? ref.watch(studentsCacheProvider)
        : null;
    final students = deptName == null || data == null
        ? const <Student>[]
        : [
            for (final s in data.students)
              if (!s.finished &&
                  s.department.trim().toLowerCase() ==
                      deptName.trim().toLowerCase())
                s,
          ];

    Widget body;
    final s = summary.value;
    if (user?.departmentId == null) {
      body = const InlineEmpty(
        'No department is set for your account yet. The admin sets it in '
        'Settings › Users.',
        icon: Icons.apartment_outlined,
      );
    } else if (s == null) {
      body = InlineEmpty(
        summary.isLoading && !summary.hasError
            ? 'Loading…'
            : summary.hasError
            ? 'Your department couldn’t be read. Try again in a moment.'
            : 'Your department shows here when you’re online.',
        icon: Icons.apartment_outlined,
      );
    } else {
      final people = s.compliance;
      final reported = people.where((p) => p.submittedToday).length;
      final overdue = s.overdue;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FigureStat(
                  label: 'Reported today',
                  value: people.isEmpty ? '–' : '$reported of ${people.length}',
                ),
              ),
              Expanded(
                child: FigureStat(label: 'Open tasks', value: '${s.open}'),
              ),
              Expanded(
                child: FigureStat(
                  label: 'Overdue',
                  value: '${overdue.length}',
                  valueColor: overdue.isEmpty ? null : c.warningFg,
                ),
              ),
            ],
          ),
          if (overdue.isNotEmpty) ...[
            const _Heading('Overdue tasks', ''),
            ..._some(
              context,
              overdue,
              (t) => _Line(
                title: '${t.description} · ${t.userName}',
                detail: _due(t.dueDate, today),
                warn: true,
                onTap: meta == null
                    ? () => go(AppTab.dailyReports)
                    : () => showReportDetails(context, meta: meta, report: t),
              ),
              onMore: () => go(AppTab.dailyReports),
            ),
          ],
          if (people.any((p) => !p.submittedToday)) ...[
            _Heading('Not reported yet', '${people.length - reported}'),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                [
                  for (final p in people)
                    if (!p.submittedToday) p.fullName,
                ].join(', '),
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
          ],
          if (students.isNotEmpty) ...[
            _Heading('Students', '${students.length}'),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final st in StudentStage.values)
                  Text(
                    '${st.label} '
                    '${students.where((x) => x.stage == st).length}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
          ],
        ],
      );
    }

    return AppPanel(
      key: const ValueKey('overview-department'),
      title: deptName ?? 'My department',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-department'),
        tooltip: 'Open Tasks',
        onPressed: () => go(AppTab.dailyReports),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
        child: body,
      ),
    );
  }
}
