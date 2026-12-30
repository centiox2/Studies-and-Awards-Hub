import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart';
import 'package:client_tracker/screens/students/students_tools.dart'
    show studentLinkOpenerProvider;
import 'package:client_tracker/screens/tables/grid_find.dart';
import 'package:client_tracker/screens/tables/grid_steps.dart';
import 'package:client_tracker/screens/tables/grid_totals.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/camera_photo.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/grid_search.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart' show slideTo;
import 'test_helpers.dart';

/// Finding things in tables: every table at once, going through what a
/// search found, one's own records, totals, reading a cell cut off, a
/// record in Airtable, and a photo from the camera (docs/tables.md).

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'ellis',
    fullName: 'Ellis Baraka',
    role: UserRole.team,
  );
}

class _Role extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

const _names = [
  'Devon Achieng',
  'Tori Wambui',
  'Jem Otieno',
  'Remy Njeri',
  'Sasha Kiprop',
  'Noor Mutua',
];

const _note =
    'Called twice about the offer letter. The college wants the transcripts '
    'again, certified this time, and a new bank statement before Friday. '
    'Ask at the front desk for the stamped copy.';

String _rec(int i) => 'rec${'$i'.padLeft(14, '0')}';

/// The online tables, kept here.
class _Cloud {
  _Cloud({this.level = 2, this.source = 'airtable', int records = 30})
    : rows = [for (var i = 0; i < records; i++) _row(i)];

  final int level;
  final String source;
  final List<Map<String, Object?>> rows;
  final calls = <(String, Map<String, Object?>)>[];

  /// What [name] is refused with.
  final fail = <String, Object>{};

  /// Answers to searching that wait, by what was asked.
  final hold = <String, Completer<void>>{};

  List<Map<String, Object?>> mine = [
    {
      'id': 13,
      'name': 'POC',
      'values': ['p1'],
    },
  ];
  String? airtable = 'appTEST00000000000/tblTEST00000000000';
  bool drive = true;
  Object? driveFail;
  final photos = <Map<String, Object?>>[];

  /// The photo is kept, but the answer is lost on the way.
  bool lostAnswer = false;

  static Map<String, Object?> _row(int i) => {
    'rec': _rec(i),
    'v': 1,
    'pos': i,
    'cells': {
      '11': '${_names[i % 6]}${i >= 6 ? ' ${i ~/ 6}' : ''}',
      '12': '+254 7${'$i'.padLeft(2, '0')} 555 01$i',
      '13': 'p${i % 3 + 1}',
      '14': 1000 + i * 250,
      if (i % 2 == 0) '15': _note,
      '16': i % 2 == 0 ? 's1' : 's2',
    },
  };

  static Map<String, Object?> _choice(String id, String name, String color) => {
    'id': id,
    'name': name,
    'color': color,
  };

  static final fields = <Map<String, Object?>>[
    {'id': 11, 'name': 'Client', 'type': 'text', 'options': {}},
    {'id': 12, 'name': 'Phone', 'type': 'phone', 'options': {}},
    {
      'id': 13,
      'name': 'POC',
      'type': 'choice',
      'options': {
        'choices': [
          _choice('p1', 'Ellis', 'blueLight2'),
          _choice('p2', 'Tori', 'greenLight2'),
          _choice('p3', 'Jem', 'tealLight2'),
        ],
      },
    },
    {
      'id': 14,
      'name': 'Fee',
      'type': 'money',
      'options': {'currency': 'KSh', 'precision': 0},
    },
    {'id': 15, 'name': 'Notes', 'type': 'long_text', 'options': {}},
    {
      'id': 16,
      'name': 'Stage',
      'type': 'choice',
      'options': {
        'choices': [
          _choice('s1', 'Offer', 'tealBright'),
          _choice('s2', 'Visa', 'yellowBright'),
        ],
      },
    },
    {'id': 17, 'name': 'Passport', 'type': 'files', 'options': {}},
  ];

  Object? _search(Map<String, Object?> p) {
    final words = '${p['p_query']}'.toLowerCase().split(' ');
    final limit = p['p_limit']! as int;
    List<Map<String, Object?>> found(int table) => [
      for (final r in rows)
        if (words.every(
          '${(r['cells']! as Map)['11']} ${(r['cells']! as Map)['12']}'
              .toLowerCase()
              .contains,
        ))
          {
            'rec': r['rec'],
            'name': (r['cells']! as Map)['11'],
            'hits': [
              {
                'field': 11,
                'name': 'Client',
                'text': (r['cells']! as Map)['11'],
              },
              if (table == 1)
                {
                  'field': 12,
                  'name': 'Phone',
                  'text': (r['cells']! as Map)['12'],
                },
            ],
          },
    ];
    return {
      'tables': [
        for (final (id, name) in [
          (1, 'Applications Tracker'),
          (2, 'Visa interviews'),
        ])
          if (p['p_table'] == null || p['p_table'] == id)
            if (found(id) case final all when all.isNotEmpty)
              {
                'id': id,
                'name': name,
                'total': all.length,
                'rows': all.take(limit).toList(),
              },
      ],
    };
  }

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add((name, p ?? const {}));
    if (fail[name] case final e?) throw e;
    switch (name) {
      case 'grid_list':
        return [
          for (final (id, name) in [
            (1, 'Applications Tracker'),
            (2, 'Visa interviews'),
          ])
            {
              'id': id,
              'name': name,
              'group': 'Clients',
              'source': source,
              'level': level,
              'archived': false,
              'records': rows.length,
            },
        ];
      case 'grid_read':
        final full = p!['p_since'] == null;
        return {
          'version': 1,
          'stamp': 's',
          'level': level,
          'full': full,
          'source': source,
          'fields': fields,
          'views': <Object?>[],
          'rows': [
            for (final r in rows)
              if (full || (r['v']! as int) > 1) r,
          ],
          'gone': <String>[],
        };
      case 'grid_search':
        // As it was when asked.
        final answer = _search(p!);
        if (hold[p['p_query']] case final h?) await h.future;
        return answer;
      case 'grid_about':
        return {'airtable': airtable, 'mine': mine};
      case 'grid_import_status':
        return <Object?>[];
    }
    throw StateError('unexpected $name');
  }

  Future<Object?> office(
    String name,
    Map<String, Object?> body, {
    Duration timeout = Duration.zero,
  }) async {
    if (body['action'] == 'status') {
      return {'configured': true, 'connected': drive};
    }
    if (driveFail case final e?) throw e;
    photos.add(body);
    final i = rows.indexWhere((r) => r['rec'] == body['rec']);
    final cells = rows[i]['cells']! as Map;
    final key = '${body['column']}';
    rows[i] = {
      ...rows[i],
      'v': 2,
      'cells': {
        ...cells,
        key: [
          ...cells[key] as List? ?? const [],
          {'id': 'd${photos.length}', 'name': body['name'], 'size': 2048},
        ],
      },
    };
    if (lostAnswer) throw CloudException('unreachable');
    return {'row': rows[i]};
  }
}

/// A small picture: a sheet of paper on a table.
final _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAADAAAABACAIAAADTQmMRAAAAZUlEQVR42u3ZsQkAIRAEQKv7'
  'IsTwY2OrNhJjLeLwhR/YAgbc5QJTK89VSUBAQJ+A5uhnAgQEtJPfGhtPBqTUVgYE5JZ5MiC3'
  'zMqAgKxMh5TaLdMhILO3MiCldsv+1iGfwEBAcaAF3qtBeAYzPKMAAAAASUVORK5CYII=',
);

class _Camera extends CameraPhoto {
  _Camera({this.waiting});
  int taken = 0;
  Object? fail;

  /// Android closed the app while this was taken.
  Uint8List? waiting;
  bool nothing = false;

  @override
  Future<Uint8List?> take() async {
    if (fail case final e?) throw e;
    if (nothing) return null;
    taken++;
    return _picture;
  }

  @override
  Future<Uint8List?> lost() async => waiting;
}

GridField _field(
  String type, [
  Map<String, Object?> options = const {},
  int id = 1,
]) => GridField(
  id: id,
  name: 'Field $id',
  type: GridType.fromCode(type),
  options: options,
);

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

  test('a phone number is tinted however it is written', () {
    List<String> hits(String typed, String text) => [
      for (final m in gridTintPattern([typed])!.allMatches(text)) m[0]!,
    ];
    expect(hits('0712345678', '+254 712 345 678'), ['712 345 678']);
    expect(hits('+254712345678', '0712 345 678'), ['712 345 678']);
    expect(hits('12500', 'KSh 12,500'), ['12,500']);
    expect(hits('dev', 'Devon and dev'), ['Dev', 'dev']);
    // Not a pattern of its own.
    expect(hits('a.c', 'abc a.c'), ['a.c']);
    expect(gridTintPattern(const []), isNull);
  });

  test('totals: numbers of one kind only, and nothing lost to rounding', () {
    GridRow row(int i, Map<String, Object?> cells) =>
        GridRow(rec: 'r$i', position: i.toDouble(), cells: cells);
    final rows = [
      row(0, {'1': 0.1, '2': 5, '3': 'a'}),
      row(1, {'1': 0.2, '2': 6}),
      row(2, {'3': 'b'}),
    ];
    final cents = _field('money', {'currency': r'$', 'precision': 2});
    final whole = _field('number', {'precision': 0}, 2);
    final words = _field('text', const {}, 3);
    Map<String, String> of(List<GridField> fields) => {
      for (final t in gridTotals(rows, fields, const GridWords()).totals)
        t.key: '${t.text}|${t.plain}',
    };
    expect(of([cents, words]), {
      'count': '4|4',
      'sum': r'$0.30|0.3',
      'average': r'$0.15|0.15',
      'min': r'$0.10|0.1',
      'max': r'$0.20|0.2',
    });
    // Between whole numbers: said as it is.
    expect(of([whole])['average'], '5.50|5.5');
    expect(of([words]), {'count': '2|2'});
    expect(of([cents, whole]).keys, ['count']);
    expect(gridTotals(rows, [cents, whole], const GridWords()).mixed, isTrue);
  });

  test('going through what was found: round the ends, and on from a cell '
      'that no longer fits', () {
    final s = GridStepper()..found([('a', 1), ('a', 2), ('b', 1)]);
    expect(s.at, isNull);
    expect(s.go(1), ('a', 1));
    expect(s.go(1), ('a', 2));
    s.found([('a', 1), ('b', 1)]);
    expect(s.at, isNull);
    expect(s.go(1), ('b', 1));
    expect(s.go(1), ('a', 1));
    expect(s.go(-1), ('b', 1));
    s.clear();
    expect(s.go(-1), ('b', 1));
    s.found(const []);
    expect(s.go(1), isNull);
  });

  test('a record’s place in Airtable is only ever there', () {
    const at = GridAbout(airtable: 'appA1/tblB2');
    expect(
      '${at.recordUrl('recC3')}',
      'https://airtable.com/appA1/tblB2/recC3',
    );
    expect(at.recordUrl('../x'), isNull);
    expect(
      const GridAbout(airtable: 'evil.example/x').recordUrl('recC3'),
      isNull,
    );
    expect(const GridAbout().recordUrl('recC3'), isNull);
  });

  late AppDatabase db;
  String? clip;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
    clip = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clip = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    db.close();
  });

  final opened = <Uri>[];
  Future<ProviderContainer> pump(
    WidgetTester tester,
    _Cloud cloud, {
    Size size = const Size(1440, 900),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
    bool desktop = true,
    String config = '{}',
    CameraPhoto? camera,
  }) async {
    if (desktop) debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    opened.clear();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(_Role.new),
        currentUserProvider.overrideWith(_Me.new),
        gridServiceProvider.overrideWithValue(GridService(cloud.call)),
        driveProvider.overrideWithValue(DriveService(cloud.office)),
        staffDirectoryProvider.overrideWith((ref) async => const []),
        cameraPhotoProvider.overrideWithValue(camera ?? _Camera()),
        studentLinkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);
    for (final id in [1, 2]) {
      container
          .read(uiPrefProvider)
          .set('tables.view.$id.user.1', '{"config":$config}');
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
          home: Scaffold(
            body: Builder(
              builder: (context) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (context.mounted) {
                    container
                        .read(shellContextProvider.notifier)
                        .capture(context);
                  }
                });
                return const TablesScreen();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> tap(WidgetTester tester, String k) async {
    await slideTo(tester, k);
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String k, String text) async {
    await tester.enterText(key(k), text);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey k, {
    List<LogicalKeyboardKey> held = const [],
  }) async {
    for (final h in held) {
      await tester.sendKeyDownEvent(h);
    }
    await tester.sendKeyEvent(k);
    for (final h in held) {
      await tester.sendKeyUpEvent(h);
    }
    await tester.pumpAndSettle();
  }

  int asked(_Cloud cloud, String name) =>
      cloud.calls.where((c) => c.$1 == name).length;

  String said(WidgetTester tester, String k) =>
      tester.widget<Text>(key(k)).data!;

  group('every table', () {
    testWidgets('found by a part of a number, by table, more of one asked '
        'for, and the one picked opens where it is', (tester) async {
      final cloud = _Cloud();
      await pump(tester, cloud);
      await tap(tester, 'tables-search-all');
      await type(tester, 'grid-find-text', 'd');
      expect(asked(cloud, 'grid_search'), 0);
      await type(tester, 'grid-find-text', 'devon');
      expect(asked(cloud, 'grid_search'), 1);
      expect(key('grid-find-table-1'), findsOneWidget);
      expect(key('grid-find-table-2'), findsOneWidget);
      // Which field it was in, the name itself aside.
      expect(
        find.descendant(
          of: key('grid-find-1-${_rec(0)}'),
          matching: find.textContaining('+254 700 555 010'),
        ),
        findsOneWidget,
      );

      cloud.rows.addAll([
        for (var i = 30; i < 60; i++)
          {
            'rec': _rec(i),
            'v': 2,
            'pos': i,
            'cells': {'11': 'Devon $i', '12': '0'},
          },
      ]);
      await type(tester, 'grid-find-text', 'devo');
      expect(find.text('30 more in this table'), findsNWidgets(2));
      await tester.ensureVisible(key('grid-find-more-2'));
      await tester.pump();
      await tap(tester, 'grid-find-more-2');
      expect(cloud.calls.last.$2['p_table'], 2);
      expect(key('grid-find-2-${_rec(59)}'), findsOneWidget);
      expect(key('grid-find-more-2'), findsNothing);
      expect(key('grid-find-more-1'), findsOneWidget);

      await tester.ensureVisible(key('grid-find-2-${_rec(40)}'));
      await tester.pump();
      await tap(tester, 'grid-find-2-${_rec(40)}');
      expect(key('grid-find'), findsNothing);
      // The other table, and the record in it, added since it was read.
      expect(key('grid-record-dialog'), findsOneWidget);
      expect(find.text('Devon 40'), findsWidgets);
      expect(
        cloud.calls.where((c) => c.$1 == 'grid_read' && c.$2['p_table'] == 2),
        isNotEmpty,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('an answer to older words never takes the place of a newer '
        'one', (tester) async {
      final cloud = _Cloud()..hold['dev'] = Completer();
      await pump(tester, cloud);
      await press(
        tester,
        LogicalKeyboardKey.keyF,
        held: [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
      );
      await tester.enterText(key('grid-find-text'), 'dev');
      await tester.pump(const Duration(milliseconds: 400));
      expect(asked(cloud, 'grid_search'), 1);
      await tester.enterText(key('grid-find-text'), 'tori');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(key('grid-find-1-${_rec(1)}'), findsOneWidget);
      cloud.hold['dev']!.complete();
      await tester.pumpAndSettle();
      expect(key('grid-find-1-${_rec(1)}'), findsOneWidget);
      expect(key('grid-find-1-${_rec(0)}'), findsNothing);
      // With the keyboard: the second one.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key('grid-record-dialog'), findsOneWidget);
      expect(find.text('Tori Wambui 1'), findsWidgets);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('offline it says so, and tries again; nothing found is said', (
      tester,
    ) async {
      final cloud = _Cloud()
        ..fail['grid_search'] = const SocketException('no route');
      await pump(tester, cloud);
      await tap(tester, 'tables-search-all');
      await type(tester, 'grid-find-text', 'devon');
      expect(find.textContaining('You’re offline'), findsOneWidget);
      cloud.fail.clear();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(key('grid-find-1-${_rec(0)}'), findsOneWidget);
      await type(tester, 'grid-find-text', 'nobody');
      expect(find.text('No record with “nobody”'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('from the app’s own search too', (tester) async {
      final cloud = _Cloud();
      final container = await pump(tester, cloud);
      showQuickSearch(container.read(shellContextProvider)!).ignore();
      await tester.pumpAndSettle();
      await type(tester, 'quick-search-field', 'devon');
      expect(find.text('Table records'), findsOneWidget);
      expect(
        find.text('Applications Tracker · Phone: +254 700 555 010'),
        findsOneWidget,
      );
      final all = find.text('See all 10 in every table');
      await tester.ensureVisible(all);
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(key('grid-find'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('grid-find-text')).controller!.text,
        'devon',
      );
      await tap(tester, 'grid-find-1-${_rec(6)}');
      expect(key('grid-record-dialog'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('what a search in a table found', () {
    testWidgets('Enter and F3 go through it, opening a group folded away', (
      tester,
    ) async {
      await pump(tester, _Cloud(), config: '{"group":16}');
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-fold-groups');
      expect(key('grid-row-${_rec(0)}'), findsNothing);
      await press(tester, LogicalKeyboardKey.f3);
      await type(tester, 'grid-search', 'jem');
      // The contact, and the name.
      expect(said(tester, 'grid-steps-text'), '15 matches');
      await press(tester, LogicalKeyboardKey.enter);
      expect(said(tester, 'grid-steps-text'), '1 of 15');
      expect(key('grid-row-${_rec(2)}'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('grid-search')).focusNode!.hasFocus,
        isTrue,
      );
      await press(tester, LogicalKeyboardKey.f3);
      expect(said(tester, 'grid-steps-text'), '2 of 15');
      await press(
        tester,
        LogicalKeyboardKey.enter,
        held: [LogicalKeyboardKey.shiftLeft],
      );
      await tap(tester, 'grid-steps-prev');
      // Round to the last, in the other group.
      expect(said(tester, 'grid-steps-text'), '15 of 15');
      expect(key('grid-row-${_rec(29)}'), findsOneWidget);
      await type(tester, 'grid-search', 'jem o');
      expect(said(tester, 'grid-steps-text'), isNot(contains('of')));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('on a phone, from record to record', (tester) async {
      await pump(
        tester,
        _Cloud(records: 90),
        size: const Size(375, 812),
        desktop: false,
      );
      await tap(tester, 'tables-item-1');
      await type(tester, 'grid-search', 'jem');
      expect(said(tester, 'grid-steps-text'), '30 matches');
      await tap(tester, 'grid-steps-next');
      expect(said(tester, 'grid-steps-text'), '1 of 30');
      await tap(tester, 'grid-steps-prev');
      expect(said(tester, 'grid-steps-text'), '30 of 30');
      expect(key('grid-card-${_rec(89)}').hitTestable(), findsOneWidget);
      await tap(tester, 'grid-steps-next');
      expect(key('grid-card-${_rec(2)}').hitTestable(), findsOneWidget);
      expect(
        tester.getSize(key('grid-steps-next')).height,
        greaterThanOrEqualTo(48),
      );
    });
  });

  group('my records', () {
    testWidgets('only mine, with the search, and never in the view', (
      tester,
    ) async {
      final cloud = _Cloud();
      final container = await pump(tester, cloud);
      expect(asked(cloud, 'grid_about'), 0);
      await tap(tester, 'grid-mine');
      expect(said(tester, 'grid-count'), '10 of 30 records');
      expect(key('grid-row-${_rec(1)}'), findsNothing);
      expect(
        container.read(uiPrefProvider).get('tables.view.1.user.1'),
        '{"config":{}}',
      );
      await tap(tester, 'grid-search-open');
      await type(tester, 'grid-search', 'tori');
      expect(find.text('Nothing matches'), findsOneWidget);
      await tester.tap(find.text('Clear search and filters'));
      await tester.pumpAndSettle();
      expect(said(tester, 'grid-count'), '30 records');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a table that can’t tell says so; offline it is as it was '
        'the last time', (tester) async {
      final cloud = _Cloud()..mine = [];
      await pump(tester, cloud);
      await tap(tester, 'grid-mine');
      expect(find.textContaining('no field that says whose'), findsOneWidget);
      expect(said(tester, 'grid-count'), '30 records');
      await tap(tester, 'tables-item-2');
      cloud
        ..mine = [
          {'id': 13, 'name': 'POC', 'values': <String>[]},
        ]
        ..fail.clear();
      await tap(tester, 'grid-mine');
      expect(find.text('No records of yours'), findsOneWidget);
      await tester.tap(find.text('Show all records'));
      await tester.pumpAndSettle();
      expect(said(tester, 'grid-count'), '30 records');
      cloud.fail['grid_about'] = CloudException('unreachable');
      await tap(tester, 'grid-mine');
      expect(find.text('No records of yours'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  Future<void> drag(WidgetTester tester, String from, String to) async {
    final a = tester.getCenter(key(from)), b = tester.getCenter(key(to));
    final g = await tester.startGesture(a, kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 8; i++) {
      await g.moveTo(Offset.lerp(a, b, i / 8)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await g.removePointer();
    await tester.pumpAndSettle();
  }

  testWidgets('the cells picked are added up, and a total is copied', (
    tester,
  ) async {
    await pump(tester, _Cloud());
    expect(key('grid-totals'), findsNothing);
    await drag(tester, 'grid-cell-${_rec(0)}-14', 'grid-cell-${_rec(3)}-14');
    expect(find.text('Sum  KSh 5,500', findRichText: true), findsOneWidget);
    expect(
      find.text('Average  KSh 1,375.00', findRichText: true),
      findsOneWidget,
    );
    expect(key('grid-count'), findsOneWidget);
    await tap(tester, 'grid-total-sum');
    expect(clip, '5500');
    await drag(tester, 'grid-cell-${_rec(0)}-12', 'grid-cell-${_rec(1)}-13');
    expect(find.text('Count  4', findRichText: true), findsOneWidget);
    expect(key('grid-total-sum'), findsNothing);
    await tap(tester, 'grid-cell-${_rec(0)}-12');
    expect(key('grid-totals'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a mouse resting on a cell cut off shows all of it, until it '
      'leaves, clicks or scrolls', (tester) async {
    await pump(tester, _Cloud());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    Future<void> rest(String on) async {
      await mouse.moveTo(tester.getCenter(key(on)));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
    }

    final note = 'grid-cell-${_rec(0)}-15';
    final peek = key('grid-peek');
    await mouse.moveTo(tester.getCenter(key(note)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(peek, findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(peek, findsOneWidget);
    expect(
      find.descendant(of: peek, matching: find.text(_note)),
      findsOneWidget,
    );
    // Beside the cell, not over it.
    expect(
      tester.getRect(peek).overlaps(tester.getRect(key(note)).deflate(1)),
      isFalse,
    );
    // Into it, and copied.
    await mouse.moveTo(tester.getCenter(key('grid-peek-copy')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(peek, findsOneWidget);
    await tap(tester, 'grid-peek-copy');
    expect(clip, _note);
    expect(peek, findsNothing);

    // One with nothing more to show: nothing.
    await rest('grid-cell-${_rec(0)}-16');
    expect(peek, findsNothing);
    await rest(note);
    expect(peek, findsOneWidget);
    await mouse.moveTo(tester.getCenter(key('grid-cell-${_rec(5)}-13')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(peek, findsNothing);
    await rest(note);
    await press(tester, LogicalKeyboardKey.escape);
    expect(peek, findsNothing);
    await rest('grid-cell-${_rec(5)}-13');
    await rest(note);
    expect(peek, findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(key('grid-cell-${_rec(3)}-13')),
        scrollDelta: const Offset(0, 60),
      ),
    );
    await tester.pump();
    expect(peek, findsNothing);
    await tester.pumpAndSettle();
    await mouse.removePointer();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a record opens in Airtable from its menu and a right click; '
      'one that isn’t there has no such line', (tester) async {
    final cloud = _Cloud(level: 1);
    await pump(tester, cloud);
    Future<void> menu(String on) async {
      await tester.tap(key(on), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
    }

    await menu('grid-cell-${_rec(1)}-12');
    await tap(tester, 'grid-do-airtable');
    expect(
      '${opened.single}',
      'https://airtable.com/appTEST00000000000/tblTEST00000000000/${_rec(1)}',
    );
    await tap(tester, 'grid-open-${_rec(2)}');
    await tap(tester, 'grid-record-more');
    await tap(tester, 'grid-record-airtable');
    expect('${opened.last}', endsWith(_rec(2)));
    // Asked once.
    expect(asked(cloud, 'grid_about'), 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a table of the app’s own has nothing of Airtable', (
    tester,
  ) async {
    await pump(tester, _Cloud(source: 'app'));
    await tester.tap(key('grid-cell-${_rec(1)}-12'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(key('grid-do-open'), findsOneWidget);
    expect(key('grid-do-airtable'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  group('a photo', () {
    Future<void> open(WidgetTester tester, _Cloud cloud, _Camera camera) async {
      await pump(
        tester,
        cloud,
        size: const Size(375, 812),
        desktop: false,
        camera: camera,
      );
      await tap(tester, 'tables-item-1');
      await tap(tester, 'grid-card-${_rec(0)}');
      if (cloud.drive) {
        await tester.ensureVisible(key('grid-files-photo-17'));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('is shown first, taken again, kept when it can’t be sent, '
        'and added', (tester) async {
      final cloud = _Cloud(source: 'app');
      final camera = _Camera();
      await open(tester, cloud, camera);
      camera.nothing = true;
      await tap(tester, 'grid-files-photo-17');
      expect(key('grid-photo-dialog'), findsNothing);
      camera.nothing = false;
      await tap(tester, 'grid-files-photo-17');
      expect(key('grid-photo'), findsOneWidget);
      await tap(tester, 'grid-photo-again');
      expect(camera.taken, 2);
      expect(cloud.photos, isEmpty);

      cloud.driveFail = CloudException('unreachable');
      await tap(tester, 'grid-photo-add');
      expect(key('grid-photo-error'), findsOneWidget);
      // Not thrown away by a slip.
      await tap(tester, 'grid-photo-cancel');
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(key('grid-photo'), findsOneWidget);
      cloud.driveFail = null;
      await tap(tester, 'grid-photo-add');
      expect(key('grid-photo-dialog'), findsNothing);
      expect(cloud.photos.single['name'], matches(r'^Photo 20.+\.jpg$'));
      expect(find.textContaining(RegExp(r'^Photo 20')), findsOneWidget);
    });

    testWidgets('sent, but no answer came: trying again doesn’t add it '
        'twice', (tester) async {
      final cloud = _Cloud(source: 'app')..lostAnswer = true;
      await open(tester, cloud, _Camera());
      await tap(tester, 'grid-files-photo-17');
      await tap(tester, 'grid-photo-add');
      expect(key('grid-photo-error'), findsOneWidget);
      cloud.lostAnswer = false;
      await tap(tester, 'grid-photo-add');
      expect(key('grid-photo-dialog'), findsNothing);
      expect(cloud.photos, hasLength(1));
    });

    testWidgets('needs Google Drive, and a camera; what’s wrong is said', (
      tester,
    ) async {
      final camera = _Camera()
        ..fail = PlatformException(code: 'no_available_camera');
      await open(tester, _Cloud(source: 'app'), camera);
      await tap(tester, 'grid-files-photo-17');
      expect(find.textContaining('No camera app'), findsOneWidget);
    });

    testWidgets('without Google Drive it says who can connect it', (
      tester,
    ) async {
      await open(tester, _Cloud(source: 'app')..drive = false, _Camera());
      expect(key('grid-files-photo-17'), findsNothing);
      expect(
        find.textContaining('Files and photos can be added once an admin'),
        findsOneWidget,
      );
    });

    testWidgets('taken as Android closed the app: there when the record is '
        'opened again', (tester) async {
      final cloud = _Cloud(source: 'app');
      final camera = _Camera(waiting: _picture);
      final container = await pump(
        tester,
        cloud,
        size: const Size(375, 812),
        desktop: false,
        camera: camera,
      );
      container
          .read(uiPrefProvider)
          .set('tables.photo.waiting', '1/1/${_rec(0)}/17');
      await tap(tester, 'tables-item-1');
      await tap(tester, 'grid-card-${_rec(1)}');
      expect(key('grid-photo-dialog'), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-card-${_rec(0)}');
      expect(key('grid-photo-dialog'), findsOneWidget);
      await tap(tester, 'grid-photo-add');
      expect(cloud.photos, hasLength(1));
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of it all.
  for (final (mode, size, text, ratio, brightness) in [
    ('desktop', const Size(1440, 900), 1.0, 1.0, Brightness.light),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, Brightness.dark),
    ('tablet-portrait', const Size(720, 1152), 1.15, 1.0, Brightness.light),
    ('tablet-dark', const Size(720, 1152), 1.15, 1.0, Brightness.dark),
    ('phone', const Size(375, 812), 1.0, 1.0, Brightness.light),
    ('phone-dark', const Size(375, 812), 1.0, 1.0, Brightness.dark),
    ('hi-res', const Size(3000, 2000), 1.0, 2.0, Brightness.light),
  ]) {
    testWidgets('pictures of finding at $mode', skip: !capture, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-find-$name.png'),
      );
      final desktop = size.width > 1000, phone = size.width < 600;
      final cloud = _Cloud();
      await pump(
        tester,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        desktop: desktop,
      );
      await shot('page');
      await tap(tester, 'tables-search-all');
      await shot('start');
      await type(tester, 'grid-find-text', 'dev 0700');
      await type(tester, 'grid-find-text', '555 01');
      await shot('results');
      await type(tester, 'grid-find-text', 'nobody');
      await shot('nothing');
      cloud.fail['grid_search'] = const SocketException('');
      await type(tester, 'grid-find-text', 'devon');
      await shot('offline');
      cloud.fail.clear();
      await tap(tester, phone ? 'phone-page-back' : 'grid-find-clear');
      if (!phone) {
        await tester.tapAt(const Offset(3, 3));
        await tester.pumpAndSettle();
      } else {
        await tap(tester, 'tables-item-1');
      }
      if (!phone) await tap(tester, 'grid-search-open');
      await type(tester, 'grid-search', 'jem');
      await tap(tester, 'grid-steps-next');
      await tap(tester, 'grid-steps-next');
      await shot('steps');
      if (phone) {
        await tester.drag(key('grid-cards'), const Offset(0, 4000));
        await tester.pumpAndSettle();
      }
      await tap(tester, 'grid-search-clear');
      await tap(tester, 'grid-mine');
      await shot('mine');
      if (phone) {
        await tester.longPress(key('grid-card-${_rec(0)}'));
        await tester.pumpAndSettle();
        await shot('hold');
      }
      if (desktop) {
        await drag(
          tester,
          'grid-cell-${_rec(0)}-14',
          'grid-cell-${_rec(6)}-14',
        );
        await shot('totals');
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(key('grid-cell-${_rec(12)}-15')));
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        await shot('peek');
        await mouse.removePointer();
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'pictures of a photo at $mode',
      skip: !capture || size.width > 1000,
      (tester) async {
        final cloud = _Cloud(source: 'app');
        await pump(
          tester,
          cloud,
          size: size,
          text: text,
          ratio: ratio,
          brightness: brightness,
          desktop: false,
        );
        if (size.width < 600) {
          await tap(tester, 'tables-item-1');
          await tap(tester, 'grid-card-${_rec(0)}');
        } else {
          await tap(tester, 'grid-open-${_rec(0)}');
        }
        await tester.ensureVisible(key('grid-files-photo-17'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-photo-button.png'),
        );
        await tester.tap(key('grid-files-photo-17'));
        await tester.pump();
        await tester.runAsync(
          () => precacheImage(
            ResizeImage(MemoryImage(_picture), width: 1200),
            tester.element(key('grid-photo')),
          ),
        );
        cloud.driveFail = CloudException('unreachable');
        await tap(tester, 'grid-photo-add');
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-photo-kept.png'),
        );
      },
    );
  }
}
