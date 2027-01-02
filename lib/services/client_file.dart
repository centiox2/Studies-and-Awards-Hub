import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'students_service.dart';

/// One client file (docs/client-file.md): which records in the tables are
/// the same person, how far they are on the way to departure, and the names
/// to ask about. Put together online for the person asking, so what they may
/// not see never comes here.

List<Map<String, Object?>> _maps(Object? v) => [
  for (final m in v as List? ?? const []) (m as Map).cast<String, Object?>(),
];
int? _number(Object? v) => (v as num?)?.toInt();
DateTime? _day(Object? v) => DateTime.tryParse('${v ?? ''}');

/// From enquiry to departure, in order.
enum ClientStep {
  enquiry('Enquiry', 'New enquiry'),
  applied('Applied', 'Applied'),
  offer('Offer', 'Offer received'),
  fees('Fees paid', 'Fees paid'),
  coe('COE or CAS', 'COE or CAS issued'),
  lodged('Visa lodged', 'Visa lodged'),
  decision('Visa decision', 'Visa decided'),
  departed('Departed', 'Departed');

  const ClientStep(this.label, this.done);

  final String label;

  /// Said of a client who is there.
  final String done;
}

enum StepState { done, now, next }

class PathStep {
  const PathStep(this.step, this.state, {this.on, this.from = const []});

  final ClientStep step;
  final StepState state;

  /// Null for one that is done without a date in any table.
  final DateTime? on;

  /// Which table says which day.
  final List<(String table, DateTime on)> from;

  /// Two tables have another day for it.
  bool get differs => {for (final f in from) f.$2}.length > 1;
}

class ClientAttempt {
  const ClientAttempt(this.steps, this.outcome);

  /// Of a second attempt, from "Visa lodged" on.
  final List<PathStep> steps;

  /// "granted", "refused" or nothing yet.
  final String outcome;
  bool get refused => outcome == 'refused';
  bool get granted => outcome == 'granted';
}

class ClientPath {
  const ClientPath({
    required this.attempts,
    this.country = '',
    this.others = const [],
    this.beside = '',
  });

  final List<ClientAttempt> attempts;
  final String country;

  /// Countries they applied to as well.
  final List<String> others;

  /// "hold", "withdrawn", "refunded" or nothing.
  final String beside;

  ClientAttempt get now => attempts.last;

  PathStep? get next =>
      now.steps.where((s) => s.state == StepState.now).firstOrNull;

  /// Where they are, in a few words.
  String get headline {
    if (now.refused) return 'Visa refused';
    final last = now.steps.where((s) => s.state == StepState.done).lastOrNull;
    if (last == null) return 'To be lodged again';
    if (last.step == ClientStep.decision && now.granted) return 'Visa granted';
    return last.step.done;
  }

  String get besideWord => switch (beside) {
    'hold' => 'On hold',
    'withdrawn' => 'Withdrawn',
    'refunded' => 'Refund',
    _ => '',
  };

  static ClientPath? fromJson(Object? v) {
    if (v is! Map) return null;
    final j = v.cast<String, Object?>();
    final attempts = [
      for (final a in _maps(j['attempts']))
        ClientAttempt([
          for (final s in _maps(a['steps']))
            if (ClientStep.values.asNameMap()[s['step']] case final step?)
              PathStep(
                step,
                StepState.values.asNameMap()[s['state']] ?? StepState.next,
                on: _day(s['on']),
                from: [
                  for (final f in _maps(s['from']))
                    if (_day(f['on']) case final on?) ('${f['table']}', on),
                ],
              ),
        ], '${a['outcome'] ?? ''}'),
    ];
    if (attempts.isEmpty || attempts.last.steps.isEmpty) return null;
    return ClientPath(
      attempts: attempts,
      country: '${j['country'] ?? ''}',
      others: [for (final o in j['others'] as List? ?? const []) '$o'],
      beside: '${j['beside'] ?? ''}',
    );
  }
}

/// A record in a table that is about a client.
class ClientRecord {
  const ClientRecord({
    required this.table,
    required this.tableName,
    required this.rec,
    required this.name,
    this.opens = true,
    this.said = false,
    this.by = '',
    this.cells = const [],
  });

  final int table;
  final String tableName;
  final String rec;
  final String name;

  /// The person has this table on Tables.
  final bool opens;

  /// Linked by someone ([by]), not by the name.
  final bool said;
  final String by;

  /// A few of its cells: the column, its kind, and what it says.
  final List<(String column, String type, String text)> cells;

  static List<ClientRecord> listFromJson(Object? v) => [
    for (final r in _maps(v))
      ClientRecord(
        table: _number(r['t'])!,
        tableName: '${r['table']}',
        rec: '${r['rec']}',
        name: '${r['name'] ?? ''}',
        opens: r['opens'] != false,
        said: r['how'] == 'said',
        by: '${r['by'] ?? ''}',
        cells: [
          for (final c in r['cells'] as List? ?? const [])
            ('${(c as List)[0]}', '${c[1]}', '${c[2]}'),
        ],
      ),
  ];
}

/// "Is this the same person?"
class ClientAsk {
  const ClientAsk(this.a, this.b, this.why, this.left, this.right);

  /// The two clients.
  final int a;
  final int b;

  /// "same", "spaces", "short", "spelling" or "phone".
  final String why;
  final List<ClientRecord> left;
  final List<ClientRecord> right;

  static List<ClientAsk> listFromJson(Object? v) => [
    for (final j in _maps(v))
      ClientAsk(
        _number(j['a'])!,
        _number(j['b'])!,
        '${j['why'] ?? ''}',
        ClientRecord.listFromJson(j['left']),
        ClientRecord.listFromJson(j['right']),
      ),
  ];
}

class ClientFile {
  const ClientFile({
    this.client,
    this.contact = '',
    this.mine = false,
    this.path,
    this.records = const [],
    this.asks = const [],
  });

  /// Null when their name is too little to know them by.
  final int? client;

  /// Who looks after them.
  final String contact;

  /// The person asking says who is who here.
  final bool mine;
  final ClientPath? path;
  final List<ClientRecord> records;
  final List<ClientAsk> asks;

  static ClientFile fromJson(Map<String, Object?> j) => ClientFile(
    client: _number(j['client']),
    contact: '${j['contact_name'] ?? ''}',
    mine: j['mine'] == true,
    path: ClientPath.fromJson(j['path']),
    records: ClientRecord.listFromJson(j['records']),
    asks: ClientAsk.listFromJson(j['asks']),
  );
}

enum SamePerson { same, different, unsure }

class ClientFiles {
  ClientFiles(this._students);

  final StudentsService _students;

  /// Of a student, by their record in the student tracker.
  Future<ClientFile> ofStudent(String rec) async {
    final j = await _students.call('client_of_student', {'p_rec': rec});
    return j is Map
        ? ClientFile.fromJson(j.cast<String, Object?>())
        : const ClientFile();
  }

  Future<List<ClientAsk>> questions() async =>
      ClientAsk.listFromJson(await _students.call('client_questions', {}));

  /// Returns what [undo] takes, when two were put together.
  Future<int?> answer(ClientAsk ask, SamePerson answer) async {
    final j = await _students.call('client_answer', {
      'p_a': ask.a,
      'p_b': ask.b,
      'p_answer': answer.name,
    });
    return _number((j as Map?)?['merge']);
  }

  Future<void> undo(int merge) =>
      _students.call('client_undo', {'p_merge': merge});

  /// Admins only.
  Future<List<MeaningTable>> columns() async => [
    for (final t in _maps(await _students.call('client_columns_list', {})))
      MeaningTable(_number(t['t'])!, '${t['table']}', [
        for (final c in _maps(t['columns']))
          (
            id: _number(c['id'])!,
            name: '${c['name']}',
            means: c['means'] as String?,
          ),
      ]),
  ];

  Future<void> setMeaning(int column, String? means) => _students.call(
    'client_column_set',
    {'p_field': column, 'p_means': means},
  );

  /// This record is someone else's.
  Future<void> apart(ClientRecord r) =>
      _students.call('client_apart', {'p_table': r.table, 'p_rec': r.rec});
}

/// What a column says about a client (the server's words for it).
const columnMeanings = <String, String>{
  'name': 'The client’s name',
  'phone': 'Their phone',
  'email': 'Their e-mail',
  'born': 'Date of birth',
  'contact': 'Who looks after them',
  'country': 'Country',
  'status': 'Status',
  'enquiry': 'Day of the enquiry',
  'applied': 'Day they applied',
  'offer': 'Day of the offer',
  'fees': 'Day the fees were paid',
  'coe': 'Day of the COE or CAS',
  'lodged': 'Day the visa was lodged',
  'decision': 'Day of the visa decision',
  'departed': 'Day they left',
};

/// A table with its columns, for an admin to say what each one means.
class MeaningTable {
  const MeaningTable(this.id, this.name, this.columns);

  final int id;
  final String name;
  final List<({int id, String name, String? means})> columns;

  int get known => columns.where((c) => c.means != null).length;
}

final clientFilesProvider = Provider<ClientFiles>(
  (ref) => ClientFiles(ref.watch(studentsProvider)),
);

/// By the student's record; read while their page is open.
final clientFileProvider = FutureProvider.autoDispose
    .family<ClientFile, String>(
      (ref, rec) => ref.read(clientFilesProvider).ofStudent(rec),
      retry: (_, _) => null,
    );

/// The names the signed-in person is asked about.
final clientQuestionsProvider = FutureProvider.autoDispose<List<ClientAsk>>(
  (ref) => ref.read(clientFilesProvider).questions(),
  retry: (_, _) => null,
);
