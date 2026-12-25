// Times page switches, data refreshes and scrolling with a year of data.
// Not part of the test suite: run it by hand to compare before and after
// a change.
//
//   flutter test tool/perf_test.dart
//
// Times are wall-clock milliseconds in a debug test run, so they are much
// slower than a release build; compare them with each other, not with 16 ms.
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' as w;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/test_helpers.dart';

const _staffCount = 14;
const _weeks = 52;
const _applications = 1500;
const _payments = 3000;

void seedYear(AppDatabase db) {
  final staff = StaffRepository(db);
  for (var i = 0; i < _staffCount; i++) {
    staff.add('Staff member ${i + 1}');
  }
  final people = staff.getAll();
  final weeks = WeekRepository(db);
  final counts = ClientCountRepository(db);
  final today = DateUtils.dateOnly(DateTime.now());
  db.transaction(() {
    for (var w = _weeks - 1; w >= 0; w--) {
      final week = weeks.createWeekFor(today.subtract(Duration(days: 7 * w)));
      for (final day in weeks.getDays(week.id)) {
        if (day.date.isAfter(today)) continue;
        for (final (i, person) in people.indexed) {
          counts.saveCount(
            dayId: day.id,
            staffId: person.id,
            newClients: (i + day.date.day) % 5,
            existingClients: (i * 3 + day.date.day) % 7,
            log: false,
          );
        }
      }
    }
    const statuses = [
      'Statement building',
      'Application submitted',
      'Offer letter received',
      'COE issued',
      'Visa lodged',
    ];
    final now = DateTime.now().toIso8601String();
    for (var i = 0; i < _applications; i++) {
      final d = today.subtract(Duration(days: i % 360));
      db.raw.execute(
        'INSERT INTO applications (app_key, student, rto, country, doc_date, '
        'status, assignee, todo, follow_up, position, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          'k$i',
          'Student number $i',
          'RTO ${i % 23}',
          i.isEven ? 'Australia' : 'Canada',
          d.toIso8601String().substring(0, 10),
          statuses[i % statuses.length],
          'Staff member ${i % _staffCount + 1}',
          'Follow up on documents for student $i',
          'Called on ${d.toIso8601String().substring(0, 10)}',
          i,
          now,
        ],
      );
    }
    for (var i = 0; i < _payments; i++) {
      final d = today.subtract(Duration(days: i % 365));
      db.raw.execute(
        'INSERT INTO revenue_entries (id, date, amount_cents, note, '
        'created_at, updated_at, purpose) '
        'VALUES (new_id(), ?, ?, ?, ?, ?, ?);',
        [
          d.toIso8601String().substring(0, 10),
          (i % 40 + 1) * 250000,
          'M-Pesa · Client $i · UK${i}ABCDEFG',
          d.toIso8601String(),
          now,
          i.isEven ? 'Application fee' : 'Visa fee',
        ],
      );
    }
  });
}

/// Wall time of each frame until nothing is left to draw (at most [max]).
Future<List<int>> frames(WidgetTester tester, {int max = 60}) async {
  final times = <int>[];
  for (var i = 0; i < max; i++) {
    final watch = Stopwatch()..start();
    await tester.pump(const Duration(milliseconds: 16));
    times.add(watch.elapsedMilliseconds);
    if (!tester.binding.hasScheduledFrame) break;
  }
  return times;
}

String describe(List<int> t) {
  if (t.isEmpty) return '-';
  final sorted = [...t]..sort();
  final total = t.fold(0, (a, b) => a + b);
  return 'first ${t.first} ms, worst ${sorted.last} ms, '
      '${t.length} frames, total $total ms';
}

void main() {
  testWidgets('performance with a year of data', (tester) async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final seedWatch = Stopwatch()..start();
    seedYear(db);
    debugPrint('seeded in ${seedWatch.elapsedMilliseconds} ms');

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final start = Stopwatch()..start();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          accountsEnabledProvider.overrideWithValue(false),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    debugPrint(
      'startup: ${describe([start.elapsedMilliseconds, ...await frames(tester)])}',
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    const tabs = [
      AppTab.week,
      AppTab.revenue,
      AppTab.applications,
      AppTab.history,
      AppTab.staff,
      AppTab.reports,
      AppTab.todo,
      AppTab.settings,
      AppTab.start,
      AppTab.home,
    ];
    final results = <String, String>{};
    // --dart-define=PERF_PROFILE=true: the widgets that take the time on
    // each first visit (inclusive times, in microseconds).
    const profile = bool.fromEnvironment('PERF_PROFILE');
    if (profile) {
      for (final tab in tabs) {
        nav.set(tab);
        w.debugProfileBuildsEnabled = true;
        debugProfileLayoutsEnabled = true;
        FlutterTimeline.debugCollectionEnabled = true;
        FlutterTimeline.debugReset();
        await tester.pump(const Duration(milliseconds: 16));
        final timings = FlutterTimeline.debugCollect();
        FlutterTimeline.debugCollectionEnabled = false;
        w.debugProfileBuildsEnabled = false;
        debugProfileLayoutsEnabled = false;
        final top = [...timings.aggregatedBlocks]
          ..sort((a, b) => b.duration.compareTo(a.duration));
        debugPrint('== ${tab.name}');
        for (final b in top) {
          debugPrint(
            '  ${b.name.padRight(40)} ${b.duration.toStringAsFixed(0)} x${b.count}',
          );
        }
        await frames(tester);
      }
      return;
    }
    for (final pass in ['first visit', 'revisit']) {
      for (final tab in tabs) {
        nav.set(tab);
        results['$pass ${tab.name}'] = describe(await frames(tester));
      }
    }
    // Back and forth between two kept pages.
    for (var i = 0; i < 2; i++) {
      for (final tab in [
        AppTab.applications,
        AppTab.history,
        AppTab.week,
        AppTab.todo,
        AppTab.revenue,
        AppTab.todo,
      ]) {
        nav.set(tab);
        results['kept ${tab.name} #$i${tab == AppTab.todo ? ' (${results.length})' : ''}'] =
            describe(await frames(tester));
      }
    }
    // A save anywhere bumps the data version: every kept page refreshes.
    for (final tab in [AppTab.history, AppTab.revenue, AppTab.week]) {
      nav.set(tab);
      await frames(tester);
      container.read(dataVersionProvider.notifier).bump();
      results['data change on ${tab.name}'] = describe(await frames(tester));
    }
    // Scrolling: a fling down the page.
    for (final tab in [
      AppTab.history,
      AppTab.applications,
      AppTab.revenue,
      AppTab.reports,
      AppTab.week,
    ]) {
      nav.set(tab);
      await frames(tester);
      final scrollable = find.byType(Scrollable).hitTestable();
      if (scrollable.evaluate().isEmpty) continue;
      await tester.fling(scrollable.first, const Offset(0, -1500), 3000);
      results['scroll ${tab.name}'] = describe(await frames(tester, max: 120));
    }
    for (final MapEntry(:key, :value) in results.entries) {
      debugPrint('${key.padRight(28)} $value');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
