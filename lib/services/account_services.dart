import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../models/notify_settings.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'error_reporter.dart';
import 'todo_model.dart' show cutText;

export '../models/notification_kind.dart';
export '../models/notify_settings.dart';

typedef _Call = Future<Object?> Function(
  String name, [
  Map<String, Object?>? params,
]);

Map<String, Object?> _map(Object? v) => (v as Map).cast<String, Object?>();
DateTime? _time(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

// ---------------------------------------------------------------- sessions --

/// One place the person is signed in.
class AccountSession {
  const AccountSession({
    required this.id,
    required this.device,
    required this.signedIn,
    required this.lastSeen,
    required this.current,
    required this.remember,
  });

  final String id;
  final String device;
  final DateTime? signedIn;
  final DateTime? lastSeen;
  final bool current;
  final bool remember;

  static AccountSession fromJson(Map<String, Object?> j) => AccountSession(
    id: j['id']! as String,
    device: (j['device'] as String?) ?? 'Unknown device',
    signedIn: _time(j['signed_in']),
    lastSeen: _time(j['last_seen']),
    current: j['current'] == true,
    remember: j['remember'] == true,
  );
}

class SessionsService {
  SessionsService(this._call);
  final _Call _call;

  Future<List<AccountSession>> list() async => [
    for (final s in (await _call('user_sessions') as List? ?? const []))
      AccountSession.fromJson(_map(s)),
  ];

  /// Signs out one other session; returns how many ended.
  Future<int> signOut(String id) async =>
      ((await _call('user_sign_out_sessions', {'p_id': id})) as num?)
          ?.toInt() ??
      0;

  /// Signs out every session but this one.
  Future<int> signOutOthers() async =>
      ((await _call('user_sign_out_sessions', {'p_id': null})) as num?)
          ?.toInt() ??
      0;
}

/// One sign-in try on an account (Settings › Users, for the admin).
class SignInAttempt {
  const SignInAttempt({required this.at, required this.ok, this.device});

  final DateTime at;
  final bool ok;

  /// Where it was, when the app said (only after it worked).
  final String? device;

  static SignInAttempt fromJson(Map<String, Object?> j) => SignInAttempt(
    at: _time(j['at']) ?? DateTime.now(),
    ok: j['ok'] == true,
    device: j['device'] as String?,
  );
}

/// An account's active devices and recent sign-ins.
class UserSignIns {
  const UserSignIns({required this.sessions, required this.history});

  final List<AccountSession> sessions;
  final List<SignInAttempt> history;
}

/// The admin's view of other accounts' sign-ins.
class AccountSignInsService {
  AccountSignInsService(this._call);
  final _Call _call;

  Future<UserSignIns> forUser(int userId) async {
    final j = _map(await _call('admin_user_sessions', {'p_user': userId}));
    var i = 0;
    return UserSignIns(
      sessions: [
        for (final s in (j['sessions'] as List? ?? const []))
          AccountSession.fromJson({
            ..._map(s),
            'id': 'session-${i++}',
            'current': false,
          }),
      ],
      history: [
        for (final h in (j['history'] as List? ?? const []))
          SignInAttempt.fromJson(_map(h)),
      ],
    );
  }

  /// Signs the account out on every device; returns how many ended.
  Future<int> signOutEverywhere(int userId) async =>
      ((await _call('admin_sign_out_user', {'p_user': userId})) as num?)
          ?.toInt() ??
      0;
}

final accountSignInsProvider = Provider<AccountSignInsService>(
  (ref) =>
      AccountSignInsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

// ------------------------------------------------------------ security ---

/// One account in the security overview: whose, when, and how often or
/// where.
class SecurityFinding {
  const SecurityFinding({
    required this.userId,
    required this.name,
    this.at,
    this.times = 0,
    this.device,
  });

  final int userId;
  final String name;
  final DateTime? at;
  final int times;
  final String? device;

  static SecurityFinding fromJson(Map<String, Object?> j) => SecurityFinding(
    userId: (j['user_id'] as num?)?.toInt() ?? 0,
    name: j['name'] as String? ?? '',
    at: _time(j['at']),
    times: (j['times'] as num?)?.toInt() ?? 0,
    device: j['device'] as String?,
  );
}

/// What an admin should know about the accounts (Settings › People ›
/// Security).
class SecurityOverview {
  const SecurityOverview({
    this.failed = const [],
    this.locked = const [],
    this.devices = const [],
    this.temporary = const [],
    this.unused = const [],
    this.admins = 0,
    this.signedIn = 0,
  });

  /// Wrong passwords in the last 7 days.
  final List<SecurityFinding> failed;

  /// Locked for now, after too many of them.
  final List<SecurityFinding> locked;

  /// Sign-ins on a new device in the last 30 days.
  final List<SecurityFinding> devices;

  /// Still on the password an admin gave them.
  final List<SecurityFinding> temporary;

  /// Not used for 60 days.
  final List<SecurityFinding> unused;
  final int admins;

  /// Places where someone is signed in.
  final int signedIn;

  bool get allWell =>
      failed.isEmpty &&
      locked.isEmpty &&
      devices.isEmpty &&
      temporary.isEmpty &&
      unused.isEmpty;

  static SecurityOverview fromJson(Map<String, Object?> j) {
    List<SecurityFinding> list(String key) => [
      for (final f in (j[key] as List? ?? const []))
        SecurityFinding.fromJson(_map(f)),
    ];
    return SecurityOverview(
      failed: list('failed'),
      locked: list('locked'),
      devices: list('devices'),
      temporary: list('temporary'),
      unused: list('unused'),
      admins: (j['admins'] as num?)?.toInt() ?? 0,
      signedIn: (j['signed_in'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Read when it's opened, and again when asked. Admins only.
final securityOverviewProvider = FutureProvider.autoDispose<SecurityOverview>(
  (ref) async => SecurityOverview.fromJson(
    _map(
      await ref.read(cloudSyncProvider.notifier).callAsUser('admin_security'),
    ),
  ),
  retry: (_, _) => null,
);

// ------------------------------------------------------------- backup ---

/// One night's copy of the online database.
class BackupNight {
  const BackupNight({
    required this.at,
    this.ok = true,
    this.tables,
    this.records,
    this.bytes,
  });

  final DateTime at;
  final bool ok;
  final int? tables;
  final int? records;
  final int? bytes;

  static BackupNight? fromJson(Map<String, Object?> j) {
    final at = _time(j['at']);
    if (at == null) return null;
    return BackupNight(
      at: at,
      ok: j['ok'] != false,
      tables: (j['tables'] as num?)?.toInt(),
      records: (j['records'] as num?)?.toInt(),
      bytes: (j['bytes'] as num?)?.toInt(),
    );
  }
}

/// How the nightly copies are going. Admins only.
class BackupStatus {
  const BackupStatus({this.lastGood, this.late = false, this.runs = const []});

  final BackupNight? lastGood;

  /// A night went by without a good one.
  final bool late;

  /// The last nights, newest first.
  final List<BackupNight> runs;

  static BackupStatus fromJson(Map<String, Object?> j) => BackupStatus(
    lastGood: j['last_good'] is Map
        ? BackupNight.fromJson(_map(j['last_good']))
        : null,
    late: j['late'] == true,
    runs: [
      for (final r in j['runs'] as List? ?? const [])
        ?BackupNight.fromJson(_map(r)),
    ],
  );
}

final backupStatusProvider = FutureProvider.autoDispose<BackupStatus>(
  (ref) async => BackupStatus.fromJson(
    _map(
      await ref.read(cloudSyncProvider.notifier).callAsUser('backup_status'),
    ),
  ),
  retry: (_, _) => null,
);

// ------------------------------------------------------- notifications ---

class NotifyPrefsService {
  NotifyPrefsService(this._call);
  final _Call _call;

  /// The kinds switched off.
  Future<Set<String>> off() async => (await settings()).off;

  Future<Set<String>> setOff(Set<String> kinds) async =>
      NotifySettings.fromJson(
        _map(await _call('user_notify_prefs_set', {'p_off': kinds.toList()})),
      ).off;

  Future<NotifySettings> settings() async =>
      NotifySettings.fromJson(_map(await _call('user_notify_prefs')));

  /// Saves everything; returns what the server kept.
  Future<NotifySettings> save(NotifySettings s) async =>
      NotifySettings.fromJson(
        _map(
          await _call('user_notify_settings_set', {
            'p_off': s.off.toList(),
            'p_push_off': s.pushOff.toList(),
            'p_quiet_from': s.quietFrom,
            'p_quiet_to': s.quietTo,
            'p_quiet_weekends': s.quietWeekends,
            'p_digest_minute': s.digestMinute,
          }),
        ),
      );
}

final notifyPrefsProvider = Provider<NotifyPrefsService>(
  (ref) => NotifyPrefsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

final sessionsServiceProvider = Provider<SessionsService>(
  (ref) => SessionsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

// ------------------------------------------------------------- audit log ---

/// One change in the activity log.
class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.at,
    required this.actor,
    required this.action,
    required this.table,
    required this.changed,
    this.actorId,
    this.recordId,
    this.oldRow,
    this.newRow,
  });

  final int id;
  final DateTime at;
  final String actor;

  /// The account that made the change (null: the system, or before
  /// accounts).
  final int? actorId;

  /// Which row: its id (or key).
  final String? recordId;

  /// added / changed / deleted
  final String action;
  final String table;
  final List<String> changed;
  final Map<String, Object?>? oldRow;
  final Map<String, Object?>? newRow;

  static AuditEntry fromJson(Map<String, Object?> j) => AuditEntry(
    id: (j['id'] as num).toInt(),
    at: _time(j['at']) ?? DateTime.now(),
    actor: (j['actor'] as String?) ?? '',
    actorId: (j['actor_id'] as num?)?.toInt(),
    recordId: j['record_id'] == null ? null : '${j['record_id']}',
    action: (j['action'] as String?) ?? '',
    table: (j['table_name'] as String?) ?? '',
    changed: [for (final c in (j['changed'] as List? ?? const [])) '$c'],
    oldRow: j['old_row'] == null ? null : _map(j['old_row']),
    newRow: j['new_row'] == null ? null : _map(j['new_row']),
  );

  /// "Payment", "Week", "Staff member"…
  String get thing => switch (table) {
    'revenue_entries' => 'Payment',
    'weeks' => 'Week',
    'staff' => 'Staff member',
    'staff_day_off' => 'Time off',
    'day_notes' => 'Day note',
    'app_settings' => 'Setting',
    'departments' => 'Department',
    'activity_reports' => 'Daily report',
    'report_comments' => 'Comment',
    'app_users' => 'User',
    'client_counts' => 'Client numbers',
    'applications' => 'Application',
    'application_imports' => 'Application import',
    'todo_items' => 'To-do',
    'todo_team_items' => 'Team to-do',
    'ai_summary_config' => 'AI summary setting',
    'ai_summary_access' => 'AI summary access',
    'account_roles' => 'Role',
    'student_documents' => 'Client document',
    'payment_receipts' => 'Receipt',
    'staff_profiles' => 'Profile',
    'leave_requests' => 'Leave',
    'leave_allowance_defaults' => 'Leave days a year',
    'leave_allowances' => 'Someone’s leave days',
    _ => table.replaceAll('_', ' '),
  };

  Map<String, Object?> get row => newRow ?? oldRow ?? const {};

  /// Which one: the payment's amount and note, the person's name…
  String describe({String currency = 'KSh'}) {
    final r = row;
    String? s(String k) {
      final v = r[k];
      return v == null || '$v'.trim().isEmpty ? null : '$v';
    }

    switch (table) {
      case 'revenue_entries':
        final cents = (r['amount_cents'] as num?)?.toInt() ?? 0;
        final amount = NumberFormat.decimalPattern().format(cents / 100);
        return ['$currency $amount', ?s('date'), ?s('note')].join(' · ');
      case 'weeks':
        return [s('start_date'), s('end_date')].whereType<String>().join(' – ');
      case 'staff':
      case 'departments':
        return s('name') ?? '';
      case 'app_users':
        return [
          s('full_name'),
          s('username') == null ? null : '@${s('username')}',
        ].whereType<String>().join(' · ');
      case 'app_settings':
        return s('key') ?? '';
      case 'activity_reports':
        return [
          s('report_date'),
          s('description'),
        ].whereType<String>().join(' · ');
      case 'report_comments':
        return s('body') ?? '';
      case 'day_notes':
        return s('note') ?? '';
      case 'account_roles':
        return s('name') ?? '';
      case 'student_documents':
        return [s('label'), s('expires')].whereType<String>().join(' · ');
      case 'payment_receipts':
        final cents = (r['amount_cents'] as num?)?.toInt();
        return [
          'No. ${s('receipt_no') ?? '?'}',
          if (cents != null)
            '${s('currency') ?? currency} '
                '${NumberFormat.decimalPattern().format(cents / 100)}',
        ].join(' · ');
      case 'applications':
        return [
          s('student'),
          s('rto'),
          s('status'),
        ].whereType<String>().join(' · ');
      case 'todo_items':
      case 'todo_team_items':
        return s('title') ?? '';
      case 'staff_profiles':
        return s('job_title') ?? '';
      case 'leave_requests':
        return [
          s('type'),
          [s('start_date'), s('end_date')].whereType<String>().join(' – '),
          s('status'),
        ].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
      case 'leave_allowance_defaults':
      case 'leave_allowances':
        return [
          s('type'),
          if (s('days') != null) '${s('days')} days',
        ].whereType<String>().join(' · ');
      default:
        return s('name') ?? s('title') ?? '';
    }
  }

  /// "amount: 5,000 → 7,000"-style lines for a change.
  List<String> differences({String currency = 'KSh'}) => [
    for (final k in changed)
      '${fieldLabel(k)}: ${_short(showValue(k, oldRow?[k], currency: currency))}'
          ' → ${_short(showValue(k, newRow?[k], currency: currency))}',
  ];

  /// "amount_cents" → "amount", "due_date" → "due date".
  static String fieldLabel(String key) =>
      key.replaceAll(RegExp(r'_cents$'), '').replaceAll('_', ' ');

  /// A value as people read it: amounts kept in cents as money.
  static String showValue(String key, Object? v, {String currency = 'KSh'}) {
    if (v == null || '$v'.trim().isEmpty) return '—';
    if (key.endsWith('_cents') && v is num) {
      return '$currency ${NumberFormat('#,##0.##').format(v / 100)}';
    }
    if (v is Map || v is List) return jsonEncode(v);
    return '$v';
  }

  static String _short(String t) => t.length > 60 ? '${cutText(t, 57)}…' : t;
}

/// What the activity log is narrowed to (Settings › About › Activity log).
class AuditFilter {
  const AuditFilter({
    this.tables,
    this.actorId,
    this.action,
    this.from,
    this.to,
    this.query = '',
  });

  /// Only these tables (null: all).
  final List<String>? tables;
  final int? actorId;

  /// added / changed / deleted (null: any).
  final String? action;

  /// Days, inclusive (Kenya time on the server).
  final DateTime? from;
  final DateTime? to;

  /// Words in the record, what changed or who.
  final String query;

  bool get isEmpty =>
      tables == null &&
      actorId == null &&
      action == null &&
      from == null &&
      to == null &&
      query.trim().isEmpty;

  Map<String, Object?> toJson({int? before, int limit = 100}) {
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return {
      'before': ?before,
      'limit': limit,
      'tables': ?tables,
      'actor_id': ?actorId,
      'action': ?action,
      if (from != null) 'from': day(from!),
      if (to != null) 'to': day(to!),
      if (query.trim().isNotEmpty) 'q': query.trim(),
    };
  }
}

/// One page of the activity log, and whether there's more.
typedef AuditPage = ({List<AuditEntry> entries, bool more});

class AuditService {
  AuditService(this._call);
  final _Call _call;

  /// Newest first, narrowed by [filter]; [before] continues from an
  /// earlier page.
  Future<AuditPage> search(
    AuditFilter filter, {
    int? before,
    int limit = 100,
  }) async {
    final r = _map(
      await _call('audit_search', {
        'p_filter': filter.toJson(before: before, limit: limit),
      }),
    );
    return (
      entries: [
        for (final e in (r['entries'] as List? ?? const []))
          AuditEntry.fromJson(_map(e)),
      ],
      more: r['more'] == true,
    );
  }
}

final auditServiceProvider = Provider<AuditService>(
  (ref) => AuditService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

// --------------------------------------------------------- error reports ---

/// An error the app reported (counted when it happens again).
class ErrorReport {
  const ErrorReport({
    required this.message,
    required this.stack,
    required this.count,
    required this.lastSeen,
    required this.version,
    required this.platform,
    required this.who,
    this.context = '',
    this.source = '',
  });

  final String message;

  /// What led to it: session, page, window, system, then the last things
  /// done in the app.
  final String context;

  /// How it was caught: a crash, or a fault someone was shown ('handled').
  final String source;
  final String stack;
  final int count;
  final DateTime? lastSeen;
  final String version;
  final String platform;
  final String who;

  static ErrorReport fromJson(Map<String, Object?> j) => ErrorReport(
    message: (j['message'] as String?) ?? '',
    stack: (j['stack'] as String?) ?? '',
    count: (j['count'] as num?)?.toInt() ?? 1,
    lastSeen: _time(j['last_seen']),
    version: (j['app_version'] as String?) ?? '',
    platform: (j['platform'] as String?) ?? '',
    who: (j['who'] as String?) ?? '',
    context: (j['context'] as String?) ?? '',
    source: (j['source'] as String?) ?? '',
  );
}

class ErrorsService {
  ErrorsService(this._call);
  final _Call _call;

  Future<List<ErrorReport>> list() async => [
    for (final e in (await _call('error_list') as List? ?? const []))
      ErrorReport.fromJson(_map(e)),
  ];

  Future<void> clear() => _call('error_clear');
}

final errorsServiceProvider = Provider<ErrorsService>(
  (ref) => ErrorsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// The password was asked for again, and the window closed without it.
const notConfirmedText = 'Nothing was changed: it needs your password.';

/// A short message for these online calls.
String describeAccountError(Object e) {
  ErrorReporter.shown('accounts', e);
  if (e is CloudException) {
    return switch (e.code) {
      'not_allowed' => 'Only an admin can see this.',
      'not_confirmed' => notConfirmedText,
      'not_signed_in' => 'Your sign-in has ended. Sign out and in again.',
      'needs_update' =>
        'The online database needs an update for this. Ask the admin to '
            'apply it.',
      'busy' ||
      'slow' => 'The online database is busy right now. Try again in a minute.',
      _ => 'That didn’t work. Try again in a minute.',
    };
  }
  return 'Couldn’t reach the online database. Check the internet connection.';
}
