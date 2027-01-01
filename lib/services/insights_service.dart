import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/cloud_sync.dart';
import 'app_info.dart';
import 'usage/feature_names.dart';

/// App insights (docs/app-insights.md): how the app is used, and what goes
/// wrong in it. Admins only; the server checks.

/// What is looked at: the last [days] days, everyone or one role, all
/// devices or one kind.
class InsightsFilter {
  const InsightsFilter({this.days = 30, this.role, this.platform});

  final int days;
  final String? role;
  final String? platform;

  @override
  bool operator ==(Object other) =>
      other is InsightsFilter &&
      other.days == days &&
      other.role == role &&
      other.platform == platform;

  @override
  int get hashCode => Object.hash(days, role, platform);
}

class UsageDay {
  const UsageDay({
    required this.day,
    this.people = 0,
    this.opens = 0,
    this.seconds = 0,
    this.forms = 0,
    this.finished = 0,
  });

  final DateTime day;
  final int people;
  final int opens;
  final int seconds;
  final int forms;
  final int finished;
}

/// A page or a part of one.
class UsageItem {
  const UsageItem({
    required this.code,
    required this.uses,
    required this.before,
    this.seconds = 0,
    this.people = 0,
  });

  /// "revenue", or "revenue/add-payment".
  final String code;
  final int uses;

  /// In as many days before.
  final int before;
  final int seconds;

  /// In the last 30 days at most.
  final int people;

  String get page => code.split('/').first;
  String get feature => code.contains('/') ? code.split('/').last : '';
}

class UsageForm {
  const UsageForm(this.code, this.opened, this.finished, this.seconds);

  final String code;
  final int opened;
  final int finished;
  final int seconds;

  /// (One can be finished that was opened before the days shown.)
  int get left => opened > finished ? opened - finished : 0;
  double get finishedShare =>
      opened == 0 ? 0 : (finished / opened).clamp(0, 1).toDouble();
}

/// From one page to the next.
class UsageMove {
  const UsageMove(this.from, this.to, this.times);

  final String from;
  final String to;
  final int times;
}

class UsageOverview {
  const UsageOverview({
    required this.today,
    required this.days,
    this.onSince,
    this.changedBy = '',
    this.people = 0,
    this.roles = const [],
    this.platforms = const [],
    this.daily = const [],
    this.hours = const {},
    this.pages = const [],
    this.features = const [],
    this.moves = const [],
    this.forms = const [],
  });

  final DateTime today;
  final int days;

  /// Since when the use is counted (null: it isn't).
  final DateTime? onSince;
  final String changedBy;

  /// Different people in the days shown (the last 30 at most).
  final int people;
  final List<String> roles;
  final List<String> platforms;

  /// Both the days shown and as many before, oldest first, each day once.
  final List<UsageDay> daily;

  /// Seconds by (weekday 1–7, hour).
  final Map<(int, int), int> hours;
  final List<UsageItem> pages;
  final List<UsageItem> features;
  final List<UsageMove> moves;
  final List<UsageForm> forms;

  bool get on => onSince != null;
  bool get hasData => daily.any((d) => d.opens > 0 || d.seconds > 0);

  List<UsageDay> get shown => daily.sublist(daily.length - days);
  List<UsageDay> get earlier => daily.sublist(0, daily.length - days);

  /// Whether there is a whole stretch before to compare with.
  bool get comparable =>
      earlier.isNotEmpty && (earlier.first.opens > 0 || _startedBefore);
  bool get _startedBefore =>
      onSince != null && !onSince!.isAfter(earlier.first.day);

  /// The main features nobody used in the days shown.
  List<(String page, String name)> get untouched {
    final used = {
      for (final f in features)
        if (f.uses > 0) f.feature,
    };
    return [
      for (final MapEntry(key: code, value: (page, name))
          in mainFeatures.entries)
        if (!used.contains(code)) (page.label, name),
    ];
  }

  static UsageOverview fromJson(Map<String, Object?> j) {
    final today = _day(j['today']);
    final days = _int(j['days']);
    final byDay = {
      for (final r in _rows(j['daily']))
        _day(r[0]): UsageDay(
          day: _day(r[0]),
          people: _int(r[1]),
          opens: _int(r[2]),
          seconds: _int(r[3]),
          forms: _int(r[4]),
          finished: _int(r[5]),
        ),
    };
    return UsageOverview(
      today: today,
      days: days,
      onSince: DateTime.tryParse('${j['on_since']}')?.toLocal(),
      changedBy: '${j['changed_by'] ?? ''}',
      people: _int(j['people']),
      roles: _words(j['roles']),
      platforms: _words(j['platforms']),
      daily: [
        for (var i = days * 2 - 1; i >= 0; i--)
          () {
            final d = DateTime(today.year, today.month, today.day - i);
            return byDay[d] ?? UsageDay(day: d);
          }(),
      ],
      hours: {
        for (final r in _rows(j['hours']))
          if ('${r[0]}'.split('-') case [final d, final h])
            (int.parse(d), int.parse(h)): _int(r[1]),
      },
      pages: [
        for (final r in _rows(j['pages']))
          UsageItem(
            code: '${r[0]}',
            uses: _int(r[1]),
            seconds: _int(r[2]),
            people: _int(r[3]),
            before: _int(r[4]),
          ),
      ],
      features: [
        for (final r in _rows(j['features']))
          UsageItem(
            code: '${r[0]}',
            uses: _int(r[1]),
            people: _int(r[2]),
            before: _int(r[3]),
          ),
      ],
      moves: [
        for (final r in _rows(j['moves']))
          if ('${r[0]}'.split('>') case [final a, final b])
            UsageMove(a, b, _int(r[1])),
      ],
      forms: [
        for (final r in _rows(j['forms']))
          UsageForm('${r[0]}', _int(r[1]), _int(r[2]), _int(r[3])),
      ],
    );
  }
}

/// One visit to the app: from opening it until it was closed.
class UsageVisit {
  const UsageVisit({
    required this.id,
    required this.started,
    required this.seconds,
    required this.role,
    required this.platform,
    this.version = '',
    this.pages = 0,
    this.errors = 0,
    this.steps = 0,
    this.route = const [],
  });

  final int id;

  /// The hour, no closer.
  final DateTime started;
  final int seconds;
  final String role;
  final String platform;
  final String version;
  final int pages;
  final int errors;
  final int steps;

  /// The first pages opened.
  final List<String> route;

  static UsageVisit fromJson(Map<String, Object?> j) => UsageVisit(
    id: _int(j['id']),
    started: DateTime.parse('${j['started']}').toLocal(),
    seconds: _int(j['seconds']),
    role: '${j['role'] ?? ''}',
    platform: '${j['platform'] ?? ''}',
    version: '${j['version'] ?? ''}',
    pages: _int(j['pages']),
    errors: _int(j['errors']),
    steps: _int(j['steps']),
    route: _words(j['route']),
  );
}

enum StepKind {
  page,
  tap,
  open,
  close,
  form,
  done,
  error,
  crash,
  slow,
  away,
  back,
}

class UsageStep {
  const UsageStep(this.seconds, this.kind, this.name);

  /// Since the visit began.
  final int seconds;
  final StepKind kind;
  final String name;

  static List<UsageStep> listFrom(Object? json) => [
    for (final r in _rows(json))
      if (StepKind.values.asNameMap()['${r[1]}'] case final kind?)
        UsageStep(_int(r[0]), kind, '${r[2]}'),
  ];
}

/// A problem in the app, once whatever the version.
class AppProblem {
  const AppProblem({
    required this.group,
    required this.message,
    required this.count,
    required this.people,
    required this.first,
    required this.last,
    this.source = '',
    this.stack = '',
    this.context = '',
    this.versions = const [],
    this.platforms = const [],
    this.who = const [],
    this.fixedAt,
    this.fixedBy = '',
    this.fixedVersion = '',
    this.back = false,
  });

  final String group;
  final String message;
  final String source;
  final String stack;

  /// What led to it, the newest time.
  final String context;
  final int count;
  final int people;
  final DateTime first;
  final DateTime last;

  /// Newest first.
  final List<String> versions;
  final List<String> platforms;
  final List<String> who;
  final DateTime? fixedAt;
  final String fixedBy;
  final String fixedVersion;

  /// Marked as fixed, and seen in a later version all the same.
  final bool back;

  bool get fixed => fixedAt != null && !back;
  bool get ended => source == 'ended';
  bool get frozen => source == 'frozen';

  static AppProblem fromJson(Map<String, Object?> j) => AppProblem(
    group: '${j['grp']}',
    message: '${j['message'] ?? ''}',
    source: '${j['source'] ?? ''}',
    stack: '${j['stack'] ?? ''}',
    context: '${j['context'] ?? ''}',
    count: _int(j['count']),
    people: _int(j['people']),
    first: DateTime.parse('${j['first']}').toLocal(),
    last: DateTime.parse('${j['last']}').toLocal(),
    versions: _words(j['versions']),
    platforms: _words(j['platforms']),
    who: _words(j['who']),
    fixedAt: DateTime.tryParse('${j['fixed_at']}')?.toLocal(),
    fixedBy: '${j['fixed_by'] ?? ''}',
    fixedVersion: '${j['fixed_version'] ?? ''}',
    back: j['back'] == true,
  );
}

/// What someone wrote could be better.
class TeamNote {
  const TeamNote({
    required this.id,
    required this.at,
    required this.who,
    required this.body,
    this.page = '',
    this.platform = '',
    this.version = '',
    this.done = false,
  });

  final int id;
  final DateTime at;
  final String who;
  final String body;
  final String page;
  final String platform;
  final String version;
  final bool done;

  static TeamNote fromJson(Map<String, Object?> j) => TeamNote(
    id: _int(j['id']),
    at: DateTime.parse('${j['at']}').toLocal(),
    who: '${j['who'] ?? ''}',
    body: '${j['body'] ?? ''}',
    page: '${j['page'] ?? ''}',
    platform: '${j['platform'] ?? ''}',
    version: '${j['version'] ?? ''}',
    done: j['done'] == true,
  );
}

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
DateTime _day(Object? v) {
  final d = DateTime.parse('$v');
  return DateTime(d.year, d.month, d.day);
}

List<List<Object?>> _rows(Object? v) => [
  for (final r in v as List? ?? const []) (r as List).cast<Object?>(),
];
List<String> _words(Object? v) => [
  for (final w in v as List? ?? const [])
    if (w != null) '$w',
];
List<Map<String, Object?>> _maps(Object? v) => [
  for (final m in v as List? ?? const []) (m as Map).cast<String, Object?>(),
];

class InsightsService {
  InsightsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<UsageOverview> overview(InsightsFilter f) async =>
      UsageOverview.fromJson(
        (await _call('usage_overview', {
          'p_days': f.days,
          'p_role': f.role,
          'p_platform': f.platform,
        }) as Map).cast(),
      );

  /// Whether the use is counted from now on, for everyone.
  Future<void> switchOn(bool on) => _call('usage_switch', {'p_on': on});

  Future<List<UsageVisit>> visits(
    InsightsFilter f, {
    bool problems = false,
  }) async => [
    for (final v in _maps(
      await _call('usage_visits', {
        'p_role': f.role,
        'p_platform': f.platform,
        'p_errors': problems,
      }),
    ))
      UsageVisit.fromJson(v),
  ];

  Future<List<UsageStep>> steps(int visit) async =>
      UsageStep.listFrom(await _call('usage_visit', {'p_id': visit}));

  Future<List<AppProblem>> problems() async => [
    for (final p in _maps(await _call('error_groups'))) AppProblem.fromJson(p),
  ];

  Future<void> setFixed(String group, bool fixed) =>
      _call('error_fix', {'p_grp': group, 'p_fixed': fixed});

  Future<List<TeamNote>> notes() async => [
    for (final n in _maps(await _call('app_notes'))) TeamNote.fromJson(n),
  ];

  Future<void> setDone(int note, bool done) =>
      _call('app_note_done', {'p_id': note, 'p_done': done});

  /// Anyone: what could be better on [page].
  Future<void> sendNote(String page, String text) => _call('app_note_add', {
    'p_page': page,
    'p_body': text,
    'p_platform': AppInfo.platform,
    'p_version': AppInfo.version,
  });
}

final insightsServiceProvider = Provider<InsightsService>(
  (ref) =>
      InsightsService(ref.read(cloudSyncProvider.notifier).callAsUserWhenReady),
);

class InsightsFilterNotifier extends Notifier<InsightsFilter> {
  @override
  InsightsFilter build() => const InsightsFilter();

  void days(int days) => state = InsightsFilter(
    days: days,
    role: state.role,
    platform: state.platform,
  );
  void role(String? role) => state = InsightsFilter(
    days: state.days,
    role: role,
    platform: state.platform,
  );
  void platform(String? platform) => state = InsightsFilter(
    days: state.days,
    role: state.role,
    platform: platform,
  );
}

final insightsFilterProvider =
    NotifierProvider<InsightsFilterNotifier, InsightsFilter>(
      InsightsFilterNotifier.new,
    );

// Read while the page is open, and let go of with it.
final usageOverviewProvider = FutureProvider.autoDispose<UsageOverview>(
  (ref) => ref
      .read(insightsServiceProvider)
      .overview(ref.watch(insightsFilterProvider)),
  retry: (_, _) => null,
);
final usageVisitsProvider = FutureProvider.autoDispose
    .family<List<UsageVisit>, bool>((ref, problems) {
      final f = ref.watch(insightsFilterProvider);
      return ref.read(insightsServiceProvider).visits(f, problems: problems);
    }, retry: (_, _) => null);
final usageStepsProvider = FutureProvider.autoDispose
    .family<List<UsageStep>, int>(
      (ref, visit) => ref.read(insightsServiceProvider).steps(visit),
      retry: (_, _) => null,
    );
final appProblemsProvider = FutureProvider.autoDispose<List<AppProblem>>(
  (ref) => ref.read(insightsServiceProvider).problems(),
  retry: (_, _) => null,
);
final teamNotesProvider = FutureProvider.autoDispose<List<TeamNote>>(
  (ref) => ref.read(insightsServiceProvider).notes(),
  retry: (_, _) => null,
);
