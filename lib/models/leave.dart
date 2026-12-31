/// Leave: asking for days away, approving them, and the days a year each
/// person has. Kept online (the server checks who may see and decide);
/// these are the shapes the app reads them in.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'holidays.dart';

/// The kinds of leave.
enum LeaveType {
  annual('annual', 'Annual', Icons.wb_sunny_outlined),
  sick('sick', 'Sick', Icons.healing_outlined),
  other('other', 'Other', Icons.event_note_outlined);

  const LeaveType(this.code, this.label, this.icon);
  final String code;
  final String label;
  final IconData icon;

  /// "Annual leave".
  String get name => '$label leave';

  static LeaveType? of(String? code) =>
      values.where((t) => t.code == code).firstOrNull;
}

/// Where a request stands.
enum LeaveStatus {
  pending('pending', 'Waiting'),
  approved('approved', 'Approved'),
  declined('declined', 'Declined'),
  cancelled('cancelled', 'Cancelled');

  const LeaveStatus(this.code, this.label);
  final String code;
  final String label;

  static LeaveStatus of(String? code) =>
      values.where((s) => s.code == code).firstOrNull ?? pending;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime _parseDay(Object? v) {
  final d = DateTime.parse('$v');
  return DateTime(d.year, d.month, d.day);
}

/// Monday to Friday from [start] to [end] without public holidays, both
/// counted (0 when [end] is before [start]).
int leaveWorkingDays(DateTime start, DateTime end) {
  var d = _day(start);
  final last = _day(end);
  var n = 0;
  while (!d.isAfter(last)) {
    if (HolidayBook.isWorkday(d)) n++;
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return n;
}

/// The working days of [start]–[end] that fall in [year].
int leaveWorkingDaysIn(int year, DateTime start, DateTime end) {
  final from = start.year < year ? DateTime(year) : _day(start);
  final to = end.year > year ? DateTime(year, 12, 31) : _day(end);
  return leaveWorkingDays(from, to);
}

/// "Mon 12 Jan", "12 – 16 Jan", "29 Dec – 2 Jan 2027".
String leaveDates(DateTime start, DateTime end, {DateTime? today}) {
  final now = today ?? DateTime.now();
  final s = _day(start), e = _day(end);
  String yearOf(DateTime d) => d.year == now.year ? '' : ' ${d.year}';
  if (s == e) return '${DateFormat('EEE d MMM').format(s)}${yearOf(s)}';
  if (s.year == e.year && s.month == e.month) {
    return '${s.day} – ${DateFormat('d MMM').format(e)}${yearOf(e)}';
  }
  if (s.year == e.year) {
    return '${DateFormat('d MMM').format(s)} – '
        '${DateFormat('d MMM').format(e)}${yearOf(e)}';
  }
  return '${DateFormat('d MMM y').format(s)} – ${DateFormat('d MMM y').format(e)}';
}

/// "Away 12 – 16 Jan", "Away until Fri 16 Jan", "Away today",
/// "Away Mon 12 Jan, morning".
String awayText(LeaveRequest r, DateTime today) {
  final half = r.half == null ? '' : ', ${r.half!.label.toLowerCase()}';
  if (r.covers(today)) {
    return r.end == _day(today)
        ? 'Away today$half'
        : 'Away until ${leaveDates(r.end, r.end, today: today)}';
  }
  return 'Away ${leaveDates(r.start, r.end, today: today)}$half';
}

/// The first of [userId]'s leave in [team] that touches [from] to [to].
LeaveRequest? firstAway(
  Iterable<LeaveRequest> team,
  int userId,
  DateTime from,
  DateTime to,
) => ([
  for (final r in team)
    if (r.userId == userId && r.overlaps(from, to)) r,
]..sort((a, b) => a.start.compareTo(b.start))).firstOrNull;

/// 3, 1.5 (never 3.0).
String _count(num n) => n == n.roundToDouble() ? '${n.round()}' : '$n';

/// "1 working day", "5 working days", "Half a day".
String workingDaysText(num n) =>
    n == .5 ? 'Half a day' : '${_count(n)} working day${n == 1 ? '' : 's'}';

/// "1 day", "3 days", "2.5 days".
String daysText(num n) => '${_count(n)} day${n == 1 || n == -1 ? '' : 's'}';

/// The part of a day leave is for.
enum HalfDay {
  morning('am', 'Morning'),
  afternoon('pm', 'Afternoon');

  const HalfDay(this.code, this.label);
  final String code;
  final String label;

  static HalfDay? of(Object? code) =>
      values.where((h) => h.code == code).firstOrNull;
}

/// "Annual: 16 days left, 11 days after", or "…, 2 days over".
String leaveAfterText(LeaveType type, num left, num after) =>
    '${type.label}: ${daysText(left)} left, '
    '${after < 0 ? '${daysText(-after)} over' : '${daysText(after)} after'}';

/// A request for leave, or (on the team calendar) approved leave. Others'
/// type and note come only to their approver and admins.
class LeaveRequest {
  const LeaveRequest({
    required this.id,
    required this.userId,
    required this.name,
    required this.start,
    required this.end,
    this.staffId,
    this.type,
    this.half,
    this.days,
    this.note = '',
    this.status = LeaveStatus.approved,
    this.decidedBy = '',
    this.decidedAt,
    this.decisionNote = '',
    this.createdAt,
    this.left,
  });

  final int id;
  final int userId;
  final String name;

  /// Their Weekly tracker row, when their account is linked to one.
  final int? staffId;

  /// Null when this person may not see it.
  final LeaveType? type;
  final DateTime start;
  final DateTime end;

  /// Only the morning, or the afternoon, of its one day.
  final HalfDay? half;
  final num? days;
  final String note;
  final LeaveStatus status;
  final String decidedBy;
  final DateTime? decidedAt;
  final String decisionNote;
  final DateTime? createdAt;

  /// For an approver: the days of this type the person has left this year
  /// before this request.
  final num? left;

  /// Its working days (Monday to Friday, without holidays); a half for a
  /// morning or an afternoon.
  num get workingDays =>
      days ?? leaveWorkingDays(start, end) * (half == null ? 1 : .5);

  /// Those of them in [year].
  num workingDaysIn(int year) =>
      leaveWorkingDaysIn(year, start, end) * (half == null ? 1 : .5);

  bool covers(DateTime day) {
    final d = _day(day);
    return !d.isBefore(start) && !d.isAfter(end);
  }

  bool overlaps(DateTime from, DateTime to) =>
      !start.isAfter(_day(to)) && !end.isBefore(_day(from));

  /// Its owner may cancel it: while waiting, or approved and not begun.
  bool canCancel(DateTime today) =>
      status == LeaveStatus.pending ||
      (status == LeaveStatus.approved && start.isAfter(_day(today)));

  factory LeaveRequest.fromJson(Map<String, Object?> j) => LeaveRequest(
    id: (j['id'] as num).toInt(),
    userId: (j['user_id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    staffId: (j['staff_id'] as num?)?.toInt(),
    type: LeaveType.of(j['type'] as String?),
    start: _parseDay(j['start_date']),
    end: _parseDay(j['end_date']),
    half: HalfDay.of(j['half']),
    days: j['days'] as num?,
    note: '${j['note'] ?? ''}',
    status: j.containsKey('status')
        ? LeaveStatus.of(j['status'] as String?)
        : LeaveStatus.approved,
    decidedBy: '${j['decided_by_name'] ?? ''}',
    decidedAt: DateTime.tryParse('${j['decided_at'] ?? ''}')?.toLocal(),
    decisionNote: '${j['decision_note'] ?? ''}',
    createdAt: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal(),
    left: j['left'] as num?,
  );
}

/// One type's days for a year.
class LeaveBalance {
  const LeaveBalance({
    required this.type,
    required this.allowance,
    required this.used,
    this.pending = 0,
  });

  final LeaveType type;
  final int allowance;

  /// Working days of approved leave this year.
  final num used;

  /// Working days still waiting for approval.
  final num pending;

  num get left => allowance - used;

  /// What's left once [days] more are taken.
  num leftAfter(num days) => left - days;

  factory LeaveBalance.fromJson(Map<String, Object?> j) => LeaveBalance(
    type: LeaveType.of(j['type'] as String?) ?? LeaveType.other,
    allowance: (j['allowance'] as num? ?? 0).toInt(),
    used: j['used'] as num? ?? 0,
    pending: j['pending'] as num? ?? 0,
  );
}

/// Someone's balances for a year.
class LeaveBalances {
  const LeaveBalances({
    required this.userId,
    required this.name,
    required this.year,
    required this.types,
  });

  final int userId;
  final String name;
  final int year;
  final List<LeaveBalance> types;

  LeaveBalance? of(LeaveType t) => types.where((b) => b.type == t).firstOrNull;

  factory LeaveBalances.fromJson(Map<String, Object?> j) => LeaveBalances(
    userId: (j['user_id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    year: (j['year'] as num).toInt(),
    types: [
      for (final t in (j['types'] as List? ?? const []))
        if (t is Map) LeaveBalance.fromJson(t.cast<String, Object?>()),
    ],
  );
}

/// What the Leave page shows: one's own requests, those waiting for one's
/// decision, and the team's approved leave.
class LeaveOverview {
  const LeaveOverview({
    required this.meId,
    required this.today,
    this.admin = false,
    this.approver = false,
    this.mine = const [],
    this.toApprove = const [],
    this.team = const [],
  });

  final int meId;
  final bool admin;

  /// Anyone's leave could come to them (a head, or an admin).
  final bool approver;
  final DateTime today;
  final List<LeaveRequest> mine;
  final List<LeaveRequest> toApprove;
  final List<LeaveRequest> team;

  /// Who is away on [day], by name.
  List<LeaveRequest> awayOn(DateTime day) {
    final out = [
      for (final r in team)
        if (r.covers(day)) r,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  factory LeaveOverview.fromJson(Map<String, Object?> j) {
    final me = (j['me'] as Map? ?? const {}).cast<String, Object?>();
    List<LeaveRequest> list(Object? v) => [
      for (final r in (v as List? ?? const []))
        if (r is Map) LeaveRequest.fromJson(r.cast<String, Object?>()),
    ];
    return LeaveOverview(
      meId: (me['id'] as num? ?? 0).toInt(),
      admin: me['admin'] == true,
      approver: me['approver'] == true,
      today: j['today'] == null ? _day(DateTime.now()) : _parseDay(j['today']),
      mine: list(j['mine']),
      toApprove: list(j['to_approve']),
      team: list(j['team']),
    );
  }
}

/// One person's own days a year (null: the default).
class PersonAllowance {
  const PersonAllowance({
    required this.userId,
    required this.name,
    this.days = const {},
  });

  final int userId;
  final String name;
  final Map<LeaveType, int?> days;

  factory PersonAllowance.fromJson(Map<String, Object?> j) => PersonAllowance(
    userId: (j['user_id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    days: {for (final t in LeaveType.values) t: (j[t.code] as num?)?.toInt()},
  );
}

/// The days a year each type gives (the defaults) and each person's own.
class LeaveAllowances {
  const LeaveAllowances({required this.defaults, this.people = const []});

  final Map<LeaveType, int> defaults;
  final List<PersonAllowance> people;

  factory LeaveAllowances.fromJson(Map<String, Object?> j) {
    final d = (j['defaults'] as Map? ?? const {}).cast<String, Object?>();
    return LeaveAllowances(
      defaults: {
        for (final t in LeaveType.values) t: (d[t.code] as num? ?? 0).toInt(),
      },
      people: [
        for (final p in (j['people'] as List? ?? const []))
          if (p is Map) PersonAllowance.fromJson(p.cast<String, Object?>()),
      ],
    );
  }
}
