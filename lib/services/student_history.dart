import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/cloud_sync.dart';
import 'students_service.dart';

/// How many students were at each stage on one day, as recorded by the
/// server each time it reads Student tracker from Airtable. Airtable keeps
/// only the current status, so the history starts when recording began.
class StudentStageDay {
  const StudentStageDay(this.day, this.counts);

  final DateTime day;
  final Map<StudentStage, int> counts;

  int get total => counts.values.fold(0, (t, n) => t + n);

  factory StudentStageDay.fromJson(Map<String, Object?> j) =>
      StudentStageDay(DateTime.parse('${j['day']}'), {
        StudentStage.active: (j['active'] as num?)?.toInt() ?? 0,
        StudentStage.hold: (j['hold'] as num?)?.toInt() ?? 0,
        StudentStage.granted: (j['granted'] as num?)?.toInt() ?? 0,
        StudentStage.closed: (j['closed'] as num?)?.toInt() ?? 0,
      });
}

/// The recorded days, oldest first (about the last 13 months).
final studentStageHistoryProvider =
    FutureProvider.autoDispose<List<StudentStageDay>>((ref) async {
      final rows = await ref.read(cloudSyncProvider.notifier).callAsUser(
        'students_stage_history',
        {'p_days': 400},
      );
      return [
        for (final r in (rows as List? ?? const []))
          StudentStageDay.fromJson((r as Map).cast<String, Object?>()),
      ];
    });

/// One point per recorded day for a short history; for a longer one, the
/// last recorded day of each week (Monday-based), so the chart stays
/// readable.
List<StudentStageDay> stageHistoryPoints(List<StudentStageDay> days) {
  if (days.length <= 45) return days;
  final byWeek = <DateTime, StudentStageDay>{};
  for (final d in days) {
    final monday = DateTime(
      d.day.year,
      d.day.month,
      d.day.day - (d.day.weekday - 1),
    );
    byWeek[monday] = d; // oldest first: the last one wins
  }
  return byWeek.values.toList();
}
