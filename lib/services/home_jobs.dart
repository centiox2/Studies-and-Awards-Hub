import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import '../state/mobile_navigation.dart';
import 'client_file.dart' show ClientStep;
import 'students_service.dart';

/// Home by job (docs/client-file.md, part D): how far one's clients are, and
/// what waits in the tables for one's department. Counted online, for the
/// person asking.

List<Map<String, Object?>> _maps(Object? v) => [
  for (final m in v as List? ?? const []) (m as Map).cast<String, Object?>(),
];

/// Whose clients.
enum ClientScope {
  mine('Mine'),
  team('Department'),
  all('Everyone’s');

  const ClientScope(this.label);

  final String label;
}

class ClientSteps {
  const ClientSteps({
    required this.scope,
    required this.scopes,
    required this.steps,
    this.refused = 0,
  });

  final ClientScope scope;

  /// The ones this person may choose.
  final List<ClientScope> scopes;

  /// Only the steps with someone at them.
  final Map<ClientStep, int> steps;
  final int refused;

  int get total => steps.values.fold(refused, (a, n) => a + n);

  static ClientSteps? fromJson(Object? v) {
    if (v is! Map) return null;
    final scopes = ClientScope.values.asNameMap();
    final scope = scopes[v['scope']];
    if (scope == null) return null;
    final steps = v['steps'] as Map? ?? const {};
    return ClientSteps(
      scope: scope,
      scopes: [for (final s in v['scopes'] as List? ?? const []) ?scopes[s]],
      steps: {
        for (final s in ClientStep.values)
          if ((steps[s.name] as num? ?? 0) > 0)
            s: (steps[s.name] as num).toInt(),
      },
      refused: (v['refused'] as num? ?? 0).toInt(),
    );
  }
}

/// Someone waiting at a step.
class WaitingClient {
  const WaitingClient({
    required this.name,
    required this.table,
    required this.rec,
    this.student = false,
    this.since,
    this.country = '',
    this.contact = '',
  });

  final String name;

  /// A record of theirs to open; [student]: the one in the student tracker.
  final int table;
  final String rec;
  final bool student;
  final DateTime? since;
  final String country;

  /// Who looks after them, when that's someone else.
  final String contact;
}

/// Something that waits for the person's department.
class HomeJob {
  const HomeJob(this.key, this.title, this.count);

  final String key;
  final String title;
  final int count;
}

class JobRecord {
  const JobRecord({
    required this.table,
    required this.tableName,
    required this.rec,
    required this.name,
    this.cells = const [],
  });

  final int table;
  final String tableName;
  final String rec;
  final String name;

  /// What says so: the column, its kind, and what it says.
  final List<(String column, String type, String text)> cells;
}

class HomeJobs {
  HomeJobs(this._students);

  final StudentsService _students;

  /// Without a [scope]: one's own, or the widest when one has none.
  Future<ClientSteps?> clients([ClientScope? scope]) async =>
      ClientSteps.fromJson(
        await _students.call('home_clients', {'p_scope': scope?.name}),
      );

  /// Null [step]: those whose visa was refused.
  Future<List<WaitingClient>> waiting(
    ClientScope scope,
    ClientStep? step,
  ) async => [
    for (final j in _maps(
      await _students.call('home_clients_at', {
        'p_scope': scope.name,
        'p_step': step?.name ?? 'refused',
      }),
    ))
      WaitingClient(
        name: '${j['name'] ?? ''}',
        table: (j['t'] as num).toInt(),
        rec: '${j['rec']}',
        student: j['student'] == true,
        since: DateTime.tryParse('${j['on'] ?? ''}'),
        country: '${j['country'] ?? ''}',
        contact: '${j['contact'] ?? ''}',
      ),
  ];

  Future<List<HomeJob>> jobs() async => [
    for (final j in _maps(await _students.call('home_work', {})))
      HomeJob('${j['key']}', '${j['title']}', (j['n'] as num? ?? 0).toInt()),
  ];

  Future<List<JobRecord>> records(String key) async => [
    for (final j in _maps(
      await _students.call('home_work_list', {'p_key': key}),
    ))
      JobRecord(
        table: (j['t'] as num).toInt(),
        tableName: '${j['table']}',
        rec: '${j['rec']}',
        name: '${j['name'] ?? ''}',
        cells: [
          for (final c in j['cells'] as List? ?? const [])
            ('${(c as List)[0]}', '${c[1]}', '${c[2]}'),
        ],
      ),
  ];
}

final homeJobsProvider = Provider<HomeJobs>(
  (ref) => HomeJobs(ref.watch(studentsProvider)),
);

/// Whether the signed-in person can be asked about now, with [tab] theirs.
bool _asks(Ref ref, AppTab tab) =>
    ref.watch(currentUserProvider.select((u) => u?.id)) != null &&
    ref.watch(availableAppTabsProvider.select((t) => t.contains(tab))) &&
    ref.watch(cloudSyncProvider.select((s) => s.phase == SyncPhase.live));

/// Whose clients Home shows; null until they choose.
final homeScopeProvider = NotifierProvider<HomeScope, ClientScope?>(
  HomeScope.new,
);

class HomeScope extends Notifier<ClientScope?> {
  @override
  ClientScope? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  void choose(ClientScope scope) => state = scope;
}

/// Null offline, or when the online database doesn't have it yet.
final homeClientsProvider = FutureProvider<ClientSteps?>((ref) async {
  if (!_asks(ref, AppTab.students)) return null;
  return ref.read(homeJobsProvider).clients(ref.watch(homeScopeProvider));
}, retry: (_, _) => null);

final homeWorkProvider = FutureProvider<List<HomeJob>>((ref) async {
  if (!_asks(ref, AppTab.tables)) return const [];
  return ref.read(homeJobsProvider).jobs();
}, retry: (_, _) => null);
