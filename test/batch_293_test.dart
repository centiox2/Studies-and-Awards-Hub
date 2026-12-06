import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/todo/todo_client.dart';
import 'package:client_tracker/screens/weekly_tracker/weekly_tracker_screen.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/numeric_field.dart';

import 'test_helpers.dart';

/// 2.9.3: To-do (details beside the list, reminders at a time, linked
/// students) and the Weekly tracker (who entered a number, today's empty
/// cells, typing rebuilds one row).
void main() {
  group('reminders at a time', () {
    final now = DateTime(2026, 11, 16, 15, 0, 30);
    TodoItem item(int id, String due, {bool done = false, bool team = false}) =>
        TodoItem.fromJson({
          'id': id,
          'title': 'Item $id',
          'done': done,
          if (team) 'team': true,
          'extra': {'due': due},
        });

    test('only what has a time that has come, once', () {
      final items = [
        item(1, '2026-11-16T15:00'),
        item(2, '2026-11-16T15:30'), // not yet
        item(3, '2026-11-16'), // a day, no time
        item(4, '2026-11-16T14:00', done: true),
        item(5, '2026-11-16T14:00', team: true),
        item(6, '2026-11-16T08:00'), // long gone: the app was closed
        item(7, '2026-11-16T14:30'),
      ];
      final due = dueReminders(items, {}, now: now);
      expect(due.map((t) => t.id), [7, 1]);
      expect(
        dueReminders(items, {
          dueReminderId(due.first),
        }, now: now).map((t) => t.id),
        [1],
      );
    });

    test('a new time reminds again', () {
      final t = item(1, '2026-11-16T15:00');
      final moved = t.copyWith(due: DateTime(2026, 11, 16, 14, 45));
      expect(dueReminders([moved], {dueReminderId(t)}, now: now), hasLength(1));
    });
  });

  test('a to-do knows the student it is about', () {
    final t = TodoItem.fromJson({
      'id': 1,
      'title': 'Follow up Wanjiru',
      'extra': {
        'client': {'key': studentClientKey('rec42'), 'name': 'Wanjiru'},
      },
    });
    expect(studentIdOf(t), 'rec42');
    final app = TodoItem.fromJson({
      'id': 2,
      'title': 'Chase COE',
      'extra': {
        'client': {'key': 'Wanjiru', 'name': 'Wanjiru'},
      },
    });
    expect(studentIdOf(app), isNull);
  });

  group('Weekly tracker', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<ProviderContainer> pumpTracker(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      container.read(appActionsProvider).selectTab(AppTab.week);
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('typing in one cell rebuilds that person’s row only', (
      tester,
    ) async {
      WeekRepository(db).createWeekFor(DateTime.now());
      await pumpTracker(tester);
      final fields = find.byType(NumericField);
      final total = fields.evaluate().length;
      expect(total, greaterThan(40));

      var rebuilt = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget is NumericField) rebuilt++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await tester.enterText(
        find.descendant(of: fields.first, matching: find.byType(EditableText)),
        '3',
      );
      await tester.pumpAndSettle();
      debugOnRebuildDirtyWidget = null;
      // One row: two boxes a day.
      expect(rebuilt, lessThanOrEqualTo(14), reason: 'of $total boxes');
      expect(rebuilt, greaterThan(0));
    });

    testWidgets('today stands out, with who still has nothing in, and a '
        'number says who entered it', (tester) async {
      // A Wednesday of this week, whatever day the test runs.
      final now = DateUtils.dateOnly(DateTime.now());
      final today = DateTime(now.year, now.month, now.day - now.weekday + 3);
      trackerClock = () => today.add(const Duration(hours: 10));
      addTearDown(() => trackerClock = DateTime.now);
      final weeks = WeekRepository(db);
      final week = weeks.createWeekFor(today);
      final day = weeks.getDays(week.id).firstWhere((d) => d.date == today);
      final staff = StaffRepository(db).getAll().where((s) => s.active);
      ClientCountRepository(db).saveCount(
        dayId: day.id,
        staffId: staff.first.id,
        newClients: 2,
        existingClients: 0,
        by: 'Tina',
      );
      await pumpTracker(tester);
      expect(find.byKey(const ValueKey('tracker-today-column')), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tracker-today-empty')),
          matching: find.text('${staff.length - 1}'),
        ),
        findsOneWidget,
        reason: 'everyone but the first',
      );
      expect(
        find.byKey(ValueKey('tracker-empty-${staff.first.id}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('tracker-empty-${staff.elementAt(1).id}')),
        findsOneWidget,
      );
      final tip = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('Entered by Tina'),
      );
      expect(tip, findsOneWidget);
    });
  });

  test('who entered a number is kept with it', () {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final week = WeekRepository(db).createWeekFor(DateTime(2026, 11, 16));
    final day = WeekRepository(db).getDays(week.id).first;
    final staff = StaffRepository(db).getAll().first;
    final repo = ClientCountRepository(db);
    final saved = repo.saveCount(
      dayId: day.id,
      staffId: staff.id,
      newClients: 2,
      existingClients: 1,
      by: 'Tina',
    );
    expect(saved.updatedBy, 'Tina');
    // Not signed in on this device: unknown, not the last person's name.
    expect(
      repo
          .saveCount(
            dayId: day.id,
            staffId: staff.id,
            newClients: 3,
            existingClients: 1,
          )
          .updatedBy,
      isNull,
    );
  });
}
