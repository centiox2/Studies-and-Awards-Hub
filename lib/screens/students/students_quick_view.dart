import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/students_service.dart';
import '../../widgets/panels.dart';

/// The Student tracker at a glance, for whoever follows up: who needs a
/// call (no note for a month), what the team noted this week, the steps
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
  });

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

    // Noted this week, newest first.
    final noted = [
      for (final s in students)
        if (s.noteDate != null &&
            !s.noteDate!.isBefore(weekAgo) &&
            !s.noteDate!.isAfter(today))
          s,
    ]..sort((a, b) => b.noteDate!.compareTo(a.noteDate!));

    // Steps reached: each date column's dates this week and this month.
    final steps = <(String, int, int)>[];
    for (final col in data.columns) {
      if (!col.isDate) continue;
      var week = 0, month = 0;
      for (final s in students) {
        final d = s.date(col.name);
        if (d == null || d.isAfter(today.add(const Duration(days: 1)))) {
          continue;
        }
        final dd = DateTime(d.year, d.month, d.day);
        if (!dd.isBefore(weekAgo)) week++;
        if (!dd.isBefore(monthStart)) month++;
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

    final notes = AppPanel(
      key: const ValueKey('students-quick-notes'),
      title: 'Notes this week',
      trailing: '${noted.length}',
      child: _Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (noted.isEmpty) empty('No notes dated in the last 7 days.'),
            for (final s in noted.take(shownRows))
              person(
                s,
                s.latestNote,
                key: ValueKey('students-quick-note-${s.id}'),
              ),
            if (noted.length > shownRows)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  'and ${noted.length - shownRows} more: sort the list by '
                  'latest note to see them all.',
                  style: muted,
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
                            Text(
                              '${e.value.$2}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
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

    final left = [followUp, notes];
    final right = [stepsPanel, ?contactsPanel];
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
      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 14), child: child);
}
