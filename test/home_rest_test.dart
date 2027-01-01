// Home is open all day on small computers: once everything is on it, and
// nobody touches it, nothing may keep drawing. (The clocks move on by one
// place every few seconds; that's all.)
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'perf/perf_data.dart';
import 'test_helpers.dart';

void main() {
  testWidgets('Home left alone draws next to nothing, also after every page '
      'was open', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1500, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedBigOffice(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(bigReportsStart()),
          gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(
              (name, [p]) async => sampleReportCalls(name, p),
            ),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    Future<void> wait(int tenths) async {
      for (var i = 0; i < tenths; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// In how many of ten seconds' tenths a frame was asked for, and by whom.
    Future<(int, String)> asked() async {
      var n = 0;
      var who = '';
      for (var i = 0; i < 100; i++) {
        if (tester.binding.hasScheduledFrame) {
          n++;
          if (tester.binding.transientCallbackCount > 0) {
            final told = <String>[];
            final print = FlutterError.onError;
            FlutterError.onError = (d) => told.add('$d');
            SchedulerBinding.instance.debugAssertNoTransientCallbacks('rest');
            FlutterError.onError = print;
            final lines = told
                .join('\n')
                .split('\n')
                .where((l) => l.contains('client_tracker'));
            if (lines.isNotEmpty) who = lines.take(6).join('\n');
          }
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      return (n, who);
    }

    await wait(40);
    final (first, by) = await asked();
    expect(first, lessThan(45), reason: 'just opened: $by');
    final nav = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    ).read(navTabProvider.notifier);
    for (final tab in AppTab.values) {
      nav.set(tab);
      await wait(8);
    }
    nav.set(AppTab.start);
    await wait(40);
    final (later, then) = await asked();
    debugPrint('Frames asked for: $first, then $later of 100. $by $then');
    expect(later, lessThan(45), reason: 'after every page: $then');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
