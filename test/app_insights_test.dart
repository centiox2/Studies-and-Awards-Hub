// App insights: who has it, switching it on, every part with made-up
// figures, marking a problem as fixed, playing a visit back, and the
// team's notes. Its pictures on every screen size.
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/models/user_role.dart';
import 'package:client_tracker/screens/app_insights/app_insights_screen.dart';
import 'package:client_tracker/screens/app_insights/insight_charts.dart';
import 'package:client_tracker/screens/app_insights/note_window.dart';
import 'package:client_tracker/services/insights_service.dart';
import 'package:client_tracker/services/usage/usage.dart';
import 'package:client_tracker/services/usage/worth_a_look.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/state/usage_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  _Person(this.role);
  final UserRole role;
  @override
  AppUser? build() =>
      AppUser(id: 1, username: 'wren', fullName: 'Wren Hale', role: role);
}

class _Team extends SessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

String _iso(DateTime d) => d.toIso8601String();

/// The server, with made-up figures.
class _Server {
  bool on = true;
  bool empty = false;
  final calls = <(String, Map<String, Object?>?)>[];
  final fixed = <String>{};
  final done = <int>{2};

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add((name, p));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String day(int ago) =>
        _iso(DateTime(today.year, today.month, today.day - ago));
    switch (name) {
      case 'usage_switch':
        on = p!['p_on']! as bool;
        empty = false;
        return {'on': on};
      case 'usage_overview':
        final days = p!['p_days']! as int;
        final some = on && !empty;
        return {
          'on_since': on ? day(days * 3) : null,
          'changed_by': on ? 'Wren Hale' : '',
          'today': day(0),
          'days': days,
          'people': some ? 14 : 0,
          'roles': ['Adviser', 'Other', 'Team'],
          'platforms': ['android', 'windows'],
          'daily': [
            if (some)
              for (var i = days * 2 - 1; i >= 0; i--)
                if (DateTime(today.year, today.month, today.day - i).weekday <
                    7)
                  [
                    day(i),
                    8 + (i * 7) % 6,
                    24 + (i * 13) % 17,
                    14000 + (i * 2711) % 9000,
                    12 + i % 5,
                    9 + i % 4,
                  ],
          ],
          'hours': [
            if (some)
              for (var d = 1; d <= 6; d++)
                for (var h = 8; h <= 17; h++)
                  if (d < 6 || h < 13)
                    [
                      '$d-${'$h'.padLeft(2, '0')}',
                      ((h * 7 + d * 5) % 11 + (h == 10 || h == 15 ? 9 : 1)) *
                          400,
                    ],
          ],
          'pages': [
            if (some) ...[
              ['dailyReports', 940, 190000, 14, 870],
              ['inbox', 720, 121000, 13, 690],
              ['tables', 410, 98000, 9, 380],
              ['applications', 300, 61000, 8, 320],
              ['revenue', 190, 32000, 4, 180],
              ['start', 880, 21000, 14, 850],
              ['news', 22, 1900, 5, 90],
            ],
          ],
          'features': [
            if (some) ...[
              ['dailyReports/board-card', 1310, 14, 1200],
              ['inbox/inbox-row', 980, 13, 940],
              ['tables/grid-open', 610, 9, 700],
              ['applications/applications-search', 350, 8, 300],
              ['revenue/revenue-add', 240, 4, 210],
              ['tables/grid-filter', 130, 6, 90],
              ['dailyReports/board-approve', 96, 3, 99],
              ['news/news-article', 31, 5, 70],
              ['converter/cost-rate', 12, 2, 0],
              ['students/students-table-row', 9, 2, 4],
              ['start/home-customise', 4, 2, 9],
              ['converter/form-send', 3, 1, 0],
              ['converter/link-send', 2, 1, 0],
              ['converter/template-copy', 1, 1, 0],
            ],
          ],
          'moves': [
            if (some) ...[
              ['start>dailyReports', 410],
              ['dailyReports>inbox', 330],
              ['inbox>dailyReports', 290],
              ['dailyReports>tables', 160],
              ['start>inbox', 150],
              ['tables>dailyReports', 90],
              ['dailyReports>applications', 70],
              ['applications>dailyReports', 44],
              ['dailyReports>revenue', 31],
            ],
          ],
          'forms': [
            if (some) ...[
              ['task', 210, 171, 18900],
              ['leave', 24, 9, 2900],
              ['quick-todo', 88, 80, 1300],
              ['cost', 4, 1, 300],
            ],
          ],
        };
      case 'error_groups':
        Map<String, Object?> problem(
          String grp,
          String message,
          String source,
          int count,
          int people, {
          bool back = false,
        }) => {
          'grp': grp,
          'message': message,
          'source': source,
          'stack': 'TaskDetail.build · package:client_tracker/screens/task.dart:10:2',
          'context': 'session abc · page tables\n\n09:00:01 Tapped: grid-open',
          'count': count,
          'people': people,
          'first': day(9),
          'last': day(1),
          'versions': ['4.0.1', '4.0.0'],
          'platforms': ['windows', 'android'],
          'who': ['Ellis Ward', 'Noor Vale'],
          'fixed_at': back || fixed.contains(grp) ? day(4) : null,
          'fixed_by': 'Wren Hale',
          'fixed_version': '4.0.0',
          'back': back,
        };
        return [
          problem(
            'a',
            'TypeError: null check · while building TaskDetail',
            'flutterError',
            12,
            4,
          ),
          problem('b', 'RangeError', 'unhandledError', 3, 2, back: true),
          problem('c', 'Closed unexpectedly', 'ended', 2, 2),
          problem('d', 'Stood still on tables', 'frozen', 5, 3),
        ];
      case 'error_fix':
        p!['p_fixed'] == true
            ? fixed.add(p['p_grp']! as String)
            : fixed.remove(p['p_grp']);
        return null;
      case 'usage_visits':
        return [
          if (on && !empty)
            for (final (i, route) in const [
              ['start', 'dailyReports', 'tables'],
              ['start', 'inbox'],
              ['revenue'],
            ].indexed)
              if (p!['p_errors'] != true || i == 0)
                {
                  'id': i + 1,
                  'started': _iso(today.add(Duration(hours: 10 - i))),
                  'seconds': 1240 - i * 400,
                  'role': i == 2 ? 'Other' : 'Adviser',
                  'platform': i == 1 ? 'android' : 'windows',
                  'version': '4.0.1',
                  'pages': route.length,
                  'errors': i == 0 ? 1 : 0,
                  'steps': 12,
                  'route': route,
                },
        ];
      case 'usage_visit':
        return [
          [0, 'page', 'start'],
          [8, 'tap', 'home-customise'],
          [9, 'open', 'window'],
          [15, 'close', 'window'],
          [22, 'page', 'dailyReports'],
          [40, 'form', 'task'],
          [95, 'done', 'task'],
          [120, 'page', 'tables'],
          [131, 'tap', 'grid-open'],
          [133, 'error', ''],
          [140, 'slow', '4'],
          [400, 'away', ''],
          [1240, 'back', ''],
        ];
      case 'app_notes':
        return [
          for (final (i, body) in const [
            'The list jumps back to the top after I approve a task.',
            'A bigger box to write in, please.',
          ].indexed)
            {
              'id': i + 1,
              'at': day(i + 1),
              'who': i == 0 ? 'Ellis Ward' : 'Noor Vale',
              'page': i == 0 ? 'dailyReports' : 'inbox',
              'body': body,
              'platform': 'windows',
              'version': '4.0.1',
              'done': done.contains(i + 1),
            },
        ];
      case 'app_note_done':
        final id = p!['p_id']! as int;
        p['p_done'] == true ? done.add(id) : done.remove(id);
        return null;
      case 'app_note_add':
        return null;
    }
    throw StateError(name);
  }
}

void main() {
  late AppDatabase db;
  late _Server server;

  setUpAll(loadShotFonts);
  setUp(() {
    db = openInMemoryDatabase();
    server = _Server();
  });
  tearDown(() {
    Usage.stop();
    db.close();
  });

  Finder key(String k) => find.byKey(ValueKey(k));
  List<String> asked() => [for (final (n, _) in server.calls) n];

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Widget child = const AppInsightsScreen(),
    Size size = const Size(1440, 2400),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
    UserRole role = UserRole.admin,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        currentUserProvider.overrideWith(() => _Person(role)),
        adminSessionProvider.overrideWith(SignedInSession.new),
        accountsEnabledProvider.overrideWithValue(true),
        insightsServiceProvider.overrideWithValue(InsightsService(server.call)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width / ratio < 800),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> open(
    WidgetTester tester,
    ProviderContainer c,
    InsightsView v,
  ) async {
    c.read(insightsViewProvider.notifier).open(v);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  testWidgets('only an admin with an account has the page', (tester) async {
    final admin = await pump(tester, child: const SizedBox());
    expect(admin.read(availableAppTabsProvider), contains(AppTab.appInsights));
    expect(
      admin.read(menuEntriesProvider).map((e) => e.page),
      contains(MenuPage.appInsights),
    );
  });

  test('staff don’t, whatever pages they were given', () {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        sessionProvider.overrideWith(_Team.new),
        currentUserProvider.overrideWith(() => _Person(UserRole.team)),
        accountsEnabledProvider.overrideWithValue(true),
      ],
    );
    addTearDown(c.dispose);
    expect(
      c.read(availableAppTabsProvider),
      isNot(contains(AppTab.appInsights)),
    );
  });

  testWidgets('off: it says what it would count, and asks before it does', (
    tester,
  ) async {
    server.on = false;
    final c = await pump(tester);
    expect(key('insights-off'), findsOneWidget);
    await tap(tester, 'insights-switch-on');
    expect(find.textContaining('Data Protection Act'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(asked(), isNot(contains('usage_switch')));
    await tap(tester, 'insights-switch-on');
    await tap(tester, 'insights-on-sure');
    expect(server.on, isTrue);
    expect(c.read(usageWatchProvider), isTrue);
    expect(Usage.on, isTrue);
    expect(key('insights-people'), findsOneWidget);
    // And off again.
    await tap(tester, 'insights-switch');
    expect(server.on, isFalse);
    expect(Usage.on, isFalse);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the overview: figures, days, and what is worth a look', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.text('14'), findsWidgets);
    expect(find.text('A fixed problem is back'), findsOneWidget);
    expect(find.textContaining('Leave request: often opened'), findsOneWidget);
    expect(find.text('News is used less'), findsOneWidget);
    await tap(tester, 'insights-by-time');
    expect(key('insights-days-time'), findsOneWidget);
    await tap(tester, 'insights-90');
    expect(find.text('Each week'), findsOneWidget);
    expect(server.calls.last.$2!['p_days'], 90);
    await tap(tester, 'insights-finding-0');
    expect(c.read(insightsViewProvider), InsightsView.problems);
  });

  testWidgets('pages, features of one page, and what nobody used', (
    tester,
  ) async {
    final c = await pump(tester);
    await open(tester, c, InsightsView.use);
    expect(find.text('Open a task'), findsOneWidget);
    expect(find.text('Copy a template'), findsNothing); // (The 14th.)
    await tap(tester, 'insights-more');
    expect(find.text('Copy a template'), findsOneWidget);
    await tap(tester, 'insights-page');
    await tester.tap(find.text('Revenue').last);
    await tester.pumpAndSettle();
    expect(find.text('Open a task'), findsNothing);
    expect(find.text('Add a payment'), findsOneWidget);
    expect(
      find.descendant(
        of: key('insights-untouched'),
        matching: find.text('Make a poll'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('paths: a press on a page beside it moves there', (tester) async {
    final c = await pump(tester);
    await open(tester, c, InsightsView.paths);
    FlowChart chart() => tester.widget<FlowChart>(find.byType(FlowChart));
    expect(chart().page, 'Tasks');
    expect(chart().from.first.$1, 'start');
    expect(chart().to.first.$1, 'inbox');
    await tap(tester, 'insights-to-inbox');
    expect(chart().page, 'Inbox');
    expect(find.text('38% saved'), findsOneWidget);
  });

  testWidgets('a problem is marked as fixed, and opened again', (tester) async {
    final c = await pump(tester);
    await open(tester, c, InsightsView.problems);
    expect(find.text('Open (4)'), findsOneWidget);
    // Back first.
    expect(
      tester.getTopLeft(key('insights-problem-b')).dy,
      lessThan(tester.getTopLeft(key('insights-problem-a')).dy),
    );
    await tap(tester, 'insights-problem-a');
    expect(find.text('Ellis Ward, Noor Vale'), findsOneWidget);
    expect(key('problem-stack'), findsOneWidget);
    await tap(tester, 'problem-fixed');
    expect(server.fixed, {'a'});
    expect(key('insights-problem-a'), findsNothing);
    await tap(tester, 'insights-fixed');
    await tap(tester, 'insights-problem-a');
    await tap(tester, 'problem-fixed');
    expect(server.fixed, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a visit plays by itself, step by step, and stops at the end', (
    tester,
  ) async {
    final c = await pump(tester);
    await open(tester, c, InsightsView.visits);
    expect(find.text('Home → Tasks → Tables'), findsOneWidget);
    await tap(tester, 'insights-with-problem');
    expect(key('insights-visit-2'), findsNothing);
    await tap(tester, 'insights-visit-1');
    Text now() => tester.widget<Text>(key('visit-now'));
    expect(now().data, 'Opened Home');
    await tap(tester, 'visit-next');
    expect(now().data, 'Pressed “Customise Home”');
    await tester.tap(key('visit-play'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 950));
    await tester.pump(const Duration(milliseconds: 300));
    expect(now().data, 'A window opened');
    await tester.pumpAndSettle();
    expect(find.text('13 of 13'), findsOneWidget);
    await tap(tester, 'visit-step-row-9');
    expect(now().data, 'Was shown that something didn’t work');
  });

  testWidgets('notes: read, done, and written by anyone', (tester) async {
    final c = await pump(tester);
    await open(tester, c, InsightsView.notes);
    expect(find.textContaining('jumps back'), findsOneWidget);
    await tap(tester, 'insights-note-1');
    expect(server.done, {1, 2});

    await pump(
      tester,
      role: UserRole.team,
      size: const Size(375, 812),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => showNoteWindow(context),
          child: const Text('write'),
        ),
      ),
    );
    await tester.tap(find.text('write'));
    await tester.pumpAndSettle();
    await tap(tester, 'note-send');
    expect(find.text('Write what could be better.'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: key('note-text'),
        matching: find.byType(EditableText),
      ),
      'Bigger buttons',
    );
    await tap(tester, 'note-send');
    expect(server.calls.last.$1, 'app_note_add');
    expect(server.calls.last.$2!['p_body'], 'Bigger buttons');
    expect(key('note-window'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  test('worth a look: nothing is made of too little', () {
    final u = UsageOverview(
      today: DateTime(2027),
      days: 7,
      forms: const [UsageForm('task', 3, 0, 10)],
      daily: [for (var i = 0; i < 14; i++) UsageDay(day: DateTime(2027, 1, i))],
    );
    expect(worthALook(u, const []), isEmpty);
    expect(spell(45), '45 s');
    expect(spell(725), '12 min');
    expect(spell(12000), '3 h 20 min');
    expect(BarsChart.top(13), 20);
    expect(BarsChart.top(0), 2);
  });

  for (final (name, size, text, ratio, brightness) in [
    ...shotModes,
    ('phone-large', const Size(375, 812), 1.6, 1.0, Brightness.light),
  ]) {
    testWidgets('fits and pictures $name', (tester) async {
      Future<void> shot(String what) async {
        expect(tester.takeException(), isNull, reason: what);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/insights-$name-$what.png'),
        );
      }

      final c = await pump(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await shot('overview');
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pumpAndSettle();
      await shot('overview-more');
      for (final v in InsightsView.values.skip(1)) {
        await open(tester, c, v);
        await shot(v.name);
      }
      await open(tester, c, InsightsView.visits);
      await tap(tester, 'insights-visit-1');
      await tap(tester, 'visit-step-row-5');
      await shot('visit');
      await tester.tap(find.byTooltip('Close').first, warnIfMissed: false);
      await tester.pumpAndSettle();
      await open(tester, c, InsightsView.problems);
      if (key('insights-problem-a').evaluate().isNotEmpty) {
        await tap(tester, 'insights-problem-a');
        await shot('problem');
      }
    });
  }

  testWidgets('pictures of it switched off', (tester) async {
    server.on = false;
    await pump(tester, size: const Size(1440, 900));
    await tap(tester, 'insights-switch-on');
    expect(tester.takeException(), isNull);
    if (!captureShots) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/review/insights-desktop-off.png'),
    );
  });
}
