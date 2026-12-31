import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart' show nairobiToday;
import '../../services/leave_service.dart';

/// The leave [userId] has while a task would be theirs: from today to the
/// day it's due ([until]; the next seven days when it has none). Null: none,
/// or it isn't known.
LeaveRequest? awayWhile(WidgetRef ref, int? userId, {DateTime? until}) {
  if (userId == null) return null;
  final team = ref.watch(teamAwayProvider).value;
  if (team == null || team.isEmpty) return null;
  final today = nairobiToday();
  final to = until == null
      ? DateTime(today.year, today.month, today.day + 7)
      : until.isBefore(today)
      ? today
      : until;
  return firstAway(team, userId, today, to);
}

/// Under a name while picking who gets a task: "Away 12 – 16 Jan". Nothing
/// when they're in.
class AwayLine extends ConsumerWidget {
  const AwayLine(this.userId, {super.key, this.until});

  final int? userId;
  final DateTime? until;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final away = awayWhile(ref, userId, until: until);
    if (away == null) return const SizedBox.shrink();
    return Text(
      awayText(away, nairobiToday()),
      key: ValueKey('away-line-$userId'),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: context.clarity.warningFg,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// Under those picked for a task: who of [people] (id to name) is on leave
/// before it's due. Nothing when all of them are in.
class AwayNote extends ConsumerWidget {
  const AwayNote(this.people, {super.key, this.until});

  final Map<int, String> people;
  final DateTime? until;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final today = nairobiToday();
    final lines = [
      for (final MapEntry(key: id, value: name) in people.entries)
        if (awayWhile(ref, id, until: until) case final r?)
          '$name · ${awayText(r, today)}',
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        key: const ValueKey('away-note'),
        padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
        decoration: BoxDecoration(
          color: c.warningBg,
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.luggage_outlined, size: 18, color: c.warningFg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                lines.join('\n'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: c.warningFg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
