import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/students_checks.dart';
import '../../services/students_service.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../open_link.dart';
import '../../l10n/words.dart';

/// Opens a student's record in Airtable. A provider so tests can see what
/// would be opened.
final studentLinkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Opens [s]'s record in the app's own table; in Airtable when the online
/// database is one from before that. Says why when it can't.
Future<void> openStudentRecord(
  BuildContext context,
  WidgetRef ref,
  Student s,
  StudentsData data,
) async {
  if (data.tableId case final table?) {
    await openAppLink(context, ref, AppLink.table(table, s.id));
    return;
  }
  final url = data.airtableUrl(s);
  if (url == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  var ok = false;
  try {
    ok = await ref.read(studentLinkOpenerProvider)(url);
  } catch (_) {
    ok = false;
  }
  if (!ok) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('Couldn’t open Airtable in the browser.')),
    );
  }
}

// ---- Workload ---------------------------------------------------------------

/// Students per contact person, by stage: for those who see every student.
/// Picking a person returns their name (lower case; '' for no contact).
Future<String?> showStudentWorkload(
  BuildContext context,
  List<Student> students, {
  DateTime? today,
}) => showAppDialog<String>(
  page: true,
  context: context,
  builder: (_) => _WorkloadDialog(students: students, today: today),
);

class _WorkloadDialog extends StatelessWidget {
  const _WorkloadDialog({required this.students, this.today});
  final List<Student> students;
  final DateTime? today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final now = today ?? DateTime.now();
    final rows = studentWorkload(
      students,
      DateTime(now.year, now.month, now.day),
    );
    const stages = StudentStage.values;
    const nameWidth = 170.0, cell = 92.0;
    final width = nameWidth + cell * (stages.length + 2) + 8;

    Widget number(int n, {bool strong = false, Color? color}) => SizedBox(
      width: cell,
      child: Text(
        n == 0 ? '–' : '$n',
        textAlign: TextAlign.right,
        style: Dt.tab(theme.textTheme.bodyMedium!).copyWith(
          fontWeight: strong ? FontWeight.w600 : null,
          color: n == 0 ? c.textMuted : color,
        ),
      ),
    );
    Widget heading(String t) => SizedBox(
      width: cell,
      child: Text(
        t,
        textAlign: TextAlign.right,
        maxLines: 2,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    const about =
        'Students each contact person looks after, by stage (finished '
        'ones left out). Tap a person to list their students.';

    // Too narrow for the columns: a row for each person, its figures under
    // the name.
    if (MediaQuery.sizeOf(context).width < 600) {
      return AppDialog(
        title: const TrText('Workload'),
        scrollable: true,
        content: SizedBox(
          width: width,
          child: Column(
            key: const ValueKey('students-workload-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(about, style: muted),
              const SizedBox(height: Dt.s8),
              for (final w in rows)
                AppListRow(
                  title: w.contact.isEmpty ? 'No contact person' : w.contact,
                  padding: const EdgeInsets.symmetric(vertical: Dt.s8),
                  key: ValueKey(
                    'students-workload-${w.contact.isEmpty ? '-' : w.contact.toLowerCase()}',
                  ),
                  trailing: [
                    for (final s in stages)
                      if (w.byStage[s]! > 0)
                        Text('${s.label} ${w.byStage[s]}', style: muted),
                    if (w.quiet > 0)
                      Text(
                        '${w.quiet} with no note in $studentFollowUpDays days',
                        style: muted?.copyWith(color: c.warningFg),
                      ),
                  ],
                  button: Text(
                    '${w.total}',
                    style: Dt.tab(theme.textTheme.titleMedium!),
                  ),
                  onTap: w.contact.isEmpty
                      ? null
                      : () => Navigator.pop(context, w.contact.toLowerCase()),
                ),
            ],
          ),
        ),
        actions: [
          DismissButton('Close', onPressed: () => Navigator.pop(context)),
        ],
      );
    }

    return AppDialog(
      title: const TrText('Workload'),
      content: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(about, style: muted),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.neutralBg,
                          border: Border(bottom: BorderSide(color: c.border)),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: nameWidth,
                              child: TrText(
                                'Contact person',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            for (final s in stages) heading(s.label),
                            heading('Total'),
                            heading('No note in $studentFollowUpDays days'),
                          ],
                        ),
                      ),
                      Flexible(
                        child: ListView(
                          key: const ValueKey('students-workload-list'),
                          shrinkWrap: true,
                          children: [
                            for (final w in rows)
                              InkWell(
                                key: ValueKey(
                                  'students-workload-${w.contact.isEmpty ? '-' : w.contact.toLowerCase()}',
                                ),
                                // Nobody's students can't be listed by
                                // contact person.
                                onTap: w.contact.isEmpty
                                    ? null
                                    : () => Navigator.pop(
                                        context,
                                        w.contact.toLowerCase(),
                                      ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: c.borderSubtle),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: nameWidth,
                                        child: Text(
                                          w.contact.isEmpty
                                              ? 'No contact person'
                                              : w.contact,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: w.contact.isEmpty
                                                    ? c.textMuted
                                                    : null,
                                              ),
                                        ),
                                      ),
                                      for (final s in stages)
                                        number(w.byStage[s]!),
                                      number(w.total, strong: true),
                                      number(w.quiet, color: c.warningFg),
                                    ],
                                  ),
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
          ],
        ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

// ---- Data check -------------------------------------------------------------

/// Likely mistakes in the tracker, for the admin to fix in its table.
Future<void> showStudentDataCheck(
  BuildContext context,
  StudentsData data, {
  required void Function(Student) onOpen,
}) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => _DataCheckDialog(data: data, onOpen: onOpen),
);

class _DataCheckDialog extends ConsumerWidget {
  const _DataCheckDialog({required this.data, required this.onOpen});
  final StudentsData data;
  final void Function(Student) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final issues = studentDataIssues(
      data.students,
      trackerColumns: data.columns,
    );
    final phone = MediaQuery.sizeOf(context).width < 600;

    Widget student(Student s) {
      return Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => onOpen(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Text(
                    [
                      s.name,
                      if (s.status.isNotEmpty) s.status,
                      if (!s.unassigned) s.contactName,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            ),
            if (data.recordOpens(s))
              IconButton(
                key: ValueKey('students-check-open-${s.id}'),
                tooltip: data.recordLabel,
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                onPressed: () => openStudentRecord(context, ref, s, data),
                icon: const Icon(Icons.open_in_new),
              ),
          ],
        ),
      );
    }

    final intro = Text(
      issues.isEmpty
          ? 'Nothing looks wrong in the ${data.students.length} '
                'students.'
          : 'What looks like a typo or a repeat in the '
                '${data.students.length} students${data.withFinished ? '' : ' (finished ones are checked when Finished is shown)'}. '
                'Fix them in the record; this list updates within a few '
                'minutes.',
      style: muted,
    );

    return AppDialog(
      title: const TrText('Check the students’ data'),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (issues.isEmpty) intro,
            if (issues.isNotEmpty) ...[
              Flexible(
                child: ListView(
                  key: const ValueKey('students-check-list'),
                  shrinkWrap: true,
                  children: [
                    // Scrolls away with the list: at large text it would
                    // leave it no room.
                    intro,
                    for (final (i, issue) in issues.indexed) ...[
                      if (i == 0 || issues[i - 1].kind != issue.kind)
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 4),
                          child: Text(
                            issue.kind.label,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                      ExpansionTile(
                        key: ValueKey('students-check-$i'),
                        dense: true,
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 6),
                        title: Text(
                          issue.title,
                          style: theme.textTheme.bodyMedium,
                        ),
                        subtitle: Text(
                          '${issue.column} · ${issue.students.length} '
                          '${issue.students.length == 1 ? 'student' : 'students'}',
                          style: muted,
                        ),
                        children: [
                          for (final s in issue.students.take(20)) student(s),
                          if (issue.students.length > 20)
                            Padding(
                              padding: const EdgeInsets.only(left: 12, top: 4),
                              child: Text(
                                'and ${issue.students.length - 20} more',
                                style: muted,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
