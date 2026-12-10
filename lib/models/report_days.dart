import 'daily_report.dart';

/// How a person's report went on a working day.
enum DayState {
  /// Sent by the deadline.
  sent('sent', 'On time'),

  /// Sent after the deadline.
  late('late', 'Late'),

  /// Nothing sent, and the day is over.
  missed('missed', 'Missed'),

  /// A day off.
  off('off', 'Day off'),

  /// Today, nothing sent yet.
  notYet('not_yet', 'Not yet'),

  /// Nothing was due that day and nothing was sent: nothing to miss.
  none('none', 'No task');

  const DayState(this.code, this.label);
  final String code;
  final String label;

  bool get reported => this == sent || this == late;

  /// A day a report was expected: not a day off, and something was due
  /// (or sent).
  bool get expected => this != off && this != none;

  static DayState of(String? code) =>
      values.where((v) => v.code == code).firstOrNull ?? missed;
}

class TeamReportDay {
  const TeamReportDay(this.day, this.state, [this.at]);
  final DateTime day;
  final DayState state;

  /// When it was sent (this device's time).
  final DateTime? at;
}

class PersonDays {
  const PersonDays({
    required this.id,
    required this.name,
    required this.departmentId,
    required this.departmentName,
    required this.days,
  });

  final int id;
  final String name;
  final int? departmentId;
  final String departmentName;
  final List<TeamReportDay> days;

  TeamReportDay? on(DateTime day) =>
      days.where((d) => d.day == day).firstOrNull;

  /// Working days a report was expected (not off, something due), up to
  /// [today].
  int get expected => days.where((d) => d.state.expected).length;
  int get reported => days.where((d) => d.state.reported).length;
}

/// Who reported each working day in a range, and the reviews in it.
class ReportDays {
  const ReportDays({
    required this.today,
    required this.deadlineMinute,
    required this.people,
    this.approved = 0,
    this.returned = 0,
  });

  final DateTime today;
  final int deadlineMinute;
  final List<PersonDays> people;
  final int approved;
  final int returned;

  static DateTime? _day(Object? v) {
    final d = DateTime.tryParse('${v ?? ''}');
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }

  factory ReportDays.fromJson(Map<String, Object?> j) => ReportDays(
    today: _day(j['today']) ?? DateTime.now(),
    deadlineMinute:
        ActivityReport.parseDueTime(j['deadline'] as String?) ??
        ReportsMeta.defaultDeadline,
    approved: (j['approved'] as num?)?.toInt() ?? 0,
    returned: (j['returned'] as num?)?.toInt() ?? 0,
    people: [
      for (final p in (j['people'] as List? ?? const []))
        if (p is Map)
          PersonDays(
            id: (p['id'] as num).toInt(),
            name: p['name'] as String? ?? '',
            departmentId: (p['department_id'] as num?)?.toInt(),
            departmentName: p['department_name'] as String? ?? '',
            days: [
              for (final d in (p['days'] as List? ?? const []))
                if (d is Map && _day(d['day']) != null)
                  TeamReportDay(
                    _day(d['day'])!,
                    DayState.of(d['state'] as String?),
                    DateTime.tryParse('${d['at'] ?? ''}')?.toLocal(),
                  ),
            ],
          ),
    ],
  );

  /// Everyone's states on [day].
  Iterable<DayState> statesOn(DateTime day) => [
    for (final p in people)
      if (p.on(day) case final d?) d.state,
  ];

  /// "16 of 17": who reported on [day] out of those expected.
  ({int reported, int expected}) countOn(DateTime day) {
    final s = statesOn(day).where((x) => x.expected).toList();
    return (reported: s.where((x) => x.reported).length, expected: s.length);
  }

  int get sent => people.fold(
    0,
    (n, p) => n + p.days.where((d) => d.state.reported).length,
  );
  int get onTime => people.fold(
    0,
    (n, p) => n + p.days.where((d) => d.state == DayState.sent).length,
  );
  int get missed => people.fold(
    0,
    (n, p) => n + p.days.where((d) => d.state == DayState.missed).length,
  );

  /// Share sent by the deadline, of those sent; null when none were.
  double? get onTimeShare => sent == 0 ? null : onTime / sent;
}
