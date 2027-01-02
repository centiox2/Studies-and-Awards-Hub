import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/settings/users_section.dart' show describeAccountError;
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'edit_queue.dart';
import 'grid_edits.dart';
import 'grid_view_config.dart';
import 'opened_notes.dart';
import 'uploads.dart';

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

/// A file in a cell. Where it is stays online: it's opened by asking.
class GridFile {
  const GridFile({
    required this.id,
    required this.name,
    this.size = 0,
    this.mime = '',
  });
  final String id;
  final String name;
  final int size;
  final String mime;

  /// The files a cell holds.
  static List<GridFile> of(Object? cell) => [
    for (final x in cell is List ? cell : const [])
      if (x is Map)
        GridFile(
          id: '${x['id'] ?? ''}',
          name: '${x['name'] ?? 'File'}',
          size: (x['size'] as num?)?.toInt() ?? 0,
          mime: '${x['type'] ?? ''}',
        ),
  ];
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

  /// One that isn't there yet. The online database makes it when a cell
  /// that has it is saved, and gives it an id of its own.
  factory GridChoice.fresh(String name, String color) =>
      GridChoice('$_asked$color:$name', name, color);

  /// [id] as [GridChoice.fresh] made it, or null: some other id.
  static GridChoice? asked(String id) {
    if (!id.startsWith(_asked)) return null;
    final at = id.indexOf(':', _asked.length);
    return at < 0
        ? null
        : GridChoice(id, id.substring(at + 1), id.substring(_asked.length, at));
  }

  /// Whether [cell] has one that isn't there yet.
  static bool asks(Object? cell) => cell is List
      ? cell.any((id) => asked('$id') != null)
      : cell is String && asked(cell) != null;

  static const _asked = 'new:';
}

class GridField {
  GridField({
    required this.id,
    required this.name,
    required this.type,
    this.options = const {},
    this.sensitive = false,
    this.locked = false,
  });

  final int id;
  final String name;
  final GridType type;
  final Map<String, Object?> options;

  /// Only sent to those who manage the table.
  final bool sensitive;

  /// Its cells are changed in Airtable only: files, and what Airtable
  /// fills in itself.
  final bool locked;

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

  /// The option called [id], also one still being made.
  GridChoice? choice(String id) => choices[id] ?? GridChoice.asked(id);

  /// Where each option comes in the column's own order, for sorting.
  late final Map<String, int> choiceOrder = {
    for (final (i, id) in choices.keys.indexed) id: i,
  };

  int? get precision => (options['precision'] as num?)?.toInt();
  String get currency => '${options['currency'] ?? ''}';

  /// The table a link column leads to.
  int? get linkTable =>
      type == GridType.links ? (options['table'] as num?)?.toInt() : null;

  /// A link column meant for one record at a time.
  bool get single => options['single'] == true;

  /// [airtable]: of a table Airtable is in charge of.
  factory GridField.fromJson(Map<String, Object?> j, {bool airtable = false}) {
    final type = GridType.fromCode(j['type']);
    final options = (j['options'] as Map? ?? const {}).cast<String, Object?>();
    return GridField(
      id: (j['id'] as num).toInt(),
      name: '${j['name'] ?? ''}',
      type: type,
      options: options,
      sensitive: j['sensitive'] == true,
      locked: airtable && (options['locked'] == true || type == GridType.files),
    );
  }
}

class GridRow {
  const GridRow({
    required this.rec,
    required this.position,
    required this.cells,
    this.updatedAt,
    this.version = 0,
  });

  /// The record's id ("rec…"), the same as in Airtable.
  final String rec;
  final double position;

  /// By [GridField.key]; an empty cell isn't there.
  final Map<String, Object?> cells;
  final DateTime? updatedAt;

  /// The table's version when it last changed (0: not online yet).
  final int version;

  GridRow withCells(Map<String, Object?> cells, {int? version}) => GridRow(
    rec: rec,
    position: position,
    cells: cells,
    updatedAt: updatedAt,
    version: version ?? this.version,
  );

  Object? operator [](GridField f) => cells[f.key];

  factory GridRow.fromJson(Map<String, Object?> j) => GridRow(
    rec: '${j['rec']}',
    position: (j['pos'] as num?)?.toDouble() ?? 0,
    cells: (j['cells'] as Map? ?? const {}).cast<String, Object?>(),
    updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal(),
    version: (j['v'] as num?)?.toInt() ?? 0,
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
    this.practiceOf,
    this.description = '',
    this.hidden = false,
  });

  final int id;
  final String name;
  final String group;

  /// What it's for, in a few words; Airtable's own when it's there too.
  final String description;

  /// Left out of the tabs for everyone; the list of all tables has it.
  final bool hidden;

  /// In Airtable too: what's changed here is changed there.
  final bool fromAirtable;

  /// What the person may do: 1 see, 2 edit, 3 manage.
  final int level;
  final bool archived;
  final int records;

  /// The table this is a practice copy of.
  final int? practiceOf;

  factory GridTable.fromJson(Map<String, Object?> j) => GridTable(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    group: '${j['group'] ?? ''}'.trim(),
    fromAirtable: j['source'] == 'airtable',
    level: (j['level'] as num?)?.toInt() ?? 1,
    archived: j['archived'] == true,
    records: (j['records'] as num?)?.toInt() ?? 0,
    practiceOf: (j['practice_of'] as num?)?.toInt(),
    description: '${j['description'] ?? ''}'.trim(),
    hidden: j['hidden'] == true,
  );

  GridTable withHidden(bool hidden) =>
      GridTable.fromJson({...toJson(), 'hidden': hidden});

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'group': group,
    'source': fromAirtable ? 'airtable' : 'app',
    'level': level,
    'archived': archived,
    'records': records,
    'practice_of': practiceOf,
    'description': description,
    'hidden': hidden,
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
    this.head = '',
  });

  /// Everything but the records, as it was sent: tells whether a refresh
  /// brought anything new.
  final String head;

  /// What the online database is told, to send only what's newer.
  final int version;
  final String stamp;

  final int level;
  final bool fromAirtable;
  final List<GridField> fields;
  final List<GridSavedView> views;

  /// In the table's own order.
  final List<GridRow> rows;

  /// Whether the person may add and change its records.
  bool get mayEdit => level >= 2;

  /// Whether they may delete them, and put them back. Never in Airtable.
  bool get mayDelete => level >= 2 && !fromAirtable;

  /// Whether they may change its columns and choices here. Of a table
  /// Airtable is in charge of, only who sees a column ([level] 3).
  bool get mayManage => level >= 3 && !fromAirtable;

  /// Whether they may add columns: in Airtable as well, when it is there.
  bool get mayAddFields => level >= 3;

  GridData withRows(List<GridRow> rows) => GridData(
    version: version,
    stamp: stamp,
    level: level,
    fromAirtable: fromAirtable,
    fields: fields,
    views: views,
    rows: rows,
    head: head,
  );

  /// With [row] as the online database just gave it (or without it).
  GridData withRow(GridRow row, {bool gone = false}) {
    final old = rowByRec[row.rec];
    if (old != null && old.version > row.version) return this;
    return withRows(
      _inOrder([
        for (final r in rows)
          if (r.rec != row.rec) r,
        if (!gone) row,
      ]),
    );
  }

  static List<GridRow> _inOrder(Iterable<GridRow> rows) {
    final indexed = rows.indexed.toList()
      ..sort((a, b) {
        final c = a.$2.position.compareTo(b.$2.position);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    return [for (final (_, r) in indexed) r];
  }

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
    final version = (j['version'] as num?)?.toInt() ?? 0;
    if (j['full'] != true && old != null) {
      final gone = {for (final g in (j['gone'] as List? ?? const [])) '$g'};
      if (sent.isEmpty && gone.isEmpty) {
        rows = old.rows;
      } else {
        final byRec = {for (final r in old.rows) r.rec: r};
        gone.forEach(byRec.remove);
        for (final r in sent) {
          // One saved from here since it was read is newer.
          if (r.version < (byRec[r.rec]?.version ?? 0)) continue;
          byRec[r.rec] = r;
        }
        rows = _inOrder(byRec.values);
      }
    }
    final head = jsonEncode([
      for (final k in const ['stamp', 'level', 'source', 'fields', 'views'])
        j[k],
    ]);
    if (old != null && old.head == head) {
      // Nothing new: the same one, so nothing is worked out again.
      if (identical(rows, old.rows) && version == old.version) return old;
      return GridData(
        version: version,
        stamp: old.stamp,
        level: old.level,
        fromAirtable: old.fromAirtable,
        fields: old.fields,
        views: old.views,
        rows: rows,
        head: head,
      );
    }
    return GridData(
      version: version,
      stamp: '${j['stamp'] ?? ''}',
      level: (j['level'] as num?)?.toInt() ?? 1,
      fromAirtable: j['source'] == 'airtable',
      fields: [
        for (final f in list('fields'))
          GridField.fromJson(f, airtable: j['source'] == 'airtable'),
      ],
      views: [for (final v in list('views')) GridSavedView.fromJson(v)],
      rows: rows,
      head: head,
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

/// Who a table is given to: one person, role or department, or everyone.
enum GridAccessKind { everyone, department, role, person }

/// Someone a table can be given to. [id] is 0 for everyone.
typedef GridAccessWho = ({GridAccessKind kind, int id});

/// A person, as far as giving them a table goes. Admins aren't among them:
/// they manage every table.
class GridAccessPerson {
  const GridAccessPerson({
    required this.id,
    required this.name,
    this.director = false,
    this.roleId,
    this.departmentId,
  });
  final int id;
  final String name;

  /// Only ever sees, whatever they are given.
  final bool director;
  final int? roleId;
  final int? departmentId;

  factory GridAccessPerson.fromJson(Map<String, Object?> j) => GridAccessPerson(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    director: j['role'] == 'director',
    roleId: (j['role_id'] as num?)?.toInt(),
    departmentId: (j['department_id'] as num?)?.toInt(),
  );
}

/// Who has a table (level 1 see, 2 edit, 3 manage), and everyone it can be
/// given to.
class GridAccess {
  const GridAccess({
    required this.rules,
    required this.people,
    required this.roles,
    required this.departments,
  });

  final Map<GridAccessWho, int> rules;
  final List<GridAccessPerson> people;

  /// Names by id, in order.
  final Map<int, String> roles;
  final Map<int, String> departments;

  static const everyone = (kind: GridAccessKind.everyone, id: 0);

  /// What [p] may do with [rules]: the most any of them gives (0 nothing).
  static int levelOf(GridAccessPerson p, Map<GridAccessWho, int> rules) {
    var most = 0;
    for (final MapEntry(key: who, :value) in rules.entries) {
      final theirs = switch (who.kind) {
        GridAccessKind.everyone => true,
        GridAccessKind.department => who.id == p.departmentId,
        GridAccessKind.role => who.id == p.roleId,
        GridAccessKind.person => who.id == p.id,
      };
      if (theirs && value > most) most = value;
    }
    return p.director && most > 1 ? 1 : most;
  }

  static List<Map<String, Object?>> rulesJson(Map<GridAccessWho, int> rules) =>
      [
        for (final MapEntry(key: who, :value) in rules.entries)
          {
            switch (who.kind) {
              GridAccessKind.everyone => 'everyone',
              GridAccessKind.department => 'department',
              GridAccessKind.role => 'role',
              GridAccessKind.person => 'user',
            }: who.kind == GridAccessKind.everyone
                ? true
                : who.id,
            'level': value,
          },
      ];

  factory GridAccess.fromJson(Map<String, Object?> j) {
    List<Map<String, Object?>> list(String k) => [
      for (final x in (j[k] as List? ?? const []))
        (x as Map).cast<String, Object?>(),
    ];
    Map<int, String> names(String k) => {
      for (final x in list(k)) (x['id'] as num).toInt(): '${x['name'] ?? ''}',
    };
    GridAccessWho who(Map<String, Object?> r) {
      for (final (key, kind) in [
        ('user', GridAccessKind.person),
        ('role', GridAccessKind.role),
        ('department', GridAccessKind.department),
      ]) {
        if (r[key] case final num id) return (kind: kind, id: id.toInt());
      }
      return everyone;
    }

    final rules = <GridAccessWho, int>{};
    for (final r in list('rules')) {
      final level = (r['level'] as num).toInt();
      // Given twice: the most counts.
      rules.update(who(r), (v) => v > level ? v : level, ifAbsent: () => level);
    }
    return GridAccess(
      rules: rules,
      people: [for (final p in list('people')) GridAccessPerson.fromJson(p)],
      roles: names('roles'),
      departments: names('departments'),
    );
  }
}

/// A column that was taken away, which can be put back.
typedef GridDeletedField = ({GridField field, int records, DateTime at});

/// Moving a table from Airtable to the app: whether it's ready, or how it
/// went ([GridService.moveStatus]).
class GridMove {
  const GridMove({
    required this.moved,
    this.group = const [],
    this.blocks = const [],
    this.changedThere,
    this.at,
    this.until,
    this.who = '',
    this.kept = 0,
    this.waiting = 0,
    this.refused = 0,
    this.error,
    this.checkedAt,
    this.checking = false,
    this.checkError,
    this.differences,
    this.sample = const [],
  });

  /// The app is in charge.
  final bool moved;

  /// The tables that go together, this one first.
  final List<({int id, String name})> group;

  /// What keeps it where it is: a code, the table, and how many.
  final List<({String code, String table, int n})> blocks;

  /// When someone last changed something in Airtable itself.
  final DateTime? changedThere;

  /// Moved: when, by whom, and until when changes are sent to Airtable.
  final DateTime? at;
  final DateTime? until;
  final String who;

  /// Records in the copy made right before.
  final int kept;

  /// Records still to be sent, and those of them Airtable refused.
  final int waiting;
  final int refused;
  final String? error;

  /// The last comparison with Airtable.
  final DateTime? checkedAt;
  final bool checking;
  final String? checkError;
  final int? differences;
  final List<({String rec, String column})> sample;

  static DateTime? _time(Object? v) =>
      DateTime.tryParse('${v ?? ''}')?.toLocal();

  static int _count(Object? v) => (v as num?)?.toInt() ?? 0;

  factory GridMove.fromJson(Map<String, Object?> j) {
    final m = (j['move'] as Map?)?.cast<String, Object?>() ?? const {};
    return GridMove(
      moved: j['source'] == 'app',
      group: [
        for (final t in j['group'] as List? ?? const [])
          if (t is Map) (id: _count(t['id']), name: '${t['name']}'),
      ],
      blocks: [
        for (final b in j['blocks'] as List? ?? const [])
          if (b is Map)
            (code: '${b['code']}', table: '${b['table']}', n: _count(b['n'])),
      ],
      changedThere: _time(j['changed_there']),
      at: _time(m['at']),
      until: _time(m['until']),
      who: '${m['who'] ?? ''}',
      kept: _count(m['backup']),
      waiting: _count(m['waiting']),
      refused: _count(m['refused']),
      error: m['error'] as String?,
      checkedAt: _time(m['checked_at']),
      checking: m['checking'] == true,
      checkError: m['check_error'] as String?,
      differences: (m['differences'] as num?)?.toInt(),
      sample: [
        for (final s in m['sample'] as List? ?? const [])
          if (s is Map) (rec: '${s['rec']}', column: '${s['column']}'),
      ],
    );
  }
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
    this.files = 0,
    this.filesLeft = 0,
    this.filesFailed = const [],
    this.drive = false,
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

  /// The files on its records, how many of them aren't in Google Drive
  /// yet, and (the first few) the ones that couldn't be copied.
  final int files;
  final int filesLeft;
  final List<({String rec, String name, String error})> filesFailed;

  /// Google Drive is connected.
  final bool drive;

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
    files: (j['files'] as num?)?.toInt() ?? 0,
    filesLeft: (j['files_left'] as num?)?.toInt() ?? 0,
    filesFailed: [
      for (final f in (j['files_failed'] as List? ?? const []))
        if (f is Map)
          (rec: '${f['rec']}', name: '${f['name']}', error: '${f['error']}'),
    ],
    drive: j['drive'] == true,
  );
}

/// The tables online, as the signed-in person.
class GridService {
  GridService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Any of the tables' online functions.
  Future<Object?> call(String name, Map<String, Object?> params) =>
      _call(name, params);

  static List<Map<String, Object?>> _list(Object? v) => [
    for (final x in (v as List? ?? const []))
      (x as Map).cast<String, Object?>(),
  ];

  Future<List<GridTable>> tables() async => [
    for (final t in _list(await _call('grid_list'))) GridTable.fromJson(t),
  ];

  /// All of [table], or what changed since [old].
  Future<GridData> read(int table, [GridData? old]) async =>
      GridData.fromJson(await changes(table, old), old);

  /// What the online database answers to [read], as it came.
  Future<Map<String, Object?>> changes(int table, [GridData? old]) async =>
      (await _call('grid_read', {
        'p_table': table,
        if (old != null) ...{'p_since': old.version, 'p_stamp': old.stamp},
      }) as Map).cast<String, Object?>();

  Future<List<GridChange>> history(int table, String rec) async => [
    for (final h in _list(
      await _call('grid_record_history', {'p_table': table, 'p_rec': rec}),
    ))
      GridChange.fromJson(h),
  ];

  /// Deleted records, the latest first (200 at most).
  Future<List<(GridRow, DateTime)>> deleted(int table) async => [
    for (final r in _list(await _call('grid_deleted', {'p_table': table})))
      (GridRow.fromJson(r), DateTime.parse('${r['deleted_at']}').toLocal()),
  ];

  /// Makes a practice copy of [table], or starts the one there is again.
  /// Its id comes back.
  Future<int> makePractice(int table) async =>
      (await _call('grid_practice_make', {'p_table': table}) as num).toInt();

  Future<void> removePractice(int table) =>
      _call('grid_practice_remove', {'p_table': table});

  /// Adds a column (no 'id' in [p]) or changes one: only what [p] names.
  /// Its id comes back.
  Future<int> saveField(int table, Map<String, Object?> p) async =>
      (await _call('grid_field_save', {'p_table': table, 'p': p}) as num)
          .toInt();

  /// Adds a column to a table that is in Airtable too: made there first.
  Future<int> addField(int table, Map<String, Object?> p) async =>
      switch (await _call('grid_field_add', {'p_table': table, 'p': p})) {
        final num id => id.toInt(),
        // Airtable didn't answer: it may be there all the same.
        _ => throw CloudException('airtable_unsure'),
      };

  /// Puts the columns in the order of [ids]; the first one stays first.
  Future<void> orderFields(int table, List<int> ids) =>
      _call('grid_fields_order', {'p_table': table, 'p_ids': ids});

  /// The columns taken away, the latest first.
  Future<List<GridDeletedField>> deletedFields(int table) async => [
    for (final f in _list(
      await _call('grid_fields_deleted', {'p_table': table}),
    ))
      (
        field: GridField.fromJson(f),
        records: (f['records'] as num?)?.toInt() ?? 0,
        at: DateTime.parse('${f['deleted_at']}').toLocal(),
      ),
  ];

  /// Who has [table], and who it can be given to (admins).
  Future<GridAccess> access(int table) async => GridAccess.fromJson(
    (await _call('grid_access_read', {'p_table': table}) as Map).cast(),
  );

  /// Gives [table] to exactly these.
  Future<void> setAccess(int table, Map<GridAccessWho, int> rules) => _call(
    'grid_access_set',
    {'p_table': table, 'p_rules': GridAccess.rulesJson(rules)},
  );

  /// Every table with who has it (admins).
  Future<List<({GridTable table, GridAccess access})>> accessAll() async {
    final all = (await _call('grid_access_all') as Map).cast<String, Object?>();
    return [
      for (final t in _list(all['tables']))
        (
          table: GridTable.fromJson(t),
          access: GridAccess.fromJson({...all, 'rules': t['rules']}),
        ),
    ];
  }

  /// Gives [tables] to these too; with [only], nobody else keeps them.
  Future<void> giveAccess(
    Iterable<int> tables,
    Map<GridAccessWho, int> rules, {
    bool only = false,
  }) => _call('grid_access_give', {
    'p_tables': tables.toList(),
    'p_rules': GridAccess.rulesJson(rules),
    'p_clear': only,
  });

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

  /// Leaves [table] out of the tabs, or puts it back (admins).
  Future<void> hideTable(int table, bool hidden) => _call('grid_table_save', {
    'p': {'id': table, 'hidden': hidden},
  });

  /// Puts the tables in the order of [ids] (admins).
  Future<void> orderTables(List<int> ids) =>
      _call('grid_tables_order', {'p_ids': ids});

  Future<List<GridImportStatus>> importStatus() async => [
    for (final s in _list(await _call('grid_import_status')))
      GridImportStatus.fromJson(s),
  ];

  /// Asks for [table] to be copied from Airtable again (within a minute).
  Future<void> importNow(int table) =>
      _call('grid_import_now', {'p_table': table});

  /// The tables moved from Airtable that still send their changes there, and
  /// whether something is wrong with that (admins).
  Future<Map<int, bool>> moves() async => {
    for (final m in _list(await _call('grid_moves')))
      (m['table'] as num).toInt(): m['wrong'] == true,
  };

  /// What keeps [table] in Airtable, or how the move went (admins).
  Future<GridMove> moveStatus(int table) async => GridMove.fromJson(
    (await _call('grid_move_status', {'p_table': table}) as Map)
        .cast<String, Object?>(),
  );

  /// Puts the app in charge of [group], the tables that go with [table]; with
  /// [back], Airtable again. False: Airtable is read first, ask again.
  Future<bool> move(int table, List<int> group, {bool back = false}) async =>
      (await _call(back ? 'grid_move_back' : 'grid_move', {
        'p_table': table,
        'p_group': group,
      }) as Map)['done'] ==
      true;

  /// Asks for a moved table to be compared with Airtable (within a minute).
  Future<void> moveCheck(int table) =>
      _call('grid_move_check', {'p_table': table});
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

  /// Changes shown here and still being sent: a list read meanwhile may be
  /// from before them.
  int _sending = 0;

  /// How many changes there have been, for the same after they're sent.
  int _changes = 0;

  /// The changes being sent, one after the other: the last one made is what
  /// stays, however slow the ones before it were.
  Future<void> _line = Future.value();

  /// Shows [to] straight away and sends it in its turn; put back with [undo]
  /// when it didn't work, which the caller is told.
  Future<void> _change(
    List<GridTable> Function(List<GridTable>) to,
    List<GridTable> Function(List<GridTable>) undo,
    Future<void> Function() send,
  ) async {
    final me = _me;
    if (state.value case final now?) state = AsyncData(to(now));
    _sending++;
    _changes++;
    final turn = _line.then((_) {
      // Someone else signed in while it waited: not theirs to send.
      if (!ref.mounted || _me != me) throw StateError('signed out');
      return send();
    });
    _line = turn.then<void>((_) {}, onError: (_) {});
    try {
      await turn;
    } catch (_) {
      if (ref.mounted && _me == me) {
        if (state.value case final now?) state = AsyncData(undo(now));
      }
      rethrow;
    } finally {
      _sending--;
      if (ref.mounted && _sending == 0) unawaited(refresh());
    }
  }

  /// Leaves [table] out of the tabs, or puts it back, for everyone (admins).
  Future<void> setHidden(int table, bool hidden) {
    List<GridTable> put(List<GridTable> list, bool on) => [
      for (final t in list) t.id == table ? t.withHidden(on) : t,
    ];
    return _change(
      (list) => put(list, hidden),
      (list) => put(list, !hidden),
      () => ref.read(gridServiceProvider).hideTable(table, hidden),
    );
  }

  /// The orders being sent, and the one from before them: what the online
  /// database is known to have.
  int _orders = 0;
  List<int> _ordered = const [];

  /// Puts the tables in the order of [ids], for everyone (admins).
  Future<void> order(List<int> ids) {
    List<GridTable> by(List<GridTable> list, List<int> ids) {
      final at = {for (final (i, id) in ids.indexed) id: i};
      return [
        for (final (_, t)
            in list.indexed.toList()..sort((a, b) {
              final c = (at[a.$2.id] ?? ids.length).compareTo(
                at[b.$2.id] ?? ids.length,
              );
              return c != 0 ? c : a.$1.compareTo(b.$1);
            }))
          t,
      ];
    }

    if (_orders++ == 0) {
      _ordered = [for (final t in state.value ?? const <GridTable>[]) t.id];
    }
    return _change(
      (list) => by(list, ids),
      // One dragged since is what shows, until that has its answer.
      (list) => _orders > 1 ? list : by(list, _ordered),
      () async {
        await ref.read(gridServiceProvider).orderTables(ids);
        _ordered = ids;
      },
    ).whenComplete(() => _orders--);
  }

  /// Reads the list again; offline, the one here stays.
  Future<void> refresh() async {
    final me = _me, changes = _changes;
    if (me == null) return;
    try {
      final list = await _fetch(me);
      if (!ref.mounted || _me != me) return;
      if (_sending > 0 || changes != _changes) return;
      // The same list, as most times: what shows it stays as it is.
      if (state case AsyncData(:final value, isLoading: false)
          when _encoded(value) == _encoded(list)) {
        return;
      }
      state = AsyncData(list);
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

  static String _encoded(List<GridTable> list) =>
      jsonEncode([for (final t in list) t.toJson()]);

  void _writeCache(int me, List<GridTable> list) {
    try {
      ref.read(uiPrefProvider).set(_cacheKey(me), _encoded(list));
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

/// What saving came to: [waiting] on this device for the connection, and
/// [clashes], what the cells someone else changed meanwhile hold now (by
/// the column's key); those weren't saved. [cells]: the record as it was
/// kept (null while it waits).
typedef GridSaved = ({
  bool waiting,
  Map<String, Object?> clashes,
  Map<String, Object?>? cells,
});

class GridDataNotifier extends AsyncNotifier<GridData> {
  GridDataNotifier(this.table);
  final int table;

  Future<void>? _refreshing;

  /// What the online database last said. What shows is this with the
  /// changes on their way and those waiting laid over it.
  GridData? _base;

  /// Changes being sent now, oldest first.
  final _sending = <GridEdit>[];

  /// Cells of a change still to go whose change before was refused, as
  /// someone else changed them first: what the person thought they held, so
  /// this one is checked against that too.
  final _thought = <GridEdit, Map<String, Object?>>{};

  /// One at a time, so they arrive in the order they were made.
  Future<void> _line = Future.value();

  @override
  Future<GridData> build() async {
    // Another person starts afresh: they may see less.
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) throw CloudException('not_signed_in');
    final queue = ref.read(editQueueProvider.notifier);
    queue.gridSaved[table] = _arrived;
    ref.onDispose(() {
      if (queue.gridSaved[table] == _arrived) queue.gridSaved.remove(table);
    });
    ref.listen(editQueueProvider, (_, _) => _show());
    final read = await ref.read(gridServiceProvider).read(table);
    OpenedNotes.table(table);
    _base = read;
    return _laidOver(read);
  }

  /// What was last laid over: what shows is made of it.
  GridData? _laid;

  GridData _laidOver(GridData base) => gridWithEdits(_laid = base, [
    for (final q in ref.read(editQueueProvider)) ?GridEdit.of(q, table),
    ..._sending,
  ]);

  /// What shows now, wherever it's asked from: the page that started a
  /// change may be closed by the time all of it is sent.
  GridData? get shown => ref.mounted ? gridDataShown(state) : null;

  /// Who is signed in: what one person started isn't sent as another's.
  int? get person => ref.mounted ? ref.read(currentUserProvider)?.id : null;

  void _show() {
    final base = _base;
    if (base != null && ref.mounted && !state.hasError) {
      state = AsyncData(_laidOver(base));
    }
  }

  /// A change that waited on this device was sent.
  void _arrived(
    String rpc,
    Map<String, Object?> params,
    Map<String, Object?> answer,
  ) {
    _took(rpc, params, answer);
    unawaited(
      _readOptions([
        for (final c in (params['p_changes'] as Map? ?? const {}).values)
          (c as Map)['to'],
        ...(params['p_cells'] as Map? ?? const {}).values,
      ]),
    );
  }

  /// What the online database answered to a change.
  void _took(
    String rpc,
    Map<String, Object?> params,
    Map<String, Object?> answer,
  ) {
    final base = _base;
    if (base == null) return;
    final row = rpc == 'grid_save' ? answer['row'] : answer;
    if (row is! Map) return;
    final j = row.cast<String, Object?>();
    _base = base.withRow(
      GridRow.fromJson(j),
      gone: rpc == 'grid_delete' && params['p_on'] == true,
    );
  }

  /// Reads what changed. Throws when it can't, keeping what's shown; a
  /// table the person may no longer see goes at once.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  /// Reads what changed, from now on: one already being read may have been
  /// answered before what was just saved.
  Future<void> refreshAfter() async {
    try {
      await _refreshing;
    } catch (_) {
      // Tried again below.
    }
    await refresh();
  }

  Future<void> _refresh() async {
    final old = _base;
    if (old == null || !state.hasValue) {
      ref.invalidateSelf();
      await future;
      return;
    }
    final me = ref.read(currentUserProvider)?.id;
    try {
      final j = await ref.read(gridServiceProvider).changes(table, old);
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      // On top of what's here now: a change may have been saved meanwhile.
      final next = _base = GridData.fromJson(j, _base);
      // Nothing new, as most times: what shows stays as it is.
      if (identical(next, _laid) && !state.hasError && !state.isLoading) {
        return;
      }
      state = AsyncData(_laidOver(next));
    } catch (e, s) {
      if (ref.mounted && e is CloudException && e.code == 'unknown_table') {
        state = AsyncError(e, s);
        unawaited(ref.read(gridTablesProvider.notifier).refresh());
      }
      rethrow;
    }
  }

  // ---- Changing records --------------------------------------------------------

  String _target(String rec) => '$table/$rec';

  /// Shows [edit] at once and sends it after those before it.
  Future<bool> _send(
    GridEdit edit, {
    required String rpc,
    required Map<String, Object?> Function() params,
    required String label,
    String? Function()? key,
    void Function(Map<String, Object?> answer)? took,
  }) async {
    final queue = ref.read(editQueueProvider.notifier);
    final service = ref.read(gridServiceProvider);
    _sending.add(edit);
    _show();
    final turn = _line.then((_) async {
      // The key first: what the cell held may come from the one it replaces.
      final as = key?.call();
      var sent = params();
      final answer = await queue.run<Map<String, Object?>>(
        area: EditArea.grid,
        rpc: rpc,
        params: sent,
        fresh: () => sent = params(),
        key: as,
        target: _target(edit.rec),
        label: label,
        online: () async =>
            (await service.call(rpc, sent) as Map).cast<String, Object?>(),
      );
      if (answer == null) return true;
      _took(rpc, sent, answer);
      took?.call(answer);
      return false;
    });
    _line = turn.then<void>((_) {}, onError: (_) {});
    try {
      final waits = await Uploads.track(() => turn);
      // Those before it have arrived: one that only waits for its new tags
      // doesn't show over what this one put there.
      final before = _sending.take(max(0, _sending.indexOf(edit))).toList();
      _sending.removeWhere((e) => e.rec == edit.rec && before.contains(e));
      // Shown as it was typed until then; the changes after it go on.
      if (!waits) await _readOptions(edit.cells.values);
      return waits;
    } finally {
      _sending.remove(edit);
      _thought.remove(edit);
      _show();
    }
  }

  /// Cells with tags that weren't there yet were saved: the columns are
  /// read again, so the tags show under the ids they got.
  Future<void> _readOptions(Iterable<Object?> cells) async {
    if (!ref.mounted || !cells.any(GridChoice.asks)) return;
    try {
      await refreshAfter();
    } catch (_) {
      // It was saved; the next look reads them.
    }
  }

  /// Puts [to] (by the column's key; null empties) in the cells of [rec].
  /// A cell someone else changed since it was shown here is left alone:
  /// [shown] is what the cells held when the person started, if that may
  /// not be what's here now.
  Future<GridSaved> change(
    String rec,
    Map<String, Object?> to, {
    required String label,
    Map<String, Object?> shown = const {},
  }) async {
    final cells = {
      for (final MapEntry(:key, :value) in to.entries)
        key: value == false ? null : value,
    };
    // What the person saw, unless it was a change of their own that is
    // still on its way: then what's there once that has arrived.
    final queue = ref.read(editQueueProvider.notifier);
    final mine = {
      for (final e in [
        for (final q in queue.waitingFor(EditArea.grid, _target(rec)))
          ?GridEdit.of(q, table),
        ..._sending,
      ])
        if (e.rec == rec) ...e.cells.keys,
    };
    final seen = {
      for (final k in cells.keys)
        if (!mine.contains(k))
          k: shown.containsKey(k) ? shown[k] : _base?.rowByRec[rec]?.cells[k],
    };
    final columns = (cells.keys.toList()..sort()).join(',');
    // Replaces one of the same cells that waits, if nothing came after it.
    QueuedEdit? last() {
      final q = queue.waitingFor(EditArea.grid, _target(rec)).lastOrNull;
      return q != null && q.key.startsWith('grid:$table:$rec:$columns:')
          ? q
          : null;
    }

    final edit = GridEdit.save(rec, cells);
    late String key;
    var clashes = const <String, Object?>{};
    Map<String, Object?>? kept;
    final waiting = await _send(
      edit,
      rpc: 'grid_save',
      label: label,
      key: () {
        final waits = last();
        // Refused, and now changed again: this one takes its place.
        if (waits?.error != null) queue.discard(waits!.id);
        return key = waits != null && waits.error == null
            ? waits.key
            : 'grid:$table:$rec:$columns:${gridNewRecord()}';
      },
      params: () => {
        'p_table': table,
        'p_rec': rec,
        'p_changes': {
          for (final MapEntry(key: k, :value) in cells.entries)
            k: {
              'from': _thought[edit]?.containsKey(k) ?? false
                  ? _thought[edit]![k]
                  : _before(queue, rec, k, seen, () => key),
              'to': value,
            },
        },
      },
      took: (answer) {
        clashes = (answer['conflicts'] as Map? ?? const {}).cast();
        kept = ((answer['row'] as Map?)?['cells'] as Map?)?.cast();
        for (final later in _sending.skip(_sending.indexOf(edit) + 1)) {
          if (later.rec != rec) continue;
          for (final k in clashes.keys) {
            // Only the next change of the cell: those after it follow that.
            final taken = _sending
                .skip(_sending.indexOf(edit) + 1)
                .takeWhile((e) => !identical(e, later))
                .any((e) => e.rec == rec && e.cells.containsKey(k));
            if (later.cells.containsKey(k) && !taken) {
              (_thought[later] ??= {})[k] = cells[k];
            }
          }
        }
      },
    );
    return (waiting: waiting, clashes: clashes, cells: kept);
  }

  /// What the cell will hold when a change to it arrives, as far as this
  /// device knows: after the ones still waiting, or what was [seen].
  Object? _before(
    EditQueueNotifier queue,
    String rec,
    String k,
    Map<String, Object?> seen,
    String Function() key,
  ) {
    for (final q in queue.waitingFor(EditArea.grid, _target(rec)).reversed) {
      if (q.error != null) continue;
      if (q.rpc == 'grid_save') {
        final c = (q.params['p_changes'] as Map)[k];
        if (c is Map) return q.key == key() ? c['from'] : c['to'];
      } else if (q.rpc == 'grid_add') {
        return (q.params['p_cells'] as Map)[k];
      }
    }
    return seen.containsKey(k) ? seen[k] : _base?.rowByRec[rec]?.cells[k];
  }

  /// Once the changes made here so far have arrived (or wait on this
  /// device).
  Future<void> get arrived => _line;

  /// Shows a record as the online database just gave it.
  void took(Map<String, Object?> row) {
    final base = _base;
    if (base == null) return;
    _base = base.withRow(GridRow.fromJson(row));
    _show();
  }

  /// Adds a record called [rec] ([gridNewRecord]). True: it waits on this
  /// device.
  Future<bool> add(
    String rec,
    Map<String, Object?> cells, {
    required String label,
  }) => _send(
    GridEdit.add(rec, cells),
    rpc: 'grid_add',
    label: label,
    params: () => {'p_table': table, 'p_rec': rec, 'p_cells': cells},
  );

  /// Adds a record to a table that's in Airtable too, which gives it its
  /// id. Only while online: it can't wait on this device.
  Future<String> addOnline(Map<String, Object?> cells) async {
    final service = ref.read(gridServiceProvider);
    final row = (await Uploads.track(
      () => service.call('grid_add', {
        'p_table': table,
        'p_rec': gridNewRecord(),
        'p_cells': cells,
      }),
    ) as Map).cast<String, Object?>();
    if (ref.mounted) {
      took(row);
      await _readOptions(cells.values);
    }
    return '${row['rec']}';
  }

  /// Deletes [rec], or puts it back. True: it waits on this device.
  Future<bool> delete(String rec, {required String label, bool on = true}) =>
      _send(
        on ? GridEdit.delete(rec) : GridEdit.save(rec, const {}),
        rpc: 'grid_delete',
        label: label,
        params: () => {'p_table': table, 'p_rec': rec, 'p_on': on},
      );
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

/// The tables moved from Airtable that still send there (admins only): true
/// when something is wrong with one.
final gridMovesProvider = FutureProvider.autoDispose<Map<int, bool>>(
  (ref) => ref.watch(gridServiceProvider).moves(),
  retry: (_, _) => null,
);

final gridMoveProvider = FutureProvider.autoDispose.family<GridMove, int>(
  (ref, table) => ref.watch(gridServiceProvider).moveStatus(table),
  retry: (_, _) => null,
);

/// A short, plain message for something that went wrong with a table.
String describeGridError(Object e) => switch (e is CloudException
    ? e.code
    : '') {
  'unknown_table' => 'This table isn’t open to you any more.',
  'not_allowed' => 'You can’t do that in this table.',
  'table_read_only' => 'That can only be done in Airtable for this table.',
  'airtable_only' => 'That field can only be changed in Airtable.',
  'airtable_columns' =>
    'This field was changed in Airtable a moment ago. Wait two minutes and '
        'try again.',
  'airtable_unreachable' =>
    'Airtable didn’t answer, so nothing was saved. Try again in a moment.',
  'airtable_unsure' || 'slow' =>
    'Airtable took too long to answer, so this may or may not be saved. '
        'Look again in two minutes before you try again.',
  'airtable_gone' =>
    'That record isn’t in Airtable any more, or the app may no longer read '
        'this table there.',
  'airtable_limit' =>
    'Airtable is busy, so nothing was saved. Try again in half a minute.',
  'airtable_write_denied' =>
    'Airtable didn’t allow the change, so nothing was saved: the app’s '
        'Airtable token may only read. An admin can add the '
        'data.records:write scope to it in Airtable (Builder hub → Personal '
        'access tokens).',
  'airtable_schema_denied' =>
    'Airtable didn’t allow a new field, so nothing was added: the app’s '
        'Airtable token may not add fields. An admin can add the '
        'schema.bases:write scope to it in Airtable (Builder hub → Personal '
        'access tokens).',
  'airtable_field_refused' =>
    'Airtable didn’t accept this field, so nothing was added. It may already '
        'have one with that name, or two options may be called the same.',
  'airtable_table_denied' || 'no_airtable_token' =>
    'Airtable didn’t allow a new table, so nothing was made: the app’s '
        'Airtable token may not add tables. An admin can add the '
        'schema.bases:write scope to it in Airtable (Builder hub → Personal '
        'access tokens).',
  'airtable_table_refused' =>
    'Airtable didn’t accept this table, so nothing was made. Try simpler '
        'names for the fields and options.',
  'table_name_taken' => 'There is already a table with that name.',
  'name_not_allowed' => 'That name can’t be used. Try another one.',
  'bad_field_name' => 'Give every field a name, up to 200 letters.',
  'bad_type' => 'One of the fields can’t be made that way here.',
  'too_many_tables' =>
    'You’ve made as many tables as one person can for now. Try again '
        'tomorrow, or ask an admin.',
  'manage_by_admin' => 'Only an admin can change who manages the table.',
  'no_choices' => 'Add at least one option.',
  'link_not_in_airtable' =>
    'That table isn’t in Airtable, so this one can’t link to it.',
  'airtable_bad_value' =>
    'Airtable didn’t accept that, so nothing was saved. Refresh and try '
        'again.',
  'airtable_budget' =>
    'This month’s Airtable calls are nearly used up. Change it in Airtable.',
  'unknown_record' => 'That record was deleted.',
  'unknown_column' => 'That column was changed. Refresh and try again.',
  'link_not_allowed' =>
    'These link to a table that isn’t open to you, so they can’t be changed.',
  'unknown_file' => 'That file isn’t on this record any more.',
  'airtable_choice_refused' =>
    'Airtable didn’t take the new option, so nothing was saved. Add it to '
        'the field in Airtable, and it shows here within minutes.',
  'too_many_choices' => 'A field can have up to 1,000 options.',
  'unknown_choice' => 'That choice was taken away. Pick another.',
  'group_changed' =>
    'The tables this one is linked to changed meanwhile. Close this and look '
        'again.',
  'not_ready' => 'It isn’t ready any more. Close this and look again.',
  'grid_conflict' =>
    'Someone else changed it meanwhile. Try again puts yours in its place.',
  'too_long' => 'That is too long for one cell.',
  'bad_value' => 'That doesn’t fit this column.',
  'unknown_view' => 'That view was removed.',
  'too_many_views' => 'There can be up to 50 views. Remove one first.',
  'bad_name' => 'Give it a name of up to 80 letters.',
  'name_taken' => 'There is already a field with that name.',
  'first_column' => 'The first field names the records, so it always stays.',
  'too_many_columns' => 'A table can have up to 200 fields.',
  'bad_choices' => 'Give every option a name, up to 200 letters.',
  'bad_access' => 'Someone in the list is gone. Open it again and retry.',
  'needs_update' ||
  'PGRST202' => 'Tables need the online database update. Ask an admin.',
  _ => describeAccountError(e),
};

/// What stopped a copy from Airtable, in words.
String describeGridImportError(String code) => switch (code) {
  'airtable_token_rejected' => 'Airtable no longer accepts the app’s key.',
  'airtable_not_found' => 'The table isn’t in Airtable any more.',
  'airtable_limit' => 'Airtable was busy. It is tried again.',
  'airtable_unreachable' => 'Airtable didn’t answer. It is tried again.',
  'airtable_write_denied' =>
    'Airtable didn’t allow it: the app’s key may only read.',
  'airtable_too_few' =>
    'Airtable sent far fewer records than before, so nothing was changed.',
  _ => 'Reading Airtable failed ($code).',
};
