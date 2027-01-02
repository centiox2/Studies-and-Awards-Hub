import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/daily_reports/task_slip.dart';
import 'package:client_tracker/screens/daily_reports/week_view.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

import 'package:client_tracker/models/dates.dart';

/// The redesigned Daily reports: My week by day, New task's day tiles,
/// Team › People and Insights.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());
  DateTime add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

  /// The app on Daily reports with the sample data; every call is kept.
  Future<List<(String, Map<String, Object?>?)>> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    Map<String, Object> prefs = const {},
    bool week = true,
  }) async {
    final calls = <(String, Map<String, Object?>?)>[];
    SharedPreferences.setMockInitialValues(prefs);
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var next = 100;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          // These are about the week (My week opens on the board).
          if (week) myWeekLayoutProvider.overrideWith(_WeekFirst.new),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              calls.add((name, p));
              if (name == 'report_save') {
                final r = (p!['p_report']! as Map).cast<String, Object?>();
                return {
                  ...r,
                  'id': r['id'] ?? next++,
                  'user_id': 1,
                  'status': r['status'] ?? 'to_do',
                  'review': 'none',
                };
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return calls;
  }

  Map<String, Object?> lastSave(List<(String, Map<String, Object?>?)> calls) =>
      (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']! as Map)
          .cast<String, Object?>();

  testWidgets('My week: the days with today outlined, and the report bar', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('week-view')), findsOneWidget);
    final home = today.weekday >= DateTime.saturday ? add(today, 7) : today;
    final monday = mondayOf(home);
    for (var i = 0; i < 5; i++) {
      expect(
        find.byKey(ValueKey('week-col-${dateKey(add(monday, i))}')),
        findsOneWidget,
      );
    }
    expect(find.byKey(const ValueKey('week-col-none')), findsOneWidget);
    if (today.weekday <= DateTime.friday) {
      final col = find.byKey(ValueKey('week-col-${dateKey(today)}'));
      expect(
        find.descendant(of: col, matching: find.text('Today')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: col, matching: find.text('Report due 17:30')),
        findsOneWidget,
      );
      // Due today, in today's column.
      expect(
        find.descendant(
          of: col,
          matching: find.byKey(const ValueKey('week-card-1')),
        ),
        findsOneWidget,
      );
    }
    // Not scheduled: the returned task with no date.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('week-col-none')),
        matching: find.byKey(const ValueKey('week-card-5')),
      ),
      findsOneWidget,
    );
    // Today's report: what's done, what's in progress, what's stuck.
    final bar = find.byKey(const ValueKey('today-report'));
    expect(
      find.descendant(of: bar, matching: find.text('1 done')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.text('2 in progress')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.text('1 blocked')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('today-report-state')))
          .data,
      startsWith('Due 17:30'),
    );
    // Approved work shows only when asked for.
    expect(find.byKey(const ValueKey('week-card-6')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('My week: a card dragged to Not scheduled loses its date; '
      'given work stays put', (tester) async {
    final calls = await pump(tester);
    Draggable<ActivityReport>? dragOf(int id) => tester
        .widgetList<Draggable<ActivityReport>>(
          find.ancestor(
            of: find.byKey(ValueKey('week-card-$id')),
            matching: find.byType(Draggable<ActivityReport>),
          ),
        )
        .firstOrNull;
    // Given by Ellis: when it's due is his to change.
    expect(dragOf(4), isNull);
    expect(dragOf(1), isNotNull);

    final card = find.byKey(const ValueKey('week-card-1'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    final g = await tester.startGesture(tester.getCenter(card));
    await g.moveBy(const Offset(0, 30));
    await tester.pump();
    await g.moveBy(const Offset(0, 30));
    await tester.pump();
    await g.moveTo(
      tester.getCenter(find.byKey(const ValueKey('week-col-none'))),
    );
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    final saved = lastSave(calls);
    expect(saved['id'], 1);
    expect(saved['due_date'], isNull);
    expect(find.text('Not scheduled'), findsWidgets);
  });

  testWidgets('My week opens on the board; Week is a tap away', (tester) async {
    await pump(tester, week: false);
    expect(find.byKey(const ValueKey('task-board')), findsOneWidget);
    expect(find.byKey(const ValueKey('week-view')), findsNothing);
    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('week-view')), findsOneWidget);
  });

  testWidgets('New task: each day says how busy it is; Add to that day', (
    tester,
  ) async {
    final calls = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'New task'), findsOneWidget);
    if (today.weekday <= DateTime.friday) {
      final tile = find.byKey(ValueKey('due-${dateKey(today)}'));
      expect(
        find.descendant(of: tile, matching: find.text('Today')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text('1 task')),
        findsOneWidget,
      );
    }
    // Next week's Monday.
    await tester.tap(find.byKey(const ValueKey('due-next-week')));
    await tester.pump();
    final first = today.weekday >= DateTime.saturday ? 1 : 0;
    final target = add(mondayOf(today), 7 * (first + 1));
    await tester.tap(find.byKey(ValueKey('due-${dateKey(target)}')));
    await tester.pump();
    final words = DateFormat(
      target.difference(today).inDays > 13 ? 'EEE d MMM' : 'EEE d',
    ).format(target);
    expect(find.text('Add to $words'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Book the hall',
    );
    // Create another: it stays open for the next one.
    await tester.tap(find.byKey(const ValueKey('report-save-another')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['due_date'], dateKey(target));
    expect(lastSave(calls)['description'], 'Book the hall');
    expect(find.byKey(const ValueKey('added-list')), findsOneWidget);
    // The day stays chosen for the next one.
    expect(find.text('Add to $words'), findsOneWidget);
    // Close, once something was added.
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Team › People: who has reported today, and each person’s '
      'week', (tester) async {
    final calls = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('tab-Team')));
    await tester.pumpAndSettle();
    // Team opens on the tasks; People is a tap away.
    expect(find.byKey(const ValueKey('team-people')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('team-people-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('team-people')), findsOneWidget);
    expect(calls.where((c) => c.$1 == 'report_days'), isNotEmpty);
    expect(find.byKey(const ValueKey('people-row-10')), findsOneWidget);
    if (today.weekday <= DateTime.friday) {
      expect(find.byKey(const ValueKey('people-today')), findsOneWidget);
      expect(
        find.byKey(ValueKey('people-cell-10-${dateKey(today)}')),
        findsOneWidget,
      );
    }
    expect(find.text('Person'), findsOneWidget);
    expect(find.textContaining(' days'), findsWidgets);
    // Tasks: the team's board.
    await tester.tap(find.byKey(const ValueKey('team-tasks-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('team-board')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Insights: the month at a glance; a day shows who reported', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('tab-Insights')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('insights')), findsOneWidget);
    for (final k in [
      'insights-sent',
      'insights-on-time',
      'insights-approved',
      'insights-returned',
      'insights-missed',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget);
    }
    expect(find.text(DateFormat('MMMM y').format(today)), findsOneWidget);
    expect(find.byKey(const ValueKey('insights-departments')), findsOneWidget);
    // The last working day so far this month opens its list.
    var d = today;
    while (d.weekday > DateTime.friday) {
      d = add(d, -1);
    }
    if (d.month == today.month) {
      final day = find.byKey(ValueKey('insights-day-${dateKey(d)}'));
      await tester.ensureVisible(day);
      await tester.tap(day);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('insights-day-detail')), findsOneWidget);
    }
    // The week instead.
    await tester.tap(find.text('Week').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('–'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone: a strip of days, then the chosen day', (tester) async {
    await pump(tester, size: const Size(390, 844));
    expect(find.byKey(const ValueKey('phone-week')), findsOneWidget);
    if (today.weekday <= DateTime.friday) {
      expect(find.byKey(const ValueKey('week-card-1')), findsOneWidget);
      // Tomorrow, or another day: its own list.
      final other = today.weekday == DateTime.monday
          ? add(today, 1)
          : add(today, -1);
      await tester.tap(find.byKey(ValueKey('phone-day-${dateKey(other)}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('week-card-1')), findsNothing);
    }
    expect(find.byKey(const ValueKey('today-report')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone: each task is a slip of its own, apart from the next', (
    tester,
  ) async {
    await pump(tester, week: false, size: const Size(390, 844));
    final slips = find.byType(TaskSlip);
    expect(slips, findsAtLeastNWidgets(2));
    final rects = [
      for (final e in slips.evaluate())
        tester.getRect(find.byElementPredicate((x) => x == e)),
    ]..sort((a, b) => a.top.compareTo(b.top));
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].top - rects[i - 1].bottom, greaterThanOrEqualTo(12));
    }
    // Room for a finger on its tick and its menu.
    expect(
      tester
          .getSize(
            find
                .byWidgetPredicate(
                  (w) => switch (w.key) {
                    ValueKey<String>(:final value) => value.startsWith(
                      'submit-',
                    ),
                    _ => false,
                  },
                )
                .first,
          )
          .width,
      greaterThanOrEqualTo(40),
    );
    expect(tester.takeException(), isNull);
  });

  test('previous working day and Monday', () {
    expect(mondayOf(DateTime(2026, 12, 9)), DateTime(2026, 12, 7));
    expect(mondayOf(DateTime(2026, 12, 13)), DateTime(2026, 12, 7));
    expect(clockText(17 * 60 + 30), '17:30');
    expect(
      weekDayOf(
        ActivityReport(
          description: 'x',
          status: ReportStatus.done,
          review: ReviewState.submitted,
          date: DateTime(2026, 12, 8),
          dueDate: DateTime(2026, 12, 10),
        ),
      ),
      DateTime(2026, 12, 8),
    );
  });
}

class _WeekFirst extends MyWeekLayoutNotifier {
  @override
  MyWeekLayout build() => MyWeekLayout.week;
}
