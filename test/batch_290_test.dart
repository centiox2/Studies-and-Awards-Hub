import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/history/history_screen.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/empty_state.dart';

import 'test_helpers.dart';

/// 2.9.0: weeks grouped by the month most of their days are in, one ⋯
/// menu per row, the same small empty state everywhere, and the line
/// under a page's title once its content scrolls.
void main() {
  group('weekMonth', () {
    test('a week belongs to the month its Thursday is in', () {
      // Mon 28 Sep – Sun 4 Oct 2026: Thursday is 1 Oct.
      expect(weekMonth(DateTime(2026, 9, 28)), DateTime(2026, 10));
      // Mon 24 Aug – Sun 30 Aug: all August.
      expect(weekMonth(DateTime(2026, 8, 24)), DateTime(2026, 8));
      // Mon 29 Jun – Sun 5 Jul: Thursday is 2 Jul.
      expect(weekMonth(DateTime(2026, 6, 29)), DateTime(2026, 7));
      // Mon 26 Oct – Sun 1 Nov: Thursday is 29 Oct.
      expect(weekMonth(DateTime(2026, 10, 26)), DateTime(2026, 10));
    });

    test('a week across the new year goes to the year of its Thursday', () {
      // Mon 28 Dec 2026 – Sun 3 Jan 2027: Thursday is 31 Dec.
      expect(weekMonth(DateTime(2026, 12, 28)), DateTime(2026, 12));
      // Mon 30 Dec 2024 – Sun 5 Jan 2025: Thursday is 2 Jan.
      expect(weekMonth(DateTime(2024, 12, 30)), DateTime(2025, 1));
    });

    test('a start date mid-week counts from that week’s Monday', () {
      expect(weekMonth(DateTime(2026, 10, 1)), DateTime(2026, 10));
      expect(weekMonth(DateTime(2026, 8, 30)), DateTime(2026, 8));
    });
  });

  testWidgets('InlineEmpty shows its icon and text', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: InlineEmpty('Nothing here yet.', icon: Icons.payments_outlined),
        ),
      ),
    );
    expect(find.text('Nothing here yet.'), findsOneWidget);
    expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
  });

  group('in the app', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<ProviderContainer> pumpApp(
      WidgetTester tester, {
      Size size = const Size(1600, 1000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(
        tester.element(find.byType(ClientTrackerApp)),
      );
    }

    testWidgets('a wide Staff row has one ⋯ menu, not three icons', (
      tester,
    ) async {
      final id = StaffRepository(db).add('Quinn Test');
      final container = await pumpApp(tester);
      container.read(navTabProvider.notifier).set(AppTab.staff);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      // The last of the names: further down the list.
      await tester.ensureVisible(find.byTooltip('Actions for Quinn Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions for Quinn Test'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Delete permanently'), findsOneWidget);
      await tester.tap(find.text('Mark inactive (keeps history)'));
      await tester.pumpAndSettle();
      expect(
        StaffRepository(db).getAll().firstWhere((s) => s.id == id).active,
        isFalse,
      );
    });

    testWidgets('a History week is deleted from its ⋯ menu', (tester) async {
      final week = WeekRepository(db).createWeekFor(DateTime(2026, 9, 28));
      final container = await pumpApp(tester);
      container.read(navTabProvider.notifier).set(AppTab.history);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.delete_outline), findsNothing);
      await tester.tap(find.byTooltip('More for this week').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete week…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(WeekRepository(db).getWeek(week.id), isNull);
    });

    testWidgets('the line under the page title shows once the page scrolls', (
      tester,
    ) async {
      final container = await pumpApp(tester, size: const Size(1600, 520));
      container.read(navTabProvider.notifier).set(AppTab.settings);
      await tester.pumpAndSettle();

      double edge() {
        final box =
            tester
                    .widget<AnimatedContainer>(
                      find.byKey(const ValueKey('page-header-edge')),
                    )
                    .decoration!
                as BoxDecoration;
        return (box.border! as Border).bottom.color.a;
      }

      expect(edge(), 0);
      await tester.dragFrom(const Offset(1000, 400), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(edge(), greaterThan(0));
    });
  });
}
