import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/grid_edits.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// Online tables kept in memory, for the tests of boards, printing and new
/// tables: the board of an errands list, and whatever is made.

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

Map<String, Object?> fakeChoice(String id, String name, String color) => {
  'id': id,
  'name': name,
  'color': color,
};

String fakeRec(int i) => 'rec${'$i'.padLeft(14, '0')}';

class FakeTable {
  FakeTable(
    this.id,
    this.name,
    this.fields, {
    this.airtable = false,
    this.level = 3,
  });
  final int id;
  String name;
  final List<Map<String, Object?>> fields;
  final bool airtable;
  int level;
  bool archived = false;
  bool hidden = false;
  String description = '';
  bool share = false;
  final rows = <Map<String, Object?>>[];
  final views = <Map<String, Object?>>[];
}

class FakeGrid {
  FakeGrid({int records = 24, int level = 3, bool airtable = false}) {
    final t = FakeTable(
      1,
      'Errands',
      [
        {'id': 11, 'name': 'Errand', 'type': 'text', 'options': {}},
        {
          'id': 12,
          'name': 'Status',
          'type': 'choice',
          'options': {
            'choices': [
              fakeChoice('s1', 'To do', 'yellowLight2'),
              fakeChoice('s2', 'In progress', 'blueBright'),
              fakeChoice('s3', 'Waiting for an answer', 'purpleLight1'),
              fakeChoice('s4', 'Done', 'greenBright'),
              {...fakeChoice('s5', 'Old way', 'grayLight2'), 'gone': true},
              fakeChoice('s6', 'Dropped', 'redLight1'),
            ],
          },
        },
        {
          'id': 13,
          'name': 'Area',
          'type': 'choice',
          'options': {
            'choices': [
              fakeChoice('a1', 'Town', 'tealLight2'),
              fakeChoice('a2', 'Westlands', 'orangeLight2'),
            ],
          },
        },
        {'id': 14, 'name': 'Due', 'type': 'date', 'options': {}},
        {
          'id': 15,
          'name': 'Fare',
          'type': 'money',
          'options': {'currency': 'KSh', 'precision': 0},
        },
        {'id': 16, 'name': 'Urgent', 'type': 'checkbox', 'options': {}},
        {'id': 17, 'name': 'Notes', 'type': 'long_text', 'options': {}},
      ],
      airtable: airtable,
      level: level,
    );
    const people = ['Ellis', 'Devon', 'Tori', 'Jem', 'Robin', 'Sam'];
    const what = ['Bank slip', 'Post office', 'Stamp', 'Courier', 'Printing'];
    for (var i = 0; i < records; i++) {
      t.rows.add({
        'rec': fakeRec(i),
        'v': 1,
        'pos': i,
        'cells': {
          '11': '${what[i % 5]} for ${people[i % 6]}',
          if (i % 7 != 6) '12': 's${const [1, 1, 2, 4, 4, 3][i % 6]}',
          if (i % 3 != 0) '13': 'a${i % 2 + 1}',
          '14': '2027-01-${'${i % 28 + 1}'.padLeft(2, '0')}',
          if (i.isEven) '15': 150 + i * 50,
          if (i % 5 == 0) '16': true,
          if (i % 4 == 0)
            '17': 'Take the blue folder.\nAsk for a receipt and bring it back.',
        },
      });
    }
    tables[1] = t;
  }

  final tables = <int, FakeTable>{};
  final calls = <(String, Map<String, Object?>)>[];
  int version = 5;

  /// Whether the online database knows of new tables at all, and lets this
  /// person make one.
  bool knows = true;
  bool make = true;

  /// What each of the next calls to a function comes to: an error, or an
  /// answer; then as usual.
  final next = <String, List<Object>>{};
  Completer<void>? hold;
  final _refs = <String, int>{};

  Iterable<Map<String, Object?>> sent(String name) => [
    for (final c in calls)
      if (c.$1 == name) c.$2,
  ];

  Map<String, Object?> cells(String rec, [int table = 1]) =>
      (tables[table]!.rows.firstWhere((r) => r['rec'] == rec)['cells']! as Map)
          .cast();

  /// The order an admin gave the tables; the rest after, by id.
  List<int> order = const [];

  int _inOrder(FakeTable a, FakeTable b) {
    int at(FakeTable t) => order.contains(t.id) ? order.indexOf(t.id) : 1000;
    final c = at(a).compareTo(at(b));
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  int _make(Map<String, Object?> p) {
    final ref = '${p['ref']}';
    if (_refs[ref] case final id?) return id;
    final id = 50 + tables.length;
    final fields = [
      if (p['copy_of'] case final int of)
        ...tables[of]!.fields
      else
        for (final (i, f) in (p['fields']! as List).indexed)
          <String, Object?>{
            'id': id * 100 + i,
            'name': (f as Map)['name'],
            'type': f['type'],
            'options': {
              'choices': [
                for (final (n, c) in ((f['choices'] as List?) ?? []).indexed)
                  {...c as Map, 'id': 'o$i-$n'},
              ],
              'precision': ?f['precision'],
              'currency': ?f['currency'],
            },
          },
    ];
    tables[id] = FakeTable(
      id,
      '${p['name']}',
      fields,
      airtable: p['where'] == 'airtable',
    )..share = true;
    return _refs[ref] = id;
  }

  /// The records linked to each task, and how many more of it are in
  /// tables that aren't open to the person.
  final linked = <int, List<(int, String)>>{};
  int linkedElsewhere = 0;

  /// The tasks every record is linked to.
  List<Map<String, Object?>> recordTasks = const [];

  Map<String, Object?> _records(int report) {
    final at = linked[report] ?? const [];
    return {
      'other': linkedElsewhere,
      'tables': [
        for (final id in {for (final (t, _) in at) t})
          if (tables[id] case final t?)
            {
              'id': id,
              'name': t.name,
              'source': t.airtable ? 'airtable' : 'app',
              'level': t.level,
              'fields': [
                for (final f in t.fields)
                  if (f['type'] != 'long_text') f,
              ],
              'rows': [
                for (final (table, rec) in at)
                  if (table == id)
                    for (final r in t.rows)
                      if (r['rec'] == rec)
                        {
                          ...r,
                          'cells': {...r['cells']! as Map},
                        },
              ],
            },
      ],
    };
  }

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const <String, Object?>{};
    calls.add((name, p));
    if (hold case final h?) await h.future;
    if (next[name] case final list? when list.isNotEmpty) {
      final now = list.removeAt(0);
      if (now is Exception || now is Error) throw now;
      return now;
    }
    final t = tables[p['p_table']];
    switch (name) {
      case 'grid_list':
        return [
          for (final t in tables.values.toList()..sort(_inOrder))
            {
              'id': t.id,
              'name': t.name,
              'group': '',
              'source': t.airtable ? 'airtable' : 'app',
              'level': t.level,
              'archived': t.archived,
              'records': t.rows.length,
              'description': t.description,
              'hidden': t.hidden,
            },
        ];
      case 'grid_tables_mine' when knows:
        return {
          'make': make,
          'tables': [
            for (final t in tables.values)
              if (t.level == 3)
                {
                  'id': t.id,
                  'share': t.share,
                  'change': !t.airtable,
                  'deleted_at': null,
                },
          ],
        };
      case 'grid_read':
        if (t == null) throw CloudException('unknown_table');
        return {
          'version': version,
          'stamp': '1:${t.level}',
          'level': t.level,
          'full': true,
          'source': t.airtable ? 'airtable' : 'app',
          'fields': t.fields,
          'views': t.views,
          'rows': [...t.rows],
          'gone': <String>[],
        };
      case 'grid_save':
        final at = t!.rows.indexWhere((r) => r['rec'] == p['p_rec']);
        final cells = {...t.rows[at]['cells']! as Map};
        final conflicts = <String, Object?>{};
        for (final MapEntry(:key, value: c)
            in (p['p_changes']! as Map).entries) {
          if (!gridSameCell(cells[key], (c as Map)['from'])) {
            conflicts['$key'] = cells[key];
          } else if (c['to'] == null) {
            cells.remove(key);
          } else {
            cells[key] = c['to'];
          }
        }
        t.rows[at] = {...t.rows[at], 'cells': cells, 'v': ++version};
        return {'row': t.rows[at], 'conflicts': conflicts};
      case 'grid_add':
        t!.rows.add({
          'rec': p['p_rec'],
          'v': ++version,
          'pos': t.rows.length,
          'cells': p['p_cells'],
        });
        return t.rows.last;
      case 'grid_rows_add':
        for (final r in p['p_rows']! as List) {
          t!.rows.add({
            'rec': (r as Map)['rec'],
            'v': ++version,
            'pos': t.rows.length,
            'cells': r['cells'],
          });
        }
        return (p['p_rows']! as List).length;
      case 'grid_table_make':
        final made = _make((p['p']! as Map).cast());
        return {
          'table': made,
          'source': tables[made]!.airtable ? 'airtable' : 'app',
          'left_out': [if ((p['p']! as Map)['copy_of'] != null) 'Peer'],
        };
      case 'grid_table_save':
        final j = p['p']! as Map;
        final t = tables[j['id']]!;
        if (j['archived'] == false &&
            tables.values.any(
              (o) => o != t && !o.archived && o.name == (j['name'] ?? t.name),
            )) {
          throw CloudException('table_name_taken');
        }
        t.name = '${j['name'] ?? t.name}';
        t.description = '${j['description'] ?? t.description}';
        if (j['archived'] case final bool on) t.archived = on;
        if (j['hidden'] case final bool on) t.hidden = on;
        return t.id;
      case 'grid_tables_order':
        order = [for (final id in p['p_ids']! as List) id as int];
        return null;
      case 'grid_view_save':
        final v = (p['p']! as Map).cast<String, Object?>();
        t!.views.add({...v, 'id': 70 + t.views.length});
        return t.views.last['id'];
      case 'grid_access_read':
        return {
          'rules': [
            {'user': 1, 'level': 3},
          ],
          'people': [
            {'id': 1, 'name': 'Ellis Moss', 'role': 'team'},
            {'id': 2, 'name': 'Devon Hart', 'role': 'team'},
          ],
          'roles': <Object>[],
          'departments': <Object>[],
        };
      case 'grid_access_set':
        return null;
      case 'grid_import_status':
        return <Object>[];
      case 'grid_search':
        final find = '${p['p_query']}'.toLowerCase();
        return {
          'tables': [
            for (final t in tables.values)
              if ([
                    for (final r in t.rows)
                      if ('${(r['cells']! as Map).values}'
                          .toLowerCase()
                          .contains(find))
                        {
                          'rec': r['rec'],
                          'name': (r['cells']! as Map).values.first,
                          'hits': const <Object>[],
                        },
                  ]
                  case final found when found.isNotEmpty)
                {
                  'id': t.id,
                  'name': t.name,
                  'total': found.length,
                  'rows': found.take(5).toList(),
                },
          ],
        };
      case 'task_records':
        return _records(p['p_report']! as int);
      case 'task_record_set':
        final at = (p['p_table']! as int, '${p['p_rec']}');
        final list = linked.putIfAbsent(p['p_report']! as int, () => []);
        list.remove(at);
        if (p['p_on'] == true) list.add(at);
        return _records(p['p_report']! as int);
      case 'grid_record_tasks':
        return recordTasks;
    }
    throw CloudException('PGRST202');
  }
}

/// The Tables page over [cloud].
Future<ProviderContainer> pumpGrid(
  WidgetTester tester,
  AppDatabase db,
  FakeGrid cloud, {
  Size size = const Size(1440, 900),
  double text = 1,
  double ratio = 1,
  Brightness brightness = Brightness.light,
  UserRole role = UserRole.admin,
  List<Override> overrides = const [],
  String config = '{}',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      accountsEnabledProvider.overrideWithValue(true),
      sessionProvider.overrideWith(() => _Role(role)),
      currentUserProvider.overrideWith(
        () => _Me(
          AppUser(id: 1, username: 'ellis', fullName: 'Ellis Moss', role: role),
        ),
      ),
      gridServiceProvider.overrideWithValue(GridService(cloud.call)),
      staffDirectoryProvider.overrideWith((ref) async => const []),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  container
      .read(uiPrefProvider)
      .set('tables.view.1.user.1', '{"config":$config}');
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
        home: const Scaffold(body: TablesScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Finder byKey(String key) => find.byKey(ValueKey(key));

/// A phone's line of tools slides sideways: the one under [key] into sight.
Future<void> slideTo(WidgetTester tester, String key) async {
  final at = find.descendant(
    of: find.byKey(const ValueKey('grid-phone-tools')),
    matching: find.byKey(ValueKey(key)),
  );
  if (at.evaluate().length != 1 || at.hitTestable().evaluate().isNotEmpty) {
    return;
  }
  await tester.ensureVisible(at);
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await slideTo(tester, key);
  await tester.tap(byKey(key));
  await tester.pumpAndSettle();
}

/// Presses the mouse at [from] and moves it to [to]. It's still down.
Future<TestGesture> liftMouse(
  WidgetTester tester,
  Offset from,
  Offset to,
) async {
  final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 20));
  for (var i = 1; i <= 8; i++) {
    await g.moveTo(Offset.lerp(from, to, i / 8)!);
    await tester.pump(const Duration(milliseconds: 20));
  }
  return g;
}

Future<void> drop(WidgetTester tester, TestGesture g) async {
  await g.up();
  await g.removePointer();
  await tester.pumpAndSettle();
}

final captureShots = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

/// The app's letters and icons, for pictures.
Future<void> loadShotFonts() async {
  if (!captureShots) return;
  final inter = FontLoader('Inter');
  for (final weight in [400, 500, 600, 700]) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
  }
  await inter.load();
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
}

/// The screens the pages are looked at on.
const shotModes = [
  ('desktop', Size(1440, 900), 1.0, 1.0, Brightness.light),
  ('desktop-dark', Size(1440, 900), 1.0, 1.0, Brightness.dark),
  ('tablet-portrait-dark', Size(720, 1152), 1.15, 1.0, Brightness.dark),
  ('phone', Size(375, 812), 1.0, 1.0, Brightness.light),
  ('hi-res', Size(3000, 2000), 1.0, 2.0, Brightness.light),
];
