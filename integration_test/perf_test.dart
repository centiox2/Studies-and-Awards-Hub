// The real app (profile build) timed with a big office's worth of pretend
// data: opening each page, coming back to it, scrolling, typing in search
// and opening a task. Run on GitHub (.github/workflows/perf.yml):
//   flutter drive --profile -d windows \
//     --driver test_driver/perf_driver.dart \
//     --target integration_test/perf_test.dart
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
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
    // Each widget's build shows on the timeline, so the slow ones can be
    // named (profile builds only).
    debugProfileBuildsEnabled = true;
    debugProfileLayoutsEnabled = true;
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));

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
            navTabProvider.overrideWith(() => InitialTab(AppTab.home)),
            accountsEnabledProvider.overrideWithValue(true),
            reportViewProvider.overrideWithValue(bigReportsStart()),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService((name, [p]) async {
                if (name == 'report_comments' || name == 'report_history') {
                  return <Object?>[];
                }
                return sampleReportCalls(name, p);
              }),
            ),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await settle();
    }, reportKey: 'start');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    for (final round in ['open', 'back']) {
      for (final tab in AppTab.values) {
        await binding.traceAction(() async {
          nav.set(tab);
          await settle();
        }, reportKey: '$round-${tab.name}');
      }
    }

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
    db.close();
  });
}
