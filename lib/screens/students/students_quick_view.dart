import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/students_service.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/panels.dart';
import '../../widgets/updates_dialog.dart';
import '../../widgets/mentions.dart';

/// The Student tracker at a glance, for whoever follows up: who needs a
/// call (no note for a month), the latest updates (dated notes and steps,
/// with View all), the steps
/// reached this week and this month (from the tracker's date columns), and
/// who looks after how many.
///
/// Built from [students], the students the page shows now (its tab,
/// search and filters), so it answers for exactly that group.
class StudentsQuickView extends StatelessWidget {
  const StudentsQuickView({
    super.key,
    required this.data,
    required this.students,
    required this.today,
    required this.phone,
    required this.showContacts,
    required this.onOpen,
    required this.onFollowUps,
    required this.onContact,
    required this.onStatus,
  });

  /// The list, only this status.
  final ValueChanged<String> onStatus;

  final StudentsData data;
  final List<Student> students;
  final DateTime today;
  final bool phone;

  /// Everyone's students: who looks after how many.
  final bool showContacts;
  final ValueChanged<Student> onOpen;

  /// The list, only those with no update in a month.
  final VoidCallback onFollowUps;

  /// The list, only this contact's students (lower-case name).
  final ValueChanged<String> onContact;

  static const shownRows = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final day = DateFormat('d MMM');
    final weekAgo = today.subtract(const Duration(days: 6));
    final monthStart = DateTime(today.year, today.month);

    // Who to call: the longest without a note first (no dated note at all
    // first of everyone).
    final quiet =
        [
          for (final s in students)
            if (data.quiet(s, today)) s,
        ]..sort((a, b) {
          final x = a.noteDate, y = b.noteDate;
          if (x == null && y == null) return a.name.compareTo(b.name);
          if (x == null) return -1;
          if (y == null) return 1;
          return x.compareTo(y);
        });

    // What happened in the last 30 days: dated notes (updates are written
    // in the notes) and the steps' dates, newest first.
    final updates = studentUpdates(
      students,
      data.columns,
      since: today.subtract(const Duration(days: 29)),
      today: today,
    );

    // Steps reached: each date column's dates this week and this month
    // (as day numbers: quick over hundreds of students).
    final steps = <(String, int, int)>[];
    final weekK = dayKey(weekAgo), monthK = dayKey(monthStart);
    final lastK = dayKey(today.add(const Duration(days: 1)));
    for (final col in data.columns) {
      if (!col.isDate) continue;
      var week = 0, month = 0;
      for (final s in students) {
        final k = s.day(col.name);
        if (k == null || k > lastK) continue;
        if (k >= weekK) week++;
        if (k >= monthK) month++;
      }
      if (month > 0 || week > 0) steps.add((col.name, week, month));
    }

    // Who looks after how many still in progress, and how many of theirs
    // need a call.
    final contacts = <String, (String, int, int)>{};
    var unassigned = 0;
    if (showContacts) {
      for (final s in students) {
        if (s.finished || s.stage != StudentStage.active) continue;
        if (s.unassigned) {
          unassigned++;
          continue;
        }
        final k = s.contactName.toLowerCase();
        final (name, n, q) = contacts[k] ?? (s.contactName, 0, 0);
        contacts[k] = (name, n + 1, q + (data.quiet(s, today) ? 1 : 0));
      }
    }
    final byContact = contacts.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));

    Widget person(Student s, String line, {Key? key, Color? lineColor}) =>
        InkWell(
          key: key,
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: () => onOpen(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  line,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: muted?.copyWith(color: lineColor),
                ),
              ],
            ),
          ),
        );

    Widget empty(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: muted),
    );

    final followUp = AppPanel(
      key: const ValueKey('students-quick-follow-up'),
      title: 'Needs a follow-up',
      subtitle: 'No note in Airtable for over $studentFollowUpDays days',
      trailing: '${quiet.length}',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (quiet.isEmpty) empty('Everyone has a recent note.'),
            for (final s in quiet.take(shownRows))
              person(
                s,
                [
                  if (showContacts && !s.unassigned) s.contactName,
                  s.status,
                  s.noteDate == null
                      ? 'No dated note'
                      : 'Last note ${day.format(s.noteDate!)} '
                            '(${today.difference(s.noteDate!).inDays} days)',
                ].where((t) => t.isNotEmpty).join(' · '),
                key: ValueKey('students-quick-quiet-${s.id}'),
                lineColor: Clarity.of(theme).negativeFg,
              ),
            if (quiet.length > shownRows)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('students-quick-quiet-all'),
                  onPressed: onFollowUps,
                  child: Text('Show all ${quiet.length}'),
                ),
              ),
          ],
        ),
      ),
    );

    // One update: who, when, and the note's words or the step reached.
    Widget update(BuildContext context, StudentUpdate u) {
      final step = u.step != null;
      final c = Clarity.of(theme);
      return InkWell(
        key: ValueKey(
          'students-quick-update-${u.student.id}-${u.step ?? 'note'}',
        ),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => onOpen(u.student),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.only(right: 10, top: 1),
                decoration: BoxDecoration(
                  color: (step ? c.positiveFg : c.accent).withValues(
                    alpha: .12,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  step ? Icons.flag_rounded : Icons.notes_rounded,
                  size: 13,
                  color: step ? c.positiveFg : c.accent,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            u.student.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          u.at == today ? 'Today' : day.format(u.at),
                          style: muted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    MentionText(
                      step ? '${u.step} reached' : u.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: muted?.copyWith(
                        color: step ? c.positiveFg : null,
                        fontWeight: step ? FontWeight.w600 : null,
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

    final notes = AppPanel(
      key: const ValueKey('students-quick-updates'),
      title: 'Updates',
      subtitle: 'Dated notes and steps, the last 30 days',
      trailing: '${updates.length}',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (updates.isEmpty)
              empty('No dated notes or steps in the last 30 days.'),
            for (final u in updates.take(shownRows)) update(context, u),
            if (updates.length > shownRows)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('students-quick-updates-all'),
                  onPressed: () => showUpdatesDialog<StudentUpdate>(
                    context,
                    title: 'Updates, the last 30 days',
                    items: updates,
                    row: update,
                    searchText: (u) =>
                        '${u.student.name} ${u.text} ${u.student.status}',
                    filters: [
                      ('Notes', (u) => u.step == null),
                      ('Steps', (u) => u.step != null),
                    ],
                    empty: 'No updates match.',
                  ),
                  child: Text('View all ${updates.length}'),
                ),
              ),
          ],
        ),
      ),
    );

    final stepsPanel = AppPanel(
      key: const ValueKey('students-quick-steps'),
      title: 'Steps reached',
      subtitle: 'From the tracker’s dates',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (steps.isEmpty) empty('No dates this month.'),
            if (steps.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    const Spacer(),
                    SizedBox(
                      width: 84,
                      child: Text(
                        'This week',
                        textAlign: TextAlign.right,
                        style: muted,
                      ),
                    ),
                    SizedBox(
                      width: 84,
                      child: Text(
                        'This month',
                        textAlign: TextAlign.right,
                        style: muted,
                      ),
                    ),
                  ],
                ),
              ),
            for (final (name, week, month) in steps)
              Padding(
                key: ValueKey('students-quick-step-$name'),
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    SizedBox(
                      width: 84,
                      child: Text(
                        '$week',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 84,
                      child: Text(
                        '$month',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    final contactsPanel = !showContacts
        ? null
        : AppPanel(
            key: const ValueKey('students-quick-contacts'),
            title: 'Who looks after them',
            subtitle: 'Students in progress, and how many need a call',
            child: _Inset(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (byContact.isEmpty) empty('Nobody in progress.'),
                  for (final e in byContact.take(10))
                    InkWell(
                      key: ValueKey('students-quick-contact-${e.key}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => onContact(e.key),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 7,
                          horizontal: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                e.value.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                            if (e.value.$3 > 0)
                              Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: Text(
                                  '${e.value.$3} to call',
                                  style: muted?.copyWith(
                                    color: Clarity.of(theme).negativeFg,
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: 90,
                              child: ChartTip(
                                message:
                                    '${e.value.$1}: ${e.value.$2} in progress, '
                                    '${e.value.$3} to call',
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(Dt.rPill),
                                  child: SizedBox(
                                    height: 8,
                                    child: Row(
                                      children: [
                                        if (e.value.$2 > e.value.$3)
                                          Expanded(
                                            flex: e.value.$2 - e.value.$3,
                                            child: ColoredBox(
                                              color: Clarity.of(theme).accent,
                                            ),
                                          ),
                                        if (e.value.$3 > 0)
                                          Expanded(
                                            flex: e.value.$3,
                                            child: ColoredBox(
                                              color: Clarity.of(theme)
                                                  .negativeFg,
                                            ),
                                          ),
                                        if (byContact.first.value.$2 >
                                            e.value.$2)
                                          Expanded(
                                            flex:
                                                byContact.first.value.$2 -
                                                e.value.$2,
                                            child: ColoredBox(
                                              color: Clarity.of(theme).track,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 32,
                              child: Text(
                                '${e.value.$2}',
                                textAlign: TextAlign.right,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (unassigned > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 4),
                      child: Text(
                        '$unassigned in progress without a contact',
                        key: const ValueKey('students-quick-unassigned'),
                        style: muted?.copyWith(
                          color: Clarity.of(theme).negativeFg,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );

    // ---- Charts ----
    final c = Clarity.of(theme);
    final statusColors = data.columnByName[Student.statusColumn]?.choices;
    Color stageColor(StudentStage g) => switch (g) {
      StudentStage.active => c.accent,
      StudentStage.hold => c.warningFg,
      StudentStage.granted => c.positiveFg,
      StudentStage.closed => c.negativeFg,
    };
    final byStage = {for (final g in StudentStage.values) g: 0};
    final byStatus = <String, int>{};
    for (final s in students) {
      byStage[s.stage] = byStage[s.stage]! + 1;
      final k = s.status.isEmpty ? 'No status' : s.status;
      byStatus[k] = (byStatus[k] ?? 0) + 1;
    }
    final statuses = byStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topStatus = statuses.isEmpty ? 1 : statuses.first.value;
    final label = theme.textTheme.bodySmall;
    final whereChart = AppPanel(
      key: const ValueKey('students-quick-where'),
      title: 'Where they are',
      trailing: '${students.length}',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 6),
            // The four stages as one bar.
            ClipRRect(
              borderRadius: BorderRadius.circular(Dt.rPill),
              child: SizedBox(
                height: 14,
                child: Row(
                  children: [
                    for (final g in StudentStage.values)
                      if (byStage[g]! > 0)
                        Expanded(
                          flex: byStage[g]!,
                          child: ChartTip(
                            message: '${g.label}: ${byStage[g]}',
                            child: ColoredBox(
                              key: ValueKey('students-quick-stage-${g.name}'),
                              color: stageColor(g),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                for (final g in StudentStage.values)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: stageColor(g),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text('${g.label} ${byStage[g]}', style: label),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 14),
            // Each status, longest bar first; tap for the list.
            for (final e in statuses.take(8))
              ChartTip(
                message: '${e.key}: ${e.value}',
                child: InkWell(
                  key: ValueKey('students-quick-status-${e.key}'),
                  borderRadius: BorderRadius.circular(Dt.rSm),
                  onTap: e.key == 'No status' ? null : () => onStatus(e.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: phone ? 110 : 150,
                          child: Text(
                            e.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) => Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                height: 8,
                                width: box.maxWidth * e.value / topStatus,
                                decoration: BoxDecoration(
                                  color: AirtableTags.namedBar(
                                    statusColors?[e.key],
                                    e.key,
                                  ),
                                  borderRadius: BorderRadius.circular(Dt.rPill),
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 36,
                          child: Text(
                            '${e.value}',
                            textAlign: TextAlign.right,
                            style: Dt.tab(theme.textTheme.labelMedium!),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (statuses.length > 8)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'and ${statuses.length - 8} other statuses',
                  style: muted,
                ),
              ),
          ],
        ),
      ),
    );

    // Steps reached each month, the last six, one colour per step.
    final months = [
      for (var i = 5; i >= 0; i--) DateTime(today.year, today.month - i),
    ];
    final dateColumns = [
      for (final col in data.columns)
        if (col.isDate) col.name,
    ];
    // One pass over the students' dates, not one per month and column.
    final perMonth = [
      for (final _ in months) {for (final name in dateColumns) name: 0},
    ];
    for (final s in students) {
      for (final name in dateColumns) {
        final k = s.day(name);
        if (k == null) continue;
        final i =
            (k ~/ 10000 - months.first.year) * 12 +
            k ~/ 100 % 100 -
            months.first.month;
        if (i < 0 || i >= months.length) continue;
        perMonth[i][name] = perMonth[i][name]! + 1;
      }
    }
    final usedColumns = [
      for (final name in dateColumns)
        if (perMonth.any((m) => m[name]! > 0)) name,
    ];
    int monthTotal(int i) =>
        usedColumns.fold(0, (n, name) => n + perMonth[i][name]!);
    final topMonth = [for (var i = 0; i < months.length; i++) monthTotal(i)]
        .fold(1, (a, b) => b > a ? b : a);
    final stepsChart = AppPanel(
      key: const ValueKey('students-quick-months'),
      title: 'Steps by month',
      subtitle: 'Dates in the tracker, the last 6 months',
      child: _Inset(
        child: usedColumns.isEmpty
            ? empty('No dates in the last 6 months.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 120 + MediaQuery.textScalerOf(context).scale(48),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < months.length; i++)
                          Expanded(
                            child: ChartTip(
                              message: [
                                '${DateFormat('MMMM y').format(months[i])}: '
                                    '${monthTotal(i)}',
                                for (final name in usedColumns)
                                  if (perMonth[i][name]! > 0)
                                    '$name: ${perMonth[i][name]}',
                              ].join('\n'),
                              child: Column(
                                key: ValueKey('students-quick-month-$i'),
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Text(
                                    '${monthTotal(i)}',
                                    style: Dt.tab(theme.textTheme.labelMedium!),
                                  ),
                                  const SizedBox(height: 3),
                                  Container(
                                    height: 100 * monthTotal(i) / topMonth + 2,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    decoration: BoxDecoration(
                                      color: c.track,
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(3),
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        for (final name in usedColumns.reversed)
                                          if (perMonth[i][name]! > 0)
                                            Expanded(
                                              flex: perMonth[i][name]!,
                                              child: ColoredBox(
                                                color: AirtableTags.assigneeBar(
                                                  name,
                                                ),
                                                child: const SizedBox.expand(),
                                              ),
                                            ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    DateFormat('MMM').format(months[i]),
                                    style: label,
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      for (final name in usedColumns)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: AirtableTags.assigneeBar(name),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(name, style: label),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );

    // Follow-up activity: students whose newest note falls in each of the
    // last 8 weeks (Monday to Sunday).
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));
    final weeks = [
      for (var i = 7; i >= 0; i--) thisMonday.subtract(Duration(days: 7 * i)),
    ];
    final perWeek = [
      for (final w in weeks)
        students.where((s) {
          final d = s.noteDate;
          return d != null &&
              !d.isBefore(w) &&
              d.isBefore(w.add(const Duration(days: 7)));
        }).length,
    ];
    final topWeek = perWeek.fold(1, (a, b) => b > a ? b : a);
    final notesChart = AppPanel(
      key: const ValueKey('students-quick-weeks'),
      title: 'Notes by week',
      subtitle: 'Students whose latest note is from that week',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            SizedBox(
              height: 90 + MediaQuery.textScalerOf(context).scale(48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < weeks.length; i++)
                    Expanded(
                      child: ChartTip(
                        message:
                            'Week of ${day.format(weeks[i])}: '
                            '${perWeek[i]} student${perWeek[i] == 1 ? '' : 's'}',
                        child: Column(
                          key: ValueKey('students-quick-week-$i'),
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              '${perWeek[i]}',
                              style: Dt.tab(theme.textTheme.labelMedium!),
                            ),
                            const SizedBox(height: 3),
                            Container(
                              height: 70 * perWeek[i] / topWeek + 2,
                              margin: const EdgeInsets.symmetric(horizontal: 5),
                              decoration: BoxDecoration(
                                color: i == weeks.length - 1
                                    ? c.accent
                                    : c.accent.withValues(alpha: .45),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(day.format(weeks[i]), style: label),
                            ),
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
    );

    final left = [notes, followUp, stepsPanel];
    final right = [whereChart, stepsChart, notesChart, ?contactsPanel];
    const gap = SizedBox(height: Dt.gap, width: Dt.gap);
    return LayoutBuilder(
      key: const ValueKey('students-quick'),
      builder: (context, box) {
        Widget col(List<Widget> panels) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, p) in panels.indexed) ...[if (i > 0) gap, p],
          ],
        );
        if (phone || box.maxWidth < 860) return col([...left, ...right]);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: col(left)),
            gap,
            Expanded(child: col(right)),
          ],
        );
      },
    );
  }
}

/// A panel's content, inset from its edges as the page's other panels.
class _Inset extends StatelessWidget {
  const _Inset({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 14), child: child);
}
