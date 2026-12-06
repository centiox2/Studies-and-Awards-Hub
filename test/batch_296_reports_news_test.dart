import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/news/news_pictures.dart';
import 'package:client_tracker/screens/news/news_screen.dart';
import 'package:client_tracker/screens/news/news_share.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/services/student_history.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/chart_tip.dart';

import 'news_test.dart' show FakeNewsBackend, testImage;
import 'test_helpers.dart';

/// 2.9.6: Reports › Students, custom report dates, the value behind every
/// chart, and News articles shared to a to-do or a task.
void main() {
  group('stages over time', () {
    StudentStageDay day(DateTime d, int active) => StudentStageDay(d, {
      StudentStage.active: active,
      StudentStage.hold: 2,
      StudentStage.granted: 1,
      StudentStage.closed: 0,
    });

    test('read from the server', () {
      final d = StudentStageDay.fromJson({
        'day': '2026-12-06',
        'active': 263,
        'hold': 188,
        'granted': 1,
        'closed': 111,
      });
      expect(d.day, DateTime(2026, 12, 6));
      expect(d.counts[StudentStage.hold], 188);
      expect(d.total, 563);
    });

    test('every recorded day while short, then the latest of each week', () {
      final short = [
        for (var i = 0; i < 10; i++) day(DateTime(2026, 12, 1 + i), i),
      ];
      expect(stageHistoryPoints(short), short);
      // 60 days from Monday 5 Oct 2026: one point per week, its last day.
      final long = [
        for (var i = 0; i < 60; i++) day(DateTime(2026, 10, 5 + i), i),
      ];
      final points = stageHistoryPoints(long);
      expect(points, hasLength(9));
      expect(points.first.day, DateTime(2026, 10, 11)); // that Sunday
      expect(points.first.counts[StudentStage.active], 6);
      expect(points.last.day, long.last.day);
    });
  });

  group('Reports', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<ProviderContainer> pumpReports(
      WidgetTester tester, {
      List<StudentStageDay> history = const [],
      Size size = const Size(1600, 2400),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          availableAppTabsProvider.overrideWithValue(const [
            AppTab.home,
            AppTab.reports,
            AppTab.students,
            AppTab.revenue,
          ]),
          studentStageHistoryProvider.overrideWith((ref) async => history),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      container.read(navTabProvider.notifier).set(AppTab.reports);
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> openTab(WidgetTester tester, String tab) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('reports-view')),
          matching: find.text(tab),
        ),
      );
      await tester.pumpAndSettle();
    }

    StudentsData students() => StudentsData.fromJson({
      'version': 'v1',
      'columns': const [],
      'me': 7,
      'sees_all': true,
      'students': [
        {'id': 'r1', 'n': 'Amina One', 's': 'Ongoing', 'c': 'Tina', 'u': 7},
        {'id': 'r2', 'n': 'Brian Two', 's': 'On hold', 'c': 'Tina', 'u': 7},
        {'id': 'r3', 'n': 'Carol Three', 's': 'Visa granted', 'c': 'Joy'},
        {'id': 'r4', 'n': 'Dan Four', 's': 'Withdrawn', 'c': 'Joy'},
        {'id': 'r5', 'n': 'Eve Five', 's': 'Ongoing', 'c': ''},
      ],
    });

    testWidgets('Students: where they stand, over time, and per contact', (
      tester,
    ) async {
      final container = await pumpReports(
        tester,
        history: [
          StudentStageDay(DateTime(2026, 12, 4), const {
            StudentStage.active: 1,
            StudentStage.hold: 2,
            StudentStage.granted: 0,
            StudentStage.closed: 1,
          }),
          StudentStageDay(DateTime(2026, 12, 5), const {
            StudentStage.active: 2,
            StudentStage.hold: 1,
            StudentStage.granted: 1,
            StudentStage.closed: 1,
          }),
        ],
      );
      container.read(studentsCacheProvider.notifier).put(students());
      await openTab(tester, 'Students');
      final report = find.byKey(const ValueKey('students-report'));
      expect(report, findsOneWidget);

      // Over time: one bar per recorded day, its numbers on hover.
      expect(find.byKey(const ValueKey('stage-bar-0')), findsOneWidget);
      final tip = tester.widget<ChartTip>(
        find.byKey(const ValueKey('stage-bar-1')),
      );
      expect(tip.message, contains('Sat 5 Dec 2026: 5 students'));
      expect(tip.message, contains('On hold: 1'));
      expect(find.textContaining('Since 4 Dec 2026'), findsOneWidget);
      expect(find.textContaining('nothing earlier is shown'), findsOneWidget);

      // Per contact person, by stage.
      final tina = find.byKey(const ValueKey('students-person-Tina'));
      expect(tina, findsOneWidget);
      // Her total (1 in progress + 1 on hold), and both with no note in
      // 30 days (the fixture has no note dates).
      expect(
        find.descendant(of: tina, matching: find.text('2')),
        findsNWidgets(2),
      );
      expect(
        find.descendant(of: tina, matching: find.text('1')),
        findsNWidgets(2),
      );
      expect(
        find.byKey(const ValueKey('students-person-')),
        findsOneWidget, // "No contact person"
      );
      expect(find.text('No contact person'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Students without history yet says so, invents nothing', (
      tester,
    ) async {
      final container = await pumpReports(tester);
      container.read(studentsCacheProvider.notifier).put(students());
      await openTab(tester, 'Students');
      expect(find.textContaining('Nothing recorded yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('stage-bar-0')), findsNothing);
    });

    testWidgets('custom dates: chosen, remembered, stepped by their length', (
      tester,
    ) async {
      final container = await pumpReports(tester);
      // Choose dates: the picker opens on the current week.
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      expect(find.text('Report dates'), findsOneWidget);
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      final prefs = container.read(uiPrefProvider);
      expect(prefs.get('reports.period'), 'custom');
      expect(prefs.get('reports.custom'), isNotNull);
      expect(find.byKey(const ValueKey('reports-custom-dates')), findsOne);
    });

    testWidgets('custom dates are remembered and step by their length', (
      tester,
    ) async {
      // Two weeks in November, chosen before; money in them and in the two
      // weeks before (19 Oct – 1 Nov), and none outside.
      RevenueRepository(db)
        ..add(DateTime(2026, 11, 3), 300000, note: 'In the period')
        ..add(DateTime(2026, 10, 20), 100000, note: 'The 14 days before')
        ..add(DateTime(2026, 10, 10), 900000, note: 'Earlier still');
      UiPrefs(db)
        ..set('reports.period', 'custom')
        ..set('reports.custom', '2026-11-02|2026-11-15');
      final container = await pumpReports(tester);
      final prefs = container.read(uiPrefProvider);
      // Shown, and compared with the 14 days before.
      expect(find.text('2 Nov – 15 Nov 2026'), findsOneWidget);
      expect(find.text('vs previous period'), findsOneWidget);
      await openTab(tester, 'Revenue');
      // 3,000 against 1,000 in the 14 days before (not the 9,000 earlier).
      expect(find.textContaining('the 14 days before'), findsWidgets);
      expect(find.textContaining('200%'), findsWidgets);
      await tester.tap(find.byTooltip('Next period'));
      await tester.pumpAndSettle();
      expect(find.text('16 Nov – 29 Nov 2026'), findsOneWidget);
      expect(prefs.get('reports.custom'), '2026-11-16|2026-11-29');

      // Tap the dates to choose others.
      await tester.tap(find.byKey(const ValueKey('reports-custom-dates')));
      await tester.pumpAndSettle();
      expect(find.text('Report dates'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('16 Nov – 29 Nov 2026'), findsOneWidget);

      // Back to a week.
      await tester.tap(find.text('Week'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Week of'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Revenue: the week bars show their day on hover', (
      tester,
    ) async {
      final today = DateUtils.dateOnly(DateTime.now());
      RevenueRepository(db).add(today, 1250000, note: 'M-Pesa · Jane');
      final container = await pumpReports(tester);
      container.read(navTabProvider.notifier).set(AppTab.revenue);
      await tester.pumpAndSettle();
      final tips = tester
          .widgetList<ChartTip>(find.byType(ChartTip))
          .map((t) => t.message)
          .toList();
      expect(
        tips.where((m) => m.contains('in 1 payment')),
        isNotEmpty,
        reason: '$tips',
      );
    });
  });

  testWidgets('a chart value shows when the pointer rests on it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(
          body: Center(
            child: ChartTip(
              message: 'Mon 1 Dec: 12 clients',
              child: SizedBox(width: 40, height: 80),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byType(SizedBox).last));
    await tester.pump(ChartTip.wait + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('Mon 1 Dec: 12 clients'), findsOneWidget);
  });

  group('News: share an article', () {
    late AppDatabase db;
    late FakeNewsBackend backend;
    setUp(() {
      db = openWorkspaceTestDatabase();
      backend = FakeNewsBackend();
    });
    tearDown(() => db.close());

    Future<ProviderContainer> pump(
      WidgetTester tester, {
      List<AppTab> tabs = const [AppTab.news, AppTab.todo],
    }) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          isAdminProvider.overrideWithValue(false),
          availableAppTabsProvider.overrideWithValue(tabs),
          newsServiceProvider.overrideWithValue(NewsService(backend.call)),
          newsImageProvider.overrideWithValue(testImage),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(body: NewsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    test('the link and source go with it', () {
      final a = NewsArticle.fromJson(
        FakeNewsBackend.article(3, title: 'IRCC raises the fee'),
      );
      final notes = newsShareNotes(a);
      expect(notes, startsWith('IRCC raises the fee\n'));
      expect(notes, contains('Source: ${a.source}'));
      expect(notes, endsWith(a.url.toString()));
    });

    testWidgets('to my to-do, with its title and link', (tester) async {
      backend.articles = [
        FakeNewsBackend.article(3, title: 'IRCC raises the study permit fee'),
      ];
      final container = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('news-article-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('news-share')));
      await tester.pumpAndSettle();
      // Only what this person has: no Daily reports here.
      expect(find.byKey(const ValueKey('news-share-task')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('news-share-todo')));
      await tester.pumpAndSettle();
      final input = tester.widget<TextField>(
        find.byKey(const ValueKey('quick-todo-input')),
      );
      expect(input.controller!.text, 'Read: IRCC raises the study permit fee');
      await tester.tap(find.byKey(const ValueKey('quick-todo-add')));
      await tester.pumpAndSettle();
      final added = container
          .read(todoListProvider)
          .singleWhere((t) => t.title.startsWith('Read: IRCC'));
      expect(added.notes, contains('https://'));
    });

    testWidgets('no to-do or Daily reports: no Add to button', (tester) async {
      backend.articles = [FakeNewsBackend.article(3)];
      await pump(tester, tabs: const [AppTab.news]);
      await tester.tap(find.byKey(const ValueKey('news-article-3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('news-details')), findsOneWidget);
      expect(find.byKey(const ValueKey('news-share')), findsNothing);
    });
  });
}
