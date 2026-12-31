import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/daily_report.dart';
import '../models/leave.dart';
import '../state/app_state.dart'
    show accountsEnabledProvider, currentUserProvider;
import '../state/cloud_sync.dart';
import 'account_services.dart' show describeAccountError;
import 'cloud/cloud_api.dart';
import 'daily_reports_service.dart' show reportBadgeProvider;
import 'error_reporter.dart';

export '../models/leave.dart';

/// Leave, read and changed online as the signed-in person. The online
/// database checks who may see and decide what.
class LeaveService {
  LeaveService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  static Map<String, Object?> _map(Object? j) =>
      (j as Map? ?? const {}).cast<String, Object?>();

  /// One's own requests, those waiting for one's decision, and the team's
  /// approved leave from [from] to [to] (at most about 13 months apart).
  Future<LeaveOverview> list({
    required DateTime from,
    required DateTime to,
  }) async => LeaveOverview.fromJson(
    _map(
      await _call('leave_list', {'p_from': isoDay(from), 'p_to': isoDay(to)}),
    ),
  );

  /// Asks for leave; the request back.
  Future<LeaveRequest> request({
    required LeaveType type,
    required DateTime start,
    required DateTime end,
    HalfDay? half,
    String note = '',
  }) async => LeaveRequest.fromJson(
    _map(
      await _call('leave_request', {
        'p_type': type.code,
        'p_start': isoDay(start),
        'p_end': isoDay(end),
        'p_note': note.trim(),
        if (half != null) 'p_half': half.code,
      }),
    ),
  );

  /// Cancels one's own leave (waiting, or approved and not begun).
  Future<LeaveRequest> cancel(int id) async =>
      LeaveRequest.fromJson(_map(await _call('leave_cancel', {'p_id': id})));

  /// Approves or declines a waiting request.
  Future<LeaveRequest> decide(
    int id, {
    required bool approve,
    String note = '',
  }) async => LeaveRequest.fromJson(
    _map(
      await _call('leave_decide', {
        'p_id': id,
        'p_approve': approve,
        'p_note': note.trim(),
      }),
    ),
  );

  /// Someone's balances for [year] (one's own, this year, by default).
  Future<LeaveBalances> balances({int? userId, int? year}) async =>
      LeaveBalances.fromJson(
        _map(await _call('leave_balances', {'p_user': userId, 'p_year': year})),
      );

  /// The defaults and everyone's own numbers (admins).
  Future<LeaveAllowances> allowances() async =>
      LeaveAllowances.fromJson(_map(await _call('leave_allowances')));

  /// Saves the defaults and the people given: a number is their own, null
  /// goes back to the default. Admins.
  Future<LeaveAllowances> saveAllowances({
    Map<LeaveType, int> defaults = const {},
    Map<int, Map<LeaveType, int?>> people = const {},
  }) async => LeaveAllowances.fromJson(
    _map(
      await _call('leave_allowances_save', {
        'p_defaults': {for (final e in defaults.entries) e.key.code: e.value},
        'p_people': [
          for (final p in people.entries)
            {
              'user_id': p.key,
              for (final e in p.value.entries) e.key.code: e.value,
            },
        ],
      }),
    ),
  );

  /// The public holidays from [from] to [to]: "yyyy-mm-dd" to the name.
  Future<Map<String, String>> holidays(DateTime from, DateTime to) async {
    final list = await _call('holidays', {
      'p_from': isoDay(from),
      'p_to': isoDay(to),
    });
    return {
      for (final h in list as List? ?? const [])
        if (h is Map) '${h['day']}': '${h['name']}',
    };
  }

  /// Adds a holiday, or renames the one on [day] (admins).
  Future<void> saveHoliday(DateTime day, String name) =>
      _call('holiday_save', {'p_day': isoDay(day), 'p_name': name.trim()});

  /// Makes [day] an ordinary working day again (admins).
  Future<void> removeHoliday(DateTime day) =>
      _call('holiday_remove', {'p_day': isoDay(day)});

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

final leaveServiceProvider = Provider<LeaveService>(
  (ref) =>
      LeaveService(ref.read(cloudSyncProvider.notifier).callAsUserWhenReady),
);

/// Whether leave can be used here: a personal account, signed in.
final leaveAvailableProvider = Provider<bool>(
  (ref) =>
      ref.watch(accountsEnabledProvider) &&
      ref.watch(currentUserProvider.select((u) => u?.id)) != null,
);

/// Bumped after leave is asked for, cancelled or decided, so what shows it
/// (the Weekly tracker, the Overview) reads it again.
final leaveVersionProvider = NotifierProvider<LeaveVersion, int>(
  LeaveVersion.new,
);

class LeaveVersion extends Notifier<int> {
  ReportBadge? _heard;

  @override
  int build() {
    // Someone asked for leave or answered a request: it came with a
    // notification, so what shows leave reads it again.
    ref.listen(reportBadgeProvider, (_, now) {
      final before = _heard;
      if (now == null) return;
      _heard = now;
      if (before != null && now.newSince(before) && now.workSince(before)) {
        bump();
      }
    }, fireImmediately: true);
    return stateOrNull ?? 0;
  }

  void bump() => state++;
}

/// The team's approved leave in the week starting [monday] (Monday to
/// Sunday), for the Weekly tracker. Empty without a personal account, or
/// when it can't be read (the tracker works without it).
final weekLeaveProvider = FutureProvider.autoDispose
    .family<List<LeaveRequest>, DateTime>((ref, monday) async {
      ref.watch(leaveVersionProvider);
      if (!ref.watch(leaveAvailableProvider)) return const [];
      final sunday = DateTime(monday.year, monday.month, monday.day + 6);
      try {
        final o = await ref
            .read(leaveServiceProvider)
            .list(from: monday, to: sunday);
        return o.team;
      } catch (e) {
        ErrorReporter.shown('leave', e);
        return const [];
      }
    });

/// The Overview's "Who's away": today and the next four weeks. Null
/// without a personal account, or when it can't be read.
final upcomingLeaveProvider = FutureProvider.autoDispose<LeaveOverview?>((
  ref,
) async {
  ref.watch(leaveVersionProvider);
  if (!ref.watch(leaveAvailableProvider)) return null;
  final today = nairobiToday();
  try {
    return await ref
        .read(leaveServiceProvider)
        .list(
          from: today,
          to: DateTime(today.year, today.month, today.day + 28),
        );
  } catch (e) {
    ErrorReporter.shown('leave', e);
    return null;
  }
});

/// The team's approved leave from today for four months, for whoever gives
/// out work or answers a request: read once they start to, and again after
/// leave changes. Empty when it can't be read (work can still be given).
final teamAwayProvider = FutureProvider.autoDispose<List<LeaveRequest>>((
  ref,
) async {
  ref.watch(leaveVersionProvider);
  if (!ref.watch(leaveAvailableProvider)) return const [];
  final today = nairobiToday();
  try {
    final all = await ref
        .read(leaveServiceProvider)
        .list(
          from: today,
          to: DateTime(today.year, today.month, today.day + 120),
        );
    return all.team;
  } catch (e) {
    ErrorReporter.shown('leave', e);
    return const [];
  }
});

/// Tracker staff ids on approved leave all day, by day ("yyyy-mm-dd"), from
/// [team] entries for the days given.
Map<String, Set<int>> leaveStaffByDay(
  Iterable<LeaveRequest> team,
  Iterable<DateTime> days,
) => {
  for (final d in days)
    LeaveService.isoDay(d): {
      for (final r in team)
        if (r.staffId != null && r.half == null && r.covers(d)) r.staffId!,
    },
};

/// A short, plain message for something that didn't work.
String describeLeaveError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'bad_type' => 'Choose the kind of leave.',
    'bad_dates' => 'Choose the first and last day.',
    'too_long' => 'Ask for up to 60 days at a time.',
    'too_far' => 'Leave can be asked for up to a year ahead.',
    'too_old' => 'That’s too long ago to add. Ask an admin.',
    'no_working_days' => 'Those days are all weekend or holidays.',
    'bad_half' => 'Half a day is for one day only.',
    'bad_name' => 'Give the holiday a name, up to 80 letters.',
    'overlaps' => 'You already have leave on some of those days.',
    'too_many' => 'You have 20 requests waiting. Wait for some answers first.',
    'note_too_long' => 'Keep the note under 500 characters.',
    'cannot_cancel' =>
      'Leave that has begun or been decided can’t be '
          'cancelled here.',
    'already_decided' => 'Someone has already answered that request.',
    'cancelled' => 'They cancelled that request meanwhile.',
    'not_found' => 'That request was removed meanwhile.',
    'no_access' => 'Only their department head or an admin can do that.',
    'bad_allowance' => 'Use whole days from 0 to 366.',
    'needs_update' ||
    'PGRST202' => 'Leave needs the online database update. Ask an admin.',
    _ => describeAccountError(e),
  };
}
