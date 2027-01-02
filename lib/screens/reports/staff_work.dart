import 'package:flutter/material.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../widgets/motion.dart' show Skeleton;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../dashboard/people_cards.dart'
    show needsFollowUp, overviewStudentsProvider, studentFollowUpDays;
import '../daily_reports/report_editor.dart' show taskDay;
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../students/students_screen.dart' show showStudentDetails;

/// The open Daily reports tasks of account [userId] that the signed-in
/// person may see (the server decides: your own, or your team's).
final staffOpenTasksProvider = FutureProvider.autoDispose
    .family<List<ActivityReport>, int>(
      (ref, userId) => ref
          .read(dailyReportsProvider)
          .listAll(
            ReportFilter(userId: userId, openOnly: true),
            page: 200,
            maxPages: 1,
          ),
    );

/// A staff member's work beside their numbers: open tasks, the students
/// they look after, and (on your own profile) your to-dos. Each part shows
/// only when the signed-in person has that page.
class StaffWorkPanel extends ConsumerWidget {
  const StaffWorkPanel({
    super.key,
    required this.staffId,
    required this.staffName,
  });

  final int staffId;
  final String staffName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final tabs = ref.watch(availableAppTabsProvider);
    final signedIn = ref.watch(currentUserProvider) != null;
    if (!signedIn) return const SizedBox.shrink();
    final meta = tabs.contains(AppTab.dailyReports)
        ? ref.watch(reportStartProvider)?.meta
        : null;
    final person = meta?.people.where((p) => p.staffId == staffId).firstOrNull;
    final isMe = ref.watch(linkedStaffProvider)?.id == staffId;

    Widget section(String title, Widget child, {Key? key}) => Container(
      key: key,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
    Widget line(String text, {String? aside, VoidCallback? onTap}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (aside != null) ...[
              const SizedBox(width: 8),
              Text(aside, style: muted),
            ],
          ],
        ),
      ),
    );

    final parts = <Widget>[];

    // ---- Daily reports -------------------------------------------------
    if (meta != null && person == null) {
      parts.add(
        Padding(
          key: const ValueKey('staff-work-unlinked'),
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            '$staffName isn’t linked to an account yet, so their tasks '
            'and students can’t be shown here. The admin links tracker '
            'names to accounts in Settings › Users.',
            style: muted,
          ),
        ),
      );
    }
    if (person != null) {
      final tasks = ref.watch(staffOpenTasksProvider(person.id));
      final today = meta!.today;
      parts.add(
        section(
          'Open tasks',
          key: const ValueKey('staff-work-tasks'),
          tasks.when(
            loading: () => const Skeleton(lines: 3),
            error: (_, _) => Text('Couldn’t load their tasks.', style: muted),
            data: (list) {
              if (list.isEmpty) {
                return Text('No open tasks.', style: muted);
              }
              final sorted = [...list]
                ..sort((a, b) {
                  final x = a.dueDate, y = b.dueDate;
                  if (x == y) return 0;
                  if (x == null) return 1;
                  if (y == null) return -1;
                  return x.compareTo(y);
                });
              final overdue = sorted
                  .where((t) => t.dueDate != null && t.dueDate!.isBefore(today))
                  .length;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${list.length} open'
                    '${overdue == 0 ? '' : ' · $overdue overdue'}',
                    style: muted,
                  ),
                  for (final t in sorted.take(6))
                    line(
                      t.description,
                      aside: [
                        t.status.label,
                        if (t.dueDate != null)
                          'due ${taskDay(t.dueDate!, today: today)}',
                      ].join(' · '),
                      onTap: () async {
                        if (await showReportDetails(
                          context,
                          meta: meta,
                          report: t,
                        )) {
                          if (context.mounted) {
                            ref.invalidate(staffOpenTasksProvider(person.id));
                          }
                        }
                      },
                    ),
                  if (sorted.length > 6)
                    Text('and ${sorted.length - 6} more', style: muted),
                ],
              );
            },
          ),
        ),
      );
    }

    // ---- Students --------------------------------------------------------
    if (tabs.contains(AppTab.students)) {
      ref.watch(overviewStudentsProvider);
      final data = ref.watch(studentsCacheProvider);
      if (data != null) {
        final name = staffName.trim().toLowerCase();
        final theirs = [
          for (final s in data.students)
            if (!s.finished &&
                (person != null
                    ? s.contactId == person.id
                    : s.contactName.trim().toLowerCase() == name))
              s,
        ];
        final now = midnightOf(DateTime.now());
        final quiet = [
          for (final s in theirs)
            if (needsFollowUp(s, now)) s,
        ];
        parts.add(
          section(
            'Students',
            key: const ValueKey('staff-work-students'),
            theirs.isEmpty
                ? Text('No students yet.', style: muted)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        [
                          for (final st in StudentStage.values)
                            if (theirs.where((s) => s.stage == st).length
                                case final n when n > 0)
                              '$n ${st.label.toLowerCase()}',
                        ].join(' · '),
                        style: muted,
                      ),
                      if (quiet.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'No note in $studentFollowUpDays days:',
                          style: theme.textTheme.labelMedium,
                        ),
                        for (final s in quiet.take(5))
                          line(
                            s.name,
                            aside: s.stage.label,
                            onTap: () => showStudentDetails(context, s, data),
                          ),
                        if (quiet.length > 5)
                          Text('and ${quiet.length - 5} more', style: muted),
                      ],
                    ],
                  ),
          ),
        );
      }
    }

    // ---- To-dos (your own only: other people's are private) --------------
    if (isMe && tabs.contains(AppTab.todo)) {
      final todos = [
        for (final t in ref.watch(todoListProvider))
          if (!t.team && !t.done && !t.archived) t,
      ];
      final overdue = todos.where((t) => t.overdue).length;
      parts.add(
        section(
          'Your to-dos',
          key: const ValueKey('staff-work-todos'),
          todos.isEmpty
              ? Text('Nothing open.', style: muted)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${todos.length} open'
                      '${overdue == 0 ? '' : ' · $overdue overdue'}'
                      ' · only you see these',
                      style: muted,
                    ),
                    for (final t in todos.take(5)) line(t.title),
                    if (todos.length > 5)
                      Text('and ${todos.length - 5} more', style: muted),
                  ],
                ),
        ),
      );
    }

    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: parts,
    );
  }
}
