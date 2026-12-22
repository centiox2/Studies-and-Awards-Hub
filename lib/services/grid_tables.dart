import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/settings/users_section.dart' show describeAccountError;
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'grid_view_config.dart';

/// The tables that take over from Airtable (docs/tables.md): what they
/// hold, and reading them from the online database.

/// What a column holds. The online database knows these by [code].
enum GridType {
  text('text'),
  longText('long_text'),
  number('number'),
  money('money'),
  date('date'),
  datetime('datetime'),
  checkbox('checkbox'),
  choice('choice'),
  choices('choices'),
  email('email'),
  phone('phone'),
  people('people'),
  files('files'),
  links('links');

  const GridType(this.code);
  final String code;

  /// One this version doesn't know shows as text.
  static GridType fromCode(Object? code) =>
      values.firstWhere((t) => t.code == code, orElse: () => text);

  bool get isNumber => this == number || this == money;
  bool get isDate => this == date || this == datetime;
  bool get isChoice => this == choice || this == choices;
}

/// One option of a choice column.
class GridChoice {
  const GridChoice(this.id, this.name, this.color, {this.gone = false});
  final String id;
  final String name;

  /// As Airtable names it ("blueLight2"); may be empty.
  final String color;

  /// No longer offered; records that have it keep it.
  final bool gone;
}

class GridField {
  GridField({
    required this.id,
    required this.name,
    required this.type,
    this.options = const {},
    this.sensitive = false,
  });

  final int id;
  final String name;
  final GridType type;
  final Map<String, Object?> options;

  /// Only sent to those who manage the table.
  final bool sensitive;

  /// The cells' key.
  late final String key = '$id';

  /// A choice column's options by id, in their order.
  late final Map<String, GridChoice> choices = {
    for (final c in (options['choices'] as List? ?? const []))
      if (c is Map)
        '${c['id']}': GridChoice(
          '${c['id']}',
          '${c['name'] ?? ''}',
          '${c['color'] ?? ''}',
          gone: c['gone'] == true,
        ),
  };

  /// Where each option comes in the column's own order, for sorting.
  late final Map<String, int> choiceOrder = {
    for (final (i, id) in choices.keys.indexed) id: i,
  };

  int? get precision => (options['precision'] as num?)?.toInt();
  String get currency => '${options['currency'] ?? ''}';

  factory GridField.fromJson(Map<String, Object?> j) => GridField(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    type: GridType.fromCode(j['type']),
    options: (j['options'] as Map? ?? const {}).cast<String, Object?>(),
    sensitive: j['sensitive'] == true,
  );
}

class GridRow {
  const GridRow({
    required this.rec,
    required this.position,
    required this.cells,
    this.updatedAt,
  });

  /// The record's id ("rec…"), the same as in Airtable.
  final String rec;
  final double position;

  /// By [GridField.key]; an empty cell isn't there.
  final Map<String, Object?> cells;
  final DateTime? updatedAt;

  Object? operator [](GridField f) => cells[f.key];

  factory GridRow.fromJson(Map<String, Object?> j) => GridRow(
    rec: '${j['rec']}',
    position: (j['pos'] as num?)?.toDouble() ?? 0,
    cells: (j['cells'] as Map? ?? const {}).cast<String, Object?>(),
    updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal(),
  );
}

/// A view saved under a name: filters, sorting, grouping, columns.
class GridSavedView {
  const GridSavedView({
    required this.id,
    required this.name,
    required this.shared,
    required this.config,
  });
  final int id;
  final String name;

  /// Everyone who sees the table has it (managers save these).
  final bool shared;
  final GridViewConfig config;

  factory GridSavedView.fromJson(Map<String, Object?> j) => GridSavedView(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    shared: j['shared'] == true,
    config: GridViewConfig.fromJson(
      (j['config'] as Map? ?? const {}).cast<String, Object?>(),
    ),
  );
}

/// A table the person may see.
class GridTable {
  const GridTable({
    required this.id,
    required this.name,
    this.group = '',
    this.fromAirtable = false,
    this.level = 1,
    this.archived = false,
    this.records = 0,
  });

  final int id;
  final String name;
  final String group;

  /// Airtable is still in charge: read-only here.
  final bool fromAirtable;

  /// What the person may do: 1 see, 2 edit, 3 manage.
  final int level;
  final bool archived;
  final int records;

  factory GridTable.fromJson(Map<String, Object?> j) => GridTable(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    group: '${j['group'] ?? ''}'.trim(),
    fromAirtable: j['source'] == 'airtable',
    level: (j['level'] as num?)?.toInt() ?? 1,
    archived: j['archived'] == true,
    records: (j['records'] as num?)?.toInt() ?? 0,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'group': group,
    'source': fromAirtable ? 'airtable' : 'app',
    'level': level,
    'archived': archived,
    'records': records,
  };
}

/// One table's columns, views and records.
class GridData {
  GridData({
    required this.version,
    required this.stamp,
    required this.level,
    required this.fromAirtable,
    required this.fields,
    required this.views,
    required this.rows,
  });

  /// What the online database is told, to send only what's newer.
  final int version;
  final String stamp;

  final int level;
  final bool fromAirtable;
  final List<GridField> fields;
  final List<GridSavedView> views;

  /// In the table's own order.
  final List<GridRow> rows;

  /// The first column: the record's name.
  GridField? get nameField => fields.firstOrNull;

  late final Map<int, GridField> fieldById = {for (final f in fields) f.id: f};
  late final Map<String, GridRow> rowByRec = {for (final r in rows) r.rec: r};

  /// What grid_read answered, on top of [old] when it sent only changes.
  factory GridData.fromJson(Map<String, Object?> j, [GridData? old]) {
    List<Map<String, Object?>> list(String k) => [
      for (final x in (j[k] as List? ?? const []))
        (x as Map).cast<String, Object?>(),
    ];
    final sent = [for (final r in list('rows')) GridRow.fromJson(r)];
    var rows = sent;
    if (j['full'] != true && old != null) {
      final gone = {for (final g in (j['gone'] as List? ?? const [])) '$g'};
      if (sent.isEmpty && gone.isEmpty) {
        rows = old.rows;
      } else {
        final byRec = {for (final r in old.rows) r.rec: r};
        gone.forEach(byRec.remove);
        for (final r in sent) {
          byRec[r.rec] = r;
        }
        final indexed = byRec.values.indexed.toList()
          ..sort((a, b) {
            final c = a.$2.position.compareTo(b.$2.position);
            return c != 0 ? c : a.$1.compareTo(b.$1);
          });
        rows = [for (final (_, r) in indexed) r];
      }
    }
    return GridData(
      version: (j['version'] as num?)?.toInt() ?? 0,
      stamp: '${j['stamp'] ?? ''}',
      level: (j['level'] as num?)?.toInt() ?? 1,
      fromAirtable: j['source'] == 'airtable',
      fields: [for (final f in list('fields')) GridField.fromJson(f)],
      views: [for (final v in list('views')) GridSavedView.fromJson(v)],
      rows: rows,
    );
  }
}

/// A change in a record's history.
class GridChange {
  const GridChange({
    required this.action,
    required this.who,
    required this.at,
    required this.before,
    required this.after,
  });

  /// added, changed, deleted or restored.
  final String action;
  final String who;
  final DateTime at;

  /// Only the cells that changed.
  final Map<String, Object?> before;
  final Map<String, Object?> after;

  factory GridChange.fromJson(Map<String, Object?> j) => GridChange(
    action: '${j['action']}',
    who: '${j['who'] ?? ''}',
    at: DateTime.parse('${j['at']}').toLocal(),
    before: (j['before'] as Map? ?? const {}).cast<String, Object?>(),
    after: (j['after'] as Map? ?? const {}).cast<String, Object?>(),
  );
}

/// How a table's copy from Airtable is doing (admins).
class GridImportStatus {
  const GridImportStatus({
    required this.table,
    this.copiedAt,
    this.error,
    this.waiting = false,
    this.records,
    this.cells,
    this.differences,
    this.sample = const [],
    this.cleanDays = 0,
  });

  final int table;
  final DateTime? copiedAt;
  final String? error;

  /// A copy was asked for and hasn't run yet.
  final bool waiting;

  /// The last comparison: how much was compared, and what differed.
  final int? records;
  final int? cells;
  final int? differences;
  final List<({String rec, String column})> sample;

  /// Days in a row without a difference.
  final int cleanDays;

  factory GridImportStatus.fromJson(Map<String, Object?> j) => GridImportStatus(
    table: (j['table'] as num).toInt(),
    copiedAt: DateTime.tryParse('${j['last_ok_at'] ?? ''}')?.toLocal(),
    error: j['error'] as String?,
    waiting: j['waiting'] == true,
    records: (j['records'] as num?)?.toInt(),
    cells: (j['cells'] as num?)?.toInt(),
    differences: (j['differences'] as num?)?.toInt(),
    sample: [
      for (final s in (j['sample'] as List? ?? const []))
        if (s is Map) (rec: '${s['rec']}', column: '${s['column']}'),
    ],
    cleanDays: (j['clean_days'] as num?)?.toInt() ?? 0,
  );
}

/// The tables online, as the signed-in person.
class GridService {
  GridService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  static List<Map<String, Object?>> _list(Object? v) => [
    for (final x in (v as List? ?? const []))
      (x as Map).cast<String, Object?>(),
  ];

  Future<List<GridTable>> tables() async => [
    for (final t in _list(await _call('grid_list'))) GridTable.fromJson(t),
  ];

  /// All of [table], or what changed since [old].
  Future<GridData> read(int table, [GridData? old]) async {
    final j = await _call('grid_read', {
      'p_table': table,
      if (old != null) ...{'p_since': old.version, 'p_stamp': old.stamp},
    });
    return GridData.fromJson((j as Map).cast<String, Object?>(), old);
  }

  Future<List<GridChange>> history(int table, String rec) async => [
    for (final h in _list(
      await _call('grid_record_history', {'p_table': table, 'p_rec': rec}),
    ))
      GridChange.fromJson(h),
  ];

  /// Saves a view (a new one without [id]) and returns its id.
  Future<int> saveView(
    int table, {
    int? id,
    required String name,
    required bool shared,
    required GridViewConfig config,
  }) async => (await _call('grid_view_save', {
    'p_table': table,
    'p': {'id': ?id, 'name': name, 'shared': shared, 'config': config.toJson()},
  }) as num).toInt();

  Future<void> deleteView(int table, int id) =>
      _call('grid_view_delete', {'p_table': table, 'p_id': id});

  Future<List<GridImportStatus>> importStatus() async => [
    for (final s in _list(await _call('grid_import_status')))
      GridImportStatus.fromJson(s),
  ];

  /// Asks for [table] to be copied from Airtable again (within a minute).
  Future<void> importNow(int table) =>
      _call('grid_import_now', {'p_table': table});
}

final gridServiceProvider = Provider<GridService>(
  (ref) =>
      GridService(ref.read(cloudSyncProvider.notifier).callAsUserWhenReady),
);

/// The tables the signed-in person may see: none hides the Tables page.
/// The last list is kept on this device, so the page is in the menu
/// straight away (and offline).
final gridTablesProvider =
    AsyncNotifierProvider<GridTablesNotifier, List<GridTable>>(
      GridTablesNotifier.new,
      // Offline at the first start: tried again, so the page still comes. Not
      // after the server's answer, nor while syncing is off (StateError).
      retry: (count, error) =>
          error is CloudException || error is StateError || count >= 3
          ? null
          : Duration(seconds: 5 << count),
    );

class GridTablesNotifier extends AsyncNotifier<List<GridTable>> {
  int? _me;

  /// The last read didn't work: read again once back online.
  bool _failed = false;

  static String _cacheKey(int me) => 'tables.list.user.$me';

  @override
  FutureOr<List<GridTable>> build() {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    _me = me;
    if (!ref.watch(accountsEnabledProvider) || me == null) return const [];
    ref.listen(cloudSyncProvider.select((s) => s.phase), (before, now) {
      if (before != now && now == SyncPhase.live && _failed) refresh();
    });
    final cached = _readCache(me);
    if (cached == null) return _fetch(me);
    unawaited(refresh());
    return cached;
  }

  Future<List<GridTable>> _fetch(int me) async {
    try {
      final list = await ref.read(gridServiceProvider).tables();
      _failed = false;
      if (ref.mounted) _writeCache(me, list);
      return list;
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }

  /// Reads the list again; offline, the one here stays.
  Future<void> refresh() async {
    final me = _me;
    if (me == null) return;
    try {
      final list = await _fetch(me);
      if (ref.mounted && _me == me) state = AsyncData(list);
    } catch (_) {
      // Offline, or a server without tables yet.
    }
  }

  List<GridTable>? _readCache(int me) {
    try {
      final raw = ref.read(uiPrefProvider).get(_cacheKey(me));
      if (raw == null) return null;
      return [
        for (final t in jsonDecode(raw) as List)
          GridTable.fromJson((t as Map).cast<String, Object?>()),
      ];
    } catch (_) {
      return null; // No database (some tests) or unreadable.
    }
  }

  void _writeCache(int me, List<GridTable> list) {
    try {
      ref
          .read(uiPrefProvider)
          .set(_cacheKey(me), jsonEncode([for (final t in list) t.toJson()]));
    } catch (_) {
      // Kept in memory only.
    }
  }
}

/// One table's columns and records, kept in memory while signed in.
final gridDataProvider =
    AsyncNotifierProvider.family<GridDataNotifier, GridData, int>(
      GridDataNotifier.new,
      retry: (_, _) => null,
    );

class GridDataNotifier extends AsyncNotifier<GridData> {
  GridDataNotifier(this.table);
  final int table;

  Future<void>? _refreshing;

  @override
  Future<GridData> build() {
    // Another person starts afresh: they may see less.
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) throw CloudException('not_signed_in');
    return ref.read(gridServiceProvider).read(table);
  }

  /// Reads what changed. Throws when it can't, keeping what's shown; a
  /// table the person may no longer see goes at once.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final old = state.value;
    if (old == null) {
      ref.invalidateSelf();
      await future;
      return;
    }
    final me = ref.read(currentUserProvider)?.id;
    try {
      final next = await ref.read(gridServiceProvider).read(table, old);
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      state = AsyncData(next);
    } catch (e, s) {
      if (ref.mounted && e is CloudException && e.code == 'unknown_table') {
        state = AsyncError(e, s);
        unawaited(ref.read(gridTablesProvider.notifier).refresh());
      }
      rethrow;
    }
  }
}

/// What may be shown of a table: what was last read, also when a refresh
/// failed, but nothing once the table was taken away from the person (an
/// error keeps the value before it).
GridData? gridDataShown(AsyncValue<GridData> v) => switch (v.error) {
  CloudException(code: 'unknown_table' || 'not_signed_in') => null,
  _ => v.value,
};

/// How the copies from Airtable are doing, by table (admins only).
final gridImportStatusProvider =
    FutureProvider.autoDispose<Map<int, GridImportStatus>>(
      (ref) async => {
        for (final s in await ref.watch(gridServiceProvider).importStatus())
          s.table: s,
      },
      retry: (_, _) => null,
    );

/// A short, plain message for something that went wrong with a table.
String describeGridError(Object e) =>
    switch (e is CloudException ? e.code : '') {
      'unknown_table' => 'This table isn’t open to you any more.',
      'not_allowed' => 'You can’t do that in this table.',
      'unknown_view' => 'That view was removed.',
      'too_many_views' => 'There can be up to 50 views. Remove one first.',
      'bad_name' => 'Give it a name of up to 80 letters.',
      'needs_update' ||
      'PGRST202' => 'Tables need the online database update. Ask an admin.',
      _ => describeAccountError(e),
    };

/// What stopped a copy from Airtable, in words.
String describeGridImportError(String code) => switch (code) {
  'airtable_token_rejected' => 'Airtable no longer accepts the app’s key.',
  'airtable_not_found' => 'The table isn’t in Airtable any more.',
  'airtable_limit' => 'Airtable was busy. It is tried again.',
  'airtable_too_few' =>
    'Airtable sent far fewer records than before, so nothing was changed.',
  _ => 'Reading Airtable failed ($code).',
};
