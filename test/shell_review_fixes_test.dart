import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/todo/todo_screen.dart';
import 'package:client_tracker/screens/weekly_tracker/weekly_tracker_screen.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/numeric_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pumpPage(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1600, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byWidget(page)));
  }

  group('to-do page', () {
    Future<ProviderContainer> withOne(WidgetTester tester, {Size? size}) async {
      final container = await pumpPage(
        tester,
        const TodoScreen(),
        size: size ?? const Size(1600, 1000),
      );
      container
          .read(todoListProvider.notifier)
          .add(const TodoItem(id: 0, title: 'Call the embassy'));
      await tester.pumpAndSettle();
      return container;
    }

    TodoItem only(ProviderContainer c) =>
        c.read(todoListProvider).singleWhere((t) => !t.deleted);

    testWidgets('keys typed in a text box are text, not page shortcuts', (
      tester,
    ) async {
      final container = await withOne(tester);
      // Opened beside the list: the to-do is also the keyboard's cursor.
      await tester.tap(find.text('Call the embassy').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('todo-pane')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('todo-edit-field')));
      await tester.pump();
      for (final k in [
        LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.keyS,
        LogicalKeyboardKey.keyX,
      ]) {
        await tester.sendKeyEvent(k);
        await tester.pump();
      }
      final t = only(container);
      expect(t.done, isFalse, reason: 'Space ticked it');
      expect(t.starred, isFalse, reason: 'S starred it');
      expect(find.byKey(const ValueKey('todo-pane')), findsOneWidget);

      // The add box: N and / stay in it as letters.
      await tester.tap(find.byKey(const ValueKey('todo-input')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(container.read(todoListProvider).where((t) => !t.deleted), [
        isA<TodoItem>(),
      ], reason: 'Delete in the add box deleted the to-do');
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing the pane keeps what was typed in it', (tester) async {
      final container = await withOne(tester);
      await tester.tap(find.text('Call the embassy').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('todo-edit-field')),
        'Call the embassy at 9',
      );
      await tester.tap(find.byKey(const ValueKey('todo-pane-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('todo-pane')), findsNothing);
      expect(only(container).title, 'Call the embassy at 9');
    });

    testWidgets('too narrow for the pane: what was typed is still saved', (
      tester,
    ) async {
      final container = await withOne(tester);
      await tester.tap(find.text('Call the embassy').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('todo-edit-field')),
        'Call the embassy today',
      );
      tester.view.physicalSize = const Size(700, 1000);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('todo-pane')), findsNothing);
      expect(only(container).title, 'Call the embassy today');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'saving keeps what changed elsewhere, and a step not added yet',
      (tester) async {
        final container = await withOne(tester);
        await tester.tap(find.text('Call the embassy').first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('todo-edit-field')),
          'Call the embassy at 9',
        );
        await tester.enterText(
          find.byKey(const ValueKey('todo-step-input')),
          'Find the number',
        );
        // Meanwhile a note is put in from another device.
        final key = only(container).key;
        container.read(todoListProvider.notifier).edit([
          key,
        ], (t) => t.copyWith(notes: 'Ask for Ann', starred: true));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('todo-edit-save')));
        await tester.pumpAndSettle();
        final saved = only(container);
        expect(saved.title, 'Call the embassy at 9');
        expect(saved.notes, 'Ask for Ann');
        expect(saved.starred, isTrue);
        expect(saved.steps.single.title, 'Find the number');
        // The pane shows the saved item.
        expect(find.byKey(const ValueKey('todo-pane-saved')), findsOneWidget);
        expect(find.text('Ask for Ann'), findsOneWidget);
      },
    );

    testWidgets('History: Delete does not remove an item from the list', (
      tester,
    ) async {
      final container = await withOne(tester);
      await tester.tap(find.text('Call the embassy').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('todo-pane-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(container.read(todoListProvider).where((t) => !t.deleted), [
        isA<TodoItem>(),
      ]);
    });
  });

  group('tracker', () {
    testWidgets('a cell with the cursor shows the other week after a switch', (
      tester,
    ) async {
      trackerClock = () => DateTime(2026, 10, 21, 10);
      addTearDown(() => trackerClock = DateTime.now);
      final container = await pumpPage(tester, const WeeklyTrackerScreen());
      final db = container.read(databaseProvider);
      final weeks = WeekRepository(db);
      final staff = StaffRepository(db).getAll().first;
      final lastWeek = weeks.createWeekFor(DateTime(2026, 10, 12)).id;
      final thisWeek = weeks.createWeekFor(DateTime(2026, 10, 19)).id;
      final actions = container.read(appActionsProvider);
      actions.saveCount(
        dayId: weeks.getDays(thisWeek).first.id,
        staffId: staff.id,
        newClients: 3,
        existingClients: 0,
      );
      actions.saveCount(
        dayId: weeks.getDays(lastWeek).first.id,
        staffId: staff.id,
        newClients: 7,
        existingClients: 0,
      );
      container.read(currentWeekIdProvider.notifier).set(thisWeek);
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate((w) => w is NumericField && w.value == 3),
        findsOneWidget,
      );
      // The cursor in that cell, then the week before.
      tester
          .widget<NumericField>(
            find.byWidgetPredicate((w) => w is NumericField && w.value == 3),
          )
          .focusNode!
          .requestFocus();
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<NumericField>()
            ?.value,
        3,
      );
      container.read(currentWeekIdProvider.notifier).set(lastWeek);
      await tester.pumpAndSettle();
      final shown = find.descendant(
        of: find.byWidgetPredicate((w) => w is NumericField && w.value == 7),
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(shown).controller.text,
        '7',
        reason: 'still showing the other week’s number',
      );
      expect(find.text('3'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('undo puts back the half that was changed', () {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      final week = WeekRepository(db).createWeekFor(DateTime(2026, 10, 19));
      final day = WeekRepository(db).getDays(week.id).first.id;
      final staff = StaffRepository(db).getAll().first.id;
      final actions = container.read(appActionsProvider);
      actions.saveCount(
        dayId: day,
        staffId: staff,
        newClients: 0,
        existingClients: 2,
      );
      actions.saveCount(
        dayId: day,
        staffId: staff,
        newClients: 5,
        existingClients: 2,
      );
      final undone = actions.undoLastEdit();
      expect(undone?.isNew, isTrue);
      expect(undone?.value, 0);
      final counts = container
          .read(clientCountRepositoryProvider)
          .countValues(day, staff);
      expect(counts.newClients, 0);
      expect(counts.existingClients, 2);
      // Then the Existing typed before it.
      expect(actions.undoLastEdit()?.isNew, isFalse);
      expect(actions.undoLastEdit(), isNull);
      // Signed out: the next person can't take back what this one typed.
      actions.saveCount(
        dayId: day,
        staffId: staff,
        newClients: 9,
        existingClients: 0,
      );
      container.read(currentUserProvider.notifier).signedOut();
      expect(actions.undoLastEdit(), isNull);
    });

    test('with no week picked, this week opens, not one made ahead', () {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      final weeks = WeekRepository(db);
      final now = DateTime.now();
      final current = weeks.createWeekFor(now);
      weeks.createWeekFor(now.add(const Duration(days: 14)));
      expect(container.read(currentWeekProvider)?.week.id, current.id);
    });
  });
}
