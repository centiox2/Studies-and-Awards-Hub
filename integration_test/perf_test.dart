// The real app (profile build) timed with a big office's worth of pretend
// data: opening each page, coming back to it, scrolling, typing in search
// and opening a task. Run on GitHub (.github/workflows/perf.yml):
//   flutter drive --profile -d windows \
//     --driver test_driver/perf_driver.dart \
//     --target integration_test/perf_test.dart
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/app_fixtures.dart';
import '../test/perf/perf_data.dart';
import '../test/test_helpers.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('timing', (tester) async {
    // (Without this what is typed goes nowhere in a real window.)
    tester.testTextInput.register();
    // Each widget's build shows on the timeline, so the slow ones can be
    // named (profile builds only).
    debugProfileBuildsEnabled = true;
    debugProfileLayoutsEnabled = true;
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    // As main() does on Windows.
    GraphicsCache.enabled = true;
    GraphicsCache.inUse();

    // What the app takes of the computer's memory, in MB, after each step.
    final memory = <String, int>{};
    void weigh(String step) => memory[step] = ProcessInfo.currentRss >> 20;

    Future<void> settle() async {
      // Real frames: let animations and loading finish.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    await binding.traceAction(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
            navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
            accountsEnabledProvider.overrideWithValue(true),
            currentUserProvider.overrideWith(PerfPerson.new),
            inboxServiceProvider.overrideWithValue(perfInbox),
            gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
            reportViewProvider.overrideWithValue(bigReportsStart()),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService((name, [p]) async {
                return sampleReportCalls(name, p);
              }),
            ),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await settle();
    }, reportKey: 'start');
    weigh('start');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    // (A page the person hasn't shows another: the wrong one would be timed.)
    final pages = container.read(availableAppTabsProvider);
    expect(pages, containsAll([AppTab.tables, AppTab.inbox]));
    for (final round in ['open', 'back']) {
      for (final tab in pages) {
        await binding.traceAction(() async {
          nav.set(tab);
          await settle();
        }, reportKey: '$round-${tab.name}');
        weigh('$round-${tab.name}');
      }
    }

    // Applications once the students are known: whose visa was granted.
    nav.set(AppTab.applications);
    await settle();
    await binding.traceAction(() async {
      container.read(studentsCacheProvider.notifier).put(manyStudents());
      await settle();
    }, reportKey: 'applications-students');
    container.read(studentsCacheProvider.notifier).put(null);

    for (final tab in [
      AppTab.dailyReports,
      AppTab.applications,
      AppTab.revenue,
      AppTab.week,
      AppTab.reports,
      AppTab.history,
    ]) {
      nav.set(tab);
      await settle();
      final scrollers = find.byType(Scrollable).hitTestable();
      if (scrollers.evaluate().isEmpty) continue;
      await binding.traceAction(() async {
        for (var i = 0; i < 12; i++) {
          await tester.drag(scrollers.first, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await settle();
      }, reportKey: 'scroll-${tab.name}');
      weigh('scroll-${tab.name}');
    }

    nav.set(AppTab.dailyReports);
    await settle();
    final card = find.byKey(const ValueKey('board-card-1'));
    if (card.evaluate().isNotEmpty) {
      await binding.traceAction(() async {
        await tester.tap(card, warnIfMissed: false);
        await settle();
      }, reportKey: 'open-task');
      final comment = find.byKey(const ValueKey('comment-field'));
      if (comment.evaluate().isNotEmpty) {
        await binding.traceAction(() async {
          await tester.tap(comment.first, warnIfMissed: false);
          await tester.pump();
          for (final t in ['T', 'Th', 'Tha', 'Than', 'Thank', 'Thanks']) {
            await tester.enterText(comment.first, t);
            await tester.pump(const Duration(milliseconds: 60));
          }
          await settle();
        }, reportKey: 'type-comment');
      }
    }

    // A big table by itself: opening it, scrolling both ways, picking
    // cells, searching, and looking for changes when there are none.
    // Timed by its frames alone: there are too many builds for a timeline.
    debugProfileBuildsEnabled = false;
    debugProfileLayoutsEnabled = false;
    await tester.pumpWidget(const SizedBox());
    final tables = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        adminSessionProvider.overrideWith(SignedInSession.new),
        currentUserProvider.overrideWith(_Somebody.new),
        gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
      ],
    );
    tables
        .read(uiPrefProvider)
        .set(
          'tables.view.1.user.1',
          '{"config":{"summary":{"14":"sum","13":"latest","11":"filled"}}}',
        );
    await binding.watchPerformance(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: tables,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(body: TablesScreen()),
          ),
        ),
      );
      await settle();
    }, reportKey: 'table-open');
    weigh('table-open');
    final rows = find.byKey(const ValueKey('grid-rows'));
    expect(rows, findsOneWidget);
    Future<void> drag(Offset by, int times) async {
      for (var i = 0; i < times; i++) {
        final g = await tester.startGesture(
          tester.getCenter(find.byType(TablesScreen)),
        );
        for (var n = 0; n < 6; n++) {
          await g.moveBy(by / 6);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
      }
    }

    await binding.watchPerformance(
      () => drag(const Offset(0, -500), 15),
      reportKey: 'table-scroll-down',
    );
    await settle();
    await binding.watchPerformance(() async {
      await drag(const Offset(-500, 0), 8);
      await drag(const Offset(500, 0), 10);
    }, reportKey: 'table-scroll-across');
    await settle();
    // Each a cell not picked just before (that would open it).
    await binding.watchPerformance(() async {
      final middle = tester.getCenter(find.byType(TablesScreen));
      for (var i = 0; i < 30; i++) {
        await tester.tapAt(middle + Offset(i % 3 * 200 - 200, i % 7 * 36));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }, reportKey: 'table-pick');
    await binding.watchPerformance(() async {
      for (var i = 0; i < 6; i++) {
        await tables.read(gridDataProvider(1).notifier).refresh();
        await tables.read(gridTablesProvider.notifier).refresh();
        await tester.pump(const Duration(milliseconds: 16));
      }
    }, reportKey: 'table-nothing-new');
    await tester.tap(find.byKey(const ValueKey('grid-search-open')));
    await settle();
    await binding.watchPerformance(() async {
      const typed = 'transcripts';
      for (var i = 1; i <= typed.length; i++) {
        await tester.enterText(
          find.byKey(const ValueKey('grid-search')),
          typed.substring(0, i),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
    }, reportKey: 'table-search');
    await settle();
    weigh('table-search');
    memory['most at any time'] = ProcessInfo.maxRss >> 20;
    (binding.reportData ??= {})['memory'] = memory;
    await tester.pumpWidget(const SizedBox());
    tables.dispose();
    db.close();
  });
}

class _Somebody extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'somebody',
    fullName: 'Somebody',
    role: UserRole.admin,
  );
}
