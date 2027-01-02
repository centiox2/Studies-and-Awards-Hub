import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/home/home_job_cards.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/client_file.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/home_jobs.dart';
import 'package:client_tracker/services/student_documents.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

/// One client file and Home by job (docs/client-file.md), with made-up
/// people: the path, all records, "Is this the same person?", what the
/// columns mean, and the two cards on Home.

Map<String, Object?> _step(
  String step,
  String state, [
  String? on,
  List<(String, String)> from = const [],
]) => {
  'step': step,
  'state': state,
  'on': on,
  'from': [
    for (final (table, day) in from) {'table': table, 'on': day},
  ],
};

final _first = [
  _step('enquiry', 'done'),
  _step('applied', 'done', '2026-03-02', [
    ('Applications Tracker', '2026-03-02'),
    ('Student Tracker', '2026-03-05'),
  ]),
  _step('offer', 'done', '2026-04-01', [('Student Tracker', '2026-04-01')]),
  _step('fees', 'done'),
  _step('coe', 'now'),
  _step('lodged', 'next'),
  _step('decision', 'next'),
  _step('departed', 'next'),
];

final _again = {
  'country': 'Australia',
  'others': ['UK'],
  'beside': '',
  'attempts': [
    {
      'outcome': 'refused',
      'steps': [
        for (final s in _first.take(4)) s,
        _step('coe', 'done', '2026-06-10', [('Visa tracker', '2026-06-10')]),
        _step('lodged', 'done', '2026-07-01', [('Visa tracker', '2026-07-01')]),
        _step('decision', 'done'),
      ],
    },
    {
      'outcome': '',
      'steps': [
        _step('lodged', 'now'),
        _step('decision', 'next'),
        _step('departed', 'next'),
      ],
    },
  ],
};

Map<String, Object?> _record(
  int t,
  String table,
  String rec,
  String name, {
  bool opens = true,
  String how = 'name',
  List<List<String>> cells = const [],
}) => {
  't': t,
  'table': table,
  'rec': rec,
  'name': name,
  'opens': opens,
  'how': how,
  'by': how == 'said' ? 'Ada Vale' : null,
  'cells': cells,
};

/// The online database, as these features use it.
class _Cloud {
  final calls = <(String, Map<String, Object?>)>[];
  bool missing = false;
  List<Map<String, Object?>> asks = [
    {
      'a': 1,
      'b': 2,
      'why': 'spelling',
      'left': [
        _record(
          4,
          'Student Tracker',
          'recAAA',
          'Zuri Odhiambo',
          cells: [
            ['Status', 'choice', 'Ongoing'],
          ],
        ),
      ],
      'right': [
        _record(
          1,
          'Applications Tracker',
          'recX',
          'Zuri Odhiembo',
          cells: [
            ['Country', 'choice', 'Australia'],
            ['App submitted date', 'date', '2026-03-02'],
          ],
        ),
      ],
    },
  ];
  late List<Map<String, Object?>> records = [
    _record(
      4,
      'Student Tracker',
      'recAAA',
      'Zuri Odhiambo',
      cells: [
        ['Status', 'choice', 'Ongoing'],
        ['Application date', 'date', '2026-03-05'],
      ],
    ),
    _record(
      1,
      'Applications Tracker',
      'recBBB',
      'ODHIAMBO Zuri',
      cells: [
        ['Country', 'choice', 'Australia'],
      ],
    ),
    _record(14, 'Bank statements', 'recCCC', 'Zuri Odhiambo', how: 'said'),
  ];
  Map<String, Object?>? path = {
    'country': 'Australia',
    'others': <String>[],
    'beside': '',
    'attempts': [
      {'outcome': '', 'steps': _first},
    ],
  };
  Map<int, String?> means = {11: 'name', 12: null};

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    final params = p ?? const {};
    calls.add((name, params));
    switch (name) {
      case 'students_read':
        return {
          'version': 'v1',
          'columns': [
            {'name': 'Student Name', 'type': 'singleLineText'},
            {'name': 'Notes', 'type': 'multilineText'},
            {'name': 'POC', 'type': 'singleSelect'},
            {'name': 'Assigned department', 'type': 'singleSelect'},
            {'name': 'Status', 'type': 'singleSelect'},
          ],
          'shared': <String>[],
          'me': 1,
          'sees_all': true,
          'manages': true,
          'students': [
            {
              'id': 'recAAA',
              'n': 'Zuri Odhiambo',
              's': 'Ongoing',
              'd': 'Australia',
              'c': 'Admin',
              'u': 1,
              'f': 1,
              'x': {'Notes': 'Called the parents.'},
            },
          ],
        };
      case 'client_of_student':
        if (missing) throw CloudException('needs_update');
        return {
          'client': 1,
          'contact_name': 'Cleo Vale',
          'mine': true,
          'path': path,
          'records': records,
          'asks': asks,
        };
      case 'client_questions':
        if (missing) throw CloudException('needs_update');
        return asks;
      case 'client_answer':
        final was = asks;
        asks = [];
        _was = was;
        return {'client': 1, if (params['p_answer'] == 'same') 'merge': 7};
      case 'client_undo':
        asks = _was;
        return {'client': 2};
      case 'client_apart':
        records = [
          for (final r in records)
            if (r['rec'] != params['p_rec']) r,
        ];
        return {'client': 9};
      case 'client_columns_list':
        return [
          {
            't': 1,
            'table': 'Applications Tracker',
            'columns': [
              {'id': 11, 'name': 'Student name', 'means': means[11]},
              {'id': 12, 'name': 'Date the CAS came', 'means': means[12]},
            ],
          },
          {
            't': 9,
            'table': 'Stationery',
            'columns': [
              {'id': 91, 'name': 'Item'},
            ],
          },
        ];
      case 'client_column_set':
        means[params['p_field']! as int] = params['p_means'] as String?;
        return null;
      case 'home_clients':
        final scope = params['p_scope'] ?? 'mine';
        return {
          'scope': scope,
          'scopes': ['mine', 'team', 'all'],
          'steps': scope == 'mine'
              ? {'applied': 12, 'fees': 3, 'lodged': 5, 'decision': 0}
              : {'enquiry': 41, 'applied': 120, 'offer': 18, 'lodged': 64},
          'refused': scope == 'mine' ? 2 : 9,
        };
      case 'home_clients_at':
        return [
          {
            'name': 'Zuri Odhiambo',
            'on': '2026-03-02',
            'country': 'Australia',
            'contact': 'Cleo Vale',
            'student': true,
            't': 4,
            'rec': 'recAAA',
          },
          {
            'name': 'Mosi Tembo Wa Kilimanjaro Achieng',
            'on': null,
            'country': '',
            'contact': null,
            'student': false,
            't': 1,
            'rec': 'recMMM',
          },
        ];
      case 'home_work':
        return [
          {'key': 'welcome', 'title': 'New clients to welcome', 'n': 4},
          {'key': 'referrals', 'title': 'Referrals to follow up', 'n': 0},
          {'key': 'refunds', 'title': 'Refunds in progress', 'n': 11},
        ];
      case 'home_work_list':
        return [
          _record(
            2,
            'Onboarding',
            'recON',
            'Lulu Adede',
            cells: [
              ['Status', 'choice', 'NEW'],
              ['Date of Maturity', 'date', '2026-03-02'],
            ],
          ),
          _record(2, 'Onboarding', 'recOO', ''),
        ];
      case 'student_documents' || 'students_expiring' || 'student_tasks':
        return <Object?>[];
    }
    return <String, Object?>{};
  }

  List<Map<String, Object?>> _was = const [];

  Map<String, Object?>? last(String name) =>
      calls.where((c) => c.$1 == name).lastOrNull?.$2;
}

Future<Object?> _noDrive(
  String name,
  Map<String, Object?> body, {
  Duration timeout = const Duration(seconds: 60),
}) async => {'configured': false, 'connected': false};

void main() {
  setUpAll(loadShotFonts);

  test('where a client is, in words', () {
    ClientPath read(List<Map<String, Object?>> attempts) =>
        ClientPath.fromJson({'attempts': attempts})!;
    final one = read([
      {'outcome': '', 'steps': _first},
    ]);
    expect(one.headline, 'Fees paid');
    expect(one.next?.step, ClientStep.coe);
    expect(one.now.steps[1].differs, isTrue);
    expect(one.now.steps[2].differs, isFalse);
    final twice = ClientPath.fromJson(_again)!;
    expect(twice.headline, 'To be lodged again');
    expect(
      read([
        {
          'outcome': 'granted',
          'steps': [_step('decision', 'done'), _step('departed', 'now')],
        },
      ]).headline,
      'Visa granted',
    );
    expect(
      read([
        {
          'outcome': 'refused',
          'steps': [_step('decision', 'done')],
        },
      ]).headline,
      'Visa refused',
    );
    // Nothing on the way, or steps of a newer version: no path.
    expect(ClientPath.fromJson(null), isNull);
    expect(
      ClientPath.fromJson({
        'attempts': [
          {
            'steps': [_step('teleported', 'done')],
          },
        ],
      }),
      isNull,
    );
  });

  late AppDatabase db;
  late _Cloud cloud;
  setUp(() {
    db = openWorkspaceTestDatabase();
    cloud = _Cloud();
  });
  tearDown(() => db.close());

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k).first);
    await tester.pumpAndSettle();
    await tester.tap(key(k).first);
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1400, 1600),
    Brightness brightness = Brightness.light,
    double text = 1,
    double ratio = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          studentsProvider.overrideWithValue(StudentsService(cloud.call)),
          studentDocumentsProvider.overrideWithValue(
            StudentDocumentsService(cloud.call),
          ),
          driveProvider.overrideWithValue(DriveService(_noDrive)),
          // (Signed in and online.)
          homeClientsProvider.overrideWith(
            (ref) => ref
                .read(homeJobsProvider)
                .clients(ref.watch(homeScopeProvider)),
          ),
          homeWorkProvider.overrideWith(
            (ref) => ref.read(homeJobsProvider).jobs(),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(body: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openStudent(WidgetTester tester) async {
    await tester.tap(find.text('All students'));
    await tester.pumpAndSettle();
    await tap(tester, 'student-recAAA');
  }

  const cards = SingleChildScrollView(
    padding: EdgeInsets.all(Dt.s16),
    child: Center(
      child: SizedBox(
        width: 560,
        child: Column(
          children: [
            HomeWorkCard(),
            SizedBox(height: Dt.s16),
            HomeClientsCard(),
          ],
        ),
      ),
    ),
  );

  testWidgets('the path on top of a student, every step on a press', (
    tester,
  ) async {
    await pump(tester, const StudentsScreen());
    await openStudent(tester);
    expect(cloud.last('client_of_student'), {'p_rec': 'recAAA'});
    final path = key('client-path');
    expect(path, findsOneWidget);
    Finder inPath(Finder f) => find.descendant(of: path, matching: f);
    expect(inPath(find.text('Next: COE or CAS')), findsOneWidget);
    expect(
      inPath(find.text('Australia · looked after by Cleo Vale')),
      findsOneWidget,
    );
    expect(
      inPath(find.text('The tables have different days for Applied')),
      findsOneWidget,
    );
    await tap(tester, 'client-path-more');
    expect(key('client-path-all'), findsOneWidget);
    expect(
      inPath(find.textContaining('Applications Tracker\n')),
      findsOneWidget,
      reason: 'both tables, each with its day',
    );
    expect(inPath(find.text('No day in the tables')), findsNWidgets(2));
    await tap(tester, 'client-path-more');
    expect(key('client-path-all'), findsNothing);
  });

  testWidgets('a second attempt says the first was refused', (tester) async {
    cloud.path = _again;
    await pump(tester, const StudentsScreen());
    await openStudent(tester);
    expect(find.text('To be lodged again'), findsOneWidget);
    expect(find.textContaining('Refused before, lodged'), findsOneWidget);
    await tap(tester, 'client-path-more');
    expect(find.text('First attempt'), findsOneWidget);
    expect(find.text('Attempt 2'), findsOneWidget);
    expect(find.text('Visa refused'), findsOneWidget);
  });

  testWidgets('without it online, the page is as it was', (tester) async {
    cloud.missing = true;
    await pump(tester, const StudentsScreen());
    expect(key('students-same-person'), findsNothing);
    await openStudent(tester);
    expect(key('client-path'), findsNothing);
    expect(find.text('All records'), findsNothing);
    expect(find.text('Timeline'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all records: someone else’s is taken off', (tester) async {
    await pump(tester, const StudentsScreen());
    await openStudent(tester);
    await tester.tap(find.text('All records'));
    await tester.pumpAndSettle();
    expect(key('client-record-4-recAAA'), findsOneWidget);
    expect(find.textContaining('linked by Ada Vale'), findsOneWidget);
    expect(
      key('client-apart-4-recAAA'),
      findsNothing,
      reason: 'the record the page is of stays',
    );
    await tap(tester, 'client-apart-14-recCCC');
    expect(cloud.last('client_apart'), isNull, reason: 'asked first');
    await tap(tester, 'client-apart-sure');
    expect(cloud.last('client_apart'), {'p_table': 14, 'p_rec': 'recCCC'});
    expect(key('client-record-14-recCCC'), findsNothing);
    expect(key('client-record-1-recBBB'), findsOneWidget);
  });

  testWidgets('the same person: answered, and taken back', (tester) async {
    await pump(tester, const StudentsScreen());
    expect(find.text('Two names may be the same person'), findsOneWidget);
    await tap(tester, 'students-same-person-look');
    expect(key('client-questions'), findsOneWidget);
    expect(find.text('A letter or two differ'), findsOneWidget);
    await tap(tester, 'client-same');
    expect(cloud.last('client_answer'), {
      'p_a': 1,
      'p_b': 2,
      'p_answer': 'same',
    });
    expect(find.text('Nothing to answer'), findsOneWidget);
    await tap(tester, 'client-undo');
    expect(cloud.last('client_undo'), {'p_merge': 7});
    expect(key('client-put-together'), findsNothing);
    expect(key('client-same'), findsOneWidget, reason: 'asked again');
    await tap(tester, 'client-different');
    expect(cloud.last('client_answer')?['p_answer'], 'different');
  });

  testWidgets('an admin says what a column means', (tester) async {
    await pump(tester, const StudentsScreen());
    await openStudent(tester);
    await tester.tap(find.text('All records'));
    await tester.pumpAndSettle();
    await tap(tester, 'client-columns-open');
    expect(find.text('The client’s name'), findsOneWidget);
    await tap(tester, 'client-column-12');
    await tester.tap(find.text('Day of the COE or CAS').last);
    await tester.pumpAndSettle();
    expect(cloud.last('client_column_set'), {'p_field': 12, 'p_means': 'coe'});
    expect(find.text('Day of the COE or CAS'), findsOneWidget);
    await tap(tester, 'client-columns-table');
    await tester.tap(find.text('Stationery (not read)').last);
    await tester.pumpAndSettle();
    expect(find.text('Item'), findsOneWidget);
  });

  testWidgets('Home: clients by step, mine or everyone’s, and who', (
    tester,
  ) async {
    await pump(tester, cards);
    expect(cloud.last('home_clients'), {'p_scope': null});
    expect(find.text('22 on their way'), findsOneWidget);
    expect(key('home-step-applied'), findsOneWidget);
    expect(key('home-step-decision'), findsNothing, reason: 'nobody there');
    await tap(tester, 'home-scope-all');
    expect(cloud.last('home_clients'), {'p_scope': 'all'});
    expect(key('home-step-enquiry'), findsOneWidget);
    await tap(tester, 'home-step-refused');
    expect(cloud.last('home_clients_at'), {
      'p_scope': 'all',
      'p_step': 'refused',
    });
    expect(key('home-waiting-recAAA'), findsOneWidget);
    expect(find.text('Australia · Cleo Vale'), findsOneWidget);
  });

  testWidgets('Home: what waits in the tables, and the records', (
    tester,
  ) async {
    await pump(tester, cards);
    expect(key('home-work-welcome'), findsOneWidget);
    expect(key('home-work-referrals'), findsNothing, reason: 'none waits');
    await tap(tester, 'home-work-welcome');
    expect(cloud.last('home_work_list'), {'p_key': 'welcome'});
    expect(
      find.textContaining('Onboarding · NEW · Date of Maturity'),
      findsOneWidget,
    );
    expect(find.text('No name'), findsOneWidget);
  });

  for (final (name, size, text, ratio, brightness) in [
    ...shotModes,
    ('phone-large', const Size(375, 812), 1.6, 1.0, Brightness.light),
  ]) {
    Future<void> shot(WidgetTester tester, String what) async {
      expect(tester.takeException(), isNull, reason: what);
      if (!captureShots) return;
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/client-$name-$what.png'),
      );
    }

    testWidgets('fits and pictures $name', (tester) async {
      await pump(
        tester,
        const StudentsScreen(),
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await shot(tester, 'page');
      await tap(tester, 'students-same-person-look');
      await shot(tester, 'questions');
      Navigator.of(tester.element(key('client-questions'))).pop();
      await tester.pumpAndSettle();
      await openStudent(tester);
      await shot(tester, 'path');
      await tap(tester, 'client-path-more');
      await shot(tester, 'path-all');
      await tap(tester, 'client-path-more');
      await tester.ensureVisible(find.text('All records'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All records'));
      await tester.pumpAndSettle();
      await shot(tester, 'records');
      await tap(tester, 'client-columns-open');
      await shot(tester, 'columns');
    });

    testWidgets('fits and pictures $name, Home', (tester) async {
      await pump(
        tester,
        cards,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await shot(tester, 'home');
      await tap(tester, 'home-step-applied');
      await shot(tester, 'home-waiting');
      Navigator.of(tester.element(key('home-waiting'))).pop();
      await tester.pumpAndSettle();
      await tap(tester, 'home-work-welcome');
      await shot(tester, 'home-work');
    });
  }
}
