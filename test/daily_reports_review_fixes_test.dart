import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/daily_report.dart';
import 'package:client_tracker/models/task_rights.dart';
import 'package:client_tracker/screens/daily_reports/task_board.dart';
import 'package:client_tracker/screens/daily_reports/week_view.dart';
import 'package:flutter/material.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoBadge extends ReportBadgeNotifier {
  @override
  ReportBadge? build() => null;
}

/// Fixes from the daily reports code review.
void main() {
  test('Kenya’s date and clock, whatever the device’s zone', () {
    // 22:30 UTC is already 01:30 the next day in Nairobi.
    final late = DateTime.utc(2026, 12, 15, 22, 30);
    expect(nairobiToday(late), DateTime(2026, 12, 16));
    expect(nairobiNow(late).hour, 1);
    expect(nairobiNow(late).minute, 30);
    expect(
      nairobiToday(DateTime.utc(2026, 12, 15, 20, 59)),
      DateTime(2026, 12, 15),
    );
  });

  test('open work counts Waiting too', () {
    final summary = ReportSummary.fromJson({
      'from': '2026-12-07',
      'to': '2026-12-11',
      'today': '2026-12-09',
      'working_days': 5,
      'status': {
        'to_do': 1,
        'in_progress': 2,
        'blocked': 1,
        'waiting': 3,
        'done': 4,
      },
      'review': const <String, Object?>{},
    });
    expect(summary.open, 7);
  });

  test('dragged back from In review only while Take back allows it', () {
    final sent = DateTime(2026, 12, 9, 10);
    ActivityReport task({DateTime? seen}) => ActivityReport(
      id: 5,
      userId: 1,
      description: 'Visa file',
      status: ReportStatus.done,
      review: ReviewState.submitted,
      submittedAt: sent,
      reviewSeenAt: seen,
    );
    final soon = sent.add(const Duration(minutes: 30));
    expect(canMoveOnBoard(task(), BoardColumn.toDo, now: soon), isTrue);
    expect(
      canMoveOnBoard(
        task(),
        BoardColumn.toDo,
        now: sent.add(TaskRights.takeBackWindow + const Duration(minutes: 1)),
      ),
      isFalse,
      reason: 'too late',
    );
    expect(
      canMoveOnBoard(task(seen: soon), BoardColumn.toDo, now: soon),
      isFalse,
      reason: 'the reviewer opened it',
    );
  });

  testWidgets('My week: open work due earlier this week is marked overdue', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final thursday = DateTime(2026, 12, 10);
    final meta = ReportsMeta(
      today: thursday,
      myId: 1,
      myName: 'Amina Wanjiku',
      myDepartmentId: 1,
      scope: ReportScope.all,
      canAssign: true,
      departments: const [],
      people: const [],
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
                ActivityReport(
                  id: 1,
                  userId: 1,
                  departmentId: 1,
                  description: 'Due Tuesday',
                  dueDate: DateTime(2026, 12, 8),
                ),
                ActivityReport(
                  id: 2,
                  userId: 1,
                  departmentId: 1,
                  description: 'Due Friday',
                  dueDate: DateTime(2026, 12, 11),
                ),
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
    Finder overdueIn(int id) => find.descendant(
      of: find.byKey(ValueKey('week-card-$id')),
      matching: find.textContaining('Overdue'),
    );
    expect(overdueIn(1), findsOneWidget);
    expect(overdueIn(2), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
