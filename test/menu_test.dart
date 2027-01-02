// The menu: which pages it has for whom, the tabs that hold what used to be
// pages of their own, and that nothing got harder to find.
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/screens/home/home_moved_note.dart';
import 'package:client_tracker/screens/menu_stars.dart';
import 'package:client_tracker/screens/staff_management/staff_management_screen.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/favourites_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/state/sidebar_state.dart';
import 'package:client_tracker/widgets/clarity.dart';
import 'package:client_tracker/widgets/detail_pane.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_summary_test.dart' show summaryFixture;
import 'app_fixtures.dart';
import 'grid_fake.dart' show captureShots;
import 'review_fonts.dart';
import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

class _Start extends ReportStartNotifier {
  _Start(this.scope);
  final ReportScope scope;

  @override
  ReportsStart? build() {
    final s = sampleReportsStart();
    return ReportsStart(
      meta: ReportsMeta(
        today: s.meta.today,
        myId: s.meta.myId,
        myName: s.meta.myName,
        myDepartmentId: s.meta.myDepartmentId,
        scope: scope,
        canAssign: true,
        departments: s.meta.departments,
        people: s.meta.people,
      ),
      badge: s.badge,
      tasks: s.tasks,
      submissions: s.submissions,
    );
  }
}

class _Tables extends GridTablesNotifier {
  @override
  List<GridTable> build() => const [
    GridTable(id: 1, name: 'Universities', group: 'Admissions', level: 3),
    GridTable(id: 2, name: 'Agents', group: 'Admissions', level: 2),
  ];
}

AppUser _user(UserRole role, {Set<String>? pages}) => AppUser(
  id: 1,
  username: 'amina',
  fullName: 'Amina',
  role: role,
  pages: pages,
);

List<String> _menu(List<AppTab> views) => [
  for (final e in menuEntriesFor(views)) e.label,
];

void main() {
  // (With the app's own letters: where the tabs are depends on them.)
  setUpAll(() => loadReviewFonts(always: true));

  group('who has what in the menu', () {
    test('everything: thirteen pages, in their groups', () {
      final menu = menuEntriesFor(AppTab.values);
      expect(
        [for (final e in menu) e.label],
        [
          'Home',
          'Inbox',
          'Tasks',
          'Tracker',
          'Applications',
          'Students',
          'Tables',
          'Revenue',
          'Reports',
          'News',
          'Tools',
          'Insights and security',
          'Settings',
        ],
      );
      // Every view is on exactly one page.
      final views = [for (final e in menu) ...e.views];
      expect(views, hasLength(AppTab.values.length));
      expect(views.toSet(), AppTab.values.toSet());
      // Groups follow each other; none comes back later on.
      final groups = [for (final e in menu) e.page.group.index];
      expect(groups, [...groups]..sort());
    });

    test('one part of a page is called what it is', () {
      expect(_menu([AppTab.start, AppTab.home]), ['Home', 'Overview']);
      expect(_menu([AppTab.start, AppTab.todo]), ['Home', 'To-do']);
      expect(_menu([AppTab.history]), ['Past weeks']);
      expect(_menu([AppTab.aiSummary]), ['AI summary']);
      // Two parts: the page's own name, whichever parts they are.
      expect(_menu([AppTab.home, AppTab.aiSummary]), ['Reports']);
    });

    test('past weeks: with the tracker, or the reports without one', () {
      List<AppTab> of(MenuPage page, List<AppTab> views) =>
          menuEntriesFor(views).firstWhere((e) => e.page == page).views;
      expect(
        of(MenuPage.tracker, [AppTab.history, AppTab.week, AppTab.reports]),
        [AppTab.week, AppTab.history],
      );
      expect(
        of(MenuPage.reports, [AppTab.history, AppTab.reports, AppTab.home]),
        [AppTab.home, AppTab.reports, AppTab.history],
      );
    });
  });

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
    seedSampleData(db);
  });
  tearDown(() => db.close());

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    AppUser? user,
    Size size = const Size(1440, 1000),
    double text = 1,
    double ratio = 1,
    ReportScope scope = ReportScope.all,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(
            () => _Person(user ?? _user(UserRole.admin)),
          ),
          reportStartProvider.overrideWith(() => _Start(scope)),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(sampleReportCalls),
          ),
          gridTablesProvider.overrideWith(_Tables.new),
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => summaryFixture()),
          favouritesServiceProvider.overrideWithValue(
            FavouritesService(
              (name, [p]) async =>
                  name == 'favourites_list' ? <Object?>[] : null,
            ),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  List<String> tabs(WidgetTester tester) => [
    for (final e in key('section-tabs').evaluate())
      for (final t
          in find
              .descendant(
                of: find.byElementPredicate((x) => x == e),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith('tab-'),
                ),
              )
              .evaluate())
        (t.widget.key! as ValueKey<String>).value.substring(4),
  ];

  testWidgets('the tabs of each page, and each opens its part', (tester) async {
    final container = await pump(tester);
    AppTab open() => container.read(navTabProvider);
    await tap(tester, 'menu-dailyReports');
    expect(tabs(tester), ['My week', 'Team', 'To-do', 'Insights']);
    await tap(tester, 'tab-To-do');
    expect(open(), AppTab.todo);
    expect(key('todo-input'), findsOneWidget);
    await tap(tester, 'tab-Insights');
    expect(open(), AppTab.dailyReports);
    await tap(tester, 'tab-To-do');
    // From another view back to the page's own first part.
    await tap(tester, 'tab-My week');
    expect(open(), AppTab.dailyReports);

    await tap(tester, 'menu-week');
    expect(tabs(tester), ['This week', 'Past weeks']);
    await tap(tester, 'tab-Past weeks');
    expect(open(), AppTab.history);

    await tap(tester, 'menu-reports');
    expect(open(), AppTab.home, reason: 'Reports opens on the Overview');
    expect(tabs(tester), [
      'Overview',
      'Clients',
      'Applications',
      'Students',
      'Revenue',
      'Trends',
      'Compare',
      'AI summary',
    ]);
    await tap(tester, 'tab-Trends');
    expect(open(), AppTab.reports);
    await tap(tester, 'tab-AI summary');
    expect(open(), AppTab.aiSummary);
    // The menu goes back to the part that was open.
    await tap(tester, 'menu-week');
    expect(open(), AppTab.history);
    await tap(tester, 'menu-reports');
    expect(open(), AppTab.aiSummary);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone who only reviews: To-do’s Team tab opens Team', (
    tester,
  ) async {
    final container = await pump(tester, scope: ReportScope.own);
    await tap(tester, 'menu-dailyReports');
    expect(tabs(tester), ['My week', 'Team', 'To-do']);
    await tap(tester, 'tab-To-do');
    await tap(tester, 'tab-Team');
    expect(container.read(navTabProvider), AppTab.dailyReports);
    final row = tester.widget<UnderlineTabs<SectionTab>>(key('section-tabs'));
    expect(row.selected, SectionTab.team);
  });

  testWidgets('looking only: past weeks are among the reports', (tester) async {
    await pump(tester, user: _user(UserRole.director));
    expect(key('menu-week'), findsNothing);
    await tap(tester, 'menu-reports');
    expect(tabs(tester).take(3), ['Overview', 'Clients', 'Past weeks']);
  });

  testWidgets('given the Overview only: no way into the other reports', (
    tester,
  ) async {
    final container = await pump(
      tester,
      user: _user(UserRole.team, pages: {'home'}),
    );
    container.read(navTabProvider.notifier).set(AppTab.home);
    await tester.pumpAndSettle();
    final shown = tabs(tester);
    for (final other in ['Clients', 'Trends', 'Compare', 'Past weeks']) {
      expect(shown, isNot(contains(other)), reason: other);
    }
  });

  for (final (name, size, text) in const [
    ('computer', Size(1440, 1000), 1.0),
    ('tablet, large text', Size(720, 1152), 1.15),
    ('phone', Size(390, 844), 1.0),
  ]) {
    testWidgets('$name: the tabs stay where they are from part to part', (
      tester,
    ) async {
      final container = await pump(tester, size: size, text: text);
      final width = <double>{};
      for (final parts in const [
        [AppTab.dailyReports, AppTab.todo],
        [AppTab.week, AppTab.history],
        [AppTab.home, AppTab.reports, AppTab.aiSummary],
      ]) {
        double? top;
        for (final view in parts) {
          container.read(navTabProvider.notifier).set(view);
          await tester.pumpAndSettle();
          // A phone has the tracker without them: past weeks are behind
          // its calendar.
          if (view == AppTab.week && size.width < 600) {
            expect(key('section-tabs'), findsNothing);
            continue;
          }
          final y = tester.getTopLeft(key('section-tabs')).dy;
          expect(y, closeTo(top ?? y, 0.5), reason: '${view.name} moved it');
          top = y;
          // As wide as the page: no button beside it squeezes the names.
          if (view != AppTab.reports) {
            width.add(tester.getSize(key('section-tabs')).width);
          }
        }
      }
      expect(width, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a starred table and a starred tab are in the menu', (
    tester,
  ) async {
    final container = await pump(tester);
    expect(key('menu-favourites'), findsNothing);
    final stars = container.read(favouritesProvider.notifier);
    await stars.toggle(FavouriteKind.page, starredTableRef(2));
    await stars.toggle(FavouriteKind.page, AppTab.todo.name);
    // Gone since, or never theirs: not shown.
    await stars.toggle(FavouriteKind.page, starredTableRef(99));
    await tester.pumpAndSettle();
    expect(key('menu-favourites'), findsOneWidget);
    expect(
      [for (final s in container.read(menuStarsProvider)) s.id],
      ['page-todo', 'table-2'],
    );
    await tap(tester, 'favourite-page-todo');
    expect(container.read(navTabProvider), AppTab.todo);
    await tap(tester, 'favourite-table-2');
    expect(container.read(navTabProvider), AppTab.tables);
  });

  testWidgets('a starred page is in the menu once, with its badge and tabs', (
    tester,
  ) async {
    final container = await pump(tester);
    expect(key('menu-tables'), findsOneWidget);
    final stars = container.read(favouritesProvider.notifier);
    await stars.toggle(FavouriteKind.page, AppTab.tables.name);
    await tester.pumpAndSettle();
    expect(key('favourite-page-tables'), findsOneWidget);
    expect(key('menu-tables'), findsNothing);
    await tap(tester, 'favourite-page-tables');
    expect(container.read(navTabProvider), AppTab.tables);
    // A tab of a page isn't the page: both.
    await stars.toggle(FavouriteKind.page, AppTab.todo.name);
    await tester.pumpAndSettle();
    expect(key('favourite-page-todo'), findsOneWidget);
    expect(key('menu-dailyReports'), findsOneWidget);
    await stars.toggle(FavouriteKind.page, AppTab.tables.name);
    await tester.pumpAndSettle();
    expect(key('menu-tables'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the sidebar', () {
    double width(WidgetTester tester) => tester.getSize(key('sidebar')).width;
    // The full menu's row and the strip's are both built; only one shows.
    double top(WidgetTester tester, String k) =>
        tester.getTopLeft(find.byKey(ValueKey(k), skipOffstage: false)).dy;

    Future<TestGesture> mouse(WidgetTester tester) async {
      final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: const Offset(900, 500));
      addTearDown(g.removePointer);
      return g;
    }

    testWidgets('an icon is at one height, open and closed', (tester) async {
      final container = await pump(tester);
      await container
          .read(favouritesProvider.notifier)
          .toggle(FavouriteKind.page, AppTab.todo.name);
      await tester.pumpAndSettle();
      for (final page in ['start', 'dailyReports', 'tables', 'converter']) {
        expect(
          top(tester, 'strip-row-$page'),
          closeTo(top(tester, 'full-row-$page'), .5),
          reason: page,
        );
      }
      expect(
        top(tester, 'sidebar-expand'),
        closeTo(top(tester, 'sidebar-collapse'), .5),
      );
      expect(
        top(tester, 'strip-favourite-page-todo'),
        closeTo(top(tester, 'favourite-page-todo'), .5),
      );
    });

    testWidgets('closed: resting on it shows the names over the page', (
      tester,
    ) async {
      final container = await pump(tester);
      await tap(tester, 'sidebar-collapse');
      final page = tester.getRect(key('page-panel'));
      final g = await mouse(tester);
      // Only passing by.
      await g.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await g.moveTo(const Offset(900, 500));
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(width(tester), 64);
      // Staying.
      await g.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(width(tester), 248);
      expect(tester.getRect(key('page-panel')), page);
      expect(find.text('Keep open'), findsOneWidget);
      expect(container.read(sidebarCollapsedProvider), isTrue);
      // A page opened from it: the names go.
      await tester.tap(key('menu-news'));
      await tester.pumpAndSettle();
      expect(width(tester), 64);
      expect(container.read(navTabProvider), AppTab.news);
      // Away and back, then kept.
      await g.moveTo(const Offset(900, 500));
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      await g.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await tester.tap(key('sidebar-collapse'));
      await tester.pumpAndSettle();
      expect(container.read(sidebarCollapsedProvider), isFalse);
      expect(tester.getRect(key('page-panel')).left, 248);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ctrl+B opens and closes it, not under a window', (
      tester,
    ) async {
      final container = await pump(tester);
      Future<void> press() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await press();
      expect(container.read(sidebarCollapsedProvider), isTrue);
      await press();
      expect(container.read(sidebarCollapsedProvider), isFalse);
      await tap(tester, 'sidebar-search');
      await press();
      expect(container.read(sidebarCollapsedProvider), isFalse);
    });

    testWidgets('a heading folds its pages, never the open one', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(navTabProvider.notifier).set(AppTab.revenue);
      await tester.pumpAndSettle();
      expect(key('menu-reports'), findsOneWidget);
      await tap(tester, 'group-numbers');
      expect(key('menu-reports'), findsNothing);
      expect(key('menu-revenue'), findsOneWidget);
      container.read(navTabProvider.notifier).set(AppTab.start);
      await tester.pumpAndSettle();
      expect(key('menu-revenue'), findsNothing);
      // Kept on this device.
      expect(container.read(uiPrefProvider).get('sidebar_folded'), 'numbers');
      await tap(tester, 'group-numbers');
      expect(key('menu-revenue'), findsOneWidget);
    });

    testWidgets('closed, each icon is in the middle of its row', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(sidebarCollapsedProvider.notifier).set(true);
      await tester.pumpAndSettle();
      for (final k in ['strip-start', 'strip-dailyReports', 'strip-settings']) {
        final row = tester.getRect(key(k));
        expect(row.width, 40);
        final icon = find.descendant(of: key(k), matching: find.byType(Icon));
        expect(tester.getCenter(icon.first).dx, closeTo(32, 0.5));
      }
    });

    testWidgets('without animations it opens and closes at once', (
      tester,
    ) async {
      final container = await pump(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpAndSettle();
      await tap(tester, 'sidebar-collapse');
      expect(width(tester), 64);
      expect(container.read(sidebarMovingProvider), isFalse);
      await tap(tester, 'sidebar-expand');
      expect(width(tester), 248);
      expect(tester.takeException(), isNull);
    });

    testWidgets('its edge makes it wider, and pressed twice, usual again', (
      tester,
    ) async {
      final container = await pump(tester);
      final edge = tester.getCenter(key('sidebar-edge'));
      final g = await tester.startGesture(edge, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(30, 0));
      await tester.pump();
      await g.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(tester.getRect(key('page-panel')).left, width(tester));
      await g.moveBy(const Offset(600, 0));
      await g.up();
      await tester.pumpAndSettle();
      expect(width(tester), SidebarWidth.most);
      expect(container.read(uiPrefProvider).get('sidebar_width'), '360');
      container.read(sidebarWidthProvider.notifier).reset();
      await tester.pumpAndSettle();
      expect(width(tester), 248);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short window: the menu fades where it goes on', (
      tester,
    ) async {
      await pump(tester, size: const Size(1366, 640));
      double shown(String k) => tester
          .widget<AnimatedOpacity>(
            find.descendant(of: key('sidebar-full'), matching: key(k)),
          )
          .opacity;
      expect(shown('more-below'), 1);
      expect(shown('more-above'), 0);
      await tester.ensureVisible(key('menu-converter'));
      await tester.pumpAndSettle();
      expect(shown('more-above'), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('starred things keep the order they’re dragged into', (
      tester,
    ) async {
      final container = await pump(tester);
      final stars = container.read(favouritesProvider.notifier);
      await stars.toggle(FavouriteKind.page, starredTableRef(2));
      await stars.toggle(FavouriteKind.page, AppTab.todo.name);
      await tester.pumpAndSettle();
      final g = await tester.startGesture(
        tester.getCenter(key('favourite-page-todo')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await g.up();
      await tester.pumpAndSettle();
      List<String> order() => [
        for (final s in container.read(menuStarsProvider)) s.id,
      ];
      expect(order(), ['table-2', 'page-todo']);
      // One starred since comes after them.
      await stars.toggle(FavouriteKind.page, AppTab.news.name);
      await tester.pumpAndSettle();
      expect(order(), ['table-2', 'page-todo', 'page-news']);
    });

    testWidgets('what was opened last, for who wants it', (tester) async {
      final container = await pump(tester);
      final recent = container.read(recentlyViewedProvider.notifier);
      for (var i = 1; i <= 4; i++) {
        recent.note(AppLink(LinkKind.task, '$i'), 'Task number $i');
      }
      await tester.pumpAndSettle();
      expect(key('menu-recent'), findsNothing);
      container.read(menuRecentProvider.notifier).set(true);
      await tester.pumpAndSettle();
      expect(key('menu-recent'), findsOneWidget);
      // (Home shows them too, on the page.)
      Finder there(String title) =>
          find.descendant(of: key('menu-recent'), matching: find.text(title));
      expect(there('Task number 4'), findsOneWidget);
      expect(there('Task number 1'), findsNothing);
    });
  });

  testWidgets('search finds pages by what they were called', (tester) async {
    final container = await pump(tester);
    for (final (typed, found, opens) in const [
      ('weekly tracker', 'Tracker', AppTab.week),
      ('student tracker', 'Students', AppTab.students),
      ('tasks and reports', 'Tasks', AppTab.dailyReports),
      ('history', 'Past weeks', AppTab.history),
      ('overview', 'Overview', AppTab.home),
      ('staff', 'Staff', AppTab.staff),
    ]) {
      container.read(navTabProvider.notifier).set(AppTab.start);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await tester.enterText(key('quick-search-field'), typed);
      await tester.pumpAndSettle();
      final row = find.descendant(
        // (A line that's pressed, not a heading of the same name.)
        of: find.descendant(
          of: key('quick-search'),
          matching: find.byType(InkWell),
        ),
        matching: find.text(found),
      );
      expect(row, findsWidgets, reason: typed);
      await tester.tap(row.first);
      await tester.pumpAndSettle();
      if (opens == AppTab.staff) {
        expect(find.byType(StaffManagementScreen), findsOneWidget);
      } else {
        expect(container.read(navTabProvider), opens, reason: typed);
      }
    }
  });

  testWidgets('More on a phone: every page, in the menu’s order', (
    tester,
  ) async {
    final container = await pump(tester, size: const Size(390, 844));
    await tester.tap(find.text('More').last);
    await tester.pumpAndSettle();
    final bar = container.read(mobileBarProvider);
    for (final e in container.read(menuEntriesProvider)) {
      if (bar.any((b) => b.page == e.page)) continue;
      expect(key('more-${e.lead.name}'), findsOneWidget, reason: e.label);
    }
    final tables = tester.getRect(key('more-tables'));
    expect(tables.height, greaterThanOrEqualTo(48));
    expect(
      tester.getTopLeft(key('more-tables')).dy,
      lessThan(tester.getTopLeft(key('more-settings')).dy),
    );
    expect(key('more-account'), findsOneWidget);
    expect(key('more-edit-bar'), findsOneWidget);
    await tap(tester, 'more-tables');
    expect(container.read(navTabProvider), AppTab.tables);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'More on a phone: starred ones first and once, with big letters',
    (tester) async {
      final container = await pump(tester, size: const Size(320, 568), text: 2);
      final stars = container.read(favouritesProvider.notifier);
      await stars.toggle(FavouriteKind.page, AppTab.tables.name);
      await stars.toggle(FavouriteKind.page, starredTableRef(2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      expect(key('more-star-page-tables'), findsOneWidget);
      expect(key('more-star-table-2'), findsOneWidget);
      expect(key('more-tables'), findsNothing);
      await tap(tester, 'more-account');
      expect(key('account-sheet'), findsOneWidget);
      await tap(tester, 'sign-out');
      expect(tester.takeException(), isNull);
    },
  );

  // UI_REVIEW_CAPTURE=1: what comes up from a phone's bottom bar.
  for (final (mode, text, brightness, star) in [
    ('phone', 1.0, Brightness.light, false),
    ('phone-starred', 1.0, Brightness.light, true),
    ('phone-dark', 1.0, Brightness.dark, true),
    ('phone-large', 1.5, Brightness.light, false),
  ]) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-sheet-$name.png'),
      );
      SharedPreferences.setMockInitialValues({
        'themeMode':
            (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
                .index,
      });
      TouchScreen.enabled = true;
      addTearDown(() => TouchScreen.enabled = false);
      final container = await pump(
        tester,
        size: const Size(390, 844),
        text: text,
      );
      if (star) {
        final stars = container.read(favouritesProvider.notifier);
        await stars.toggle(FavouriteKind.page, AppTab.tables.name);
        await stars.toggle(FavouriteKind.page, starredTableRef(2));
      }
      container.read(appActionsProvider).selectTab(AppTab.students);
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await shot('more');
      await tap(tester, 'more-account');
      await shot('account');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Tasks').last);
      await tester.pumpAndSettle();
      await shot('held');
      await tap(tester, 'bar-action-edit');
      await shot('edit');
      // One on its way into the full bar.
      final drag = await tester.startGesture(
        tester.getCenter(key('nav-move-students')),
      );
      await drag.moveTo(
        tester.getCenter(key('nav-move-dailyReports')) + const Offset(0, 14),
      );
      await tester.pumpAndSettle();
      await shot('drag');
      await drag.up();
      await tester.pumpAndSettle();
      await tap(tester, 'nav-remove-inbox');
      await shot('room');
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> searchFor(WidgetTester tester, String text) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.enterText(key('quick-search-field'), text);
    await tester.pumpAndSettle();
  }

  Finder found(String text) =>
      find.descendant(of: key('quick-search'), matching: find.text(text));

  SectionTab openTab(WidgetTester tester) =>
      tester.widget<UnderlineTabs<SectionTab>>(key('section-tabs')).selected;

  testWidgets('search opens My week and Team, whichever was open last', (
    tester,
  ) async {
    // (Someone who only reviews has Team too.)
    final container = await pump(tester, scope: ReportScope.own);
    for (final (name, tab) in const [
      ('Team', SectionTab.team),
      ('My week', SectionTab.mine),
    ]) {
      container.read(navTabProvider.notifier).set(AppTab.start);
      await tester.pumpAndSettle();
      // (In lower case: the box itself isn't what's found.)
      await searchFor(tester, name.toLowerCase());
      await tester.tap(found(name).first);
      await tester.pumpAndSettle();
      expect(openTab(tester), tab, reason: name);
    }
  });

  testWidgets('a page of one part is found once', (tester) async {
    await pump(tester, user: _user(UserRole.team, pages: {'home'}));
    await searchFor(tester, 'overview');
    expect(found('In Overview'), findsNothing);
  });

  testWidgets('Staff opens over a search left in Settings', (tester) async {
    final container = await pump(tester);
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await tester.pumpAndSettle();
    await tester.enterText(key('settings-search'), 'backup');
    await tester.pumpAndSettle();
    expect(key('settings-results'), findsOneWidget);
    container.read(navTabProvider.notifier).set(AppTab.start);
    await tester.pumpAndSettle();
    container.read(navTabProvider.notifier).set(AppTab.staff);
    await tester.pumpAndSettle();
    expect(find.byType(StaffManagementScreen), findsOneWidget);
  });

  testWidgets('Staff is in Settings, and its old links open it there', (
    tester,
  ) async {
    final container = await pump(tester);
    container.read(navTabProvider.notifier).set(AppTab.staff);
    await tester.pumpAndSettle();
    expect(container.read(navTabProvider), AppTab.settings);
    expect(find.byType(StaffManagementScreen), findsOneWidget);
  });

  group('“The menu is shorter”', () {
    test('only for a device that had the app before', () {
      ProviderContainer fresh() {
        final c = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(c.dispose);
        return c;
      }

      for (final (before, shown) in const [
        (null, false),
        (menuMovedIn, false),
        ('3.33.0', true),
      ]) {
        final c = fresh();
        c.read(menuMovedProvider.notifier).updatedFrom(before);
        expect(c.read(menuMovedProvider), shown, reason: '$before');
        // Until it's closed, also after a restart.
        expect(fresh().read(menuMovedProvider), shown);
        c.read(menuMovedProvider.notifier).close();
        expect(fresh().read(menuMovedProvider), isFalse);
      }
    });

    testWidgets('says where each page is, and goes away for good', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(menuMovedProvider.notifier).updatedFrom('3.33.0');
      await tester.pumpAndSettle();
      expect(key('menu-moved'), findsOneWidget);
      await tap(tester, 'menu-moved-history');
      expect(container.read(navTabProvider), AppTab.history);
      container.read(navTabProvider.notifier).set(AppTab.start);
      await tester.pumpAndSettle();
      await tap(tester, 'menu-moved-close');
      expect(key('menu-moved'), findsNothing);
    });
  });

  testWidgets('only an admin is asked for a backup', (tester) async {
    await pump(tester);
    await tester.pumpAndSettle();
    expect(key('backup-notice'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, user: _user(UserRole.team), scope: ReportScope.own);
    await tester.pumpAndSettle();
    expect(key('backup-notice'), findsNothing);
  });

  // UI_REVIEW_CAPTURE=1: pictures of the menu and of every tab.
  for (final (mode, size, text, ratio, dark) in [
    ('desktop', const Size(1440, 900), 1.0, 1.0, false),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, true),
    ('tablet-dark', const Size(720, 1152), 1.15, 1.0, true),
    ('phone', const Size(375, 812), 1.0, 1.0, false),
    ('phone-dark', const Size(390, 844), 1.0, 1.0, true),
    ('hi-res', const Size(3000, 2000), 1.0, 2.0, false),
  ]) {
    testWidgets('pictures at $mode', skip: !reviewCapture, (tester) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      SharedPreferences.setMockInitialValues({
        'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
      });
      final container = await pump(
        tester,
        size: size,
        text: text,
        ratio: ratio,
      );
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-menu-$name.png'),
      );
      container.read(menuMovedProvider.notifier).updatedFrom('3.33.0');
      final stars = container.read(favouritesProvider.notifier);
      await stars.toggle(FavouriteKind.page, starredTableRef(2));
      await stars.toggle(FavouriteKind.page, AppTab.todo.name);
      await tester.pumpAndSettle();
      await shot('start');
      for (final view in [
        AppTab.dailyReports,
        AppTab.todo,
        AppTab.week,
        AppTab.history,
        AppTab.home,
        AppTab.reports,
        AppTab.aiSummary,
        AppTab.staff,
      ]) {
        container.read(navTabProvider.notifier).set(view);
        await tester.pumpAndSettle();
        await shot(view.name);
      }
      if (find.text('More').evaluate().isNotEmpty) {
        await tester.tap(find.text('More').last);
        await tester.pumpAndSettle();
        await shot('more');
      } else if (size.width > 1000) {
        await tap(tester, 'sidebar-collapse');
        await shot('rail');
        final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await g.addPointer(location: const Offset(900, 500));
        await g.moveTo(const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        await shot('peek');
        await g.removePointer();
        await tester.pumpAndSettle(const Duration(milliseconds: 300));
        container.read(foldedGroupsProvider.notifier).toggle(MenuGroup.clients);
        await tester.pumpAndSettle();
        await shot('rail-folded');
        await tap(tester, 'sidebar-expand');
        // A small laptop.
        tester.view.physicalSize = Size(1366 * ratio, 680 * ratio);
        await tester.pumpAndSettle();
        await shot('short');
      } else {
        await tap(tester, 'sidebar-expand');
        await shot('open');
      }
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  // The same app as someone on the staff sees it, not an admin.
  for (final (mode, size, dark) in [
    ('desktop', const Size(1440, 900), false),
    ('phone', const Size(375, 812), false),
    ('tablet-portrait-dark', const Size(720, 1152), true),
  ]) {
    testWidgets('pictures for the staff at $mode', skip: !reviewCapture, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      SharedPreferences.setMockInitialValues({
        'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
      });
      final container = await pump(
        tester,
        user: _user(UserRole.team),
        scope: ReportScope.own,
        size: size,
        text: size.width > 700 && size.width < 1000 ? 1.15 : 1,
      );
      await tester.pumpAndSettle();
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-staff-$name.png'),
      );
      await shot('start');
      for (final view in container.read(availableAppTabsProvider)) {
        if (view == AppTab.start) continue;
        container.read(navTabProvider.notifier).set(view);
        await tester.pumpAndSettle();
        await shot(view.name);
      }
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
