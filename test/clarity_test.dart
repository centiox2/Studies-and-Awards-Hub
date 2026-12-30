import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/widgets/clarity.dart';
import 'package:client_tracker/widgets/panels.dart';
import 'package:client_tracker/widgets/week_label.dart';

import 'test_helpers.dart';

/// A page's entry in the sidebar (the page's name can also appear on the
/// Overview, e.g. at the start of a week).
Finder sidebarItem(String name) => find
    .descendant(
      of: find.byKey(const ValueKey('sidebar-full')),
      matching: find.text(name),
    )
    .first;

void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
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
  }

  test('the Clarity tokens, light and dark', () {
    final light = buildAppTheme(Brightness.light);
    final dark = buildAppTheme(Brightness.dark);
    expect(light.scaffoldBackgroundColor, Clarity.light.bg);
    expect(dark.scaffoldBackgroundColor, Clarity.dark.bg);
    expect(Clarity.of(light).seriesNew, const Color(0xFFD4691C));
    expect(Clarity.of(light).seriesExisting, const Color(0xFF5468F0));
    // The brand: navy accent on light, gold on dark.
    expect(Clarity.of(light).accent, Dt.brandNavy);
    expect(Clarity.of(dark).accent, Dt.brandGold);
    // Text styles carry Inter (not Roboto falling back to the system font).
    expect(light.textTheme.bodyMedium!.fontFamily, 'Geist');
    expect(light.textTheme.headlineMedium!.fontSize, 24);

    for (final theme in [light, dark]) {
      final colors = Clarity.of(theme);
      expect(colors.chrome, isNot(colors.bg));
      for (final surface in [colors.chrome, colors.bg, colors.surface]) {
        final luminances = [
          surface.computeLuminance(),
          colors.textMuted.computeLuminance(),
        ]..sort();
        expect(
          (luminances.last + 0.05) / (luminances.first + 0.05),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
  });

  test('deltas and range labels', () {
    expect(deltaVsLast(5, 12).$1, '↓ 7 (58%) vs last week');
    expect(deltaVsLast(5, 12).$2, DeltaTone.down);
    expect(deltaVsLast(15, 12).$1, '↑ 3 (25%) vs last week');
    expect(deltaVsLast(4, 0).$1, '↑ 4 vs last week');
    expect(deltaVsLast(3, 3).$1, 'Same as last week');
    expect(
      shortRangeLabel(DateTime(2026, 11, 9), DateTime(2026, 11, 13)),
      '9 – 13 Nov 2026',
    );
    expect(
      shortRangeLabel(DateTime(2026, 9, 28), DateTime(2026, 10, 2)),
      '28 Sep – 2 Oct 2026',
    );
  });

  testWidgets('Overview: client chart and daily breakdown are retained', (
    tester,
  ) async {
    final week = WeekRepository(db).createWeekFor(DateTime.now());
    final monday = WeekRepository(db).getDays(week.id).first;
    final staff = StaffRepository(db).getAll().first;
    ClientCountRepository(db).saveCount(
      dayId: monday.id,
      staffId: staff.id,
      newClients: 2,
      existingClients: 3,
    );
    await pumpApp(tester);
    await openOverview(tester);

    expect(find.text('Overview'), findsWidgets);
    final card = find.byKey(const ValueKey('overview-week'));
    final chart = tester.widget<StackedDayChart>(
      find.descendant(of: card, matching: find.byType(StackedDayChart)),
    );
    expect(chart.days.first.newClients, 2);
    expect(chart.days.first.existingClients, 3);
    expect(find.text('Entered'), findsOneWidget);
    // Four days still to enter, one dash each.
    expect(find.text('—'), findsNWidgets(4));
    expect(find.byKey(const ValueKey('overview-open-week')), findsOneWidget);
    expect(find.text('Staff performance'), findsNothing);
    expect(find.text('Recent weeks'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the moon button switches light and dark', (tester) async {
    await pumpApp(tester);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    // Dark first, as designed.
    expect(app.themeMode, ThemeMode.dark);
    await tester.tap(find.byKey(const ValueKey('account-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-toggle')));
    await tester.pumpAndSettle();
    final after = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(after.themeMode, ThemeMode.light);
    await tester.tap(find.byKey(const ValueKey('account-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-toggle')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('Staff: this week at a glance; History: the month total', (
    tester,
  ) async {
    final weeks = WeekRepository(db);
    final now = DateTime.now();
    final week = weeks.createWeekFor(now);
    // Two weeks of one month (any two consecutive weeks may straddle a
    // month, which then has no total row).
    weeks.createWeekFor(DateTime(2026, 9, 7));
    weeks.createWeekFor(DateTime(2026, 9, 14));
    final monday = weeks.getDays(week.id).first;
    final staff = StaffRepository(db).getAll();
    ClientCountRepository(db).saveCount(
      dayId: monday.id,
      staffId: staff.first.id,
      newClients: 1,
      existingClients: 2,
    );
    await pumpApp(tester);
    await openView(tester, AppTab.staff);
    final glance = find.byKey(const ValueKey('week-glance'));
    expect(glance, findsOneWidget);
    expect(
      find.descendant(
        of: glance,
        matching: find.text('${staff.first.name} · 3'),
      ),
      findsOneWidget,
    );
    await openView(tester, AppTab.history);
    await tester.scrollUntilVisible(
      find.text('September total'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('September total'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Staff: a tie among everyone names no one', (tester) async {
    final weeks = WeekRepository(db);
    final week = weeks.createWeekFor(DateTime.now());
    final monday = weeks.getDays(week.id).first;
    for (final s in StaffRepository(db).getAll()) {
      ClientCountRepository(db).saveCount(
        dayId: monday.id,
        staffId: s.id,
        newClients: 1,
        existingClients: 1,
      );
    }
    await pumpApp(tester);
    await openView(tester, AppTab.staff);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('week-glance')),
        matching: find.text('Everyone, 2 each'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the sidebar closes to a strip of icons and opens again', (
    tester,
  ) async {
    await pumpApp(tester);
    double width() =>
        tester.getSize(find.byKey(const ValueKey('sidebar'))).width;
    expect(width(), 248);
    // The page beside it moves with its edge, all the way.
    final page = find.byWidgetPredicate((w) => w is KeptPages);
    double pageLeft() => tester.getTopLeft(page.first).dx;
    final gap = pageLeft() - width();
    // What's on the page is laid out once, at the width it will have when
    // the sidebar has finished moving, so nothing jumps at the end.
    double pageWidth() => tester.getSize(page.first).width;
    final before = pageWidth();
    await tester.tap(find.byKey(const ValueKey('sidebar-collapse')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(pageLeft() - width(), closeTo(gap, 1));
      expect(pageWidth(), closeTo(before + 248 - 64, 1));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(width(), 64);
    expect(pageLeft() - width(), closeTo(gap, 1));
    expect(pageWidth(), closeTo(before + 248 - 64, 1));
    // Names are gone; icons still open their pages.
    expect(find.text('Clients'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('strip-week')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tab-Past weeks')), findsOneWidget);
    // Remembered on this device.
    final saved = db.raw.select(
      "SELECT v FROM sync_state WHERE k = 'sidebar_collapsed';",
    );
    expect(saved.first['v'], '1');
    await tester.tap(find.byKey(const ValueKey('sidebar-expand')));
    await tester.pumpAndSettle();
    expect(width(), 248);
    expect(find.text('Clients'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// The current week's card title: "This week" on weekdays; at the weekend
/// (the Mon–Fri week is over) it reads "Week of 9 Nov".
Finder currentWeekTitle() => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data == 'This week' ||
          RegExp(r'^Week of \d{1,2} [A-Z][a-z]{2}$').hasMatch(w.data ?? '')),
);
