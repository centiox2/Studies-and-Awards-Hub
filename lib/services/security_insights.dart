import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'insights_service.dart';

/// Insights and security (docs/app-insights.md): how safe things are, what
/// was unusual, who opened what, and the devices the app runs on. Admins
/// only; the server checks, and counts everything itself.

int? _number(Object? v) => (v as num?)?.toInt();
DateTime? _time(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal();
List<Map<String, Object?>> _maps(Object? v) => [
  for (final m in v as List? ?? const []) (m as Map).cast<String, Object?>(),
];

enum CheckState { good, look, bad }

/// One line of the check-up; [key] says what was looked at.
class SafetyCheck {
  const SafetyCheck(
    this.key,
    this.state, {
    this.n = 0,
    this.of = 0,
    this.names = const [],
    this.version = '',
    this.at,
  });

  final String key;
  final CheckState state;
  final int n;
  final int of;

  /// People, or columns, it is about.
  final List<String> names;
  final String version;
  final DateTime? at;

  static SafetyCheck fromJson(Map<String, Object?> j) => SafetyCheck(
    '${j['key']}',
    CheckState.values.asNameMap()[j['state']] ?? CheckState.look,
    n: _number(j['n']) ?? 0,
    of: _number(j['of']) ?? 0,
    names: [for (final n in j['names'] as List? ?? const []) '$n'],
    version: '${j['version'] ?? ''}',
    at: _time(j['at']),
  );
}

/// Something unusual that happened.
class SecurityAlert {
  const SecurityAlert({
    required this.id,
    required this.at,
    required this.kind,
    required this.title,
    this.body = '',
    this.seen = false,
    this.seenBy = '',
  });

  final int id;
  final DateTime at;
  final String kind;
  final String title;
  final String body;
  final bool seen;
  final String seenBy;

  static SecurityAlert fromJson(Map<String, Object?> j) => SecurityAlert(
    id: _number(j['id'])!,
    at: _time(j['at'])!,
    kind: '${j['kind']}',
    title: '${j['title'] ?? ''}',
    body: '${j['body'] ?? ''}',
    seen: j['seen'] == true,
    seenBy: '${j['seen_by'] ?? ''}',
  );
}

class SafetyOverview {
  const SafetyOverview({
    this.checks = const [],
    this.alerts = const [],
    this.unseen = 0,
  });

  final List<SafetyCheck> checks;
  final List<SecurityAlert> alerts;
  final int unseen;

  int get good => checks.where((c) => c.state == CheckState.good).length;

  static SafetyOverview fromJson(Map<String, Object?> j) => SafetyOverview(
    checks: [for (final c in _maps(j['checks'])) SafetyCheck.fromJson(c)],
    alerts: [for (final e in _maps(j['events'])) SecurityAlert.fromJson(e)],
    unseen: _number(j['unseen']) ?? 0,
  );
}

enum OpenedKind { client, table, export }

/// Someone opened a client's file or a table, or saved a list as a file.
class OpenedThing {
  const OpenedThing({
    required this.id,
    required this.who,
    required this.kind,
    required this.name,
    required this.last,
    this.times = 1,
    this.lines = 0,
    this.device = '',
  });

  final int id;
  final String who;
  final OpenedKind kind;
  final String name;
  final DateTime last;

  /// Within the hour.
  final int times;

  /// In the file that was saved.
  final int lines;
  final String device;

  static OpenedThing fromJson(Map<String, Object?> j) => OpenedThing(
    id: _number(j['id'])!,
    who: '${j['who'] ?? ''}',
    kind: OpenedKind.values.asNameMap()[j['kind']] ?? OpenedKind.client,
    name: '${j['name'] ?? ''}',
    last: _time(j['last'])!,
    times: _number(j['times']) ?? 1,
    lines: _number(j['lines']) ?? 0,
    device: '${j['device'] ?? ''}',
  );
}

class OpenedPage {
  const OpenedPage(this.people, this.rows);

  /// Everyone there is something of.
  final List<(int id, String name)> people;
  final List<OpenedThing> rows;

  /// As many as one answer holds: there may be more.
  static const most = 60;
  bool get more => rows.length >= most;
}

/// A device someone signs in on, and how the app runs on it.
class AppDevice {
  const AppDevice({
    required this.id,
    required this.who,
    required this.name,
    required this.last,
    this.first,
    this.state = 'approved',
    this.signedIn = false,
    this.factsAt,
    this.platform = '',
    this.system = '',
    this.model = '',
    this.processor = '',
    this.cores,
    this.memoryMb,
    this.screen = '',
    this.version = '',
    this.startMs,
    this.appMb,
    this.appPeakMb,
    this.lateFrames,
  });

  final int id;
  final String who;

  /// "Windows PC · OFFICE-PC".
  final String name;
  final DateTime last;
  final DateTime? first;
  final String state;
  final bool signedIn;

  /// When it last said what it is (null: never, an older version).
  final DateTime? factsAt;
  final String platform;
  final String system;
  final String model;
  final String processor;
  final int? cores;
  final int? memoryMb;
  final String screen;
  final String version;
  final int? startMs;
  final int? appMb;
  final int? appPeakMb;

  /// Of a thousand frames, how many came late.
  final int? lateFrames;

  /// Under what Windows itself needs beside a browser.
  bool get littleMemory => memoryMb != null && memoryMb! < 7000;
  bool get slowStart => startMs != null && startMs! > 6000;
  bool get stutters => lateFrames != null && lateFrames! > 50;
  bool get struggles => slowStart || stutters;

  /// The worst first, when the slow ones are looked for.
  double get strain =>
      (startMs ?? 0) / 1000 + (lateFrames ?? 0) / 10 + (littleMemory ? 1 : 0);

  static AppDevice fromJson(Map<String, Object?> j) => AppDevice(
    id: _number(j['id'])!,
    who: '${j['who'] ?? ''}',
    name: '${j['name'] ?? ''}',
    last: _time(j['last']) ?? DateTime(2027),
    first: _time(j['first']),
    state: '${j['state'] ?? 'approved'}',
    signedIn: j['signed_in'] == true,
    factsAt: _time(j['facts_at']),
    platform: '${j['platform'] ?? ''}',
    system: '${j['system'] ?? ''}',
    model: '${j['model'] ?? ''}',
    processor: '${j['processor'] ?? ''}',
    cores: _number(j['cores']),
    memoryMb: _number(j['memory_mb']),
    screen: '${j['screen'] ?? ''}',
    version: '${j['version'] ?? ''}',
    startMs: _number(j['start_ms']),
    appMb: _number(j['app_mb']),
    appPeakMb: _number(j['app_peak_mb']),
    lateFrames: _number(j['late_frames']),
  );
}

/// A name with its figures: by role, kind of device or version.
typedef UsageShare = ({String name, int people, int opens, int seconds});

/// What the page shows beside the overview.
class UsageMore {
  const UsageMore({
    this.now = 0,
    this.roles = const [],
    this.platforms = const [],
    this.versions = const [],
    this.regular = const [],
  });

  /// Visits going on this minute.
  final int now;
  final List<UsageShare> roles;
  final List<UsageShare> platforms;

  /// (version, visits), the newest first.
  final List<(String, int)> versions;

  /// (days somebody came, how many people), in the last 30 days at most.
  final List<(int, int)> regular;

  static UsageMore fromJson(Map<String, Object?> j) {
    List<List<Object?>> rows(String key) => [
      for (final r in j[key] as List? ?? const []) (r as List).cast<Object?>(),
    ];
    List<UsageShare> shares(String key) => [
      for (final r in rows(key))
        (
          name: '${r[0]}',
          people: _number(r[1]) ?? 0,
          opens: _number(r[2]) ?? 0,
          seconds: _number(r[3]) ?? 0,
        ),
    ];
    return UsageMore(
      now: _number(j['now']) ?? 0,
      roles: shares('roles'),
      platforms: shares('platforms'),
      versions: [
        for (final r in rows('versions')) ('${r[0]}', _number(r[1]) ?? 0),
      ],
      regular: [
        for (final r in rows('regular')) (_number(r[0])!, _number(r[1]) ?? 0),
      ],
    );
  }
}

/// The summary of one week, made on the Monday after it.
class InsightsWeek {
  const InsightsWeek(this.week, this.body);

  /// Its Monday.
  final DateTime week;
  final Map<String, Object?> body;

  int count(String key) => _number(body[key]) ?? 0;
  List<Map<String, Object?>> list(String key) => _maps(body[key]);
}

extension SecurityInsights on InsightsService {
  Future<SafetyOverview> safety() async => SafetyOverview.fromJson(
    (await call('security_overview') as Map).cast<String, Object?>(),
  );

  Future<int> unseenAlerts() async =>
      _number(await call('security_unseen')) ?? 0;

  /// Looked at: this one, or with [all] everything up to it.
  Future<void> alertSeen(int id, {bool all = false}) =>
      call('security_seen', {'p_id': id, 'p_all': all});

  Future<OpenedPage> opened({
    int? person,
    OpenedKind? kind,
    String query = '',
    DateTime? before,
  }) async {
    final j = (await call('opened_list', {
      'p_user': person,
      'p_kind': kind?.name,
      'p_query': query,
      'p_before': before?.toUtc().toIso8601String(),
    }) as Map).cast<String, Object?>();
    return OpenedPage(
      [for (final p in _maps(j['people'])) (_number(p['id'])!, '${p['name']}')],
      [for (final r in _maps(j['rows'])) OpenedThing.fromJson(r)],
    );
  }

  Future<List<AppDevice>> devices() async => [
    for (final d in _maps(await call('devices_list'))) AppDevice.fromJson(d),
  ];

  Future<UsageMore> more(InsightsFilter f) async => UsageMore.fromJson(
    (await call('usage_more', {
      'p_days': f.days,
      'p_role': f.role,
      'p_platform': f.platform,
    }) as Map).cast<String, Object?>(),
  );

  Future<List<InsightsWeek>> weeks() async => [
    for (final w in _maps(await call('week_summaries')))
      InsightsWeek(
        DateTime.parse('${w['week']}'),
        (w['body']! as Map).cast<String, Object?>(),
      ),
  ];

  /// Ends everything [user] is signed in with; asks for the password.
  Future<({int signIns, int devices})> shutOut(int user) async {
    final j = (await call('admin_leaver', {'p_user': user}) as Map)
        .cast<String, Object?>();
    return (
      signIns: _number(j['sign_ins']) ?? 0,
      devices: _number(j['devices']) ?? 0,
    );
  }
}

// Read while the page is open, and let go of with it.
final safetyProvider = FutureProvider.autoDispose<SafetyOverview>(
  (ref) => ref.read(insightsServiceProvider).safety(),
  retry: (_, _) => null,
);
final unseenAlertsProvider = FutureProvider.autoDispose<int>(
  (ref) => ref.read(insightsServiceProvider).unseenAlerts(),
  retry: (_, _) => null,
);
final appDevicesProvider = FutureProvider.autoDispose<List<AppDevice>>(
  (ref) => ref.read(insightsServiceProvider).devices(),
  retry: (_, _) => null,
);
final usageMoreProvider = FutureProvider.autoDispose<UsageMore>(
  (ref) =>
      ref.read(insightsServiceProvider).more(ref.watch(insightsFilterProvider)),
  retry: (_, _) => null,
);
final weekSummariesProvider = FutureProvider.autoDispose<List<InsightsWeek>>(
  (ref) => ref.read(insightsServiceProvider).weeks(),
  retry: (_, _) => null,
);
