import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show ProviderBase, ProviderListenable;

import '../state/app_state.dart';
import 'cloud/cloud_api.dart' show CloudException;
import 'daily_reports_service.dart' show reportsChangedProvider;
import 'edit_queue.dart';
import 'grid_edits.dart';
import 'grid_tables.dart';
import 'uploads.dart';

/// Records of the Tables page linked to tasks (docs/tables.md). A task gets
/// its records with only their main fields, and one is changed here without
/// its table: that is only read as a whole, and kept in memory, once a
/// record is opened with everything in it.

/// The most records a task can have.
const maxTaskRecords = 20;

/// The records of one table that are linked to a task.
class TaskRecordTable {
  const TaskRecordTable({
    required this.id,
    required this.name,
    required this.data,
  });

  final int id;
  final String name;

  /// Only the linked records, and the fields that say most: the name first.
  final GridData data;

  factory TaskRecordTable.fromJson(Map<String, Object?> j) => TaskRecordTable(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    data: GridData.fromJson({...j, 'full': true}),
  );

  TaskRecordTable _with(GridData data) =>
      TaskRecordTable(id: id, name: name, data: data);
}

/// What a task is linked to: [other] are in tables that aren't open to the
/// person.
class TaskRecords {
  const TaskRecords({this.tables = const [], this.other = 0});
  final List<TaskRecordTable> tables;
  final int other;

  int get count => tables.fold(0, (n, t) => n + t.data.rows.length);
  bool get isEmpty => tables.isEmpty && other == 0;

  Set<(int, String)> get linked => {
    for (final t in tables)
      for (final r in t.data.rows) (t.id, r.rec),
  };

  factory TaskRecords.fromJson(Map<String, Object?> j) => TaskRecords(
    tables: [
      for (final t in j['tables'] as List? ?? const [])
        TaskRecordTable.fromJson((t as Map).cast()),
    ],
    other: (j['other'] as num?)?.toInt() ?? 0,
  );
}

/// A task linked to a record.
class RecordTask {
  const RecordTask({
    required this.id,
    required this.title,
    required this.person,
    required this.status,
    required this.review,
  });
  final int id;
  final String title;
  final String person;
  final ReportStatus status;
  final ReviewState review;

  bool get approved => review == ReviewState.approved;

  /// Where it is, in a word or two.
  String get state => switch (review) {
    ReviewState.approved => 'Approved',
    ReviewState.submitted => 'In review',
    ReviewState.returned => 'Returned',
    _ => status.label,
  };

  factory RecordTask.fromJson(Map<String, Object?> j) => RecordTask(
    id: (j['id'] as num).toInt(),
    title: '${j['title'] ?? ''}',
    person: '${j['user'] ?? ''}',
    status: ReportStatus.fromCode('${j['status'] ?? ''}'),
    review: ReviewState.fromCode(j['review'] as String?),
  );
}

/// The records of task [task], read when its panel opens.
final taskRecordsProvider = AsyncNotifierProvider.autoDispose
    .family<TaskRecordsNotifier, TaskRecords, int>(
      TaskRecordsNotifier.new,
      retry: (_, _) => null,
    );

class TaskRecordsNotifier extends AsyncNotifier<TaskRecords> {
  TaskRecordsNotifier(this.task);
  final int task;

  /// What the online database last said. What shows is this with the
  /// changes on their way and those waiting laid over it.
  TaskRecords? _base;

  /// Changes being sent now, oldest first, with their table.
  final _sending = <(int, GridEdit)>[];

  /// One at a time, so they arrive in the order they were made.
  Future<void> _line = Future.value();

  @override
  Future<TaskRecords> build() async {
    _base = null;
    if (ref.watch(currentUserProvider.select((u) => u?.id)) == null) {
      return const TaskRecords();
    }
    ref.listen(editQueueProvider, (before, now) {
      // One that waited was sent, or taken back: what's there now.
      final left = {for (final q in now) q.id};
      if (before?.any((q) => !left.contains(q.id) && _isHere(q)) ?? false) {
        _reload();
      }
      _show();
    });
    ref.listen(reportsChangedProvider, (_, _) => _reload());
    final read = _base = await _read();
    // One of them read before, as a whole: its changes since.
    for (final t in read.tables) {
      if (ref.exists(gridDataProvider(t.id))) {
        ref.read(gridDataProvider(t.id).notifier).refresh().ignore();
      }
    }
    return _laidOver(read);
  }

  bool _isHere(QueuedEdit q) =>
      q.area == EditArea.grid &&
      (_base?.tables.any((t) => t.id == q.params['p_table']) ?? false);

  Future<TaskRecords> _read() async => _of(
    await ref.read(gridServiceProvider).call('task_records', {
      'p_report': task,
    }),
  );

  static TaskRecords _of(Object? answer) =>
      TaskRecords.fromJson((answer as Map).cast());

  /// Quietly: what shows stays when it can't be read.
  Future<void> _reload() async {
    if (_base == null) return;
    try {
      _take(await _read());
    } catch (_) {
      // The next time, or when the task is opened again.
    }
  }

  /// [read] is what's there now, but for a record changed here since it
  /// was asked for.
  void _take(TaskRecords read) {
    if (!ref.mounted) return;
    final had = {for (final t in _base?.tables ?? const []) t.id: t.data};
    _base = TaskRecords(
      other: read.other,
      tables: [
        for (final t in read.tables)
          t._with(
            t.data.withRows([
              for (final r in t.data.rows)
                switch (had[t.id]?.rowByRec[r.rec]) {
                  final old? when old.version > r.version => old,
                  _ => r,
                },
            ]),
          ),
      ],
    );
    _show();
  }

  TaskRecords _laidOver(TaskRecords base) {
    final waiting = ref.read(editQueueProvider);
    return TaskRecords(
      other: base.other,
      tables: [
        for (final t in base.tables)
          t._with(
            gridWithEdits(t.data, [
              for (final e in [
                for (final q in waiting) ?GridEdit.of(q, t.id),
                for (final (table, e) in _sending)
                  if (table == t.id) e,
              ])
                if (!e.added) e,
            ]),
          ),
      ],
    );
  }

  void _show() {
    final base = _base;
    if (base != null && ref.mounted) state = AsyncData(_laidOver(base));
  }

  /// Links record [rec] of [table], or takes it off ([on] false).
  Future<void> link(int table, String rec, {bool on = true}) async {
    final read = _of(
      await ref.read(gridServiceProvider).call('task_record_set', {
        'p_report': task,
        'p_table': table,
        'p_rec': rec,
        'p_on': on,
      }),
    );
    if (!ref.mounted) return;
    ref.invalidate(recordTasksProvider((table: table, rec: rec)));
    _take(read);
  }

  /// Puts [to] in the cell of [f] in [row], a record of [table] as the
  /// person saw it: what someone else changed since is left alone, and
  /// comes back as a clash.
  Future<GridSaved> change(
    int table,
    GridRow row,
    GridField f,
    Object? to, {
    required String label,
  }) async {
    final value = to == false ? null : to;
    if (gridDataLoaded(ref.exists, ref.read, table)?.rowByRec[row.rec] !=
        null) {
      return ref
          .read(gridDataProvider(table).notifier)
          .change(
            row.rec,
            {f.key: value},
            label: label,
            shown: {f.key: row[f]},
          );
    }
    final queue = ref.read(editQueueProvider.notifier);
    final service = ref.read(gridServiceProvider);
    final params = <String, Object?>{
      'p_table': table,
      'p_rec': row.rec,
      'p_changes': {
        f.key: {'from': row[f], 'to': value},
      },
    };
    final sent = (table, GridEdit.save(row.rec, {f.key: value}));
    _sending.add(sent);
    _show();
    final turn = _line.then(
      (_) => queue.run<Map<String, Object?>>(
        area: EditArea.grid,
        rpc: 'grid_save',
        params: params,
        target: '$table/${row.rec}',
        label: label,
        online: () async =>
            (await service.call('grid_save', params) as Map).cast(),
      ),
    );
    _line = turn.then<void>((_) {}, onError: (_) {});
    try {
      final answer = await Uploads.track(() => turn);
      if (answer == null) {
        return (waiting: true, clashes: const <String, Object?>{}, cells: null);
      }
      final now = (answer['row'] as Map?)?.cast<String, Object?>();
      if (now != null) _took(table, now);
      // A tag was made: its field is read again.
      if (GridChoice.asks(value)) await _reload();
      return (
        waiting: false,
        clashes: (answer['conflicts'] as Map? ?? const {})
            .cast<String, Object?>(),
        cells: (now?['cells'] as Map?)?.cast<String, Object?>(),
      );
    } finally {
      _sending.remove(sent);
      _show();
    }
  }

  /// A record as the online database just gave it.
  void _took(int table, Map<String, Object?> row) {
    if (!ref.mounted) return;
    // The whole table was read meanwhile.
    if (ref.exists(gridDataProvider(table))) {
      ref.read(gridDataProvider(table).notifier).took(row);
    }
    final base = _base;
    if (base == null) return;
    final now = GridRow.fromJson(row);
    _base = TaskRecords(
      other: base.other,
      tables: [
        for (final t in base.tables)
          if (t.id != table)
            t
          else
            t._with(
              // In its place: they're in the order they were linked.
              t.data.withRows([
                for (final r in t.data.rows)
                  r.rec == now.rec && r.version <= now.version
                      ? r.withCells({
                          for (final f in t.data.fields) f.key: ?now[f],
                        }, version: now.version)
                      : r,
              ]),
            ),
      ],
    );
  }
}

/// Table [table] as this device has it, if it was read as a whole: never
/// reads it. ([exists] and [read] of a widget's or a provider's ref.)
GridData? gridDataLoaded(
  bool Function(ProviderBase<Object?>) exists,
  AsyncValue<GridData> Function(ProviderListenable<AsyncValue<GridData>>) read,
  int table,
) => exists(gridDataProvider(table))
    ? gridDataShown(read(gridDataProvider(table)))
    : null;

/// The tasks linked to a record that the person may see: open ones first.
final recordTasksProvider = FutureProvider.autoDispose
    .family<List<RecordTask>, ({int table, String rec})>((ref, at) async {
      ref.watch(reportsChangedProvider);
      final answer = await ref.watch(gridServiceProvider).call(
        'grid_record_tasks',
        {'p_table': at.table, 'p_rec': at.rec},
      );
      return [
        for (final t in answer as List? ?? const [])
          RecordTask.fromJson((t as Map).cast()),
      ];
    }, retry: (_, _) => null);

/// What went wrong with a task's records, in words.
String describeTaskRecordError(Object e) => switch (e) {
  CloudException(code: 'too_many_records') =>
    'A task can have up to $maxTaskRecords links to Airtable.',
  CloudException(code: 'unknown_report') =>
    'That task was deleted, or isn’t one you can see.',
  _ => describeGridError(e),
};
