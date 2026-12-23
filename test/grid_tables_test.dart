import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/airtable_tags.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/edit_queue.dart';
import 'package:client_tracker/services/grid_edits.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

const _people = [
  'Amina Hassan',
  'Brian Otieno',
  'Carol Njeri',
  'Dennis Kiprop',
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

/// The online tables, kept here.
class _Cloud {
  _Cloud({this.level = 3});
  int level;
  final calls = <(String, Map<String, Object?>)>[];
  Object? fail;
  bool only = false;
  int version = 5;
  bool waiting = false;
  int differences = 0;

  /// Sent when only the changes are asked for.
  List<Map<String, Object?>> changed = [];
  List<String> gone = [];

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

  /// The app's own table: its records can be changed.
  bool app = false;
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
          if (gridSameCell(now, (c as Map)['to'])) continue;
          if (!gridSameCell(now, c['from'])) {
            conflicts['$key'] = now;
          } else if (c['to'] == null) {
            cells.remove(key);
          } else {
            cells[key] = c['to'];
          }
        }
        rows[at] = {...rows[at], 'cells': cells, 'v': ++version};
        return {'row': rows[at], 'conflicts': conflicts};
      case 'grid_add':
        if (at >= 0) return rows[at];
        rows.add({
          'rec': p['p_rec'],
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
          'source': app || id == 9 ? 'app' : 'airtable',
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
          if (practice)
            t(9, 'Practice: Applications Tracker', 'Applications', 40),
        ];
      case 'grid_read':
        final since = p!['p_since'];
        return {
          'version': version,
          'stamp': '1:$level',
          'level': level,
          'full': since == null,
          'source': app || p['p_table'] == 9 ? 'app' : 'airtable',
          'fields': [
            for (final f in fields)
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
        return _write(name, p!);
      case 'grid_deleted':
        return [...deleted];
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
    });

    test('cells as words', () {
      const w = GridWords(people: {4: 'Tina Wambui'});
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
      expect(w.text(f('people'), [4, 9]), 'Tina Wambui, Someone who left');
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
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = make(cloud, role: role);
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

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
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
    expect(find.text('View only'), findsOneWidget);

    // From a heading: up, down, back to the table's order.
    String first() => tester
        .widgetList<Text>(find.textContaining(RegExp('Hassan|Bungei|Mwangi')))
        .first
        .data!;
    expect(first(), 'Amina Hassan');
    await tap(tester, 'grid-heading-11');
    await tap(tester, 'grid-menu-down');
    expect(first(), contains('Mwangi'));
    expect(find.text('Sorted by 1 field'), findsOneWidget);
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
    await tap(tester, 'grid-filter-apply');
    expect(countText(tester), '13 of 40 records');
    expect(find.text('Filtered by 1 field'), findsOneWidget);

    await tap(tester, 'grid-view-menu');
    await tap(tester, 'grid-view-undo');
    expect(countText(tester), '40 records');

    await tap(tester, 'grid-row-rec00000000000000');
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
    expect(find.text('Grouped by 1 field'), findsOneWidget);
    expect(find.text('COUNTRY'), findsWidgets);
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
    await tap(tester, 'grid-filter-apply');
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
    await pump(tester, _Cloud(), size: const Size(1000, 800));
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
        expect(tester.takeException(), isNull, reason: open);
        await tester.tap(find.text(close).last);
        await tester.pumpAndSettle();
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
    ]) {
      expect(gridParse(field(14), day), '2026-12-22', reason: day);
    }
    expect(() => gridParse(field(14), '32/12/2026'), throwsFormatException);
    expect(() => gridParse(field(14), '22/12/26'), throwsFormatException);
    // What a cell shows can be pasted into another.
    final time = GridField(id: 1, name: 'At', type: GridType.datetime);
    expect(
      gridParse(time, const GridWords().text(time, '2026-12-22T07:30:00Z')),
      '2026-12-22T07:30:00Z',
    );
    expect(gridEditText(field(15), 50000.0), '50000');
    expect(gridNewRecord(), matches(RegExp(r'^rec[A-Za-z0-9]{14}$')));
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
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    expect(cells()['15'], 700);
    expect(find.byKey(const ValueKey('grid-record-dialog')), findsNothing);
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
    expect(find.text('View only'), findsOneWidget);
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
      await tester.tap(find.text('Close').last);
      await tester.pumpAndSettle();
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
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-view-menu');
      await tap(tester, 'grid-view-all');
      await tap(tester, 'grid-sort');
      await tap(tester, 'grid-sort-field-0');
      await tester.tap(find.text('Status').last);
      await tester.pumpAndSettle();
      await shot('sort');
      await tap(tester, 'grid-sort-apply');
      await tap(tester, 'grid-group');
      await tap(tester, 'grid-group-field');
      await tester.tap(find.text('Country').last);
      await tester.pumpAndSettle();
      await shot('group');
      await tap(tester, 'grid-group-apply');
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
      final amina = find.text(phone ? 'Dennis Kiprop' : 'Amina Hassan').first;
      await tester.tap(amina);
      await tester.pumpAndSettle();
      await shot('record');
      await tap(tester, 'grid-record-history');
      await shot('history');
      await tester.tap(find.text('Close').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('grid-import-status')),
      );
      await tap(tester, 'grid-import-status');
      await shot('copy');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
