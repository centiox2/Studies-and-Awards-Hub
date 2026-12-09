// Timing probe (PERF=1): how long each page takes to open and to react,
// with a big office's worth of data. Debug-mode times are slower than the
// real app, but the slow pages stand out the same.
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_fixtures.dart';
import '../test_helpers.dart';
import 'perf_data.dart';

final _on = Platform.environment['PERF'] == '1';

void main() {
  if (!_on) return;
  final results = <String>[];
  tearDownAll(() {
    final out = File('tool/perf.txt')..createSync(recursive: true);
    out.writeAsStringSync('${results.join('\n')}\n');
    // ignore: avoid_print
    print(results.join('\n'));
  });

  Future<int> timed(Future<void> Function() action) async {
    final sw = Stopwatch()..start();
    await action();
    return sw.elapsedMilliseconds;
  }

  for (final (mode, size) in [
    ('desktop', const Size(1440, 1000)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('perf $mode', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      seedBigOffice(db);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final start = await timed(() async {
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
        await tester.pumpAndSettle();
      });
      results.add('$mode start: ${start}ms');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ClientTrackerApp)),
      );
      final nav = container.read(navTabProvider.notifier);
      for (final round in ['first', 'again']) {
        for (final tab in AppTab.values) {
          final ms = await timed(() async {
            nav.set(tab);
            await tester.pumpAndSettle();
          });
          tester.takeException();
          results.add('$mode $round ${tab.name}: ${ms}ms');
        }
      }
      // Scrolling each long page to the end and back.
      for (final tab in [
        AppTab.dailyReports,
        AppTab.applications,
        AppTab.revenue,
        AppTab.week,
        AppTab.reports,
      ]) {
        nav.set(tab);
        await tester.pumpAndSettle();
        final scrollers = find.byType(Scrollable).hitTestable();
        if (scrollers.evaluate().isEmpty) continue;
        final ms = await timed(() async {
          for (var i = 0; i < 10; i++) {
            await tester.drag(scrollers.first, const Offset(0, -400));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();
        });
        tester.takeException();
        results.add('$mode scroll ${tab.name}: ${ms}ms (10 drags)');
      }
      // Daily reports: typing in its search.
      nav.set(AppTab.dailyReports);
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('reports-search'));
      if (open.evaluate().isNotEmpty) {
        await tester.tap(open.first);
        await tester.pumpAndSettle();
      }
      final field = find.byType(TextField).hitTestable();
      if (field.evaluate().isNotEmpty) {
        final ms = await timed(() async {
          for (final t in ['f', 'fo', 'fol', 'foll', 'follo', 'follow']) {
            await tester.enterText(field.first, t);
            await tester.pump();
          }
          await tester.pumpAndSettle();
        });
        results.add('$mode type 6 letters in Daily reports search: ${ms}ms');
      }
      // A task opening.
      nav.set(AppTab.dailyReports);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('board-card-1'));
      if (card.evaluate().isNotEmpty) {
        final ms = await timed(() async {
          await tester.ensureVisible(card);
          await tester.tap(card, warnIfMissed: false);
          await tester.pumpAndSettle();
        });
        results.add('$mode open a task: ${ms}ms');
      }
    });
  }
}
