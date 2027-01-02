import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/daily_report.dart';
import 'package:client_tracker/screens/daily_reports/week_view.dart';
import 'package:flutter/material.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/models/dates.dart';

class _NoBadge extends ReportBadgeNotifier {
  @override
  ReportBadge? build() => null;
}

/// At the weekend My week shows the next week: work due before it (overdue,
/// or due this weekend) is on its Monday, not lost.
void main() {
  Future<void> pump(WidgetTester tester, DateTime today) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final meta = ReportsMeta(
      today: today,
      myId: 1,
      myName: 'Amina Wanjiku',
      myDepartmentId: 1,
      scope: ReportScope.all,
      canAssign: true,
      departments: const [],
      people: const [],
    );
    ActivityReport task(int id, DateTime due) => ActivityReport(
      id: id,
      userId: 1,
      departmentId: 1,
      description: 'Task $id',
      dueDate: due,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [reportBadgeProvider.overrideWith(_NoBadge.new)],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: WeekView(
              meta: meta,
              tasks: [
                task(1, today), // due today
                task(2, DateTime(today.year, today.month, today.day - 3)),
                task(3, DateTime(today.year, today.month, today.day + 3)),
              ],
              sent: const [],
              onOpen: (_) {},
              onAdd: (_) {},
              onMove: (_, _) {},
              canMove: (_) => true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inColumn(DateTime day, int id) => find.descendant(
    of: find.byKey(ValueKey('week-col-${dateKey(day)}')),
    matching: find.byKey(ValueKey('week-card-$id')),
  );

  testWidgets('on a Saturday: today’s and overdue work sit on Monday', (
    tester,
  ) async {
    final saturday = DateTime(2026, 12, 12);
    final monday = DateTime(2026, 12, 14);
    await pump(tester, saturday);
    expect(inColumn(monday, 1), findsOneWidget, reason: 'due today');
    expect(inColumn(monday, 2), findsOneWidget, reason: 'overdue');
    // Task 3 is due Tuesday 15th: on its own day.
    expect(inColumn(DateTime(2026, 12, 15), 3), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a Wednesday: overdue work sits on today', (tester) async {
    final wednesday = DateTime(2026, 12, 9);
    await pump(tester, wednesday);
    expect(inColumn(wednesday, 1), findsOneWidget);
    expect(inColumn(wednesday, 2), findsOneWidget, reason: 'overdue');
    expect(inColumn(DateTime(2026, 12, 12), 3), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
