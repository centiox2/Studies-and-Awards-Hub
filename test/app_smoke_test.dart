import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:client_tracker/widgets/parts/phone_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/app_dialog.dart';

import 'test_helpers.dart';

import 'package:intl/intl.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = openWorkspaceTestDatabase();
  });

  tearDown(() => db.close());

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
  }) async {
    // Desktop-sized surface so the shell uses the icon rail and the tracker
    // uses the full-week board.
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
  }

  testWidgets('dashboard shows week stats and staff count on first launch', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester);
    await openOverview(tester);

    expect(find.byKey(const ValueKey('overview-total')), findsOneWidget);
    expect(find.text('New'), findsWidgets);
    expect(find.text('Clients this month'), findsNothing);
    expect(find.text('Active staff'), findsOneWidget);
  });

  testWidgets('wide overview retains only requested areas without clipping', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester, size: const Size(1864, 884));
    await openOverview(tester);
    for (final tab in [
      AppTab.week,
      AppTab.todo,
      AppTab.revenue,
      AppTab.applications,
      AppTab.staff,
    ]) {
      expect(find.byKey(ValueKey('overview-${tab.name}')), findsOneWidget);
    }
    for (final name in ['history', 'reports', 'settings', 'dailyReports']) {
      expect(find.byKey(ValueKey('overview-$name')), findsNothing);
    }
    expect(find.text('Staff performance'), findsNothing);
    expect(find.text('Recent weeks'), findsNothing);
    expect(find.byKey(const ValueKey('overview-client-trend')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Refresh reloads data added since the screen was opened', (
    tester,
  ) async {
    await pumpApp(tester);
    await openOverview(tester);
    expect(find.textContaining('No week yet'), findsOneWidget);
    expect(find.text('Enter today’s numbers'), findsNothing);

    // Simulate an external update to the local database, then use the
    // refresh in the account menu to notify providers and refresh.
    WeekRepository(db).createWeekFor(DateTime.now());
    await tester.tap(find.byKey(const ValueKey('account-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh data'));
    await tester.pumpAndSettle();

    expect(find.textContaining('No week yet'), findsNothing);
    expect(find.byKey(const ValueKey('overview-total')), findsOneWidget);
  });

  testWidgets('New week dialog lists Mon–Fri and creates the week', (
    tester,
  ) async {
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New week').first);
    await tester.pumpAndSettle();

    final fmt = DateFormat('EEEE d MMM');
    final monday = WeekRepository.mondayOf(DateTime.now());
    for (var i = 0; i < 5; i++) {
      expect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.textContaining(
            fmt.format(monday.add(Duration(days: i))),
          ),
        ),
        findsOneWidget,
      );
    }

    await tester.tap(find.text('Create week'));
    await tester.pumpAndSettle();

    expect(WeekRepository(db).getAllWeeks(), hasLength(1));
    expect(find.byKey(const ValueKey('week-total')), findsOneWidget);
  });

  testWidgets('tracker board: typing a number updates totals instantly', (
    tester,
  ) async {
    final week = WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester);

    // Open the Week tab (icon rail on desktop).
    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();

    // The board lays fields out as [Mon New, Mon Existing, Tue New, …] per
    // staff, staff in display order.
    final jemIndex =
        db.raw.select('SELECT display_order FROM staff WHERE name = ?;', [
              'Ellis',
            ]).first['display_order']!
            as int;
    final allFields = find.byType(TextField);
    expect(tester.widgetList(allFields).length, greaterThan(10));

    // The grid's fields are the first on the page (the sidebar search is
    // a button, not a field).
    await tester.enterText(allFields.at(jemIndex * 10), '7');
    await tester.pumpAndSettle();

    // The week's total at the foot of the board must now read 7.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('week-total')),
        matching: find.text('7'),
      ),
      findsOneWidget,
      reason: 'weekly totals must update instantly',
    );

    // The write reached the database.
    final monday = WeekRepository(db).getDays(week.id).first;
    final jemId =
        db.raw.select('SELECT id FROM staff WHERE name = ?;', [
              'Ellis',
            ]).first['id']!
            as int;
    final stored =
        db.raw.select(
              'SELECT new_clients FROM client_counts WHERE day_id = ? AND staff_id = ?;',
              [monday.id, jemId],
            ).first['new_clients']!
            as int;
    expect(stored, 7);
    expect(find.textContaining(RegExp(r'^Week \d+ · ')), findsOneWidget);
  });

  testWidgets('show zeros toggle refreshes even the focused count field', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();

    final firstCountField = find.byType(TextField).at(1);
    expect(tester.widget<TextField>(firstCountField).controller!.text, '0');

    // Keep a grid cell focused while switching display preference. On web,
    // tapping the toggle does not always clear the TextField's focus, and the
    // field still needs to redraw its zero as a dash.
    await tester.tap(firstCountField);
    await tester.pump();
    int outbox() =>
        db.raw.select('SELECT COUNT(*) AS c FROM sync_outbox;').first['c']!
            as int;
    final queued = outbox();
    bool ticked() => tester
        .widget<Checkbox>(
          find.descendant(
            of: find.byKey(const ValueKey('show-zeros')),
            matching: find.byType(Checkbox),
          ),
        )
        .value!;
    expect(ticked(), isTrue);
    await tester.tap(find.byKey(const ValueKey('show-zeros')));
    await tester.pumpAndSettle();
    expect(ticked(), isFalse);
    expect(tester.widget<TextField>(firstCountField).controller!.text, '');

    await tester.tap(find.byKey(const ValueKey('show-zeros')));
    await tester.pumpAndSettle();
    expect(ticked(), isTrue);
    expect(tester.widget<TextField>(firstCountField).controller!.text, '0');
    // A display preference of this device: nothing to send online.
    expect(outbox(), queued, reason: 'Show zeros must not start a sync');
  });

  testWidgets('history lists the week after creation', (tester) async {
    WeekRepository(db).createWeekFor(DateTime(2026, 9, 28));
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-Past weeks')));
    await tester.pumpAndSettle();

    expect(find.textContaining('28 Sep – 2 Oct 2026'), findsOneWidget);
  });

  testWidgets('staff screen lists seeded staff', (tester) async {
    await pumpApp(tester);

    // In Settings, with the rest of the organisation.
    await tester.tap(find.byKey(const ValueKey('menu-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-cat-staff')));
    await tester.pumpAndSettle();

    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('14 active · 0 inactive'), findsOneWidget);
    // Scroll to the last row (list is lazy).
    await tester.scrollUntilVisible(
      find.text('Nico'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ReorderableListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Nico'), findsOneWidget);
  });

  testWidgets('board: tapping a name opens time off and marks the day Off', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();

    // Open the time-off editor from the first staff name on the board.
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();

    expect(find.text('Time off — Alex'), findsOneWidget);

    // Toggle Monday off (first checkbox after the whole-week switch) and save.
    await tester.tap(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Checkbox))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // The board shows the Off cell and the mark reached the database.
    expect(find.text('Off'), findsWidgets);
    final marks = db.raw.select('SELECT COUNT(*) AS c FROM staff_day_off;');
    expect(marks.first['c'], 1);
  });

  testWidgets('narrow screens keep both tracker fields and staff rows usable', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester, size: const Size(390, 844));
    expect(tester.takeException(), isNull, reason: 'mobile shell');

    // Under "More" in the phone's bottom bar.
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('more-week')));
    await tester.pumpAndSettle();
    final trackerLayoutError = tester.takeException();
    expect(trackerLayoutError, isNull, reason: '$trackerLayoutError');
    // Column headings once, over a row of fields per person.
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Existing'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);

    // Staff is in Settings, under "More" too.
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('more-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-cat-staff')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Alex'), findsOneWidget);
  });

  testWidgets('tablet width keeps every primary screen renderable', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester, size: const Size(800, 1000));

    // Tablets use the icon rail (the phone's bars are for phones): every
    // page is one tap away, and the page keeps the rest of the width.
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    expect(find.byType(PhoneBar), findsNothing);
    for (final screen in [
      'Tracker',
      'Revenue',
      'Reports',
      'Settings',
      'Home',
    ]) {
      await tester.tap(find.byTooltip(screen).first);
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason:
            '$screen should render without layout exceptions at tablet width',
      );
    }
    // The full menu opens over the page, and choosing a page closes it.
    await tester.tap(find.byKey(const ValueKey('sidebar-expand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar-scrim')), findsOneWidget);
    await tester.tap(find.text('Revenue').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar-expand')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fullscreen tracker: summary cards below the board', (
    tester,
  ) async {
    WeekRepository(db).createWeekFor(DateTime.now());
    await pumpApp(tester, size: const Size(1920, 1080));

    await tester.tap(find.byKey(const ValueKey('menu-week')));
    await tester.pumpAndSettle();

    // The summary cards sit under the board (Clarity), side by side.
    await tester.dragUntilVisible(
      find.text('Most clients this week'),
      find.byKey(const ValueKey('tracker-page')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Most clients this week'), findsOneWidget);
    expect(find.text('By day'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('By day')).dy,
      tester.getTopLeft(find.text('Most clients this week')).dy,
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

/// The current week's card title: "This week" on weekdays; at the weekend
/// (the Mon–Fri week is over) it reads "Week of 9 Nov".
Finder currentWeekTitle() => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data == 'This week' ||
          RegExp(r'^Week of \d{1,2} [A-Z][a-z]{2}$').hasMatch(w.data ?? '')),
);
