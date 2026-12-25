import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/applications/applications_screen.dart';
import 'package:client_tracker/screens/dashboard/overview_cards.dart';
import 'package:client_tracker/screens/reports/reports_screen.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  }

  /// Applications: destination, assignee, status (one not in progress).
  void seedApplications() {
    final header = File('test/fixtures/applications_sample.csv')
        .readAsLinesSync()
        .first;
    final rows = StringBuffer(header)..writeln();
    final apps = [
      ('Australia', 'Ellis', 'Statement building'),
      ('Australia', 'Ellis', 'Awaiting offer letter'),
      ('Australia', 'Devon', 'Statement building'),
      ('UK', 'Devon', 'Statement building'),
      ('Canada', '', 'Statement building'),
      ('Germany', 'Ellis', 'Statement building'),
      ('Mars', 'Ellis', 'Statement building'),
      ('Ireland', 'Ellis', 'Statement building'),
      ('Australia', 'Ellis', 'Withdrawn'),
    ];
    for (final (i, (country, who, status)) in apps.indexed) {
      rows.writeln(
        'Student $i,RTO,$country,"August 1, 2026",,,,$status,$who,,,,,,,',
      );
    }
    ApplicationRepository(db).importCsv(rows.toString());
  }

  group('ranking helpers', () {
    test('rankCounts sorts by count then name and folds the rest', () {
      expect(rankCounts(['b', 'a', 'b']), [('b', 2), ('a', 1)]);
      final rows = rankCounts(['a', 'a', 'b', 'c', 'd', 'e', 'f', 'g']);
      expect(rows.length, overviewRankRows);
      expect(rows.first, ('a', 2));
      expect(rows.last, ('Others', 3));
      expect(rows.fold(0, (s, r) => s + r.$2), 8);
    });

    test('destinations map to flags only when the country is known', () {
      expect(destinationCountry('UK'), NewsCountry.uk);
      expect(destinationCountry(' united kingdom '), NewsCountry.uk);
      expect(destinationCountry('Australia'), NewsCountry.australia);
      expect(destinationCountry('NZ'), NewsCountry.newZealand);
      expect(destinationCountry('New Zealand'), NewsCountry.newZealand);
      expect(destinationCountry('International'), isNull);
      expect(destinationCountry('Mars'), isNull);
      expect(destinationCountry(''), isNull);
    });
  });

  testWidgets('Overview ranks staff, destinations and workload', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final staff = StaffRepository(db);
    final week = WeekRepository(db).createWeekFor(today);
    final day = WeekRepository(db).getDays(week.id).first;
    final people = staff.getAll();
    final counts = ClientCountRepository(db);
    for (final (i, p) in people.take(3).indexed) {
      counts.saveCount(
        dayId: day.id,
        staffId: p.id,
        newClients: i + 1,
        existingClients: 10 * (i + 1),
        log: false,
      );
    }
    seedApplications();
    await pumpApp(tester);
    await openOverview(tester);

    // Top staff: most clients first, with the split of new and existing.
    expect(find.byKey(const ValueKey('overview-top-staff')), findsOneWidget);
    final top = people[2].name;
    expect(find.text('1. $top'), findsOneWidget);
    expect(find.text('3. ${people[0].name}'), findsOneWidget);

    // Destinations: open applications only, largest first, with flags
    // where the country is known.
    final dest = find.byKey(const ValueKey('overview-destinations'));
    await tester.ensureVisible(dest);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dest, matching: find.text('8 in progress')),
      findsOneWidget,
    );
    final first = find.byKey(const ValueKey('overview-destination-0'));
    expect(
      find.descendant(of: first, matching: find.text('Australia')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: first, matching: find.text('3')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: first,
        matching: find.byKey(const ValueKey('news-flag-australia')),
      ),
      findsOneWidget,
    );
    // Six destinations: the last two fold into "Others".
    expect(
      find.descendant(of: dest, matching: find.text('Others')),
      findsOneWidget,
    );

    // Workload: open applications per person, unassigned ones named so.
    final work = find.byKey(const ValueKey('overview-workload'));
    await tester.ensureVisible(work);
    await tester.pumpAndSettle();
    final busiest = find.byKey(const ValueKey('overview-workload-0'));
    expect(
      find.descendant(of: busiest, matching: find.text('Ellis')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: busiest, matching: find.text('5')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: work, matching: find.text('Unassigned')),
      findsOneWidget,
    );

    // News needs accounts: no card without them.
    expect(find.byKey(const ValueKey('overview-news')), findsNothing);
  });

  testWidgets('Overview cards say so when there is nothing to show', (
    tester,
  ) async {
    await pumpApp(tester);
    await openOverview(tester);
    expect(find.text('No clients entered this week yet.'), findsOneWidget);
    expect(find.text('No applications in progress.'), findsNWidgets(2));
  });

  group('news headlines card', () {
    Map<String, dynamic> story(int id, String highlight, String country) => {
      'id': id,
      'title': 'Story $id',
      'summary': 'Summary $id',
      'url': 'https://www.gov.uk/news/$id',
      'published_at': '2026-11-2${id}T10:00:00Z',
      'source': 'GOV.UK',
      'source_kind': 'official',
      'source_id': 1,
      'language': 'en',
      'country': country,
      'categories': const ['student_visas'],
      'student_visa': true,
      'highlight': highlight,
    };

    Future<void> pumpCard(
      WidgetTester tester,
      Future<Object?> Function(String, [Map<String, Object?>?]) call,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [newsServiceProvider.overrideWithValue(NewsService(call))],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(child: NewsHeadlinesPanel()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the first three with flags and reasons', (tester) async {
      await pumpCard(
        tester,
        (name, [_]) async => [
          story(1, 'breaking', 'uk'),
          story(2, 'important', 'australia'),
          story(3, 'featured', 'international'),
          story(4, 'featured', 'canada'),
        ],
      );
      expect(find.text('Story 1'), findsOneWidget);
      expect(find.text('Story 3'), findsOneWidget);
      expect(find.text('Story 4'), findsNothing);
      expect(find.byKey(const ValueKey('news-flag-uk')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('news-flag-international')),
        findsOneWidget,
      );
      expect(find.textContaining('Breaking · 21 Nov'), findsOneWidget);
    });

    testWidgets('a failure offers to try again', (tester) async {
      var fail = true;
      await pumpCard(tester, (name, [_]) async {
        if (fail) throw StateError('offline');
        return [story(1, 'breaking', 'uk')];
      });
      expect(find.text('News could not be loaded.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Story 1'), findsOneWidget);
    });

    testWidgets('nothing important says so', (tester) async {
      await pumpCard(tester, (name, [_]) async => const []);
      expect(
        find.text('No important or breaking news right now.'),
        findsOneWidget,
      );
    });
  });

  group('kept pages', () {
    testWidgets('a page visited recently comes back as it was left', (
      tester,
    ) async {
      seedApplications();
      final container = await pumpApp(tester);
      final nav = container.read(navTabProvider.notifier);
      nav.set(AppTab.applications);
      await tester.pumpAndSettle();
      final before = tester.state(find.byType(ApplicationsScreen));
      nav.set(AppTab.home);
      await tester.pumpAndSettle();
      // Hidden, not gone, and invisible to finders and taps.
      expect(find.byType(ApplicationsScreen), findsNothing);
      expect(
        find.byType(ApplicationsScreen, skipOffstage: false),
        findsOneWidget,
      );
      nav.set(AppTab.applications);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ApplicationsScreen)), same(before));
    });

    testWidgets('visited pages stay open, only the current one active', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final nav = container.read(navTabProvider.notifier);
      for (final tab in [
        AppTab.applications,
        AppTab.week,
        AppTab.revenue,
        AppTab.history,
        AppTab.staff,
      ]) {
        nav.set(tab);
        await tester.pumpAndSettle();
      }
      // Going back to a page is instant: none was dropped.
      expect(
        find.byType(ApplicationsScreen, skipOffstage: false),
        findsOneWidget,
      );
      final active = tester
          .widgetList<PageActivity>(
            find.byType(PageActivity, skipOffstage: false),
          )
          .toList();
      expect(active.length, 6); // the five visited and the start page
      expect(active.where((p) => p.active).length, 1);
    });

    testWidgets('Reports kept in the background opens a requested week', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final nav = container.read(navTabProvider.notifier);
      nav.set(AppTab.reports);
      await tester.pumpAndSettle();
      nav.set(AppTab.history);
      await tester.pumpAndSettle();
      expect(find.byType(ReportsScreen, skipOffstage: false), findsOneWidget);
      final day = DateTime(2026, 3, 4);
      container.read(appActionsProvider).openWeekReport(day);
      await tester.pumpAndSettle();
      expect(container.read(reportWeekRequestProvider), isNull);
      expect(find.textContaining('Week of 2 Mar'), findsWidgets);
    });
  });
}
