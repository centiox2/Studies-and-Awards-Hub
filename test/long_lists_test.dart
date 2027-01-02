// Long lists make only what is near the screen, and everything in them can
// still be reached: a to-do list of 300, and a task column of hundreds.
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/todo/todo_row.dart';
import 'package:client_tracker/screens/todo/todo_screen.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'perf/perf_data.dart';
import 'test_helpers.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> wheel(WidgetTester tester, double by) async {
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      mouse.hover(tester.view.physicalSize.center(Offset.zero)),
    );
    await tester.sendEventToBinding(mouse.scroll(Offset(0, by)));
    await tester.pump();
    await tester.pump();
  }

  for (final size in const [Size(1400, 900), Size(390, 800)]) {
    testWidgets('300 to-dos at ${size.width}: only those near the screen are '
        'made, and the last can be scrolled to', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      const page = TodoScreen();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: Scaffold(body: page)),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byWidget(page)),
      );
      container.read(todoListProvider.notifier).addLines([
        for (var i = 0; i < 300; i++) 'Call client number $i',
      ]);
      await tester.pumpAndSettle();
      expect(find.byType(TodoRow).evaluate().length, inInclusiveRange(5, 60));
      expect(find.text('Call client number 299'), findsNothing);
      for (var i = 0; i < 40; i++) {
        await wheel(tester, 1000);
      }
      expect(find.text('Call client number 299'), findsOneWidget);
      expect(find.byType(TodoRow).evaluate().length, lessThan(60));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long task column grows as it is scrolled, to the very end', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(PerfPerson.new),
          reportViewProvider.overrideWithValue(bigReportsStart(tasks: 450)),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(sampleReportCalls),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    int cards() => find
        .byWidgetPredicate(
          (w) => switch (w.key) {
            ValueKey<String>(:final value) => value.startsWith('board-card-'),
            _ => false,
          },
        )
        .evaluate()
        .length;
    final more = find.byKey(const ValueKey('board-more-toDo'));
    final few = cards();
    final left = int.parse(
      RegExp(r'\d+').firstMatch(
        tester
            .widget<Text>(
              find.descendant(of: more, matching: find.byType(Text)),
            )
            .data!,
      )![0]!,
    );
    expect(left, greaterThan(200));
    await tester.ensureVisible(more);
    await tester.pump();
    await tester.tap(more);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(more, findsNothing);
    // More than before, but not all at once.
    expect(cards(), greaterThan(few));
    expect(cards(), lessThan(few + 120));
    for (var i = 0; i < 120 && cards() < few + left; i++) {
      await wheel(tester, 1200);
    }
    expect(cards(), few + left);
    await tester.pumpWidget(const SizedBox());
  });

  test('a payment from the database has its time, read when asked for', () {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final revenue = RevenueRepository(db);
    final at = DateTime(2026, 12, 5, 14, 3, 22, 123, 456);
    final id = revenue.add(DateTime(2026, 12, 5), 5000, note: 'A', at: at);
    expect(revenue.entry(id)!.createdAt, at);
    expect(revenue.entriesFor(DateTime(2026, 12, 5)).single.createdAt, at);
  });
}
