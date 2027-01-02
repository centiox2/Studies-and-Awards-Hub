import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/airtable_tags.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/table_access_section.dart';
import 'package:client_tracker/screens/tables/grid_calendar.dart';
import 'package:client_tracker/screens/tables/grid_cells.dart';
import 'package:client_tracker/screens/tables/grid_contact.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/cloud/supabase_cloud_api.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/edit_queue.dart';
import 'package:client_tracker/services/grid_edits.dart';
import 'package:client_tracker/services/grid_summary.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/app_dialog.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart' show slideTo;
import 'test_helpers.dart';

/// The Tables tab (docs/tables.md, T3): searching, filtering, sorting and
/// grouping records, saved views, a record with its history, and how the
/// copy from Airtable is doing.

class _Me extends CurrentUserNotifier {
  _Me(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

class _Role extends AdminSessionNotifier {
  _Role(this.role);
  final UserRole role;
  @override
  UserRole? build() => role;
}

AppUser _user(UserRole role) =>
    AppUser(id: 1, username: 'mwangi', fullName: 'Mwangi Kariuki', role: role);

/// Who a table can be given to.
Map<String, Object?> get _who => {
  'people': [
    for (final (i, n) in _people.indexed)
      {
        'id': i + 2,
        'name': n,
        'role': i == 3 ? 'director' : 'team',
        'role_id': i == 6 ? 1 : null,
        'department_id': i % 3 + 1,
      },
  ],
  'roles': [
    {'id': 1, 'name': 'Visa desk'},
  ],
  'departments': [
    {'id': 1, 'name': 'Admissions'},
    {'id': 2, 'name': 'Finance'},
    {'id': 3, 'name': 'Marketing'},
  ],
};

const _people = [
  'Amina Hassan',
  'Brian Otieno',
  'Carol Njeri',
  'Denzel Kiprop',
  'Esther Wanjiku',
  'Felix Mutua',
  'Grace Achieng',
  'Hassan Ali',
  'Ivy Bungei',
  'James Mwangi',
];

Map<String, Object?> _choice(String id, String name, String color) => {
  'id': id,
  'name': name,
  'color': color,
};

/// Syncing, offline until told otherwise.
class _Sync extends CloudSyncController {
  @override
  CloudSyncState build() => const CloudSyncState(phase: SyncPhase.offline);

  void live() => state = const CloudSyncState(phase: SyncPhase.live);
}

/// The office Drive, as far as tables use it.
class _Drive {
  _Drive(this.cloud);
  final _Cloud cloud;
  bool connected = true;
  Object? fail;
  final calls = <Map<String, Object?>>[];

  Future<Object?> call(
    String name,
    Map<String, Object?> body, {
    Duration timeout = Duration.zero,
  }) async {
    if (body['action'] == 'status') {
      return {'configured': true, 'connected': connected};
    }
    calls.add(body);
    if (fail != null) throw fail!;
    switch (body['action']) {
      case 'grid_open':
        return Uint8List.fromList(utf8.encode('What the file says.'));
      case 'grid_add':
        final i = cloud.rows.indexWhere((r) => r['rec'] == body['rec']);
        final cells = cloud.rows[i]['cells']! as Map;
        final key = '${body['column']}';
        cloud.rows[i] = {
          ...cloud.rows[i],
          'v': ++cloud.version,
          'cells': {
            ...cells,
            key: [
              ...cells[key] as List? ?? const [],
              {'id': 'd${cloud.version}', 'name': body['name'], 'size': 2048},
            ],
          },
        };
        return {'row': cloud.rows[i]};
    }
    throw StateError('unexpected ${body['action']}');
  }
}

/// Chooses [files] whatever is asked.
class _Picker extends FilePicker {
  _Picker(this.files);
  final List<(String, List<int>)> files;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    for (final (name, bytes) in files)
      PlatformFile(
        name: name,
        size: bytes.length,
        bytes: Uint8List.fromList(bytes),
      ),
  ]);
}

/// The online tables, kept here.
class _Cloud {
  _Cloud({this.level = 3});
  int level;
  final calls = <(String, Map<String, Object?>)>[];
  Object? fail;

  /// What only changes are refused with, and what they wait for.
  Object? refuse;
  Completer<void>? hold;

  /// Reading the table takes until this is done.
  Completer<void>? holdRead;
  bool only = false;
  int version = 5;
  bool waiting = false;
  int differences = 0;

  /// The move to the app: what keeps it, whether Airtable is still read, and
  /// that it was moved.
  List<Map<String, Object?>> keeps = const [];
  bool reading = false;
  bool moved = false;
  bool comparing = false;

  /// Sent when only the changes are asked for.
  List<Map<String, Object?>> changed = [];
  List<String> gone = [];

  /// Four records, and a view with three columns and extra tall records.
  void small() {
    rows.removeRange(4, rows.length);
    views.add({
      'id': 7,
      'name': 'Few columns',
      'shared': true,
      'config': {
        'hidden': [13, 14, 15, 16, 18, 19, 20],
        'height': 'extra',
      },
    });
  }

  final views = <Map<String, Object?>>[
    {
      'id': 1,
      'name': 'Awaiting offers',
      'shared': true,
      'config': {
        'filters': [
          {
            'field': 12,
            'op': 'anyOf',
            'value': ['s1'],
          },
        ],
      },
    },
  ];

  static final fields = <Map<String, Object?>>[
    {'id': 11, 'name': 'Student name', 'type': 'text', 'options': {}},
    {
      'id': 12,
      'name': 'Status',
      'type': 'choice',
      'options': {
        'choices': [
          _choice('s1', 'Awaiting offer letter', 'tealBright'),
          _choice('s2', 'CAS received', 'greenLight1'),
          _choice('s3', 'On hold', 'blueBright'),
        ],
      },
    },
    {
      'id': 13,
      'name': 'Country',
      'type': 'choice',
      'options': {
        'choices': [
          _choice('c1', 'UK', 'blueLight2'),
          _choice('c2', 'Australia', 'greenLight2'),
          _choice('c3', 'Canada', 'tealLight2'),
        ],
      },
    },
    {'id': 14, 'name': 'Doc submit date', 'type': 'date', 'options': {}},
    {
      'id': 15,
      'name': 'Fees',
      'type': 'money',
      'options': {'currency': 'KSh', 'precision': 0},
    },
    {'id': 16, 'name': 'Interview done', 'type': 'checkbox', 'options': {}},
    {'id': 17, 'name': 'To do list', 'type': 'long_text', 'options': {}},
    {
      'id': 18,
      'name': 'Account number',
      'type': 'text',
      'options': {},
      'sensitive': true,
    },
    {'id': 19, 'name': 'Passport copy', 'type': 'files', 'options': {}},
    {'id': 20, 'name': 'GSR tracker', 'type': 'links', 'options': {}},
  ];

  static Map<String, Object?> row(int i) => {
    'rec': 'rec${'$i'.padLeft(14, '0')}',
    'v': 5,
    'pos': i,
    'cells': {
      '11': _people[i % 10] + (i >= 10 ? ' ${i ~/ 10}' : ''),
      '12': 's${i % 3 + 1}',
      if (i % 4 != 3) '13': 'c${i % 3 + 1}',
      '14': '2026-${'${i % 12 + 1}'.padLeft(2, '0')}-15',
      if (i.isEven) '15': 50000 + i * 1250,
      if (i % 5 == 0) '16': true,
      if (i % 3 == 0) '17': 'Chase the college.\nSend the transcripts.',
      if (i == 0) '18': '0112233445',
      if (i == 0)
        '19': [
          {'id': 'a1', 'name': 'passport.pdf'},
        ],
      if (i == 0) '20': ['rec00000000000099'],
    },
    'updated_at': '2026-12-22T06:36:00Z',
  };

  final rows = [for (var i = 0; i < 40; i++) row(i)];

  /// The columns now; [schema] goes up with each change to them.
  late final columns = [...fields];
  int schema = 1;
  final goneColumns = <Map<String, Object?>>[];

  /// Who has the other tables.
  final given = <int, List<Object?>>{};

  var rules = <Map<String, Object?>>[
    {'department': 1, 'level': 2},
    {'user': 5, 'level': 3},
  ];

  int _saveField(Map<String, Object?> p) {
    schema++;
    version++;
    if (p['deleted'] == false) {
      final f = goneColumns.firstWhere((f) => f['id'] == p['id']);
      goneColumns.remove(f);
      columns.add(f);
      return f['id']! as int;
    }
    final at = columns.indexWhere((f) => f['id'] == p['id']);
    if (p['deleted'] == true) {
      goneColumns.add(columns.removeAt(at));
      return p['id']! as int;
    }
    final old = at < 0
        ? <String, Object?>{
            'id': 100 + schema,
            'type': p['type'],
            'options': <String, Object?>{},
          }
        : columns[at];
    final options = {...old['options']! as Map};
    for (final k in ['currency', 'precision']) {
      if (p.containsKey(k)) options[k] = p[k];
    }
    if (p['choices'] case final List to) {
      final kept = {for (final c in to) (c as Map)['id']};
      options['choices'] = [
        for (final (i, c) in to.indexed)
          {...c as Map, 'id': c['id'] ?? 'new$schema-$i'},
        for (final c in options['choices'] as List? ?? const [])
          if (!kept.contains((c as Map)['id']))
            {
              ...c,
              if ((p['seen'] as List? ?? const []).contains(c['id']))
                'gone': true,
            },
      ];
    }
    final f = {
      ...old,
      'name': p['name'] ?? old['name'],
      'sensitive': p['sensitive'] ?? old['sensitive'] ?? false,
      'options': options,
    };
    at < 0 ? columns.add(f) : columns[at] = f;
    return f['id']! as int;
  }

  /// [v] with the tags it asks for by name made, as the database does.
  Object? _made(Object? key, Object? v) {
    if (v is List) return [for (final x in v) _made(key, x)];
    final asked = GridChoice.asked('$v');
    if (asked == null) return v;
    final at = columns.indexWhere((f) => '${f['id']}' == '$key');
    final options = {...columns[at]['options']! as Map};
    final all = [...options['choices'] as List];
    for (final c in all) {
      if ('${(c as Map)['name']}'.toLowerCase() == asked.name.toLowerCase()) {
        return c['id'];
      }
    }
    final id = 'made${++schema}';
    options['choices'] = [
      ...all,
      {'id': id, 'name': asked.name, 'color': asked.color},
    ];
    columns[at] = {...columns[at], 'options': options};
    return id;
  }

  /// The app's own table: its records can be changed.
  bool app = false;

  late final drive = _Drive(this);

  /// Its last column leads to the records of table 2.
  bool linked = false;

  void link({bool single = false}) {
    linked = true;
    columns[9] = {
      ...columns[9],
      'options': {'table': 2, if (single) 'single': true},
    };
    set(0, '20', ['recGSR00000000001']);
  }

  static const _sops = [
    'Amina Hassan · Leeds',
    'Brian Otieno · Monash',
    'Carol Njeri · Toronto',
    'Denzel Kiprop · Hull',
  ];

  Map<String, Object?> _other() => {
    'version': version,
    'stamp': 'other',
    'level': level,
    'full': true,
    'source': 'app',
    'fields': [
      {'id': 21, 'name': 'Name', 'type': 'text', 'options': {}},
      {'id': 22, 'name': 'Officer', 'type': 'text', 'options': {}},
      {
        'id': 23,
        'name': 'Applications',
        'type': 'links',
        'options': {'table': 1},
      },
    ],
    'views': [],
    'rows': [
      for (final (i, n) in _sops.indexed)
        {
          'rec': 'recGSR0000000000${i + 1}',
          'v': 1,
          'pos': i,
          'cells': {
            '21': n,
            '22': 'Grace Achieng',
            '23': [
              for (final r in rows)
                if ((((r['cells']! as Map)['20'] as List?) ?? const [])
                    .contains('recGSR0000000000${i + 1}'))
                  r['rec'],
            ],
          },
        },
    ],
    'gone': <String>[],
  };

  /// Only the first [n] records have a date, on [day].
  void dated(int n, String day) {
    for (var i = 0; i < 40; i++) {
      set(i, '14', i < n ? day : null);
    }
  }

  /// This many tables besides.
  int more = 0;

  bool practice = false;
  final deleted = <Map<String, Object?>>[];

  Map<String, Object?> cellsOf(int i) =>
      (rows.firstWhere((r) => r['rec'] == row(i)['rec'])['cells']! as Map)
          .cast();

  /// As if someone else did it.
  void set(int i, String key, Object? v) {
    final r = rows.firstWhere((r) => r['rec'] == row(i)['rec']);
    r['cells'] = {...r['cells']! as Map, key: v};
    r['v'] = ++version;
  }

  Object? _write(String name, Map<String, Object?> p) {
    final at = rows.indexWhere((r) => r['rec'] == p['p_rec']);
    switch (name) {
      case 'grid_save':
        if (at < 0) throw CloudException('unknown_record');
        final cells = {...rows[at]['cells']! as Map};
        final conflicts = <String, Object?>{};
        for (final MapEntry(:key, value: c)
            in (p['p_changes']! as Map).entries) {
          final now = cells[key];
          final to = _made(key, (c as Map)['to']);
          if (gridSameCell(now, to)) continue;
          if (!gridSameCell(now, c['from'])) {
            conflicts['$key'] = now;
          } else if (to == null) {
            cells.remove(key);
          } else {
            cells[key] = to;
          }
        }
        rows[at] = {...rows[at], 'cells': cells, 'v': ++version};
        return {'row': rows[at], 'conflicts': conflicts};
      case 'grid_add':
        if (at >= 0) return rows[at];
        rows.add({
          // Airtable gives a record its own id.
          'rec': app || p['p_table'] == 9
              ? p['p_rec']
              : 'recAIRTABLE${'$version'.padLeft(6, '0')}',
          'v': ++version,
          'pos': rows.length,
          'cells': p['p_cells'],
        });
        return rows.last;
      default:
        if (p['p_on'] == true) {
          final r = {...rows.removeAt(at), 'v': ++version};
          deleted.add({...r, 'deleted_at': '2026-12-23T08:00:00Z'});
          return r;
        }
        final r = deleted.firstWhere((r) => r['rec'] == p['p_rec']);
        deleted.remove(r);
        rows.insert(0, {...r, 'v': ++version});
        return rows.first;
    }
  }

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add((name, p ?? const {}));
    if (fail != null) throw fail!;
    switch (name) {
      case 'grid_list':
        Map<String, Object?> t(int id, String name, String g, int n) => {
          'id': id,
          'name': name,
          'group': g,
          'source': app || moved || id == 9 ? 'app' : 'airtable',
          'level': level,
          'archived': false,
          'records': n,
          'practice_of': id == 9 ? 1 : null,
        };
        return [
          t(1, 'Applications Tracker', 'Applications', rows.length),
          if (!only) ...[
            t(2, 'GSR and SOP tracker', 'Applications', 212),
            t(3, 'Compliance and verification', 'Visa', 1204),
          ],
          for (var i = 1; i <= more; i++) t(100 + i, 'Table $i', 'Others', i),
          if (practice)
            t(9, 'Practice: Applications Tracker', 'Applications', 40),
        ];
      case 'grid_read' when linked && p!['p_table'] == 2:
        return _other();
      case 'grid_read':
        if (holdRead case final h?) await h.future;
        final stamp = '$schema:$level';
        final since = p!['p_stamp'] == stamp ? p['p_since'] : null;
        return {
          'version': version,
          'stamp': stamp,
          'level': level,
          'full': since == null,
          'source': app || moved || p['p_table'] == 9 ? 'app' : 'airtable',
          'fields': [
            for (final f in columns)
              if (level == 3 || f['sensitive'] != true) f,
          ],
          'views': views,
          'rows': since == null
              ? [...rows]
              : app
              ? [
                  for (final r in rows)
                    if ((r['v']! as int) > (since as int)) r,
                ]
              : changed,
          'gone': since == null ? <String>[] : gone,
        };
      case 'grid_record_history':
        return [
          {
            'id': 2,
            'action': 'changed',
            'who': 'Airtable',
            'at': '2026-12-22T00:05:00Z',
            'before': {'12': 's3'},
            'after': {'12': 's1', '16': true},
          },
        ];
      case 'grid_save' || 'grid_add' || 'grid_delete':
        if (hold case final h?) await h.future;
        if (refuse != null) throw refuse!;
        return _write(name, p!);
      case 'grid_deleted':
        return [...deleted];
      case 'grid_field_save':
        return _saveField((p!['p'] as Map).cast());
      case 'grid_field_add':
        return _saveField((p!['p'] as Map).cast());
      case 'grid_fields_order':
        final ids = p!['p_ids']! as List;
        columns.sort((a, b) {
          int at(Map<String, Object?> f) =>
              f == columns.first ? -1 : ids.indexOf(f['id']);
          return at(a).compareTo(at(b));
        });
        schema++;
        return null;
      case 'grid_fields_deleted':
        return [
          for (final f in goneColumns)
            {...f, 'deleted_at': '2026-12-23T08:00:00Z', 'records': 27},
        ];
      case 'grid_access_read':
        return {'rules': rules, ..._who};
      case 'grid_access_all':
        return {
          'tables': [
            for (final t in await call('grid_list') as List)
              if ((t as Map)['practice_of'] == null)
                {
                  ...t,
                  'rules': t['id'] == 1 ? rules : given[t['id']] ?? const [],
                },
          ],
          ..._who,
        };
      case 'grid_access_give':
        for (final id in p!['p_tables']! as List) {
          given[id as int] = [
            if (p['p_clear'] != true) ...?given[id],
            ...p['p_rules']! as List,
          ];
          if (id == 1) rules = given[id]!.cast();
        }
        return null;
      case 'grid_access_set':
        rules = [
          for (final r in p!['p_rules']! as List)
            (r as Map).cast<String, Object?>(),
        ];
        return null;
      case 'grid_practice_make':
        practice = true;
        return 9;
      case 'grid_practice_remove':
        practice = false;
        return null;
      case 'grid_view_save':
        final v = (p!['p'] as Map).cast<String, Object?>();
        final id = v['id'] ?? 50;
        views
          ..removeWhere((x) => x['id'] == id)
          ..add({...v, 'id': id});
        return id;
      case 'grid_view_delete':
        views.removeWhere((x) => x['id'] == p!['p_id']);
        return null;
      case 'grid_import_now':
        waiting = true;
        return null;
      case 'grid_moves':
        return [
          if (moved) {'table': 1, 'wrong': differences > 0},
        ];
      case 'grid_move_status':
        return {
          'source': moved ? 'app' : 'airtable',
          'group': [
            {'id': 1, 'name': 'Applications Tracker'},
            {'id': 21, 'name': 'SOP tracker'},
          ],
          'blocks': keeps,
          'changed_there': '2026-12-29T09:00:00Z',
          'move': moved
              ? {
                  'at': '2026-12-30T09:00:00Z',
                  'until': '2027-01-30T09:00:00Z',
                  'who': 'Ada Obi',
                  'waiting': 3,
                  'refused': 0,
                  'error': null,
                  'checked_at': '2026-12-31T00:05:00Z',
                  'check_error': null,
                  'checking': comparing,
                  'differences': differences,
                  'sample': [
                    if (differences > 0)
                      {'rec': 'rec00000000000001', 'column': 'Status'},
                  ],
                  'backup': 537,
                }
              : null,
        };
      case 'grid_move' || 'grid_move_back':
        if (reading) return {'waiting': true};
        moved = name == 'grid_move';
        return {'done': true};
      case 'grid_move_check':
        comparing = true;
        return null;
      case 'grid_import_status':
        return [
          {
            'table': 1,
            'name': 'Applications Tracker',
            'last_ok_at': '2026-12-22T00:05:00Z',
            'error': null,
            'waiting': waiting,
            'records': 537,
            'cells': 9129,
            'differences': differences,
            'sample': [
              if (differences > 0)
                {'rec': 'rec00000000000001', 'column': 'Status'},
            ],
            'clean_days': 3,
          },
        ];
    }
    throw StateError('unexpected $name');
  }
}

GridData _data([_Cloud? cloud]) => GridData.fromJson({
  'version': 1,
  'stamp': '1:3',
  'level': 3,
  'full': true,
  'source': 'airtable',
  'fields': _Cloud.fields,
  'views': [],
  'rows': (cloud ?? _Cloud()).rows,
});

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  group('which records show', () {
    final data = _data();
    final today = DateTime(2026, 12, 22);
    List<String> names(GridViewConfig c, {String search = ''}) => [
      for (final r in gridShown(data, c, search: search, today: today).rows)
        '${r.cells['11']}',
    ];
    int count(GridFilter f) => names(GridViewConfig(filters: [f])).length;

    test('every kind of filter', () {
      bool Function(Map<String, Object?>) c(bool Function(Map) t) =>
          (r) => t(r['cells']! as Map);
      int want(bool Function(Map) t) => _Cloud().rows.where(c(t)).length;

      expect(count(const GridFilter(11, GridOp.contains, 'AMINA')), 4);
      expect(count(const GridFilter(11, GridOp.notContains, 'amina')), 36);
      expect(count(const GridFilter(11, GridOp.equals, 'amina hassan')), 1);
      expect(count(const GridFilter(11, GridOp.notEquals, 'Amina Hassan')), 39);
      expect(
        count(const GridFilter(12, GridOp.anyOf, ['s1', 's2'])),
        want((x) => x['12'] != 's3'),
      );
      expect(
        count(const GridFilter(12, GridOp.noneOf, ['s1'])),
        want((x) => x['12'] != 's1'),
      );
      expect(count(const GridFilter(13, GridOp.empty)), 10);
      expect(count(const GridFilter(13, GridOp.notEmpty)), 30);
      // An empty cell is none of them.
      expect(
        count(const GridFilter(13, GridOp.noneOf, ['c1'])),
        want((x) => x['13'] != 'c1'),
      );
      expect(count(const GridFilter(15, GridOp.equals, '50,000')), 1);
      expect(
        count(const GridFilter(15, GridOp.atLeast, '75000')),
        want((x) => x['15'] != null && (x['15'] as num) >= 75000),
      );
      expect(
        count(const GridFilter(15, GridOp.atMost, 75000)),
        want((x) => x['15'] != null && (x['15'] as num) <= 75000),
      );
      expect(count(const GridFilter(16, GridOp.ticked)), 8);
      expect(count(const GridFilter(16, GridOp.notTicked)), 32);
      final december = want((x) => '${x['14']}'.startsWith('2026-12'));
      expect(count(const GridFilter(14, GridOp.on, '2026-12-15')), december);
      expect(count(const GridFilter(14, GridOp.thisMonth)), december);
      expect(count(const GridFilter(14, GridOp.lastDays, '7')), december);
      expect(count(const GridFilter(14, GridOp.lastDays, '6')), 0);
      expect(count(const GridFilter(14, GridOp.nextDays, '30')), 0);
      expect(
        count(const GridFilter(14, GridOp.before, '2026-12-15')),
        40 - december,
      );
      expect(count(const GridFilter(14, GridOp.after, '2026-12-15')), 0);
    });

    test('all or any; a filter half filled in, or for another kind of '
        'column, or a column since removed, is left out', () {
      const a = GridFilter(12, GridOp.anyOf, ['s1']);
      const b = GridFilter(16, GridOp.ticked);
      final all = names(const GridViewConfig(filters: [a, b])).length;
      final any = names(const GridViewConfig(filters: [a, b], matchAny: true))
          .length;
      expect(all, 3);
      expect(any, 14 + 8 - 3);
      for (final f in const [
        GridFilter(12, GridOp.anyOf, []),
        GridFilter(11, GridOp.contains, '  '),
        GridFilter(11, GridOp.ticked),
        GridFilter(999, GridOp.empty),
      ]) {
        expect(names(GridViewConfig(filters: [f])).length, 40);
      }
    });

    test('search looks at every column, tags too', () {
      expect(names(GridViewConfig.standard, search: 'hold brian').length, 1);
      expect(names(GridViewConfig.standard, search: 'passport.pdf').length, 1);
      expect(names(GridViewConfig.standard, search: 'zzz'), isEmpty);
    });

    test('sorting as Airtable does: empty cells first, or last the other way '
        'round; choices in their own order; ties as they were', () {
      GridViewConfig by(int f, [bool down = false]) =>
          GridViewConfig(sorts: [GridSort(f, descending: down)]);
      List<Object?> cells(GridViewConfig c, String k) => [
        for (final r in gridShown(data, c, today: today).rows) r.cells[k],
      ];
      final up = cells(by(15), '15'), down = cells(by(15, true), '15');
      expect(up.sublist(0, 20), everyElement(isNull));
      expect(up[20], 50000);
      expect(down.first, 50000 + 38 * 1250);
      expect(down.sublist(20), everyElement(isNull));
      expect(cells(by(12), '12').first, 's1');
      expect(cells(by(12, true), '12').first, 's3');
      expect(names(by(12)).first, 'Amina Hassan');
      // Then by the next.
      final two = gridShown(
        data,
        const GridViewConfig(
          sorts: [GridSort(12), GridSort(15, descending: true)],
        ),
      ).rows;
      expect(two.first.cells['15'], 50000 + 36 * 1250);
    });

    test('groups in the choices’ order, the empty one first', () {
      final g = gridShown(data, const GridViewConfig(group: 13)).groups!;
      expect(
        [for (final x in g) x.label],
        ['(Empty)', 'UK', 'Australia', 'Canada'],
      );
      expect(g.fold<int>(0, (n, x) => n + x.rows.length), 40);
      expect(g.first.rows.length, 10);
      // The other way round: the empty one last, the records as they were.
      final back = gridShown(
        data,
        const GridViewConfig(group: 13, groupDescending: true),
      ).groups!;
      expect(
        [for (final x in back) x.label],
        ['Canada', 'Australia', 'UK', '(Empty)'],
      );
      expect(back.last.rows, g.first.rows);
    });

    test('grouped by another column: its usual way again', () {
      const c = GridViewConfig(group: 13, groupDescending: true);
      expect(c.copyWith(hidden: {15}).groupDescending, isTrue);
      expect(c.copyWith(group: () => 12).groupDescending, isFalse);
      expect(
        c.copyWith(group: () => 12, groupDescending: true).groupDescending,
        isTrue,
      );
      expect(c.copyWith(group: () => null).toJson(), isEmpty);
    });

    test('cells as words', () {
      const w = GridWords(people: {4: 'Tori Wambui'});
      GridField f(String type, [Map<String, Object?> o = const {}]) =>
          GridField(
            id: 1,
            name: 'x',
            type: GridType.fromCode(type),
            options: o,
          );
      final money = f('money', {'currency': r'$', 'precision': 2});
      expect(w.text(money, -1234.5), r'−$1,234.50');
      expect(w.text(f('number'), 1234567), '1,234,567');
      expect(w.text(f('number', {'precision': 1}), 2), '2.0');
      expect(w.text(f('date'), '2026-12-05'), 'December 5, 2026');
      expect(w.text(f('people'), [4, 9]), 'Tori Wambui, Someone who left');
      expect(w.text(f('links'), ['a']), '1 linked record');
      expect(w.text(f('something new'), 'as it is'), 'as it is');
      expect(w.text(f('text'), null), '');
    });
  });

  test('a view is the same after saving and reading it; what it can’t read '
      'is left out', () {
    const c = GridViewConfig(
      filters: [
        GridFilter(12, GridOp.anyOf, ['s1']),
        GridFilter(16, GridOp.ticked),
      ],
      matchAny: true,
      sorts: [GridSort(14, descending: true)],
      group: 13,
      groupDescending: true,
      color: 12,
      order: [15, 12],
      hidden: {17},
      widths: {14: 210, 11: 300},
      height: GridRowHeight.tall,
    );
    expect(GridViewConfig.fromJson(c.toJson()), c);
    expect(c == GridViewConfig.standard, isFalse);
    expect(
      GridViewConfig.fromJson({
        'filters': [
          {'field': 1, 'op': 'from the future'},
          'nonsense',
        ],
        'sorts': 4,
        'group': 'x',
        'color': 'red',
        'hidden': [null, 3],
        'widths': {'x': 5, '4': 'wide', '7': 99999},
        'height': 'enormous',
      }).toJson(),
      {
        'hidden': [3],
        'widths': {'7': gridMaxWidth.round()},
      },
    );
    // Columns: the name first whatever was saved, a new one in its place.
    final fields = _data().fields;
    expect(
      [
        for (final f in const GridViewConfig(
          order: [15, 11, 12],
          hidden: {11, 17},
        ).columns(fields))
          f.id,
      ].take(4),
      [11, 15, 16, 18],
    );
  });

  test('only what changed is put on top of what is there', () {
    final old = _data();
    final next = GridData.fromJson({
      'version': 9,
      'stamp': '1:3',
      'full': false,
      'fields': _Cloud.fields,
      'rows': [
        {
          'rec': 'rec00000000000002',
          'v': 9,
          'pos': 2,
          'cells': {'11': 'Carol Changed'},
        },
        {
          'rec': 'recNEW00000000001',
          'pos': 0.5,
          'cells': {'11': 'New one'},
        },
      ],
      'gone': ['rec00000000000000'],
    }, old);
    expect(next.rows.length, 40);
    expect(next.rows.first.rec, 'recNEW00000000001');
    expect(next.rows[2].cells['11'], 'Carol Changed');
    expect(old.rows.length, 40);
    expect(old.rows.first.cells['11'], 'Amina Hassan');
  });

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  ProviderContainer make(_Cloud cloud, {UserRole role = UserRole.admin}) {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(() => _Role(role)),
        currentUserProvider.overrideWith(() => _Me(_user(role))),
        gridServiceProvider.overrideWithValue(GridService(cloud.call)),
        driveProvider.overrideWithValue(DriveService(cloud.drive.call)),
        // No photos to read.
        staffDirectoryProvider.overrideWith((ref) async => const []),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ProviderContainer> pump(
    WidgetTester tester,
    _Cloud cloud, {
    Size size = const Size(1440, 900),
    double text = 1,
    Brightness brightness = Brightness.light,
    UserRole role = UserRole.admin,
    double ratio = 1,
    bool fresh = false,
    Widget home = const TablesScreen(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = make(cloud, role: role);
    if (!fresh) {
      // Opened here before, as it is: not on the first view for everyone.
      final prefs = container.read(uiPrefProvider);
      for (final id in [for (var i = 1; i <= 20; i++) i]) {
        final key = 'tables.view.$id.user.1';
        if (prefs.get(key) == null) prefs.set(key, '{"config":{}}');
      }
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(body: home),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await slideTo(tester, key);
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  /// Out of what's open: a phone's page by its arrow, a window by its
  /// cross or its [word].
  Future<void> leavePage(WidgetTester tester, [String? word]) async {
    final back = find.byKey(const ValueKey('phone-page-back'));
    await tester.tap(
      back.evaluate().isNotEmpty
          ? back.last
          : word == null
          ? find.byTooltip('Close').last
          : find.text(word).last,
    );
    await tester.pumpAndSettle();
    // The arrow asks first when something was chosen.
    final drop = find.text('Discard');
    if (drop.evaluate().isNotEmpty) {
      await tester.tap(drop);
      await tester.pumpAndSettle();
    }
  }

  /// A tool's panel is closed by a click beside it.
  Future<void> closePanel(WidgetTester tester) async {
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
  }

  Offset middle(WidgetTester tester, String key) =>
      tester.getCenter(find.byKey(ValueKey(key)));

  /// Presses the mouse at [from], moves it to [to] and lets go.
  Future<void> dragMouse(WidgetTester tester, Offset from, Offset to) async {
    final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 1; i <= 8; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 8)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await g.removePointer();
    await tester.pumpAndSettle();
  }

  String countText(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('grid-count'))).data!;

  test('the tab is there only for whoever has a table, whatever their '
      'pages, and stays when offline', () async {
    final cloud = _Cloud();
    final c = make(cloud, role: UserRole.team);
    expect(c.read(availableAppTabsProvider), isNot(contains(AppTab.tables)));
    await c.read(gridTablesProvider.future);
    expect(c.read(availableAppTabsProvider), contains(AppTab.tables));
    // The next start, with no internet: from this device.
    cloud.fail = CloudException('offline');
    final d = make(cloud, role: UserRole.team);
    expect(d.read(availableAppTabsProvider), contains(AppTab.tables));
    await Future<void>.delayed(Duration.zero);
    expect(d.read(availableAppTabsProvider), contains(AppTab.tables));
  });

  test('the first start offline: the tab comes once back online', () async {
    final cloud = _Cloud()..fail = CloudException('unreachable');
    final sync = _Sync();
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(() => _Role(UserRole.team)),
        currentUserProvider.overrideWith(() => _Me(_user(UserRole.team))),
        cloudSyncProvider.overrideWith(() => sync),
        gridServiceProvider.overrideWithValue(GridService(cloud.call)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(gridTablesProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(gridTablesProvider).hasError, isTrue);
    cloud.fail = null;
    sync.live();
    await pumpEventQueue();
    expect(c.read(gridTablesProvider).value, isNotEmpty);
  });

  testWidgets('a table: sorting by a heading, search, a filter, a record '
      'and its history', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    expect(countText(tester), '40 records');
    expect(find.text('In Airtable too'), findsOneWidget);

    // From a heading: up, down, back to the table's order.
    String first() => tester
        .widgetList<Text>(find.textContaining(RegExp('Hassan|Bungei|Mwangi')))
        .first
        .data!;
    expect(first(), 'Amina Hassan');
    await tap(tester, 'grid-heading-11');
    await tap(tester, 'grid-menu-down');
    expect(first(), contains('Mwangi'));
    expect(find.text('Sorted by Student name'), findsOneWidget);
    await tap(tester, 'grid-heading-11');
    await tap(tester, 'grid-menu-down');
    expect(first(), 'Amina Hassan');
    expect(find.text('Sort'), findsOneWidget);

    await tap(tester, 'grid-search-open');
    await tester.enterText(find.byKey(const ValueKey('grid-search')), 'amina');
    await tester.pumpAndSettle();
    expect(countText(tester), '4 of 40 records');
    await tap(tester, 'grid-search-clear');

    await tap(tester, 'grid-filter');
    await tap(tester, 'grid-filter-choices');
    await tap(tester, 'grid-choice-s2');
    await tap(tester, 'grid-choices-done');
    // At once, with the panel still open.
    expect(find.byKey(const ValueKey('grid-filter-dialog')), findsOneWidget);
    expect(countText(tester), '13 of 40 records');
    await closePanel(tester);
    expect(find.byKey(const ValueKey('grid-filter-dialog')), findsNothing);
    expect(countText(tester), '13 of 40 records');
    expect(find.text('Filtered by Status'), findsOneWidget);

    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-undo');
    expect(countText(tester), '40 records');

    await tap(tester, 'grid-open-rec00000000000000');
    expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
    expect(find.text('KSh 50,000'), findsWidgets);
    expect(find.text('passport.pdf'), findsWidgets);
    await tap(tester, 'grid-record-history');
    expect(
      find.textContaining('Status: On hold  →  Awaiting offer letter'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Interview done: empty  →  ticked'),
      findsOneWidget,
    );
  });

  testWidgets('from a heading: group, fold, filter, hide; and the row height', (
    tester,
  ) async {
    await pump(tester, _Cloud());
    await tap(tester, 'grid-heading-13');
    await tap(tester, 'grid-menu-group');
    expect(find.text('Grouped by Country'), findsOneWidget);
    expect(find.text('Country'), findsWidgets);
    final row = find.byKey(const ValueKey('grid-row-rec00000000000003'));
    expect(row, findsOneWidget);
    final low = tester.getSize(row).height;
    await tap(tester, 'grid-height');
    await tap(tester, 'grid-height-tall');
    expect(tester.getSize(row).height, greaterThan(low * 1.5));
    // The empty group comes first.
    await tap(tester, 'grid-group-');
    expect(row, findsNothing);

    await tap(tester, 'grid-heading-13');
    await tap(tester, 'grid-menu-group');
    expect(find.text('Group'), findsOneWidget);

    await tap(tester, 'grid-heading-12');
    await tap(tester, 'grid-menu-filter');
    await tap(tester, 'grid-filter-choices');
    await tap(tester, 'grid-choice-s2');
    await tap(tester, 'grid-choices-done');
    // At once, with the panel still open.
    expect(find.byKey(const ValueKey('grid-filter-dialog')), findsOneWidget);
    expect(countText(tester), '13 of 40 records');
    await closePanel(tester);
    expect(find.byKey(const ValueKey('grid-filter-dialog')), findsNothing);
    expect(countText(tester), '13 of 40 records');

    await tap(tester, 'grid-heading-12');
    await tap(tester, 'grid-menu-hide');
    expect(find.byKey(const ValueKey('grid-heading-12')), findsNothing);
    expect(find.text('1 hidden field'), findsOneWidget);
    // The name can't be hidden.
    await tap(tester, 'grid-heading-11');
    expect(find.byKey(const ValueKey('grid-menu-hide')), findsNothing);
  });

  testWidgets('a column made wider by its edge stays so', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    final heading = find.byKey(const ValueKey('grid-heading-12'));
    final before = tester.getSize(heading).width;
    await tester.drag(
      find.byKey(const ValueKey('grid-width-12')),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    final after = tester.getSize(heading).width;
    expect(after, greaterThan(before + 40));
    await tester.pumpWidget(const SizedBox());
    await pump(tester, cloud);
    expect(tester.getSize(heading).width, closeTo(after, 1));
  });

  testWidgets('tables as tabs along the top, and a list of them all', (
    tester,
  ) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    int? read() =>
        cloud.calls.lastWhere((c) => c.$1 == 'grid_read').$2['p_table'] as int?;
    expect(read(), 1);
    await tap(tester, 'tables-item-2');
    expect(read(), 2);
    await tap(tester, 'tables-all');
    await tap(tester, 'tables-all-3');
    expect(read(), 3);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, cloud);
    expect(read(), 3);
  });

  test('tags have Airtable’s own colours, readable on each', () {
    for (final shade in ['Light2', 'Light1', 'Bright', 'Dark1']) {
      for (final hue in [
        'blue',
        'cyan',
        'teal',
        'green',
        'yellow',
        'orange',
        'red',
        'pink',
        'purple',
        'gray',
      ]) {
        final (fill, text) = AirtableTags.exact('$hue$shade');
        final a = fill.computeLuminance(), b = text.computeLuminance();
        final contrast = a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
        expect(contrast, greaterThan(4), reason: '$hue$shade');
      }
    }
    expect(AirtableTags.exact(null), AirtableTags.exact('grayLight2'));
  });

  testWidgets('the name stays put while the sheet moves sideways, and still '
      'opens the record', (tester) async {
    await pump(tester, _Cloud(level: 1), size: const Size(1000, 800));
    final name = find.text('Brian Otieno');
    final x = tester.getTopLeft(name).dx;
    await tester.drag(
      find.byKey(const ValueKey('grid-across')),
      const Offset(-500, 0),
      kind: PointerDeviceKind.touch,
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(name).dx, closeTo(x, 1));
    await tester.tap(name);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
  });

  testWidgets('views: a shared one, changing it, a new one, removing it, '
      'and the last one comes back', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-1');
    expect(countText(tester), '14 of 40 records');
    await tap(tester, 'grid-heading-14');
    await tap(tester, 'grid-menu-up');
    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-update');
    final sent = cloud.calls.lastWhere((c) => c.$1 == 'grid_view_save').$2;
    expect((sent['p']! as Map)['id'], 1);
    expect((sent['p']! as Map)['shared'], true);

    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-new');
    await tester.enterText(
      find.byKey(const ValueKey('grid-view-name')),
      'My offers',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'grid-view-save');
    expect(find.text('My offers'), findsOneWidget);

    // Opened again: the same view.
    await tester.pumpWidget(const SizedBox());
    await pump(tester, cloud);
    expect(find.text('My offers'), findsOneWidget);
    expect(countText(tester), '14 of 40 records');

    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-remove');
    await tap(tester, 'grid-view-remove-yes');
    expect(countText(tester), '40 records');
    expect(cloud.views.length, 1);
  });

  testWidgets('a view someone else saves again: followed when it wasn’t '
      'changed here, asked about before saving over it when it was', (
    tester,
  ) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-1');
    expect(countText(tester), '14 of 40 records');
    Future<void> theirs(String status) async {
      cloud.views[0] = {
        ...cloud.views[0],
        'config': {
          'filters': [
            {
              'field': 12,
              'op': 'anyOf',
              'value': [status],
            },
          ],
        },
      };
      await tap(tester, 'grid-refresh');
    }

    await theirs('s2');
    expect(countText(tester), '13 of 40 records');
    await tap(tester, 'grid-view-menu');
    expect(find.byKey(const ValueKey('grid-view-undo')), findsNothing);
    await closePanel(tester);

    await tap(tester, 'grid-heading-14');
    await tap(tester, 'grid-menu-up');
    await theirs('s1');
    // What was changed here stays.
    expect(countText(tester), '13 of 40 records');
    int saves() => cloud.calls.where((c) => c.$1 == 'grid_view_save').length;
    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-update');
    expect(find.textContaining('Save over a newer'), findsOneWidget);
    expect(saves(), 0);
    await tap(tester, 'grid-practice-yes');
    expect(saves(), 1);
    expect(countText(tester), '13 of 40 records');
  });

  testWidgets('never opened here: on the first view for everyone, until it is '
      'shown another way', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud, fresh: true);
    expect(find.text('Awaiting offers'), findsOneWidget);
    expect(countText(tester), '14 of 40 records');
    // As it is, not as something changed.
    await tap(tester, 'grid-view-menu');
    expect(find.byKey(const ValueKey('grid-view-undo')), findsNothing);
    await tap(tester, 'grid-view-all');
    expect(countText(tester), '40 records');
    expect(find.text('All records'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, cloud, fresh: true);
    expect(countText(tester), '40 records');
  });

  testWidgets('grouped last to first, and records in a column’s colours', (
    tester,
  ) async {
    await pump(tester, _Cloud());
    await tap(tester, 'grid-group');
    expect(find.byKey(const ValueKey('grid-group-way')), findsNothing);
    await tap(tester, 'grid-group-field');
    await tester.tap(find.text('Country').last);
    await tester.pumpAndSettle();
    await tap(tester, 'grid-group-way');
    await tester.tap(find.text('Last → First').last);
    await tester.pumpAndSettle();
    await closePanel(tester);
    expect(find.byKey(const ValueKey('grid-group-"c3"')), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-group-')), findsNothing);

    Finder bars() => find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => value.startsWith('grid-color-rec'),
        _ => false,
      },
    );
    expect(bars(), findsNothing);
    await tap(tester, 'grid-color');
    await tap(tester, 'grid-color-by-13');
    expect(bars(), findsWidgets);
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: bars().first, matching: find.byType(DecoratedBox)),
    );
    expect(
      (box.decoration as BoxDecoration).color,
      AirtableTags.exact('tealLight2').$1,
    );
    await tap(tester, 'grid-color');
    await tap(tester, 'grid-color-by-0');
    expect(bars(), findsNothing);
  });

  testWidgets('someone who only sees the table can’t change a shared view, '
      'and has no copy from Airtable to look after', (tester) async {
    final cloud = _Cloud(level: 1);
    await pump(tester, cloud, role: UserRole.team);
    expect(find.text('Account number'), findsNothing);
    expect(find.byKey(const ValueKey('grid-import-status')), findsNothing);
    expect(cloud.calls.any((c) => c.$1 == 'grid_import_status'), isFalse);
    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-1');
    await tap(tester, 'grid-heading-14');
    await tap(tester, 'grid-menu-up');
    await tap(tester, 'grid-view-menu');
    expect(find.byKey(const ValueKey('grid-view-update')), findsNothing);
    expect(find.byKey(const ValueKey('grid-view-remove')), findsNothing);
    await tap(tester, 'grid-view-new');
    expect(find.byKey(const ValueKey('grid-view-shared')), findsNothing);
  });

  testWidgets('refreshing brings what changed; when it fails the records '
      'stay, and a table taken away goes', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    cloud
      ..version = 6
      ..changed = [
        {
          ..._Cloud.row(1),
          'cells': {'11': 'Brian Renamed'},
        },
      ]
      ..gone = ['rec00000000000000'];
    await tap(tester, 'grid-refresh');
    expect(cloud.calls.lastWhere((c) => c.$1 == 'grid_read').$2['p_since'], 5);
    expect(find.text('Brian Renamed'), findsOneWidget);
    expect(countText(tester), '39 records');

    cloud.fail = CloudException('unreachable');
    await tap(tester, 'grid-refresh');
    expect(find.byKey(const ValueKey('grid-error')), findsOneWidget);
    expect(countText(tester), '39 records');

    cloud.fail = CloudException('unknown_table');
    await tap(tester, 'grid-refresh');
    expect(find.textContaining('isn’t open to you any more'), findsOneWidget);
    expect(find.text('Brian Renamed'), findsNothing);
  });

  testWidgets('admins see how the copy is doing and ask for it again', (
    tester,
  ) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-import-status');
    expect(find.text('9,129'), findsOneWidget);
    expect(find.text('3 of 7'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('grid-import-now')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Copying soon…'), findsOneWidget);
    // It looks again by itself, and brings the table up to date.
    cloud.waiting = false;
    final reads = cloud.calls.where((c) => c.$1 == 'grid_read').length;
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Copy again now'), findsOneWidget);
    expect(
      cloud.calls.where((c) => c.$1 == 'grid_read').length,
      greaterThan(reads),
    );
  });

  testWidgets('a table says what still keeps it in Airtable', (tester) async {
    final cloud = _Cloud()
      ..keeps = [
        {'code': 'days', 'table': 'Applications Tracker', 'n': 4},
        {'code': 'drive', 'table': 'SOP tracker', 'n': 1},
      ];
    await pump(tester, cloud);
    await tap(tester, 'grid-import-status');
    await tap(tester, 'grid-import-move');
    expect(find.byKey(const ValueKey('grid-import-dialog')), findsNothing);
    expect(find.textContaining('4 more nights'), findsOneWidget);
    expect(find.textContaining('SOP tracker: Has files'), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-move-told')), findsNothing);
    await tap(tester, 'grid-move-go');
    expect(cloud.calls.any((c) => c.$1 == 'grid_move'), isFalse);
  });

  testWidgets('a table is moved to the app once the box is ticked and '
      'Airtable was read, and back', (tester) async {
    final cloud = _Cloud()..reading = true;
    await pump(tester, cloud);
    await tap(tester, 'grid-import-status');
    await tap(tester, 'grid-import-move');
    await tap(tester, 'grid-move-go');
    expect(cloud.calls.any((c) => c.$1 == 'grid_move'), isFalse);
    await tap(tester, 'grid-move-told');
    await tester.tap(find.byKey(const ValueKey('grid-move-go')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('grid-move-working')), findsOneWidget);
    expect(cloud.calls.lastWhere((c) => c.$1 == 'grid_move').$2, {
      'p_table': 1,
      'p_group': [1, 21],
    });
    cloud.reading = false;
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grid-move-working')), findsNothing);
    expect(find.text('30 January'), findsOneWidget);
    expect(find.text('537'), findsOneWidget);

    // Compared when it's asked for; looked at again until it's done.
    await tap(tester, 'grid-move-check');
    expect(find.text('Comparing soon…'), findsOneWidget);
    cloud
      ..comparing = false
      ..differences = 1;
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Compare again'), findsOneWidget);
    expect(find.text('What differs'), findsOneWidget);
    await tap(tester, 'grid-move-back');
    expect(find.textContaining('so they come back'), findsOneWidget);
    // The cross goes back to how it stands, not out of the window.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Check the move'), findsOneWidget);

    await tap(tester, 'grid-move-status');
    await tap(tester, 'grid-move-back');
    await tap(tester, 'grid-move-told');
    await tap(tester, 'grid-move-go');
    expect(cloud.moved, isFalse);
    expect(find.text('Move Applications Tracker to the app'), findsOneWidget);
  });

  testWidgets('phones: the tables first, then one as cards, and back', (
    tester,
  ) async {
    await pump(tester, _Cloud(), size: const Size(390, 844));
    expect(find.byKey(const ValueKey('tables-list')), findsOneWidget);
    await tap(tester, 'tables-item-1');
    expect(find.byKey(const ValueKey('grid-cards')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tables-list')), findsOneWidget);
    await tap(tester, 'tables-item-1');
    await tap(tester, 'tables-back');
    expect(find.byKey(const ValueKey('tables-list')), findsOneWidget);
  });

  testWidgets('one table opens by itself, with no list', (tester) async {
    await pump(tester, _Cloud()..only = true, size: const Size(390, 844));
    expect(find.byKey(const ValueKey('grid-cards')), findsOneWidget);
    expect(find.byKey(const ValueKey('tables-back')), findsNothing);
  });

  for (final (name, size, text) in [
    ('a small phone', const Size(320, 568), 2.0),
    ('a phone on its side', const Size(844, 390), 1.3),
    ('a tablet', const Size(720, 1152), 1.6),
    ('a computer', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('nothing is cut off with large text on $name', (tester) async {
      await pump(tester, _Cloud(), size: size, text: text);
      if (find.byKey(const ValueKey('tables-list')).evaluate().isNotEmpty) {
        await tap(tester, 'tables-item-1');
      }
      for (final (open, close) in [
        ('grid-filter', 'Cancel'),
        ('grid-group', 'Cancel'),
        ('grid-sort', 'Cancel'),
        ('grid-import-status', 'Close'),
      ]) {
        await tester.ensureVisible(find.byKey(ValueKey(open)));
        await tester.pumpAndSettle();
        await tap(tester, open);
        // As full as each gets: two filters, and a column with its order.
        if (open == 'grid-filter') {
          await tester.ensureVisible(
            find.byKey(const ValueKey('grid-filter-add')),
          );
          await tester.pumpAndSettle();
          await tap(tester, 'grid-filter-add');
          expect(find.byKey(const ValueKey('grid-filter-any')), findsOneWidget);
        }
        if (open == 'grid-sort') {
          await tap(tester, 'grid-sort-field-0');
          await tester.tap(find.text('Student name').last);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('grid-sort-up-0')), findsOneWidget);
        }
        final wrong = tester.takeException();
        expect(
          wrong,
          isNull,
          reason: wrong is FlutterError
              ? '$open ${wrong.toStringDeep()}'
              : open,
        );
        // A window by its cross or Cancel, a phone's page by its arrow, a
        // panel by a click beside it.
        final way = [
          find.byKey(const ValueKey('phone-page-back')),
          find.byTooltip('Close'),
          find.text(close),
        ].where((w) => w.evaluate().isNotEmpty).firstOrNull;
        if (way == null) {
          await closePanel(tester);
        } else {
          await tester.tap(way.last);
          await tester.pumpAndSettle();
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  // ---- Changing records (T4) ---------------------------------------------------

  GridField field(int id) => _data().fieldById[id]!;

  test('what is typed or pasted becomes what the cell keeps', () {
    expect(gridParse(field(15), 'KSh 1,250.50'), 1250.5);
    expect(gridParse(field(15), '−300'), -300);
    for (final bad in ['abc', 'NaN', 'Infinity', '1.2.3']) {
      expect(() => gridParse(field(15), bad), throwsFormatException);
    }
    expect(gridParse(field(11), '  '), isNull);
    expect(gridParse(field(12), 'cas RECEIVED'), 's2');
    expect(() => gridParse(field(12), 'Nope'), throwsFormatException);
    expect(gridParse(field(16), 'Yes'), true);
    expect(gridParse(field(16), 'no'), isNull);
    for (final day in [
      '2026-12-22',
      'December 22, 2026',
      '22/12/2026',
      '22 Dec 2026',
      '22-12-2026',
      '22.12.26',
      '22/12/26',
    ]) {
      expect(gridParse(field(14), day), '2026-12-22', reason: day);
    }
    expect(() => gridParse(field(14), '32/12/2026'), throwsFormatException);
    expect(() => gridParse(field(14), '31/02/2026'), throwsFormatException);
    // Two figures are the nearest such year: a birthday isn't in 2098.
    expect(gridParse(field(14), '3/4/98'), '1998-04-03');
    final now = DateTime.now();
    expect(
      gridParse(field(14), 'Tomorrow'),
      gridDayCell(DateTime(now.year, now.month, now.day + 1)),
    );
    expect(gridParse(field(14), 'today'), gridDayCell(now));
    // What a cell shows can be pasted into another.
    final time = GridField(id: 1, name: 'At', type: GridType.datetime);
    expect(
      gridParse(time, const GridWords().text(time, '2026-12-22T07:30:00Z')),
      '2026-12-22T07:30:00Z',
    );
    // A date and time in a column of days: its day here.
    final at = DateTime(2026, 12, 22, 9, 5);
    for (final typed in [
      gridTimeCell(at),
      const GridWords().text(time, gridTimeCell(at)),
      '2026-12-22 09:05',
    ]) {
      expect(gridParse(field(14), typed), '2026-12-22', reason: typed);
    }
    for (final bad in ['2026-02-31', '2026-02-31 10:00', '2026-13-45']) {
      expect(() => gridParse(field(14), bad), throwsFormatException);
      expect(() => gridParse(time, bad), throwsFormatException);
    }
    expect(gridEditText(field(15), 50000.0), '50000');
    expect(gridNewRecord(), matches(RegExp(r'^rec[A-Za-z0-9]{14}$')));
  });

  test('numbers, emails and links are found in what a cell holds', () {
    for (final (typed, chat) in [
      ('0712 345 678', '254712345678'),
      ('+44 20 7946 0958', '442079460958'),
      ('0112233445 / 0722000111', '254112233445'),
      ('254712345678', '254712345678'),
      ('00971 50 123 4567', '971501234567'),
      ('12345', null),
      ('no number', null),
    ]) {
      expect(gridWhatsApp(typed), chat, reason: typed);
    }
    GridField of(GridType t) => GridField(id: 1, name: 'It', type: t);
    List<String> keys(GridType t, Object? v) => [
      for (final a in gridActions(of(t), v)) a.key,
    ];
    expect(keys(GridType.phone, '0712 345 678'), ['call', 'whatsapp']);
    expect(keys(GridType.phone, 'none yet'), isEmpty);
    expect(keys(GridType.email, 'amina@example.com'), ['email']);
    expect(keys(GridType.text, 'See https://example.com/a?b=1.'), ['link']);
    // Nothing but web pages is ever opened from a cell.
    expect(keys(GridType.text, 'file:///C:/x or javascript:alert(1)'), isEmpty);
    expect(keys(GridType.number, 712345678), isEmpty);
    expect(keys(GridType.text, null), isEmpty);
  });

  test('cells as text, and back', () {
    const cells = [
      ['Amina', 'two\nlines', 'a "quoted" word'],
      ['', '"starts so', '+254 700 000000'],
    ];
    expect(gridFromTsv(gridTsv(cells)), cells);
    expect(
      gridTsv(const [
        ['=1+1', '-300', '@x'],
      ]),
      "'=1+1\t-300\t'@x",
    );
    // As Excel ends it; and a quote that's only a quote.
    expect(gridFromTsv('a\tb\r\nc\td\r\n'), [
      ['a', 'b'],
      ['c', 'd'],
    ]);
    expect(gridFromTsv('"tall\tx'), [
      ['"tall', 'x'],
    ]);
  });

  test('what a column says under the sheet', () {
    final data = _data();
    String say(GridSum s, int f, [List<GridRow>? rows]) =>
        gridSummary(s, field(f), rows ?? data.rows, const GridWords());
    expect(say(GridSum.filled, 13), '30');
    expect(say(GridSum.empty, 13), '10');
    expect(say(GridSum.percentFilled, 13), '75%');
    expect(say(GridSum.ticked, 16), '8');
    expect(say(GridSum.unticked, 16), '32');
    expect(say(GridSum.sum, 15), 'KSh 1,475,000');
    expect(say(GridSum.min, 15), 'KSh 50,000');
    expect(say(GridSum.max, 15), 'KSh 97,500');
    expect(say(GridSum.average, 15), 'KSh 73,750');
    expect(say(GridSum.latest, 14), contains('2026'));
    expect(say(GridSum.percentFilled, 13, const []), '0%');
    expect(say(GridSum.average, 15, const []), '—');
    // Kept with the view.
    const c = GridViewConfig(summary: {15: 'sum'});
    expect(GridViewConfig.fromJson(c.toJson()), c);
    expect(c, isNot(GridViewConfig.standard));
  });

  String rec(int i) => _Cloud.row(i)['rec']! as String;

  group('saving', () {
    late _Cloud cloud;
    late ProviderContainer c;
    late GridDataNotifier table;
    GridRow? shown(int i) =>
        c.read(gridDataProvider(1)).value!.rowByRec[rec(i)];
    List<QueuedEdit> waiting() => c.read(editQueueProvider);

    setUp(() async {
      cloud = _Cloud()..app = true;
      c = make(cloud);
      c.listen(gridDataProvider(1), (_, _) {});
      await c.read(gridDataProvider(1).future);
      table = c.read(gridDataProvider(1).notifier);
    });

    test('shows at once, then as the online database has it', () async {
      final done = table.change(rec(0), {'11': 'Amina H'}, label: 'Name');
      expect(shown(0)!.cells['11'], 'Amina H');
      expect(cloud.cellsOf(0)['11'], 'Amina Hassan');
      final saved = await done;
      expect(saved.waiting, isFalse);
      expect(saved.clashes, isEmpty);
      expect(cloud.cellsOf(0)['11'], 'Amina H');
      expect(shown(0)!.version, cloud.version);
    });

    test('Airtable too busy: the change waits here instead of being lost, '
        'and the next ones don’t keep it busy', () async {
      int sent() => cloud.calls.where((c) => c.$1 == 'grid_save').length;
      cloud.refuse = CloudException('airtable_limit');
      final a = await table.change(rec(0), {'11': 'Kept'}, label: 'Name');
      expect(a.waiting, isTrue);
      expect(shown(0)!.cells['11'], 'Kept');
      expect(waiting().single.error, isNull);
      final tried = sent();
      final b = await table.change(rec(1), {'11': 'Too'}, label: 'Name');
      expect(b.waiting, isTrue);
      expect(sent(), tried);
      cloud.refuse = null;
      await c.read(editQueueProvider.notifier).flush();
      expect(waiting(), isEmpty);
      expect(cloud.cellsOf(0)['11'], 'Kept');
      expect(cloud.cellsOf(1)['11'], 'Too');

      // Something wrong with the change itself is still said at once.
      cloud.refuse = CloudException('bad_value');
      await expectLater(
        table.change(rec(0), {'11': 'No'}, label: 'Name'),
        throwsA(isA<CloudException>()),
      );
      expect(waiting(), isEmpty);
      expect(shown(0)!.cells['11'], 'Kept');
    });

    test('two quick changes of one cell go in order and don’t clash', () async {
      final a = table.change(rec(0), {'12': 's2'}, label: 'Status');
      final b = table.change(rec(0), {'12': 's3'}, label: 'Status');
      expect(shown(0)!.cells['12'], 's3');
      expect((await a).clashes, isEmpty);
      expect((await b).clashes, isEmpty);
      expect(cloud.cellsOf(0)['12'], 's3');
    });

    test('a cell someone else changed is left alone, the others are '
        'saved', () async {
      cloud.set(0, '12', 's3');
      final saved = await table.change(rec(0), {
        '12': 's2',
        '16': null,
      }, label: 'x');
      expect(saved.clashes, {'12': 's3'});
      expect(shown(0)!.cells['12'], 's3');
      expect(cloud.cellsOf(0).containsKey('16'), isFalse);
      // Seen before a refresh brought theirs: still a clash.
      cloud.set(1, '11', 'Theirs');
      await table.refresh();
      final late = await table.change(
        rec(1),
        {'11': 'Mine'},
        label: 'x',
        shown: {'11': 'Brian Otieno'},
      );
      expect(late.clashes, {'11': 'Theirs'});
    });

    test('a second quick change after one that clashed is checked against '
        'what the person thought was there', () async {
      cloud.set(0, '12', 's3');
      final a = table.change(rec(0), {'12': 's2'}, label: 'x');
      final b = table.change(rec(0), {'12': 's1'}, label: 'x');
      expect((await a).clashes, {'12': 's3'});
      expect((await b).clashes, {'12': 's3'});
      expect(cloud.cellsOf(0)['12'], 's3');
    });

    test('refused: back as it was', () async {
      cloud.fail = CloudException('too_long');
      await expectLater(
        table.change(rec(0), {'11': 'x'}, label: 'x'),
        throwsA(isA<CloudException>()),
      );
      expect(shown(0)!.cells['11'], 'Amina Hassan');
      expect(waiting(), isEmpty);
    });

    test('offline: a new record and changes wait, show, and arrive in '
        'order', () async {
      cloud.fail = TimeoutException('offline');
      final id = gridNewRecord();
      expect(await table.add(id, {'12': 's1'}, label: 'New record'), isTrue);
      await table.change(id, {'11': 'Zed'}, label: 'x');
      await table.change(rec(0), {'11': 'One'}, label: 'x');
      await table.change(rec(0), {'11': 'Two'}, label: 'x');
      await table.delete(rec(2), label: 'x');
      expect(waiting().length, 4, reason: 'the newer name replaces the older');
      final now = c.read(gridDataProvider(1)).value!;
      expect(now.rowByRec[id]!.cells, {'12': 's1', '11': 'Zed'});
      expect(now.rowByRec[rec(0)]!.cells['11'], 'Two');
      expect(now.rowByRec[rec(2)], isNull);

      cloud.fail = null;
      await c.read(editQueueProvider.notifier).flush();
      expect(waiting(), isEmpty);
      expect(cloud.rows.last['cells'], {'12': 's1', '11': 'Zed'});
      expect(cloud.cellsOf(0)['11'], 'Two');
      expect(cloud.rows.any((r) => r['rec'] == rec(2)), isFalse);
      final after = c.read(gridDataProvider(1)).value!;
      expect(after.rowByRec[id]!.version, greaterThan(0));
      expect(after.rowByRec[rec(2)], isNull);
      // Changed again after it went: from what is there now.
      final again = await table.change(rec(0), {'11': 'Three'}, label: 'x');
      expect(again.clashes, isEmpty);
    });

    test('offline, changed by someone else meanwhile: kept with why, theirs '
        'shows, and Try again uses mine', () async {
      cloud.fail = TimeoutException('offline');
      await table.change(rec(0), {'12': 's2'}, label: 'x');
      cloud
        ..fail = null
        ..set(0, '12', 's3');
      final queue = c.read(editQueueProvider.notifier);
      await queue.flush();
      expect(waiting().single.error, contains('Someone else'));
      expect(shown(0)!.cells['12'], 's3');
      // The record's other cells aren't held up.
      await table.change(rec(0), {'11': 'Other'}, label: 'x');
      expect(cloud.cellsOf(0)['11'], 'Other');
      await queue.retry(waiting().single.id);
      expect(waiting(), isEmpty);
      expect(cloud.cellsOf(0)['12'], 's2');
      expect(shown(0)!.cells['12'], 's2');
    });

    test('a refresh read before a change was saved doesn’t undo it', () {
      final data = _data().withRow(
        GridRow.fromJson({
          ..._Cloud.row(0),
          'v': 9,
          'cells': {'11': 'New'},
        }),
      );
      final next = GridData.fromJson({
        'version': 8,
        'stamp': '1:3',
        'full': false,
        'fields': _Cloud.fields,
        'rows': [_Cloud.row(0)],
        'gone': const [],
      }, data);
      expect(next.rowByRec[rec(0)]!.cells['11'], 'New');
    });
  });

  group('changing the sheet', () {
    Future<_Cloud> open(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      await pump(tester, cloud);
      return cloud;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('typing in a cell, moving with the keyboard, emptying and '
        'undoing', (tester) async {
      final cloud = await open(tester);
      expect(find.text('View only'), findsNothing);
      final typing = find.byKey(const ValueKey('grid-cell-text'));
      await tap(tester, 'grid-cell-${rec(0)}-11');
      expect(typing, findsNothing);
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsNothing);
      await tap(tester, 'grid-cell-${rec(0)}-11');
      await tester.enterText(typing, 'Amina Changed');
      await press(tester, LogicalKeyboardKey.enter);
      expect(cloud.cellsOf(0)['11'], 'Amina Changed');
      // One down: escape leaves it as it was.
      await press(tester, LogicalKeyboardKey.enter);
      await tester.enterText(typing, 'Not this');
      await press(tester, LogicalKeyboardKey.escape);
      expect(typing, findsNothing);
      expect(cloud.cellsOf(1)['11'], 'Brian Otieno');
      await press(tester, LogicalKeyboardKey.delete);
      expect(cloud.cellsOf(1).containsKey('11'), isFalse);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(1)['11'], 'Brian Otieno');
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(0)['11'], 'Amina Hassan');

      // A number that isn't one stays open.
      await tap(tester, 'grid-cell-${rec(0)}-15');
      await press(tester, LogicalKeyboardKey.enter);
      await tester.enterText(typing, 'lots');
      await press(tester, LogicalKeyboardKey.enter);
      expect(typing, findsOneWidget);
      expect(find.textContaining('isn’t a number'), findsOneWidget);
      await tester.enterText(typing, '1,000');
      await press(tester, LogicalKeyboardKey.tab);
      expect(cloud.cellsOf(0)['15'], 1000);
      // Tab went to the tick box.
      await press(tester, LogicalKeyboardKey.enter);
      expect(cloud.cellsOf(0).containsKey('16'), isFalse);
      // Left by a click elsewhere: saved.
      await tap(tester, 'grid-cell-${rec(2)}-11');
      await tap(tester, 'grid-cell-${rec(2)}-11');
      await tester.enterText(typing, 'Carol Clicked');
      await tap(tester, 'grid-cell-${rec(4)}-11');
      expect(cloud.cellsOf(2)['11'], 'Carol Clicked');
      await press(tester, LogicalKeyboardKey.space);
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    /// The clipboard, as these tests see it.
    String? clip;
    setUp(() {
      clip = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clip = (call.arguments as Map)['text'] as String?;
            }
            return call.method == 'Clipboard.getData' && clip != null
                ? {'text': clip}
                : null;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    testWidgets('nothing that matches: the headings and the line to add a '
        'record stay', (tester) async {
      await open(tester);
      await tap(tester, 'grid-search-open');
      await tester.enterText(
        find.byKey(const ValueKey('grid-search')),
        'nobody by this name',
      );
      await tester.pumpAndSettle();
      expect(find.text('Nothing matches'), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-heading-12')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-add-end')), findsOneWidget);
      await tester.tap(find.text('Clear search and filters'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('grid-row-${rec(0)}')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a very wide name leaves room for the others', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      cloud.small();
      (cloud.views.last['config']! as Map)['widths'] = {'11': 900, '12': 60};
      await pump(tester, cloud, size: const Size(720, 1152));
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-7');
      final name = tester.getRect(
        find.byKey(ValueKey('grid-cell-${rec(0)}-11')),
      );
      expect(name.right, lessThan(450));
      await tap(tester, 'grid-cell-${rec(0)}-12');
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a table with few columns: at the left, its scrollbar at the '
        'edge of the page, and a line of its own to add a record', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      cloud.small();
      await pump(tester, cloud);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-7');
      Rect at(String key) => tester.getRect(find.byKey(ValueKey(key)));
      final page = at('grid-down-bar');
      expect(at('grid-row-${rec(0)}').left, page.left);
      expect(page.right, tester.getRect(find.byType(TablesScreen)).right);
      // Headings, records and the end of the row in one line.
      expect(at('grid-heading-17').left, at('grid-cell-${rec(0)}-17').left);
      expect(at('grid-row-${rec(0)}').right, lessThan(page.right - 200));
      expect(at('grid-row-${rec(0)}').height, greaterThan(100));
      expect(at('grid-add-end').height, lessThan(50));
      expect(at('grid-add-end').top, at('grid-row-${rec(3)}').bottom);
      // Dragged over the empty side, it takes the last column.
      await dragMouse(
        tester,
        middle(tester, 'grid-cell-${rec(0)}-12'),
        Offset(page.right - 50, middle(tester, 'grid-row-${rec(1)}').dy),
      );
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(clip!.split('\n').first, startsWith('Awaiting offer letter\t'));
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    Future<void> shift(WidgetTester tester, Future<void> Function() run) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await run();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    Future<void> rightClick(WidgetTester tester, String key) async {
      await tester.tapAt(
        middle(tester, key),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('several cells: picked by dragging, copied, pasted, emptied '
        'and undone in one go', (tester) async {
      final cloud = await open(tester);
      await dragMouse(
        tester,
        middle(tester, 'grid-cell-${rec(0)}-12'),
        middle(tester, 'grid-cell-${rec(2)}-13'),
      );
      expect(find.byKey(const ValueKey('grid-cell-text')), findsNothing);
      expect(find.byKey(const ValueKey('grid-pick')), findsNothing);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(
        clip,
        'Awaiting offer letter\tUK\nCAS received\tAustralia\nOn hold\tCanada',
      );
      List<Object?> status(int from) => [
        for (var i = from; i < from + 3; i++) cloud.cellsOf(i)['12'],
      ];
      expect(status(4), ['s2', 's3', 's1']);
      await tap(tester, 'grid-cell-${rec(4)}-12');
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(status(4), ['s1', 's2', 's3']);
      expect(cloud.cellsOf(6)['13'], 'c3');
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(status(4), ['s2', 's3', 's1']);

      // Still on the first of them: with Shift and the arrows, then emptied.
      await shift(tester, () async {
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.arrowDown);
      });
      await press(tester, LogicalKeyboardKey.delete);
      expect(status(4), [null, null, null]);
      expect(cloud.cellsOf(7)['12'], isNotNull);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(status(4), ['s2', 's3', 's1']);

      // From a spreadsheet: what fits goes in, and what didn't is said.
      clip = 'Zed\tNo such status\r\nYan\tOn hold\r\n';
      await tap(tester, 'grid-cell-${rec(4)}-11');
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(cloud.cellsOf(4)['11'], 'Zed');
      expect(cloud.cellsOf(4)['12'], 's2');
      expect(cloud.cellsOf(5)['11'], 'Yan');
      expect(cloud.cellsOf(5)['12'], 's3');
      expect(find.textContaining('1 cell was left'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    Future<void> ctrlShift(WidgetTester tester, LogicalKeyboardKey key) =>
        shift(tester, () => ctrl(tester, key));

    testWidgets('undo and redo go through edits, a new record and a deleted '
        'one in order, by key or button, and outlive the page', (tester) async {
      final cloud = await open(tester);
      IconButton button(String key) =>
          tester.widget(find.byKey(ValueKey('grid-$key')));
      expect(button('undo').onPressed, isNull);
      expect(button('redo').onPressed, isNull);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await press(tester, LogicalKeyboardKey.delete);
      expect(cloud.cellsOf(0)['12'], isNull);
      expect(button('undo').tooltip, 'Undo: Status · Amina Hassan (Ctrl+Z)');
      await rightClick(tester, 'grid-cell-${rec(1)}-12');
      await tap(tester, 'grid-do-duplicate');
      final made = '${cloud.rows.last['rec']}';
      await rightClick(tester, 'grid-number-$made');
      await tap(tester, 'grid-do-delete');
      expect(cloud.rows, hasLength(40));

      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.rows.any((r) => r['rec'] == made), isTrue);
      expect(find.byType(SnackBar), findsNothing);
      await tap(tester, 'grid-undo');
      expect(cloud.rows, hasLength(40));
      expect(cloud.cellsOf(0)['12'], isNull);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(0)['12'], 's1');
      expect(button('undo').onPressed, isNull);

      // Another table and back: still there to do again.
      await tap(tester, 'tables-item-2');
      await tap(tester, 'tables-item-1');
      await ctrlShift(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(0)['12'], isNull);
      await ctrl(tester, LogicalKeyboardKey.keyY);
      expect(cloud.rows.any((r) => r['rec'] == made), isTrue);
      await tap(tester, 'grid-redo');
      expect(cloud.rows.any((r) => r['rec'] == made), isFalse);
      expect(button('redo').onPressed, isNull);

      // Something new: what was taken back can't be done again.
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      await tap(tester, 'grid-cell-${rec(2)}-12');
      await press(tester, LogicalKeyboardKey.delete);
      expect(button('redo').onPressed, isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('keys: to the ends, a screenful, all, cut, fill down, tick '
        'and a new record', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await press(tester, LogicalKeyboardKey.end);
      await press(tester, LogicalKeyboardKey.home);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(clip, 'Amina Hassan');
      await ctrl(tester, LogicalKeyboardKey.end);
      expect(find.byKey(ValueKey('grid-row-${rec(39)}')), findsOneWidget);
      await ctrl(tester, LogicalKeyboardKey.home);
      await press(tester, LogicalKeyboardKey.pageDown);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(clip, isNot('Amina Hassan'));

      await ctrl(tester, LogicalKeyboardKey.home);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await shift(tester, () async {
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.arrowDown);
      });
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(
        [for (var i = 0; i < 4; i++) cloud.cellsOf(i)['12']],
        ['s1', 's1', 's1', 's1'],
      );
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(1)['12'], 's2');
      // One cell: from the one over it.
      await tap(tester, 'grid-cell-${rec(1)}-13');
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(cloud.cellsOf(1)['13'], 'c1');
      await ctrl(tester, LogicalKeyboardKey.keyX);
      expect(clip, 'UK');
      expect(cloud.cellsOf(1)['13'], isNull);

      await shift(tester, () => press(tester, LogicalKeyboardKey.space));
      expect(find.text('1 record ticked'), findsOneWidget);
      await tap(tester, 'grid-ticked-clear');

      // Many at once: only after asking.
      await tap(tester, 'grid-cell-${rec(2)}-13');
      await ctrl(tester, LogicalKeyboardKey.keyA);
      await press(tester, LogicalKeyboardKey.delete);
      expect(find.text('Empty the cells of 40 records?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(5)['11'], 'Felix Mutua');

      await tap(tester, 'grid-cell-${rec(1)}-13');
      await shift(tester, () => press(tester, LogicalKeyboardKey.enter));
      expect(cloud.rows, hasLength(41));
      expect(find.byKey(const ValueKey('grid-cell-text')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Ctrl+F searches: what matches stands out, a hidden field is '
        'said, and the keyboard goes to the records and back', (tester) async {
      final cloud = await open(tester);
      final box = find.byKey(const ValueKey('grid-search'));
      await ctrl(tester, LogicalKeyboardKey.keyF);
      expect(tester.widget<TextField>(box).focusNode!.hasFocus, isTrue);
      await tester.enterText(box, 'amina');
      await tester.pumpAndSettle();
      expect(countText(tester), '4 of 40 records');
      Color? colour(String key) => tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(Container),
            ),
          )
          .first
          .color;
      expect(
        colour('grid-cell-${rec(0)}-11'),
        isNot(colour('grid-cell-${rec(0)}-13')),
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(clip, 'Amina Hassan');
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.escape);
      expect(box, findsNothing);
      expect(countText(tester), '40 records');
      // On the records again.
      await press(tester, LogicalKeyboardKey.delete);
      expect(cloud.cellsOf(0)['11'], isNull);
      await ctrl(tester, LogicalKeyboardKey.keyZ);

      await tap(tester, 'grid-heading-13');
      await tap(tester, 'grid-menu-hide');
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await tester.enterText(box, 'canada');
      await tester.pumpAndSettle();
      expect(countText(tester), matches(r' · \d+ found in hidden fields$'));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('one field of the ticked records is changed together, and '
        'undone together', (tester) async {
      final cloud = await open(tester);
      for (final i in [0, 1, 2]) {
        await tap(tester, 'grid-number-${rec(i)}');
      }
      await tap(tester, 'grid-ticked-change');
      expect(find.text('Change a field of 3 records'), findsOneWidget);
      // Nothing to do while nothing is chosen; emptying is asked for.
      bool ready() =>
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('grid-change-yes')),
              )
              .onPressed !=
          null;
      expect(ready(), isFalse);
      await tap(tester, 'grid-change-clear');
      expect(find.text('Empty 3 records'), findsOneWidget);
      expect(ready(), isTrue);
      await tap(tester, 'grid-change-pick');
      await tap(tester, 'grid-pick-s3');
      await tap(tester, 'grid-change-yes');
      List<Object?> of(String key) => [
        for (var i = 0; i < 3; i++) cloud.cellsOf(i)[key],
      ];
      expect(of('12'), ['s3', 's3', 's3']);
      expect(cloud.cellsOf(4)['12'], 's2');
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(of('12'), ['s1', 's2', 's3']);

      await tap(tester, 'grid-ticked-change');
      await tap(tester, 'grid-change-field');
      await tester.tap(find.text('Doc submit date').last);
      await tester.pumpAndSettle();
      final text = find.byKey(const ValueKey('grid-change-text'));
      await tester.enterText(text, 'soon');
      await tester.pumpAndSettle();
      await tap(tester, 'grid-change-yes');
      expect(find.textContaining('isn’t a date'), findsOneWidget);
      await tester.enterText(text, '5/6/2027');
      await tap(tester, 'grid-change-yes');
      expect(of('14'), ['2027-06-05', '2027-06-05', '2027-06-05']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a picked cell with options has an arrow, which opens them', (
      tester,
    ) async {
      final cloud = await open(tester);
      final arrow = find.byKey(const ValueKey('grid-cell-arrow'));
      expect(arrow, findsNothing);
      await tap(tester, 'grid-cell-${rec(0)}-11');
      expect(arrow, findsNothing);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      expect(arrow, findsOneWidget);
      expect(find.byKey(const ValueKey('grid-pick-s3')), findsNothing);
      await tester.tap(arrow);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-pick-s3');
      expect(cloud.cellsOf(0)['12'], 's3');
      // Several cells: nothing opens from them.
      await shift(tester, () => press(tester, LogicalKeyboardKey.arrowDown));
      expect(arrow, findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a date is picked by its cell: a day, today, or none; picking '
        'a year isn’t picking the day', (tester) async {
      final cloud = await open(tester);
      cloud.dated(40, '2026-01-15');
      await tap(tester, 'grid-refresh');
      final cell = 'grid-cell-${rec(0)}-14';
      // Picked first; a click on the picked cell asks.
      await tap(tester, cell);
      expect(find.byKey(const ValueKey('grid-day')), findsNothing);
      Future<void> ask() => tap(tester, cell);

      await ask();
      expect(find.byKey(const ValueKey('grid-day')), findsOneWidget);
      await tester.tap(find.text('January 2026'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2027'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-day')), findsOneWidget);
      expect(cloud.cellsOf(0)['14'], '2026-01-15');
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('grid-day')),
          matching: find.text('20'),
        ),
      );
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['14'], '2027-01-20');
      await ask();
      await tap(tester, 'grid-day-today');
      expect(cloud.cellsOf(0)['14'], gridDayCell(DateTime.now()));
      await ask();
      await tap(tester, 'grid-day-clear');
      expect(cloud.cellsOf(0)['14'], isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a column is fitted to what it holds, and goes back to its '
        'usual width', (tester) async {
      await open(tester);
      double width() =>
          tester.getSize(find.byKey(ValueKey('grid-cell-${rec(0)}-17'))).width;
      await tester.ensureVisible(
        find.byKey(ValueKey('grid-cell-${rec(0)}-17')),
      );
      await tester.pumpAndSettle();
      final before = width();
      await tap(tester, 'grid-heading-17');
      await tap(tester, 'grid-menu-fit');
      final fitted = width();
      expect(fitted, isNot(before));
      expect(find.byKey(const ValueKey('grid-menu-width')), findsNothing);
      await tap(tester, 'grid-heading-17');
      await tap(tester, 'grid-menu-width');
      expect(width(), before);
      final edge = middle(tester, 'grid-width-17');
      for (var i = 0; i < 2; i++) {
        await tester.tapAt(edge, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 80));
      }
      await tester.pumpAndSettle();
      expect(width(), fitted);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('all groups fold and open together', (tester) async {
      await open(tester);
      await tap(tester, 'grid-heading-12');
      await tap(tester, 'grid-menu-group');
      expect(find.byKey(ValueKey('grid-row-${rec(0)}')), findsOneWidget);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fold-groups');
      expect(find.byKey(ValueKey('grid-row-${rec(0)}')), findsNothing);
      expect(find.byKey(const ValueKey('grid-group-"s3"')), findsOneWidget);
      await rightClick(tester, 'grid-group-"s3"');
      await tap(tester, 'grid-unfold-all');
      expect(find.byKey(ValueKey('grid-row-${rec(0)}')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a finger held on a cell, and on a number: what can be done', (
      tester,
    ) async {
      final cloud = _Cloud()..app = true;
      await pump(tester, cloud, size: const Size(1100, 800));
      await tester.longPressAt(middle(tester, 'grid-cell-${rec(1)}-12'));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-do-clear');
      expect(cloud.cellsOf(1)['12'], isNull);
      expect(cloud.cellsOf(0)['12'], 's1');
      await tap(tester, 'grid-undo');
      expect(cloud.cellsOf(1)['12'], 's2');
      await tester.longPressAt(middle(tester, 'grid-number-${rec(2)}'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-do-clear')), findsNothing);
      await tap(tester, 'grid-do-tick');
      expect(find.text('1 record ticked'), findsOneWidget);
    });

    testWidgets('filters and sorting are cleared in one go', (tester) async {
      await open(tester);
      await tap(tester, 'grid-heading-11');
      await tap(tester, 'grid-menu-up');
      await tap(tester, 'grid-filter');
      await tap(tester, 'grid-filter-choices');
      await tap(tester, 'grid-choice-s2');
      await tap(tester, 'grid-choices-done');
      expect(countText(tester), '13 of 40 records');
      await tap(tester, 'grid-filter-clear');
      expect(countText(tester), '40 records');
      await closePanel(tester);
      await tap(tester, 'grid-sort');
      await tap(tester, 'grid-sort-clear');
      await closePanel(tester);
      expect(find.text('Sort'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('undoing leaves alone what someone else changed since', (
      tester,
    ) async {
      final cloud = await open(tester);
      await dragMouse(
        tester,
        middle(tester, 'grid-cell-${rec(0)}-12'),
        middle(tester, 'grid-cell-${rec(2)}-12'),
      );
      await press(tester, LogicalKeyboardKey.delete);
      cloud.set(1, '12', 's1');
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(0)['12'], 's1');
      expect(cloud.cellsOf(1)['12'], 's1', reason: 'theirs, not s2');
      expect(cloud.cellsOf(2)['12'], 's3');
      expect(find.textContaining('1 record was left'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a long paste goes on when another table is opened', (
      tester,
    ) async {
      final cloud = await open(tester);
      clip = [for (var i = 0; i < 25; i++) 'Pasted $i'].join('\n');
      await tap(tester, 'grid-cell-${rec(0)}-11');
      final hold = cloud.hold = Completer();
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await tap(tester, 'tables-item-2');
      cloud.hold = null;
      hold.complete();
      await tester.pumpAndSettle();
      expect(
        [for (var i = 0; i < 26; i++) cloud.cellsOf(i)['11']],
        [
          for (var i = 0; i < 25; i++) 'Pasted $i',
          _Cloud.row(25)['cells'] is Map
              ? (_Cloud.row(25)['cells']! as Map)['11']
              : null,
        ],
      );
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('undoing a paste that is still being sent stops it, and puts '
        'back what was', (tester) async {
      final cloud = await open(tester);
      clip = [for (var i = 0; i < 25; i++) 'Pasted $i'].join('\n');
      final names = [for (var i = 0; i < 40; i++) cloud.cellsOf(i)['11']];
      await tap(tester, 'grid-cell-${rec(0)}-11');
      final hold = cloud.hold = Completer();
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      cloud.hold = null;
      hold.complete();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 40; i++) cloud.cellsOf(i)['11']], names);
      final tried = {
        for (final c in cloud.calls)
          if (c.$1 == 'grid_save') c.$2['p_rec'],
      };
      expect(tried, hasLength(lessThan(25)));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('several lines into a long text: one cell of a spreadsheet, '
        'or asked whether they are one or many', (tester) async {
      final cloud = await open(tester);
      clip = '"First ""line""\nSecond"\r\n';
      await tap(tester, 'grid-cell-${rec(1)}-17');
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(cloud.cellsOf(1)['17'], 'First "line"\nSecond');

      clip = 'One\r\nTwo\r\n';
      final asked = find.byKey(const ValueKey('grid-paste-apart'));
      await tap(tester, 'grid-cell-${rec(4)}-17');
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(asked, findsOneWidget);
      await tap(tester, 'grid-paste-together');
      expect(cloud.cellsOf(4)['17'], 'One\nTwo');
      expect(cloud.cellsOf(5)['17'], isNull);
      // Still on the cell.
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await tap(tester, 'grid-paste-each');
      expect(cloud.cellsOf(4)['17'], 'One');
      expect(cloud.cellsOf(5)['17'], 'Two');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('records moved between the picked cells: only the first stays '
        'picked, so others aren’t emptied', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-heading-11');
      await tap(tester, 'grid-menu-up');
      // Amina Hassan, Amina Hassan 1, 2 and 3.
      await dragMouse(
        tester,
        middle(tester, 'grid-cell-${rec(0)}-12'),
        middle(tester, 'grid-cell-${rec(20)}-12'),
      );
      cloud.set(4, '11', 'Amina Hassan 0');
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.delete);
      expect(cloud.cellsOf(0)['12'], isNull);
      expect(cloud.cellsOf(4)['12'], isNotNull);
      expect(cloud.cellsOf(10)['12'], isNotNull);
      expect(cloud.cellsOf(20)['12'], isNotNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a record that no longer fits the filter: the arrows go on '
        'from there', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-1');
      await tap(tester, 'grid-cell-${rec(6)}-12');
      await press(tester, LogicalKeyboardKey.delete);
      expect(find.byKey(ValueKey('grid-row-${rec(6)}')), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.delete);
      expect(cloud.cellsOf(9)['12'], isNull);
      expect(cloud.cellsOf(0)['12'], 's1');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('several options: a click beside the list keeps them, Escape '
        'doesn’t', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      cloud.columns[2] = {...cloud.columns[2], 'type': 'choices'};
      for (var i = 0; i < 40; i++) {
        cloud.set(i, '13', null);
      }
      await pump(tester, cloud);
      final list = find.byKey(const ValueKey('grid-pick'));
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await tap(tester, 'grid-pick-c1');
      await tap(tester, 'grid-pick-c3');
      await tester.tapAt(const Offset(1400, 700));
      await tester.pumpAndSettle();
      expect(list, findsNothing);
      expect(cloud.cellsOf(0)['13'], ['c1', 'c3']);
      await press(tester, LogicalKeyboardKey.enter);
      expect(list, findsOneWidget);
      await tap(tester, 'grid-pick-c1');
      await tester.showKeyboard(find.byKey(const ValueKey('grid-pick-find')));
      await press(tester, LogicalKeyboardKey.escape);
      expect(list, findsNothing);
      expect(cloud.cellsOf(0)['13'], ['c1', 'c3']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('typing starts a choice, a date and a long text too', (
      tester,
    ) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await press(tester, LogicalKeyboardKey.keyC);
      final find_ = find.byKey(const ValueKey('grid-pick-find'));
      expect(tester.widget<TextField>(find_).controller!.text, 'c');
      await tester.enterText(find_, 'cas');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['12'], 's2');

      await tap(tester, 'grid-cell-${rec(0)}-14');
      await press(tester, LogicalKeyboardKey.digit2);
      final typing = find.byKey(const ValueKey('grid-cell-text'));
      expect(typing, findsOneWidget);
      await tester.enterText(typing, '2026-03-04');
      await press(tester, LogicalKeyboardKey.enter);
      expect(cloud.cellsOf(0)['14'], '2026-03-04');

      await tap(tester, 'grid-cell-${rec(0)}-17');
      await press(tester, LogicalKeyboardKey.keyN);
      final long = tester.widget<TextField>(
        find.byKey(const ValueKey('grid-text')),
      );
      expect(long.controller!.text, 'n');
      expect(long.controller!.selection.baseOffset, 1);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('adding a record while a cell is typed in: that one is saved '
        'first', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      cloud.small();
      await pump(tester, cloud);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-7');
      final typing = find.byKey(const ValueKey('grid-cell-text'));
      await tap(tester, 'grid-cell-${rec(0)}-11');
      await tap(tester, 'grid-cell-${rec(0)}-11');
      await tester.enterText(typing, 'Typed before');
      await tap(tester, 'grid-add-end');
      expect(cloud.cellsOf(0)['11'], 'Typed before');
      expect(cloud.rows, hasLength(5));
      expect((cloud.rows.last['cells']! as Map).containsKey('11'), isFalse);
      // And the new one's name is being typed.
      expect(tester.widget<TextField>(typing).controller!.text, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('ticked records stay so when the views come beside the '
        'sheet', (tester) async {
      await open(tester);
      await tap(tester, 'grid-number-${rec(1)}');
      expect(find.text('1 record ticked'), findsOneWidget);
      await tap(tester, 'grid-side');
      expect(find.text('1 record ticked'), findsOneWidget);
      await tap(tester, 'grid-side');
      expect(find.text('1 record ticked'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the small square fills down, and a tick box takes one '
        'click', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await dragMouse(
        tester,
        middle(tester, 'grid-fill'),
        middle(tester, 'grid-cell-${rec(3)}-12'),
      );
      expect(
        [for (var i = 0; i < 5; i++) cloud.cellsOf(i)['12']],
        ['s1', 's1', 's1', 's1', 's2'],
      );
      await tap(tester, 'grid-tick-${rec(1)}-16');
      expect(cloud.cellsOf(1)['16'], true);
      await tap(tester, 'grid-tick-${rec(1)}-16');
      expect(cloud.cellsOf(1).containsKey('16'), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('records are ticked by their number, to copy or delete '
        'together', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-number-${rec(1)}');
      await shift(tester, () => tap(tester, 'grid-number-${rec(3)}'));
      expect(find.text('3 records ticked'), findsOneWidget);
      await tap(tester, 'grid-ticked-copy');
      expect(clip, contains('Brian Otieno'));
      expect(clip!.split('\n').first, startsWith('Student name\t'));
      // What was said doesn't lie over the buttons.
      expect(find.byType(SnackBar), findsOneWidget);
      await tap(tester, 'grid-ticked-delete');
      await tap(tester, 'grid-delete-many-yes');
      expect(cloud.rows, hasLength(37));
      expect(cloud.deleted, hasLength(3));
      expect(countText(tester), '37 records');
      await tap(tester, 'grid-tick-all');
      expect(find.text('37 records ticked'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      await tap(tester, 'grid-tick-all');
      if (find.byKey(const ValueKey('grid-ticked')).evaluate().isEmpty) {
        await tap(tester, 'grid-tick-all');
      }
      expect(find.byType(SnackBar), findsOneWidget);
      await tap(tester, 'grid-ticked-clear');
      expect(countText(tester), '37 records');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a right click on a record: duplicate, open, delete', (
      tester,
    ) async {
      final cloud = await open(tester);
      await rightClick(tester, 'grid-cell-${rec(0)}-12');
      await tap(tester, 'grid-do-duplicate');
      expect(cloud.rows, hasLength(41));
      final made = (cloud.rows.last['cells']! as Map).cast<String, Object?>();
      expect(made['11'], 'Amina Hassan');
      expect(made['12'], 's1');
      expect(
        made.containsKey('19'),
        isFalse,
        reason:
            'files stay where '
            'they are',
      );
      await tester.drag(
        find.byKey(const ValueKey('grid-rows')),
        const Offset(0, 5000),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      await rightClick(tester, 'grid-cell-${rec(1)}-12');
      await tap(tester, 'grid-do-open');
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await rightClick(tester, 'grid-number-${rec(1)}');
      await tap(tester, 'grid-do-delete');
      expect(cloud.deleted.single['rec'], rec(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a heading dragged to another place, and what a column says '
        'under the sheet', (tester) async {
      await open(tester);
      double left(int f) =>
          tester.getTopLeft(find.byKey(ValueKey('grid-heading-$f'))).dx;
      expect(left(13), greaterThan(left(12)));
      await dragMouse(
        tester,
        middle(tester, 'grid-move-13'),
        Offset(left(12) + 10, middle(tester, 'grid-move-12').dy),
      );
      expect(left(13), lessThan(left(12)));
      expect(left(11), lessThan(left(13)));
      // To where the last one that shows is, and back in a menu: nothing.
      expect(find.byKey(const ValueKey('grid-menu-up')), findsNothing);

      await tap(tester, 'grid-sum-15');
      await tap(tester, 'grid-sum-sum');
      expect(find.textContaining('KSh 1,475,000'), findsOneWidget);
      await tap(tester, 'grid-sum-15');
      await tap(tester, 'grid-sum-none');
      expect(find.textContaining('KSh 1,475,000'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the views down the side, and hiding fields as they are '
        'switched off', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('grid-side-views')), findsNothing);
      await tap(tester, 'grid-side');
      await tap(tester, 'grid-side-1');
      expect(countText(tester), '14 of 40 records');
      await tester.enterText(
        find.byKey(const ValueKey('grid-side-find')),
        'all',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-side-1')), findsNothing);
      await tap(tester, 'grid-side-all');
      expect(countText(tester), '40 records');
      await tap(tester, 'grid-side');
      expect(find.byKey(const ValueKey('grid-side-views')), findsNothing);

      await tap(tester, 'grid-columns');
      await tap(tester, 'grid-hide-12');
      expect(find.byKey(const ValueKey('grid-heading-12')), findsNothing);
      expect(find.text('1 hidden field'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('grid-hide-find')),
        'count',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-hide-13')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-hide-14')), findsNothing);
      await tap(tester, 'grid-show-all');
      await closePanel(tester);
      expect(find.byKey(const ValueKey('grid-heading-12')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('from one record to the next, without closing it', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'grid-open-${rec(0)}');
      Finder named(String name) => find.descendant(
        of: find.byKey(const ValueKey('grid-record-dialog')),
        matching: find.text(name),
      );
      IconButton arrow(String way) =>
          tester.widget<IconButton>(find.byKey(ValueKey('grid-record-$way')));
      expect(named('Amina Hassan'), findsWidgets);
      expect(arrow('prev').onPressed, isNull);
      await tap(tester, 'grid-record-next');
      expect(named('Brian Otieno'), findsWidgets);
      expect(named('Amina Hassan'), findsNothing);
      await tap(tester, 'grid-record-prev');
      expect(named('Amina Hassan'), findsWidgets);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('choices are picked by the cell, and a clash asks', (
      tester,
    ) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await tap(tester, 'grid-cell-${rec(0)}-12');
      expect(find.byKey(const ValueKey('grid-pick')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('grid-pick-find')),
        'cas',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-pick-s3')), findsNothing);
      await tap(tester, 'grid-pick-s2');
      expect(cloud.cellsOf(0)['12'], 's2');

      cloud.set(0, '12', 's1');
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await tap(tester, 'grid-pick-s3');
      expect(find.byKey(const ValueKey('grid-clash')), findsOneWidget);
      expect(cloud.cellsOf(0)['12'], 's1');
      await tap(tester, 'grid-clash-mine');
      expect(cloud.cellsOf(0)['12'], 's3');
      expect(find.byKey(const ValueKey('grid-clash')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('adding in a group takes its value; deleting can be undone '
        'or put back later', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-heading-12');
      await tap(tester, 'grid-menu-group');
      final add = find.byKey(const ValueKey('grid-add-"s1"'));
      await tester.scrollUntilVisible(
        add,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('grid-rows')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(cloud.rows.last['cells'], {'12': 's1'});
      // Its name is being typed.
      await tester.enterText(
        find.byKey(const ValueKey('grid-cell-text')),
        'New student',
      );
      await press(tester, LogicalKeyboardKey.enter);
      expect((cloud.rows.last['cells']! as Map)['11'], 'New student');
      expect(countText(tester), '41 records');

      final id = '${cloud.rows.last['rec']}';
      await tap(tester, 'grid-open-$id');
      await tap(tester, 'grid-record-delete');
      expect(countText(tester), '40 records');
      expect(cloud.deleted.length, 1);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(countText(tester), '41 records');

      await tap(tester, 'grid-open-$id');
      await tap(tester, 'grid-record-delete');
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-deleted');
      await tap(tester, 'grid-restore-$id');
      expect(find.text('Nothing deleted'), findsOneWidget);
      expect(countText(tester), '41 records');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('what someone else does is brought in by itself', (
      tester,
    ) async {
      final cloud = await open(tester);
      cloud.set(0, '11', 'Changed elsewhere');
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(find.text('Changed elsewhere'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('only seeing a table, nothing in it can be changed', (
      tester,
    ) async {
      final cloud = _Cloud(level: 1)..app = true;
      await pump(tester, cloud, role: UserRole.team);
      expect(find.byKey(const ValueKey('grid-add')), findsNothing);
      await tap(tester, 'grid-row-${rec(0)}');
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-record-delete')), findsNothing);
      expect(find.byKey(const ValueKey('grid-edit-11')), findsNothing);
    });
  });

  testWidgets('phones: a record added and filled in on its page; what is '
      'being typed is saved when it closes', (tester) async {
    final cloud = _Cloud()
      ..app = true
      ..only = true;
    await pump(tester, cloud, size: const Size(390, 844));
    await tap(tester, 'grid-add');
    expect(cloud.rows.length, 41);
    await tester.enterText(
      find.byKey(const ValueKey('grid-edit-11')),
      'Zawadi',
    );
    await tap(tester, 'grid-edit-12');
    await tap(tester, 'grid-pick-s2');
    Map<Object?, Object?> cells() => cloud.rows.last['cells']! as Map;
    expect(cells(), {'11': 'Zawadi', '12': 's2'});
    await tester.ensureVisible(find.byKey(const ValueKey('grid-edit-15')));
    await tester.enterText(find.byKey(const ValueKey('grid-edit-15')), '700');
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    expect(cells()['15'], 700);
    expect(find.byKey(const ValueKey('grid-record-dialog')), findsNothing);
  });

  testWidgets('phones: another record from the one just added, a copy, the '
      'round button down the list, and undo from the menu', (tester) async {
    final cloud = _Cloud()
      ..app = true
      ..only = true;
    cloud.columns[7] = {...cloud.columns[7], 'type': 'phone'};
    await pump(tester, cloud, size: const Size(390, 844));
    await tap(tester, 'grid-add');
    await tester.enterText(
      find.byKey(const ValueKey('grid-edit-11')),
      'Zawadi',
    );
    await tap(tester, 'grid-record-another');
    expect(cloud.rows, hasLength(42));
    expect(
      (cloud.rows[40]['cells']! as Map)['11'],
      'Zawadi',
      reason: 'what was being typed belongs to the first one',
    );
    expect(cloud.rows.last['cells'], isEmpty);
    expect(find.byKey(const ValueKey('grid-record-note')), findsOneWidget);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();

    await tap(tester, 'grid-more');
    await tap(tester, 'grid-undo');
    expect(cloud.rows, hasLength(41));
    expect(find.text('Undone: New record'), findsOneWidget);
    ScaffoldMessenger.of(
      tester.element(find.byKey(const ValueKey('grid-cards'))),
    ).clearSnackBars();
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(ValueKey('grid-card-${rec(0)}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grid-hold-whatsapp')), findsOneWidget);
    await tap(tester, 'grid-hold-open');
    await tap(tester, 'grid-record-more');
    await tap(tester, 'grid-record-duplicate');
    expect((cloud.rows.last['cells']! as Map)['11'], 'Amina Hassan');
    expect(find.textContaining('This is the copy.'), findsOneWidget);
    await leavePage(tester);

    await tester.drag(
      find.byKey(const ValueKey('grid-cards')),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    // Down the list too.
    await tap(tester, 'grid-add');
    expect(cloud.rows, hasLength(43));
  });

  testWidgets('phones: groups fold by their heading', (tester) async {
    final cloud = _Cloud()
      ..app = true
      ..only = true;
    await pump(tester, cloud, size: const Size(390, 1600));
    await tap(tester, 'grid-group');
    await tap(tester, 'grid-group-field');
    await tester.tap(find.text('Status').last);
    await tester.pumpAndSettle();
    await tap(tester, 'grid-group-apply');
    final card = find.byKey(ValueKey('grid-card-${rec(0)}'));
    expect(card, findsOneWidget);
    await tap(tester, 'grid-card-group-"s1"');
    expect(card, findsNothing);
    await tap(tester, 'grid-card-group-"s1"');
    expect(card, findsOneWidget);
  });

  testWidgets('many tables: found by name in the list of them all, and asked '
      'for from elsewhere', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = _Cloud()..more = 10;
    final container = await pump(tester, cloud);
    await tap(tester, 'tables-all');
    await tester.enterText(
      find.byKey(const ValueKey('tables-find')),
      'table 7',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tables-all-1')), findsNothing);
    await tap(tester, 'tables-all-107');
    expect(find.byKey(const ValueKey('table-107')), findsOneWidget);
    container.read(tableRequestProvider.notifier).set(1);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('table-1')), findsOneWidget);
    expect(container.read(tableRequestProvider), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('history puts back what a cell was', (tester) async {
    final cloud = _Cloud()
      ..app = true
      ..only = true;
    await pump(tester, cloud, size: const Size(390, 844));
    await tester.tap(find.text('Amina Hassan').first);
    await tester.pumpAndSettle();
    await tap(tester, 'grid-record-history');
    await tester.tap(find.text('Put back what it was'));
    await tester.pumpAndSettle();
    expect(cloud.cellsOf(0)['12'], 's3');
    expect(cloud.cellsOf(0).containsKey('16'), isFalse);
    expect(find.text('Put back what it was'), findsNothing);
  });

  group('in Airtable too', () {
    testWidgets('cells are changed and records added, with the id Airtable '
        'gives; its own fields aren’t, and nothing is deleted', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud();
      final at = cloud.columns.indexWhere((f) => f['id'] == 15);
      cloud.columns[at] = {
        ...cloud.columns[at],
        'options': {...?(cloud.columns[at]['options'] as Map?), 'locked': true},
      };
      await pump(tester, cloud);
      expect(find.text('In Airtable too'), findsOneWidget);
      final typing = find.byKey(const ValueKey('grid-cell-text'));
      await tap(tester, 'grid-cell-${rec(0)}-11');
      await tap(tester, 'grid-cell-${rec(0)}-11');
      await tester.enterText(typing, 'Amina Changed');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['11'], 'Amina Changed');

      // What Airtable fills in: said, and left alone.
      await tap(tester, 'grid-cell-${rec(0)}-15');
      await tap(tester, 'grid-cell-${rec(0)}-15');
      expect(typing, findsNothing);
      expect(
        find.text('That field can only be changed in Airtable.'),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['15'], isNotNull);
      // Until what was said is gone from over the button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tap(tester, 'grid-add');
      expect(cloud.rows.length, 41);
      expect('${cloud.rows.last['rec']}', startsWith('recAIRTABLE'));
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-edit-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-edit-15')), findsNothing);
      expect(find.byKey(const ValueKey('grid-record-delete')), findsNothing);
      expect(countText(tester), '41 records');
      await leavePage(tester);
      await tap(tester, 'grid-more');
      expect(find.byKey(const ValueKey('grid-deleted')), findsNothing);
      await closePanel(tester);

      // Airtable is asked to delete it; what was changed before it isn't
      // stuck behind that.
      await tap(tester, 'grid-undo');
      expect(cloud.rows, hasLength(41));
      expect(find.textContaining('Delete it in Airtable'), findsOneWidget);
      await tap(tester, 'grid-undo');
      expect(cloud.cellsOf(0)['11'], 'Amina Hassan');
      await tester.tapAt(
        middle(tester, 'grid-number-${rec(0)}'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('grid-do-delete')), findsNothing);
      await tap(tester, 'grid-do-delete-there');
      expect(find.byKey(const ValueKey('grid-delete-there')), findsOneWidget);
      expect(cloud.calls.any((c) => c.$1 == 'grid_delete'), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a record can’t be added without the internet, nor when '
        'Airtable is busy; nothing opens', (tester) async {
      final cloud = _Cloud()..only = true;
      await pump(tester, cloud, size: const Size(390, 844));
      for (final (error, words) in [
        (TimeoutException('gone'), 'that needs the internet'),
        (CloudException('airtable_limit'), 'Airtable is busy'),
      ]) {
        cloud.fail = error;
        await tap(tester, 'grid-add');
        expect(find.textContaining(words), findsOneWidget);
        expect(find.byKey(const ValueKey('grid-record-dialog')), findsNothing);
      }
      cloud.fail = null;
      expect(cloud.rows.length, 40);
      expect(cloud.calls.where((c) => c.$1 == 'grid_add'), hasLength(2));
    });

    test('the online database’s refusals reach the person in words', () {
      final other = describeGridError(CloudException('other'));
      for (final code in [
        'airtable_bad_value',
        'airtable_budget',
        'airtable_choice_refused',
        'airtable_columns',
        'airtable_gone',
        'airtable_limit',
        'airtable_only',
        'airtable_unreachable',
        'airtable_unsure',
        'airtable_write_denied',
        'bad_choices',
        'bad_value',
        'first_column',
        'link_not_allowed',
        'table_read_only',
        'too_long',
        'too_many_choices',
        'too_many_columns',
        'too_many_views',
        'unknown_choice',
        'unknown_column',
        'unknown_file',
        'unknown_record',
        'unknown_table',
        'unknown_view',
      ]) {
        expect(SupabaseCloudApi.codeOf(code), code);
        expect(describeGridError(CloudException(code)), isNot(other));
      }
      final slow = SupabaseCloudApi.errorCode('57014', 'canceling statement');
      expect(describeGridError(CloudException(slow)), contains('may or may'));
    });
  });

  testWidgets('admins make a practice copy, and remove it', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-more');
    await tap(tester, 'grid-practice');
    await tap(tester, 'grid-practice-yes');
    expect(find.text('Practice copy'), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-add')), findsOneWidget);
    await tap(tester, 'grid-more');
    await tap(tester, 'grid-practice-remove');
    await tap(tester, 'grid-practice-yes');
    expect(find.text('In Airtable too'), findsOneWidget);
    expect(cloud.practice, isFalse);
  });

  for (final (name, size, text) in [
    ('a small phone', const Size(320, 568), 2.0),
    ('a tablet', const Size(720, 1152), 1.6),
    ('a computer', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('changing a record with large text on $name', (tester) async {
      final cloud = _Cloud()
        ..app = true
        ..only = true;
      await pump(tester, cloud, size: size, text: text);
      await tester.ensureVisible(find.byKey(const ValueKey('grid-add')));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-add');
      await tester.ensureVisible(find.byKey(const ValueKey('grid-edit-12')));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-edit-12');
      expect(tester.takeException(), isNull);
      await tap(tester, 'grid-pick-s2');
      await tester.ensureVisible(find.byKey(const ValueKey('grid-edit-14')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect((cloud.rows.last['cells']! as Map)['12'], 's2');
    });
  }

  // ---- Columns, choices and access (T6) ----------------------------------------

  test('options as they are sent: new ones, one that comes back, and what '
      'was seen', () {
    final f = GridField(
      id: 1,
      name: 'Status',
      type: GridType.choice,
      options: {
        'choices': [
          _choice('a', 'Open', 'blueLight2'),
          {..._choice('b', 'Done', ''), 'gone': true},
        ],
      },
    );
    expect(
      gridChoicesJson(f, [
        (id: 'a', name: ' Active ', color: 'blueBright'),
        (id: null, name: 'done', color: 'redBright'),
        (id: null, name: 'New', color: ''),
      ]),
      {
        'choices': [
          {'id': 'a', 'name': 'Active', 'color': 'blueBright'},
          {'id': 'b', 'name': 'done', 'color': 'redBright'},
          {'name': 'New', 'color': ''},
        ],
        'seen': ['a', 'b'],
      },
    );
    expect(gridChoicesJson(null, const []), {'choices': <Object>[]});
    expect(AirtableTags.colours, hasLength(40));
    expect(AirtableTags.colourName('blueLight2'), 'Pale blue');
    expect(AirtableTags.colourName(''), 'Pale gray');
    expect(gridNextColour(0), 'blueLight2');
    expect(gridNextColour(10), gridNextColour(0));
  });

  test('what someone may do is the most any line gives; a director only '
      'sees', () {
    const eda = GridAccessPerson(id: 2, name: 'Eda', departmentId: 1);
    const dee = GridAccessPerson(id: 3, name: 'Dee', director: true);
    final access = GridAccess.fromJson({
      'rules': [
        {'department': 1, 'level': 1},
        {'user': 2, 'level': 2},
        {'user': 2, 'level': 1},
        {'user': 3, 'level': 3},
        {'role': 9, 'level': 3},
      ],
    });
    expect(GridAccess.levelOf(eda, access.rules), 2);
    expect(GridAccess.levelOf(dee, access.rules), 1);
    expect(GridAccess.levelOf(eda, const {}), 0);
    expect(GridAccess.levelOf(eda, const {GridAccess.everyone: 3}), 3);
    expect(GridAccess.rulesJson(const {GridAccess.everyone: 1}), [
      {'everyone': true, 'level': 1},
    ]);
    expect(GridAccess.rulesJson(access.rules), [
      {'department': 1, 'level': 1},
      {'user': 2, 'level': 2},
      {'user': 3, 'level': 3},
      {'role': 9, 'level': 3},
    ]);
  });

  group('managing fields', () {
    Future<_Cloud> open(WidgetTester tester, {int level = 3}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud(level: level)..app = true;
      await pump(tester, cloud);
      return cloud;
    }

    Future<void> type(WidgetTester tester, String key, String text) async {
      await tester.enterText(find.byKey(ValueKey(key)), text);
      await tester.pumpAndSettle();
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Map<String, Object?> sent(_Cloud cloud) =>
        (cloud.calls.lastWhere((c) => c.$1 == 'grid_field_save').$2['p']!
                as Map)
            .cast();

    testWidgets('adding one with options, from the menu', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fields');
      await tap(tester, 'grid-fields-add');
      await tap(tester, 'grid-field-save');
      expect(find.text('Give the field a name.'), findsOneWidget);
      await type(tester, 'grid-field-name', 'Intake');
      await tap(tester, 'grid-field-type');
      await tester.tap(find.text('Single select').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-option-add');
      await type(tester, 'grid-option-0', 'September');
      // Enter goes on to the next.
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      await type(tester, 'grid-option-1', 'september');
      await tap(tester, 'grid-field-save');
      expect(
        find.text('There are two options called “september”.'),
        findsOneWidget,
      );
      await type(tester, 'grid-option-1', 'January');
      await tap(tester, 'grid-option-sort');
      await tap(tester, 'grid-option-colour-0');
      await tap(tester, 'grid-colour-redBright');
      await tap(tester, 'grid-field-sensitive');
      await tap(tester, 'grid-field-save');
      expect(find.byKey(const ValueKey('grid-field-dialog')), findsNothing);
      expect(sent(cloud), {
        'type': 'choice',
        'name': 'Intake',
        'choices': [
          {'name': 'January', 'color': 'redBright'},
          {'name': 'September', 'color': 'blueLight2'},
        ],
        'sensitive': true,
      });
      // Past the others: there once it comes in sight (the list of fields is
      // still open over the sheet).
      final across = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('grid-across')),
          )
          .controller!;
      across.jumpTo(across.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Intake'), findsWidgets);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the + after the last heading adds one too', (tester) async {
      final cloud = await open(tester);
      await tester.drag(
        find.byKey(const ValueKey('grid-across')),
        const Offset(-3000, 0),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      await tap(tester, 'grid-add-field');
      await type(tester, 'grid-field-name', 'Deposit');
      await tap(tester, 'grid-field-type');
      await tester.tap(find.text('Money').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-field-decimals');
      await tester.tap(find.text('1.00').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-field-save');
      expect(sent(cloud), {
        'type': 'money',
        'name': 'Deposit',
        'precision': 2,
        'currency': 'KSh',
      });
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a table in Airtable too: a field is added there, from the + '
        'after the last one', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud();
      await pump(tester, cloud, size: const Size(2600, 900));
      await tap(tester, 'grid-add-field');
      expect(
        find.textContaining('The field is added in Airtable too.'),
        findsOneWidget,
      );
      await type(tester, 'grid-field-name', 'Intake');
      await tap(tester, 'grid-field-type');
      await tester.tap(find.text('Single select').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-field-save');
      expect(find.text('Add at least one option.'), findsOneWidget);
      await tap(tester, 'grid-option-add');
      await type(tester, 'grid-option-0', 'May');
      // Without the right to add fields there, it says what to do.
      // (By the code as it is read from the server's answer.)
      cloud.fail = CloudException(
        SupabaseCloudApi.codeOf('airtable_schema_denied'),
      );
      await tap(tester, 'grid-field-save');
      expect(find.textContaining('schema.bases:write'), findsOneWidget);
      cloud.fail = null;
      await tap(tester, 'grid-field-save');
      expect(find.byKey(const ValueKey('grid-field-dialog')), findsNothing);
      final p =
          cloud.calls.lastWhere((c) => c.$1 == 'grid_field_add').$2['p']!
              as Map;
      expect(p['type'], 'choice');
      expect(p['name'], 'Intake');
      expect((p['choices'] as List).single, containsPair('name', 'May'));
      expect(cloud.calls.any((c) => c.$1 == 'grid_field_save'), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('someone who only edits has no + for a field', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await pump(tester, _Cloud(level: 2), size: const Size(2600, 900));
      expect(find.byKey(const ValueKey('grid-add-field')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('renaming, taking an option away, deleting and putting back', (
      tester,
    ) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-heading-12');
      await tap(tester, 'grid-menu-edit');
      // As it was: nothing is sent.
      await tap(tester, 'grid-field-save');
      expect(cloud.calls.any((c) => c.$1 == 'grid_field_save'), isFalse);

      await tap(tester, 'grid-heading-12');
      await tap(tester, 'grid-menu-edit');
      await type(tester, 'grid-field-name', 'Stage');
      await tap(tester, 'grid-option-remove-2');
      // It can't be saved: what was filled in stays.
      cloud.fail = CloudException('name_taken');
      await tap(tester, 'grid-field-save');
      expect(
        find.text('There is already a field with that name.'),
        findsOneWidget,
      );
      cloud.fail = null;
      await tap(tester, 'grid-field-save');
      expect(sent(cloud)['name'], 'Stage');
      expect(sent(cloud)['seen'], ['s1', 's2', 's3']);
      expect((sent(cloud)['choices']! as List).map((c) => (c as Map)['id']), [
        's1',
        's2',
      ]);
      // Records that have it keep it, and it can't be picked any more.
      expect(find.text('On hold'), findsWidgets);
      await tap(tester, 'grid-cell-${rec(0)}-12');
      await tap(tester, 'grid-cell-${rec(0)}-12');
      expect(find.byKey(const ValueKey('grid-pick-s3')), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tap(tester, 'grid-heading-13');
      await tap(tester, 'grid-menu-delete');
      expect(find.textContaining('30 records have'), findsOneWidget);
      await tap(tester, 'grid-field-delete-yes');
      expect(find.byKey(const ValueKey('grid-heading-13')), findsNothing);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fields');
      await tap(tester, 'grid-fields-deleted');
      await tap(tester, 'grid-field-back-13');
      expect(find.text('Nothing deleted'), findsOneWidget);
      await leavePage(tester);
      expect(cloud.columns.last['id'], 13);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the first field stays, and the others are dragged into '
        'order', (tester) async {
      final cloud = await open(tester);
      await tap(tester, 'grid-heading-11');
      expect(find.byKey(const ValueKey('grid-menu-delete')), findsNothing);
      await tap(tester, 'grid-menu-edit');
      expect(find.byKey(const ValueKey('grid-field-delete')), findsNothing);
      expect(find.byKey(const ValueKey('grid-field-sensitive')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fields');
      expect(find.byKey(const ValueKey('grid-field-drag-11')), findsNothing);
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('grid-field-drag-13'))),
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      final ids =
          cloud.calls.lastWhere((c) => c.$1 == 'grid_fields_order').$2['p_ids']!
              as List;
      expect(ids.take(3), [13, 12, 14]);
      expect(cloud.columns.take(3).map((f) => f['id']), [11, 13, 12]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a tag that isn’t there is made by whoever fills in a cell', (
      tester,
    ) async {
      final cloud = await open(tester, level: 2);
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await type(tester, 'grid-pick-find', 'uk');
      expect(find.byKey(const ValueKey('grid-pick-add')), findsNothing);
      await type(tester, 'grid-pick-find', 'Germany');
      expect(find.text('Create'), findsOneWidget);
      // Nothing is made until the cell is saved.
      expect(cloud.calls.any((c) => c.$1 == 'grid_save'), isFalse);
      await tap(tester, 'grid-pick-add');
      expect(find.byKey(const ValueKey('grid-pick')), findsNothing);
      expect(find.text('Germany'), findsOneWidget);
      final id = cloud.cellsOf(0)['13'];
      expect('$id', startsWith('made'));
      // It is an option like any other now, offered to the next record.
      await tap(tester, 'grid-cell-${rec(1)}-13');
      await tap(tester, 'grid-cell-${rec(1)}-13');
      await type(tester, 'grid-pick-find', 'germany');
      expect(find.byKey(const ValueKey('grid-pick-add')), findsNothing);
      await tap(tester, 'grid-pick-$id');
      expect(cloud.cellsOf(1)['13'], id);
      // Taken back and done again: the same tag.
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(cloud.cellsOf(0)['13'], isNot(id));
      await ctrl(tester, LogicalKeyboardKey.keyY);
      expect(cloud.cellsOf(0)['13'], id);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('what is changed after a new tag doesn’t wait for the columns '
        'to be read, and shows', (tester) async {
      final cloud = await open(tester, level: 2);
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await tap(tester, 'grid-cell-${rec(0)}-13');
      await type(tester, 'grid-pick-find', 'Germany');
      final hold = cloud.holdRead = Completer();
      await tap(tester, 'grid-pick-add');
      expect('${cloud.cellsOf(0)['13']}', startsWith('made'));
      // Shown by its name meanwhile.
      expect(find.text('Germany'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['13'], isNull);
      expect(find.text('Germany'), findsNothing);
      cloud.holdRead = null;
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Germany'), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    test('a tag that isn’t there yet keeps its name and colour', () {
      final o = GridChoice.fresh('Visa: refused', 'blueLight2');
      final back = GridChoice.asked(o.id)!;
      expect((back.name, back.color), ('Visa: refused', 'blueLight2'));
      expect(GridChoice.asked('selAbc'), isNull);
      expect(GridChoice.asks(['selAbc', o.id]), isTrue);
      expect(GridChoice.asks('selAbc'), isFalse);
      expect(GridChoice.asks(null), isFalse);
    });

    testWidgets('someone who only edits can’t change fields or access', (
      tester,
    ) async {
      await open(tester, level: 2);
      expect(find.byKey(const ValueKey('grid-add-field')), findsNothing);
      await tap(tester, 'grid-heading-12');
      expect(find.byKey(const ValueKey('grid-menu-edit')), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-more');
      expect(find.byKey(const ValueKey('grid-fields')), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('while Airtable is in charge: of a field, only who sees it', (
    tester,
  ) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-more');
    await tap(tester, 'grid-fields');
    // A new one can be added (there too); these aren't moved or renamed.
    expect(find.byKey(const ValueKey('grid-fields-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-fields-deleted')), findsNothing);
    expect(find.byKey(const ValueKey('grid-field-drag-12')), findsNothing);
    await tap(tester, 'grid-field-edit-12');
    expect(find.byKey(const ValueKey('grid-field-name')), findsNothing);
    expect(find.byKey(const ValueKey('grid-field-delete')), findsNothing);
    await tap(tester, 'grid-field-sensitive');
    await tap(tester, 'grid-field-save');
    expect(cloud.calls.lastWhere((c) => c.$1 == 'grid_field_save').$2['p'], {
      'id': 12,
      'sensitive': true,
    });
  });

  testWidgets('admins give a table to people, and take it away', (
    tester,
  ) async {
    final cloud = _Cloud()..app = true;
    await pump(tester, cloud);
    await tap(tester, 'grid-more');
    await tap(tester, 'grid-access');
    // Admissions has 4 people, and Denzel (given it by name) is one.
    expect(find.textContaining('4 people see'), findsOneWidget);
    expect(find.text('Only managers see: Account number.'), findsOneWidget);
    await tap(tester, 'grid-access-add');
    expect(find.byKey(const ValueKey('grid-who-department-1')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('grid-who-find')),
      'finance',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'grid-who-department-2');
    await tap(tester, 'grid-who-done');
    await tap(tester, 'grid-access-remove-department-1');
    // A director only views, whatever they were given.
    await tap(tester, 'grid-access-level-person-5');
    expect(find.text('Can manage'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tap(tester, 'grid-access-level-department-2');
    await tester.tap(find.text('Can view').last);
    await tester.pumpAndSettle();
    cloud.fail = CloudException('unreachable');
    await tap(tester, 'grid-access-save');
    expect(find.byKey(const ValueKey('grid-manage-error')), findsOneWidget);
    cloud.fail = null;
    await tap(tester, 'grid-access-save');
    expect(find.text('Access saved'), findsOneWidget);
    expect(cloud.rules, [
      {'user': 5, 'level': 1},
      {'department': 2, 'level': 1},
    ]);
  });

  testWidgets('managers who aren’t admins don’t give access', (tester) async {
    await pump(tester, _Cloud()..app = true, role: UserRole.team);
    await tap(tester, 'grid-more');
    expect(find.byKey(const ValueKey('grid-fields')), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-access')), findsNothing);
  });

  for (final (name, size, text) in [
    ('a small phone', const Size(320, 568), 2.0),
    ('a tablet', const Size(720, 1152), 1.6),
    ('a computer', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('managing a table with large text on $name', (tester) async {
      final cloud = _Cloud()
        ..app = true
        ..only = true;
      await pump(tester, cloud, size: size, text: text);
      Future<void> see(String key) async {
        // A long list only has the rows in view.
        for (var i = 0; i < 40; i++) {
          if (find.byKey(ValueKey(key)).evaluate().isNotEmpty) break;
          await tester.dragFrom(
            tester.getCenter(find.byType(AppDialog).last),
            const Offset(0, -60),
          );
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        await tap(tester, key);
        expect(tester.takeException(), isNull, reason: key);
      }

      /// A phone's page by its arrow, a window by Cancel.
      Future<void> leave() => leavePage(tester, 'Cancel');

      await see('grid-more');
      await see('grid-fields');
      await see('grid-field-edit-12');
      await see('grid-option-colour-0');
      await see('grid-colour-blueDark1');
      await leave();
      await see('grid-fields-add');
      await see('grid-field-type');
      await tester.tap(find.text('Money').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await leave();
      if (find.byKey(const ValueKey('phone-page-back')).evaluate().isEmpty) {
        await see('grid-fields-close');
      } else {
        await leave();
      }
      await see('grid-more');
      await see('grid-access');
      await see('grid-access-add');
      await see('grid-who-person-2');
      await see('grid-who-done');
      expect(tester.takeException(), isNull);
    });
  }

  // ---- Links, files and the calendar (T5) ---------------------------------------

  Future<void> see(WidgetTester tester, String key) async {
    final at = find.byKey(ValueKey(key));
    await tester.ensureVisible(at);
    await tester.pumpAndSettle();
    await tester.tap(at);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: key);
  }

  // ---- Giving many tables at once (Settings) ------------------------------------

  const giving = SingleChildScrollView(child: TableAccessSection());

  testWidgets('admins give several tables at once, and close them again', (
    tester,
  ) async {
    final cloud = _Cloud()..more = 10;
    await pump(tester, cloud, home: giving);
    String who(int id) =>
        tester.widget<Text>(find.byKey(ValueKey('table-access-who-$id'))).data!;
    expect(find.text('1 of 13 open to staff'), findsOneWidget);
    expect(who(1), '4 people');
    expect(who(2), 'Admins only');
    // A long list is short until it's asked for.
    expect(find.byKey(const ValueKey('table-access-who-110')), findsNothing);
    await see(tester, 'table-access-more');
    expect(find.byKey(const ValueKey('table-access-who-110')), findsOneWidget);

    await see(tester, 'table-access-tick-2');
    await see(tester, 'table-access-tick-3');
    expect(find.text('Give access to 2 tables'), findsOneWidget);
    await see(tester, 'table-access-give');
    expect(find.text('Give 2 tables to'), findsOneWidget);
    await see(tester, 'grid-who-everyone-0');
    // A director, further down the list than is built.
    await tester.enterText(
      find.byKey(const ValueKey('grid-who-find')),
      'denzel',
    );
    await tester.pumpAndSettle();
    await see(tester, 'grid-who-person-5');
    await see(tester, 'grid-who-done');
    final sent = cloud.calls.lastWhere((c) => c.$1 == 'grid_access_give').$2;
    expect(sent['p_tables'], [2, 3]);
    expect(sent['p_clear'], false);
    expect(sent['p_rules'], [
      {'everyone': true, 'level': 2},
      {'user': 5, 'level': 1},
    ]);
    expect(find.text('Access given to 2 tables'), findsOneWidget);
    expect(who(2), 'Everyone can edit, 1 with their own');
    expect(find.text('3 of 13 open to staff'), findsOneWidget);
    expect(find.text('Give access'), findsOneWidget, reason: 'unticked');

    await see(tester, 'table-access-all');
    expect(find.text('Give access to 13 tables'), findsOneWidget);
    await see(tester, 'table-access-close');
    await see(tester, 'table-access-close-yes');
    expect(find.text('0 of 13 open to staff'), findsOneWidget);
    expect(who(1), 'Admins only');
  });

  testWidgets('a failed change keeps what was ticked, and one table opens '
      'its own window', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud, home: giving);
    await see(tester, 'table-access-tick-2');
    await see(tester, 'table-access-give');
    await see(tester, 'grid-who-department-2');
    cloud.fail = CloudException('unreachable');
    await see(tester, 'grid-who-done');
    expect(find.text('Give access to 1 table'), findsOneWidget);
    cloud.fail = null;
    await see(tester, 'table-access-open-1');
    expect(find.byKey(const ValueKey('grid-access-dialog')), findsOneWidget);
  });

  testWidgets('the list of tables can be asked for again', (tester) async {
    final cloud = _Cloud()..fail = CloudException('unreachable');
    await pump(tester, cloud, home: giving);
    cloud.fail = null;
    await see(tester, 'table-access-again');
    expect(find.byKey(const ValueKey('table-access-who-1')), findsOneWidget);
  });

  for (final (mode, size, text, ratio, brightness) in [
    ('phone', const Size(375, 812), 1.0, 1.0, Brightness.light),
    ('small', const Size(320, 640), 2.0, 1.0, Brightness.light),
    ('tablet', const Size(720, 1152), 1.15, 1.0, Brightness.dark),
    ('desktop', const Size(1440, 900), 1.0, 1.0, Brightness.light),
    ('hires', const Size(3000, 2000), 1.0, 2.0, Brightness.light),
  ]) {
    testWidgets('giving tables fits, and its pictures at $mode', (
      tester,
    ) async {
      Future<void> shot(String name) async {
        if (!capture) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-table-access$name.png'),
        );
      }

      await pump(
        tester,
        _Cloud()..more = 10,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        home: const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: TableAccessSection(),
        ),
      );
      await see(tester, 'table-access-tick-2');
      await see(tester, 'table-access-tick-3');
      await shot('');
      await see(tester, 'table-access-give');
      await see(tester, 'grid-who-everyone-0');
      await shot('-give');
      expect(tester.takeException(), isNull);
    });
  }

  /// This month, so the calendar opens on it.
  String day(int d) {
    final now = DateTime.now();
    return '${now.year}-${'${now.month}'.padLeft(2, '0')}-'
        '${'$d'.padLeft(2, '0')}';
  }

  /// By its number: the records in it open themselves.
  Future<void> openDay(WidgetTester tester, int d) async {
    final at = find.byKey(ValueKey('grid-cal-${day(d)}'));
    if (at.evaluate().isEmpty) {
      // A small phone with large text: under all the buttons.
      await tester.scrollUntilVisible(
        at,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('grid-cards')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    await tester.ensureVisible(at);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(at) + const Offset(14, 14));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  group('links', () {
    test('read as names, found by them, and left out once deleted', () {
      final f = GridField.fromJson({
        'id': 20,
        'name': 'GSR tracker',
        'type': 'links',
        'options': {'table': 2},
      });
      const unread = GridWords();
      const words = GridWords(
        links: {
          2: {'a': 'Amina', 'b': 'Brian'},
        },
      );
      expect(unread.linked(f, ['a']), isNull);
      expect(unread.text(f, ['a', 'b']), '2 linked records');
      expect(words.text(f, ['a', 'gone', 'b']), 'Amina, Brian');
      expect(words.linked(f, null), isEmpty);
      final row = GridRow.fromJson({
        'rec': 'r',
        'v': 1,
        'pos': 0,
        'cells': {
          '20': ['b'],
        },
      });
      bool has(String what) => gridMatches(
        f,
        GridFilter(20, GridOp.contains, what),
        row,
        words,
        DateTime(2026, 12, 24),
      );
      expect(has('bri'), isTrue);
      expect(has('ami'), isFalse);
    });

    testWidgets('a record’s links open, come off, and are added; the other '
        'table is read again', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()
        ..app = true
        ..link();
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${rec(0)}');
      const chip = ValueKey('grid-link-20-recGSR00000000001');
      await tester.ensureVisible(find.byKey(chip));
      await tester.tap(
        find.descendant(
          of: find.byKey(chip),
          matching: find.text('Amina Hassan · Leeds'),
        ),
      );
      await tester.pumpAndSettle();
      // The record at the other end, over this one; it links back.
      expect(
        find.byKey(const ValueKey('grid-record-dialog')),
        findsNWidgets(2),
      );
      expect(find.text('Officer'), findsOneWidget);
      await leavePage(tester);

      int reads() => cloud.calls
          .where((c) => c.$1 == 'grid_read' && c.$2['p_table'] == 2)
          .length;
      final before = reads();
      await see(tester, 'grid-link-add-20');
      await tester.enterText(
        find.byKey(const ValueKey('grid-links-find')),
        'carol',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('grid-links-recGSR00000000002')),
        findsNothing,
      );
      await tap(tester, 'grid-links-recGSR00000000003');
      expect(find.text('Link 2'), findsOneWidget);
      await tap(tester, 'grid-links-done');
      expect(cloud.cellsOf(0)['20'], [
        'recGSR00000000001',
        'recGSR00000000003',
      ]);
      expect(reads(), greaterThan(before));

      await tester.tap(
        find.descendant(
          of: find.byKey(chip),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(cloud.cellsOf(0)['20'], ['recGSR00000000003']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a column for one record: picking it is enough', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()
        ..app = true
        ..link(single: true);
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${rec(0)}');
      await see(tester, 'grid-link-add-20');
      expect(find.byKey(const ValueKey('grid-links-done')), findsNothing);
      await tap(tester, 'grid-links-recGSR00000000002');
      expect(find.byKey(const ValueKey('grid-links-dialog')), findsNothing);
      expect(cloud.cellsOf(0)['20'], ['recGSR00000000002']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('to a table that isn’t open to the person: how many, and '
        'they stay as they are', (tester) async {
      final cloud = _Cloud()
        ..app = true
        ..link()
        ..only = true;
      await pump(tester, cloud, size: const Size(390, 844));
      await tester.tap(find.text('Amina Hassan').first);
      await tester.pumpAndSettle();
      expect(
        find.text('1 linked record, in a table that isn’t open to you'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('grid-link-add-20')), findsNothing);
      expect(cloud.calls.where((c) => c.$2['p_table'] == 2), isEmpty);
    });

    testWidgets('a new link field says which table it leads to', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      await pump(tester, cloud);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fields');
      await tap(tester, 'grid-fields-add');
      await tester.enterText(
        find.byKey(const ValueKey('grid-field-name')),
        'Visa file',
      );
      await tap(tester, 'grid-field-type');
      await tester.ensureVisible(find.text('Linked records').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linked records').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-field-save');
      expect(find.text('Choose the table to link to.'), findsOneWidget);
      await tap(tester, 'grid-field-table');
      await tester.tap(find.text('Compliance and verification').last);
      await tester.pumpAndSettle();
      await tap(tester, 'grid-field-save');
      final sent =
          cloud.calls.lastWhere((c) => c.$1 == 'grid_field_save').$2['p']!
              as Map;
      expect(sent['type'], 'links');
      expect(sent['table'], 3);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('files', () {
    Future<_Cloud> open(WidgetTester tester, {bool connected = true}) async {
      final cloud = _Cloud()
        ..app = true
        ..only = true;
      cloud
        ..set(0, '19', [
          {'id': 'a1', 'name': 'notes.txt', 'size': 4096},
          {'id': 'a2', 'name': 'passport.pdf'},
        ])
        ..drive.connected = connected;
      await pump(tester, cloud, size: const Size(390, 844));
      await tester.tap(find.text('Amina Hassan').first);
      await tester.pumpAndSettle();
      return cloud;
    }

    testWidgets('open, are added, and come off after asking', (tester) async {
      final cloud = await open(tester);
      await see(tester, 'grid-file-a1');
      expect(cloud.drive.calls.last, {
        'action': 'grid_open',
        'table': 1,
        'rec': rec(0),
        'column': 19,
        'file': 'a1',
      });
      expect(find.textContaining('What the file says.'), findsOneWidget);
      await tester.tap(find.byTooltip('Close (Esc)').last);
      await tester.pumpAndSettle();

      FilePicker.platform = _Picker([
        ('offer.pdf', [1, 2, 3]),
        ('setup.exe', [1]),
      ]);
      await see(tester, 'grid-files-add-19');
      expect(find.text('offer.pdf'), findsOneWidget);
      expect(
        find.textContaining('setup.exe: Programs and scripts can’t be added'),
        findsOneWidget,
      );
      expect(
        cloud.drive.calls.where((c) => c['action'] == 'grid_add').length,
        1,
      );

      await see(tester, 'grid-file-remove-a2');
      expect(find.text('passport.pdf'), findsOneWidget);
      await tap(tester, 'grid-file-remove-yes');
      expect(find.text('passport.pdf'), findsNothing);
      expect(
        [for (final f in cloud.cellsOf(0)['19']! as List) (f as Map)['name']],
        ['notes.txt', 'offer.pdf'],
      );
    });

    testWidgets('why one couldn’t be opened', (tester) async {
      final cloud = await open(tester);
      cloud.drive.fail = CloudException('file_missing');
      await see(tester, 'grid-file-a1');
      expect(
        find.text('That file isn’t in Airtable any more.'),
        findsOneWidget,
      );
    });

    testWidgets('without Google Drive connected they open, and why none can '
        'be added is said', (tester) async {
      await open(tester, connected: false);
      expect(find.byKey(const ValueKey('grid-files-add-19')), findsNothing);
      expect(find.byKey(const ValueKey('grid-files-off-19')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-file-a1')), findsOneWidget);
    });

    testWidgets('from their cell in the sheet', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()..app = true;
      await pump(tester, cloud);
      await tester.drag(
        find.byKey(const ValueKey('grid-across')),
        const Offset(-900, 0),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      await tap(tester, 'grid-cell-${rec(0)}-19');
      await tap(tester, 'grid-cell-${rec(0)}-19');
      expect(find.byKey(const ValueKey('grid-files-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-files-add-19')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('the calendar', () {
    test('records by day, a day’s by time, and those without a date', () {
      final by = GridField.fromJson({
        'id': 1,
        'name': 'When',
        'type': 'datetime',
        'options': <String, Object?>{},
      });
      GridRow row(String rec, DateTime? at) => GridRow.fromJson({
        'rec': rec,
        'v': 1,
        'pos': 0,
        'cells': {if (at != null) '1': at.toUtc().toIso8601String()},
      });
      final out = gridByDay(by, [
        row('late', DateTime(2026, 12, 24, 23, 30)),
        row('none', null),
        row('early', DateTime(2026, 12, 24, 0, 30)),
        row('next', DateTime(2026, 12, 25, 9)),
      ]);
      expect([for (final r in out.none) r.rec], ['none']);
      expect(
        [for (final r in out.days[DateTime(2026, 12, 24)]!) r.rec],
        ['early', 'late'],
      );
      expect(out.days[DateTime(2026, 12, 25)]!.single.rec, 'next');
      expect(
        gridCellDay(by, gridOnDay(by, DateTime(2026, 12, 31))),
        DateTime(2026, 12, 31),
      );
    });

    test('a month from Sunday to Saturday; a moved record keeps its time', () {
      final days = gridMonthDays(DateTime(2026, 12));
      expect(days.first, DateTime(2026, 11, 29));
      expect(days.last, DateTime(2027, 1, 2));
      expect(days.length % 7, 0);
      // One that starts on a Sunday.
      expect(gridMonthDays(DateTime(2026, 11)).first, DateTime(2026, 11));
      final time = GridField(id: 1, name: 'At', type: GridType.datetime);
      final to = gridMoved(
        time,
        DateTime(2026, 12, 3, 14, 30).toUtc().toIso8601String(),
        DateTime(2026, 12, 9),
      );
      expect(DateTime.parse('$to').toLocal(), DateTime(2026, 12, 9, 14, 30));
      expect(
        gridMoved(field(14), '2026-12-03', DateTime(2026, 12, 9)),
        '2026-12-09',
      );
    });

    testWidgets('a record is dragged to another day', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()
        ..app = true
        ..dated(2, day(15));
      await pump(tester, cloud);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-calendar');
      await dragMouse(
        tester,
        middle(tester, 'grid-cal-rec-${rec(0)}'),
        middle(tester, 'grid-cal-${day(17)}'),
      );
      expect(cloud.cellsOf(0)['14'], day(17));
      expect(cloud.cellsOf(1)['14'], day(15));
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('shows the view’s records on their days, opens and adds, and '
        'is saved with a view', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud()
        ..app = true
        ..dated(12, day(15));
      await pump(tester, cloud);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-calendar');
      expect(find.byKey(const ValueKey('grid-calendar')), findsOneWidget);
      // Only what a calendar uses.
      expect(find.byKey(const ValueKey('grid-filter')), findsOneWidget);
      expect(find.byKey(const ValueKey('grid-sort')), findsNothing);
      expect(find.text('28 without a date'), findsOneWidget);
      expect(countText(tester), '40 records');

      await tap(tester, 'grid-cal-rec-${rec(0)}');
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      await leavePage(tester);

      // All of a day that holds more than fit.
      expect(find.byKey(ValueKey('grid-cal-more-${day(15)}')), findsOneWidget);
      await tap(tester, 'grid-cal-more-${day(15)}');
      expect(find.byKey(const ValueKey('grid-day-dialog')), findsOneWidget);
      await tap(tester, 'grid-day-add');
      expect(cloud.rows.length, 41);
      expect((cloud.rows.last['cells']! as Map)['14'], day(15));
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
      await leavePage(tester);

      await tap(tester, 'grid-cal-next');
      expect(find.byKey(ValueKey('grid-cal-rec-${rec(0)}')), findsNothing);
      await tap(tester, 'grid-cal-today');
      expect(find.byKey(ValueKey('grid-cal-rec-${rec(0)}')), findsOneWidget);

      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-new');
      await tester.enterText(
        find.byKey(const ValueKey('grid-view-name')),
        'Submissions',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'grid-view-save');
      expect((cloud.views.last['config']! as Map)['calendar'], 14);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-sheet');
      expect(find.byKey(const ValueKey('grid-calendar')), findsNothing);
      expect(find.byKey(const ValueKey('grid-sort')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phones: a small month, and the picked day’s records', (
      tester,
    ) async {
      final cloud = _Cloud(level: 1)
        ..only = true
        ..dated(2, day(15));
      await pump(tester, cloud, size: const Size(390, 844));
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-calendar');
      await see(tester, 'grid-cal-${day(15)}');
      expect(find.byKey(ValueKey('grid-day-${rec(0)}')), findsOneWidget);
      expect(find.byKey(ValueKey('grid-day-${rec(1)}')), findsOneWidget);
      // View only: nothing to add.
      expect(find.byKey(const ValueKey('grid-day-add')), findsNothing);
      await see(tester, 'grid-day-${rec(1)}');
      expect(find.byKey(const ValueKey('grid-record-dialog')), findsOneWidget);
    });

    testWidgets('without its field: the sheet', (tester) async {
      final cloud = _Cloud()..views.first['config'] = {'calendar': 999};
      await pump(tester, cloud);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-1');
      expect(find.byKey(const ValueKey('grid-calendar')), findsNothing);
      expect(find.byKey(const ValueKey('grid-sort')), findsOneWidget);
    });
  });

  for (final (name, size, text) in [
    ('a small phone', const Size(320, 568), 2.0),
    ('a phone on its side', const Size(844, 390), 1.3),
    ('a tablet', const Size(720, 1152), 1.6),
    ('a computer', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('links, files and the calendar with large text on $name', (
      tester,
    ) async {
      final cloud = _Cloud()
        ..app = true
        ..link()
        ..dated(6, day(15));
      await pump(tester, cloud, size: size, text: text);
      if (find.byKey(const ValueKey('tables-list')).evaluate().isNotEmpty) {
        await tap(tester, 'tables-item-1');
      }
      await see(tester, 'grid-view-menu');
      await see(tester, 'grid-view-calendar');
      await openDay(tester, 15);
      // A list under the month, or in a window.
      await see(tester, 'grid-day-${rec(0)}');
      await see(tester, 'grid-link-add-20');
      await see(tester, 'grid-links-recGSR00000000002');
      await see(tester, 'grid-links-done');
      expect(cloud.cellsOf(0)['20'], hasLength(2));
      await see(tester, 'grid-file-remove-a1');
      await see(tester, 'grid-file-remove-yes');
      expect(cloud.cellsOf(0).containsKey('19'), isFalse);
    });
  }

  /// A cell with five options, [width] wide and [lines] high.
  Widget manyTags(double width, int lines) => Container(
    width: width,
    height: lines == 1 ? 32 : lines * 18.0 + 18,
    padding: EdgeInsets.symmetric(horizontal: 8, vertical: lines == 1 ? 0 : 7),
    decoration: BoxDecoration(border: Border.all(color: Colors.black26)),
    alignment: lines == 1 ? Alignment.centerLeft : Alignment.topLeft,
    child: GridCell(
      field: GridField(
        id: 1,
        name: 'Countries',
        type: GridType.choices,
        options: {
          'choices': [
            _choice('a', 'UK', 'blueLight2'),
            _choice('b', 'A long option that takes a lot', 'greenLight2'),
            _choice('c', 'Canada', 'tealLight2'),
            _choice('d', 'Ireland', 'blueBright'),
            _choice('e', 'Australia', 'greenLight1'),
          ],
        },
      ),
      value: const ['a', 'b', 'c', 'd', 'e'],
      words: const GridWords(),
      lines: lines,
    ),
  );

  Future<void> pumpTags(WidgetTester tester, List<Widget> cells) =>
      tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Wrap(spacing: 12, runSpacing: 12, children: cells),
            ),
          ),
        ),
      );

  testWidgets('options in a cell: as many as fit in whole lines, then how '
      'many more', (tester) async {
    for (final width in [60.0, 120.0, 240.0, 420.0, 780.0]) {
      for (final lines in [1, 2, 4, 6]) {
        await pumpTags(tester, [manyTags(width, lines)]);
        final cell = tester.getRect(find.byType(GridCell));
        final tags = tester.widgetList<GridTag>(find.byType(GridTag)).length;
        for (var i = 0; i < tags; i++) {
          final tag = tester.getRect(find.byType(GridTag).at(i));
          expect(tag.bottom, lessThanOrEqualTo(cell.bottom + .5));
          expect(tag.right, lessThanOrEqualTo(cell.right + .5));
        }
        if (width > 100) expect(tags, greaterThan(0));
        expect(
          find.text('+${5 - tags}'),
          tags == 5 ? findsNothing : findsOneWidget,
          reason: '$width wide, $lines high',
        );
        expect(tester.takeException(), isNull);
      }
    }
    await pumpTags(tester, [manyTags(780, 4)]);
    expect(find.byType(GridTag), findsNWidgets(5));
  });

  testWidgets('pictures of options in cells', skip: !capture, (tester) async {
    await pumpTags(tester, [
      for (final lines in [1, 2, 4, 6])
        for (final width in [60.0, 120.0, 240.0, 420.0]) manyTags(width, lines),
    ]);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/review/desktop-small-tags.png'),
    );
  });

  // UI_REVIEW_CAPTURE=1: pictures of the page.
  for (final (mode, size, text, ratio, brightness) in [
    ('desktop', const Size(1440, 900), 1.0, 1.0, Brightness.light),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, Brightness.dark),
    ('tablet-portrait-dark', const Size(720, 1152), 1.15, 1.0, Brightness.dark),
    ('phone', const Size(390, 844), 1.0, 1.0, Brightness.light),
    ('hi-res', const Size(3000, 2000), 1.0, 2.0, Brightness.light),
  ]) {
    testWidgets('pictures of changing at $mode', skip: !capture, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-edit-$name.png'),
      );
      final cloud = _Cloud()..practice = true;
      await pump(
        tester,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      if (size.width >= 600 && size.width < 1000) {
        // Past the edge: from the list of them all.
        await tap(tester, 'tables-all');
        await tap(tester, 'tables-all-9');
      } else {
        await tap(tester, 'tables-item-9');
      }
      await shot('table');
      if (size.width >= 600) {
        await tap(tester, 'grid-cell-${rec(1)}-12');
        await shot('picked');
        await tap(tester, 'grid-cell-${rec(1)}-12');
        await shot('choices');
        await tap(tester, 'grid-pick-s3');
        await tap(tester, 'grid-cell-${rec(2)}-11');
        await tap(tester, 'grid-cell-${rec(2)}-11');
        await shot('typing');
        if (size.width > 1000) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        } else {
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }
        await tap(tester, 'grid-open-${rec(0)}');
      } else {
        await tester.tap(find.text('Amina Hassan').first);
        await tester.pumpAndSettle();
      }
      await shot('record');
      await tap(tester, 'grid-record-history');
      await shot('history');
      await leavePage(tester);
      cloud.set(0, '12', 's2');
      if (size.width >= 600) {
        await tap(tester, 'grid-cell-${rec(0)}-12');
        await tap(tester, 'grid-cell-${rec(0)}-12');
        await tap(tester, 'grid-pick-s3');
        await shot('clash');
        await tap(tester, 'grid-clash-theirs');
      }
      await tap(tester, 'grid-more');
      await shot('menu');
      if (size.width >= 600) {
        await closePanel(tester);
        await tap(tester, 'grid-columns');
        await shot('hide-fields');
        await closePanel(tester);
        await tap(tester, 'grid-number-${rec(1)}');
        await tap(tester, 'grid-number-${rec(3)}');
        await shot('ticked');
        await tap(tester, 'grid-ticked-change');
        await shot('change');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tap(tester, 'grid-ticked-clear');
      }
      if (size.width > 1000) {
        await tap(tester, 'grid-side');
        await tap(tester, 'grid-sum-15');
        await tap(tester, 'grid-sum-sum');
        await tap(tester, 'grid-sum-11');
        await tap(tester, 'grid-sum-filled');
        await dragMouse(
          tester,
          middle(tester, 'grid-cell-${rec(1)}-12'),
          middle(tester, 'grid-cell-${rec(4)}-14'),
        );
        await shot('range');
        await tester.tapAt(
          middle(tester, 'grid-cell-${rec(2)}-13'),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await shot('right-click');
        await closePanel(tester);
        await tap(tester, 'grid-cell-${rec(3)}-14');
        await tap(tester, 'grid-cell-${rec(3)}-14');
        await shot('day');
        await closePanel(tester);
        await tap(tester, 'grid-search-open');
        await tester.enterText(
          find.byKey(const ValueKey('grid-search')),
          'amina',
        );
        await tester.pumpAndSettle();
        await shot('search');
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('pictures of a small table at $mode', skip: !capture, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      final cloud = _Cloud()..app = true;
      cloud.small();
      await pump(
        tester,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      if (find.byKey(const ValueKey('tables-list')).evaluate().isNotEmpty) {
        await tap(tester, 'tables-item-1');
      }
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-7');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-small-table.png'),
      );
      if (size.width >= 600) {
        await tap(tester, 'grid-search-open');
      }
      await tester.enterText(
        find.byKey(const ValueKey('grid-search')),
        'nobody by this name',
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-small-none.png'),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('pictures of links and files at $mode', skip: !capture, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-more-$name.png'),
      );
      final cloud = _Cloud()
        ..app = true
        ..link();
      for (var i = 0; i < 40; i++) {
        cloud.set(i, '14', i % 7 == 6 ? null : day(i % 9 * 3 + 1));
        if (i < 3) cloud.set(i, '14', day(15));
        if (i > 34) cloud.set(i, '14', day(15));
        if (i % 4 == 1) cloud.set(i, '20', ['recGSR0000000000${i % 3 + 2}']);
      }
      cloud
        ..set(0, '20', ['recGSR00000000001', 'recGSR00000000003'])
        ..set(0, '19', [
          {'id': 'a1', 'name': 'passport.pdf', 'size': 1843200},
          {'id': 'a2', 'name': 'Offer letter, signed.docx', 'size': 48200},
          {'id': 'a3', 'name': 'photo.jpg', 'size': 920400},
        ]);
      await pump(
        tester,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      if (find.byKey(const ValueKey('tables-list')).evaluate().isNotEmpty) {
        await tap(tester, 'tables-item-1');
      }
      if (size.width >= 600) {
        await tester.drag(
          find.byKey(const ValueKey('grid-across')),
          const Offset(-3000, 0),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        await shot('cells');
        await tap(tester, 'grid-open-${rec(0)}');
      } else {
        await tester.tap(find.text('Amina Hassan').first);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(
        find.byKey(const ValueKey('grid-link-add-20')),
      );
      await tester.pumpAndSettle();
      await shot('record');
      await tap(tester, 'grid-link-add-20');
      await shot('picker');
      await leavePage(tester, 'Cancel');
      await leavePage(tester);
      await tap(tester, 'grid-view-menu');
      await shot('views');
      await tap(tester, 'grid-view-calendar');
      await shot('calendar');
      await openDay(tester, 15);
      await shot('day');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('pictures of managing at $mode', skip: !capture, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-manage-$name.png'),
      );
      final cloud = _Cloud()
        ..app = true
        ..only = true;
      await pump(
        tester,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      if (size.width >= 600) {
        await tap(tester, 'grid-heading-12');
        await shot('heading');
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }
      await tap(tester, 'grid-more');
      await shot('menu');
      await tap(tester, 'grid-fields');
      await shot('fields');
      await tap(tester, 'grid-field-edit-12');
      await shot('field');
      await tap(tester, 'grid-option-colour-1');
      await shot('colours');
      await tap(tester, 'grid-colour-greenBright');
      await leavePage(tester, 'Cancel');
      await tap(tester, 'grid-fields-add');
      await tap(tester, 'grid-field-type');
      await shot('types');
      await tester.tap(find.text('Money').last);
      await tester.pumpAndSettle();
      await shot('add');
      await leavePage(tester, 'Cancel');
      await leavePage(tester);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-access');
      await shot('access');
      await tap(tester, 'grid-access-add');
      await tap(tester, 'grid-who-department-2');
      await tap(tester, 'grid-who-person-2');
      await shot('who');
      await tap(tester, 'grid-who-done');
      await shot('access-added');
      await leavePage(tester, 'Cancel');
      if (size.width >= 600) {
        await tester.drag(
          find.byKey(const ValueKey('grid-across')),
          const Offset(-3000, 0),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        await shot('end');
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('pictures at $mode', skip: !capture, (tester) async {
      final phone = size.width < 600;
      // A computer's tighter rows.
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-grid-$name.png'),
      );
      await pump(
        tester,
        _Cloud(),
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      if (find.byKey(const ValueKey('tables-list')).evaluate().isNotEmpty) {
        await shot('list');
        await tap(tester, 'tables-item-1');
      }
      await shot('table');
      await tap(tester, 'grid-view-menu');
      await shot('views');
      await tap(tester, 'grid-view-1');
      await tap(tester, 'grid-filter');
      await tap(tester, 'grid-filter-add');
      await shot('filter');
      phone ? await leavePage(tester) : await closePanel(tester);
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-all');
      await tap(tester, 'grid-sort');
      await tap(tester, 'grid-sort-field-0');
      await tester.tap(find.text('Status').last);
      await tester.pumpAndSettle();
      await shot('sort');
      phone ? await tap(tester, 'grid-sort-apply') : await closePanel(tester);
      await tap(tester, 'grid-group');
      await tap(tester, 'grid-group-field');
      await tester.tap(find.text('Country').last);
      await tester.pumpAndSettle();
      await shot('group');
      phone ? await tap(tester, 'grid-group-apply') : await closePanel(tester);
      await tap(tester, 'grid-color');
      await shot('color');
      await tap(tester, 'grid-color-by-12');
      if (size.width >= 600) {
        await shot('grouped-left');
        await tap(tester, 'grid-heading-12');
        await shot('heading');
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await tap(tester, 'grid-height');
        await tap(tester, 'grid-height-tall');
        await shot('tall');
        await tap(tester, 'grid-height');
        await tap(tester, 'grid-height-short');
        await tester.drag(
          find.byKey(const ValueKey('grid-across')),
          const Offset(-260, 0),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
      }
      await shot('grouped');
      // Those with no country come first: on a phone, they fill the screen.
      final amina = find.text(phone ? 'Denzel Kiprop' : 'Amina Hassan').first;
      if (size.width < 600) {
        await tester.tap(amina);
        await tester.pumpAndSettle();
      } else {
        await tap(tester, 'grid-open-${rec(0)}');
      }
      await shot('record');
      await tap(tester, 'grid-record-history');
      await shot('history');
      await leavePage(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('grid-import-status')),
      );
      await tap(tester, 'grid-import-status');
      await shot('copy');
      await tester.ensureVisible(
        find.byKey(const ValueKey('grid-import-move')),
      );
      await tap(tester, 'grid-import-move');
      await shot('move');
      await tap(tester, 'grid-move-told');
      await tap(tester, 'grid-move-go');
      await shot('moved');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
