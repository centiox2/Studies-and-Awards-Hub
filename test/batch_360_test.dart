import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/dashboard/people_cards.dart';
import 'package:client_tracker/screens/dashboard/team_activity.dart';
import 'package:client_tracker/screens/reports/reports_screen.dart';
import 'package:client_tracker/screens/revenue/pipeline_forecast.dart';
import 'package:client_tracker/services/table_export.dart';
import 'package:client_tracker/services/team_activity_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/card_board.dart';
import 'package:client_tracker/widgets/chart_tip.dart';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// 3.6.0: Overview and reports — tap-for-numbers charts, Compare, the
/// pipeline forecast, Excel with filters, Customise, My day and Team
/// activity.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());

  group('Compare: periods', () {
    test('the period just before is like for like', () {
      // Month to date: the same days of the month before.
      expect(spanBefore((DateTime(2026, 12, 1), DateTime(2026, 12, 8))), (
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 8),
      ));
      // A whole month: the whole month before (30 → 31 days).
      expect(spanBefore((DateTime(2026, 12, 1), DateTime(2026, 12, 31))), (
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 30),
      ));
      // A quarter: the quarter before.
      expect(spanBefore((DateTime(2026, 10, 1), DateTime(2026, 12, 31))), (
        DateTime(2026, 7, 1),
        DateTime(2026, 9, 30),
      ));
      // Any 10 days: the 10 days just before.
      expect(spanBefore((DateTime(2026, 12, 5), DateTime(2026, 12, 14))), (
        DateTime(2026, 11, 25),
        DateTime(2026, 12, 4),
      ));
    });

    test('presets and labels', () {
      final t = DateTime(2026, 12, 8); // a Tuesday
      final a = comparePresetSpan(ComparePreset.thisWeek, t, (t, t));
      expect(a, (DateTime(2026, 12, 7), t));
      expect(comparePresetSpan(ComparePreset.lastQuarter, t, a), (
        DateTime(2026, 7, 1),
        DateTime(2026, 9, 30),
      ));
      expect(
        comparePresetSpan(ComparePreset.yearBefore, t, (
          DateTime(2024, 2, 29),
          DateTime(2024, 3, 1),
        )),
        (DateTime(2023, 2, 28), DateTime(2023, 3, 1)),
      );
      expect(
        spanLabel((DateTime(2026, 11, 1), DateTime(2026, 11, 30))),
        'November 2026',
      );
      expect(spanLabel((DateTime(2026, 1, 1), DateTime(2026, 12, 31))), '2026');
      expect(
        spanLabel((DateTime(2026, 10, 1), DateTime(2026, 12, 31))),
        'Q4 2026',
      );
      expect(
        spanLabel((DateTime(2026, 12, 7), DateTime(2026, 12, 13))),
        'Week of 7 Dec 2026',
      );
      expect(
        spanLabel((DateTime(2026, 12, 1), DateTime(2026, 12, 8))),
        '1 – 8 Dec 2026',
      );
    });

    test('changes read plainly', () {
      expect(compareChange(12, 10), '+2 (+20%)');
      expect(compareChange(7, 10), '−3 (−30%)');
      expect(compareChange(4, 0), '+4 (new)');
      expect(compareChange(5, 5), 'No change');
    });
  });

  group('Forecast from the pipeline', () {
    Application app(
      int id, {
      String status = 'Awaiting offer letter',
      DateTime? applied,
      DateTime? offer,
      DateTime? coe,
    }) => Application(
      id: id,
      key: 's$id',
      student: 'Student $id',
      status: status,
      appDate: applied,
      offerDate: offer,
      coeDate: coe,
    );

    test('chances, timing and money come from history', () {
      final t = DateTime(2026, 12, 8);
      DateTime d(int days) => t.subtract(Duration(days: days));
      final apps = [
        // History: 4 offers, 3 reached a COE 30 days after the offer.
        for (var i = 0; i < 3; i++)
          app(
            i,
            status: 'ARCHIVED - COE',
            applied: d(200),
            offer: d(150),
            coe: d(120),
          ),
        app(3, status: 'ARCHIVED - Withdrawn', applied: d(200), offer: d(150)),
        // Open: one with an offer 5 days ago (COE expected in ~25 days).
        app(10, status: 'To pay school fees', applied: d(40), offer: d(5)),
        // On hold: left out unless asked.
        app(11, status: 'On hold', applied: d(40), offer: d(10)),
      ];
      final money = [
        RevenueEntry(
          id: 1,
          date: d(100),
          amountCents: 3000000,
          note: '',
          createdAt: d(100),
        ),
      ];
      final f = pipelineForecast(apps, money, today: t);
      expect(f.stages.first.open, 1);
      expect(f.stages.first.chance, closeTo(0.75, 0.001));
      expect(f.stages.first.lagDays, 30);
      expect(f.perCoeCents, 1000000); // 30,000 over 3 COEs
      // 3 Dec + 30 days: January.
      expect(f.months[1].$2, closeTo(0.75, 0.001));
      expect(f.months[0].$2, 0);
      expect(f.cents(f.monthsCoes), 750000);

      final held = pipelineForecast(apps, money, today: t, withOnHold: true);
      expect(held.stages.first.open, 2);
      final own = pipelineForecast(apps, money, today: t, perCoeOverride: 5);
      expect(own.perCoeCents, 5);
      expect(own.perCoeFromHistory, isFalse);
    });
  });

  test('Excel: the filters are written above the rows', () {
    final bytes = tableToExcel(
      const ExportTable(
        title: 'Applications · 2 of 5',
        filters: ['Status: On hold', 'Search: kamau'],
        headers: ['Student', 'Days'],
        rows: [
          ['Amy Kamau', 4],
          ['=cmd', 2.5],
        ],
        sheet: 'Applications',
      ),
      now: DateTime(2026, 12, 8, 9),
    );
    final sheet = Excel.decodeBytes(bytes).tables['Applications']!;
    String text(int r, int c) => sheet.rows[r][c]?.value.toString() ?? '';
    expect(text(0, 0), 'Applications · 2 of 5');
    expect(text(2, 0), 'Filters: Status: On hold · Search: kamau');
    expect(text(4, 0), 'Student');
    expect(sheet.rows[5][1]?.value, isA<IntCellValue>());
    // Never a formula.
    expect(text(6, 0), "'=cmd");
  });

  group('My day', () {
    test('due times', () {
      final now = DateTime(2026, 12, 8, 11);
      ActivityReport task(DateTime? date, int? minute) => ActivityReport(
        userId: 1,
        date: now,
        description: 'x',
        dueDate: date,
        dueMinute: minute,
      );
      expect(
        myDayTaskDue(task(DateTime(2026, 12, 8), 15 * 60), now),
        'Due 3 pm',
      );
      expect(
        myDayTaskDue(task(DateTime(2026, 12, 8), 9 * 60 + 30), now),
        'Overdue',
      );
      expect(myDayTaskDue(task(DateTime(2026, 12, 8), null), now), 'Today');
      expect(myDayTaskDue(task(DateTime(2026, 12, 7), null), now), 'Overdue');
    });
  });

  group('Team activity', () {
    test('lines in plain words; unknown kinds are left out', () {
      final day = TeamDay.fromJson({
        'day': '2026-12-08',
        'events': [
          {
            'at': '2026-12-08T13:44:21+03:00',
            'who': 'Wesly',
            'kind': 'task_submitted',
            'title': 'Annual report',
            'task_id': 28,
          },
          {
            'at': '2026-12-08T12:00:00+03:00',
            'who': 'Admin',
            'kind': 'clients',
            'detail': '3',
          },
          {
            'at': '2026-12-08T11:00:00+03:00',
            'who': 'Airtable',
            'kind': 'app_status',
            'title': 'Amy Kamau',
            'detail': 'Visa Granted',
          },
          {'at': '2026-12-08T10:00:00+03:00', 'who': 'X', 'kind': 'new_kind'},
        ],
      }, today);
      expect(day.events, hasLength(3));
      expect(day.events[0].sentence(), 'Wesly sent “Annual report” for review');
      expect(day.events[0].taskId, 28);
      expect(
        day.events[1].sentence(),
        'Admin entered client numbers for 3 people',
      );
      expect(day.events[2].sentence(), 'Amy Kamau is now “Visa Granted”');
    });

    testWidgets('the card filters by kind and shows the day', (tester) async {
      final day = TeamDay(today, [
        TeamEvent(
          at: today.add(const Duration(hours: 10)),
          who: 'Wesly',
          kind: TeamEventKind.taskDone,
          title: 'Annual report',
        ),
        TeamEvent(
          at: today.add(const Duration(hours: 9)),
          who: 'Admin',
          kind: TeamEventKind.payment,
          amountCents: 6020000,
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            teamActivityProvider.overrideWith((ref, back) async => day),
            currencyProvider.overrideWithValue('KSh'),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(child: TeamActivityPanel()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wesly finished “Annual report”'), findsOneWidget);
      expect(find.textContaining('recorded a payment of'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('team-activity-filter-money')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wesly finished “Annual report”'), findsNothing);
      expect(find.textContaining('recorded a payment of'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
    });
  });

  testWidgets('a chart value shows with a tap on a phone, and a second tap '
      'opens it', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: ChartTip(
              message: 'Mon 1 Dec: 12 clients',
              onTap: () => opened++,
              child: const SizedBox(width: 40, height: 80),
            ),
          ),
        ),
      ),
    );
    expect(ChartTip.byTouch, isTrue); // tests run as Android
    await tester.tap(find.byType(ChartTip));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Mon 1 Dec: 12 clients'), findsOneWidget);
    expect(find.textContaining('Tap again to open'), findsOneWidget);
    expect(opened, 0);
    await tester.tap(find.byType(ChartTip));
    await tester.pump();
    expect(opened, 1);
    await tester.pumpAndSettle(const Duration(seconds: 6));
  });

  group('Customise the Overview', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    test('a new order keeps each card in its column on wide screens', () {
      final prefs = UiPrefs(db);
      const cards = [
        BoardCard('a', SizedBox(), label: 'A'),
        BoardCard('b', SizedBox(), column: 1, label: 'B'),
        BoardCard('c', SizedBox(), label: 'C'),
        BoardCard('d', SizedBox(), column: 1, label: 'D'),
      ];
      expect(boardOrder(prefs, 'x', cards, 2), ['a', 'b', 'c', 'd']);
      setBoardOrder(prefs, 'x', cards, 2, ['d', 'c', 'b', 'a']);
      expect(boardOrder(prefs, 'x', cards, 2), ['d', 'c', 'b', 'a']);
      expect(boardLayout(prefs, 'x', cards, 2, 2), [
        ['c', 'a'],
        ['d', 'b'],
      ]);
    });

    Future<void> pumpApp(WidgetTester tester, {Size? size}) async {
      tester.view.physicalSize = size ?? const Size(1600, 1400);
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

    void seed() {
      final weeks = WeekRepository(db);
      final week = weeks.createWeekFor(DateTime.now());
      final staff = StaffRepository(db).getAll();
      for (final (i, d) in weeks.getDays(week.id).indexed) {
        if (d.date.isAfter(today)) continue;
        for (final (j, s) in staff.take(3).indexed) {
          ClientCountRepository(db).saveCount(
            dayId: d.id,
            staffId: s.id,
            newClients: 1 + (i + j) % 3,
            existingClients: 2 + j,
          );
        }
      }
      RevenueRepository(db).add(today, 1250000, purpose: 'Application fee');
    }

    testWidgets('the headline numbers can be hidden', (tester) async {
      seed();
      await pumpApp(tester);
      await openOverview(tester);
      expect(find.byKey(const ValueKey('overview-week')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('overview-cards')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('board-picker')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('board-show-top-week')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('board-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview-week')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('overview-cards')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('board-reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('board-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview-week')), findsOneWidget);
    });

    testWidgets('Reports › Compare: two periods side by side', (tester) async {
      seed();
      await pumpApp(tester);
      await tester.tap(find.text('Reports').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('compare-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('compare-row-Clients')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('compare-row-Money in')),
        findsOneWidget,
      );
      // This week against last week, from the menu.
      await tester.tap(find.byKey(const ValueKey('compare-pick-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compare-preset-thisWeek')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compare-pick-b')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compare-preset-justBefore')));
      await tester.pumpAndSettle();
      final monday = today.subtract(Duration(days: today.weekday - 1));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('compare-pick-a')),
          matching: find.textContaining('${monday.day}'),
        ),
        findsWidgets,
      );
      String label(String id) =>
          tester.widget<Text>(find.byKey(ValueKey('compare-label-$id'))).data!;
      final before = label('b');
      // The second follows the first; swapped, it stays as it was.
      await tester.tap(find.byKey(const ValueKey('compare-pick-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compare-preset-lastWeek')));
      await tester.pumpAndSettle();
      expect(label('b'), isNot(before));
      final (a, b) = (label('a'), label('b'));
      await tester.tap(find.byKey(const ValueKey('compare-swap')));
      await tester.pumpAndSettle();
      expect((label('a'), label('b')), (b, a));
      expect(tester.takeException(), isNull);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the 3.6.0 screens.
  for (final (mode, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('tablet-large-text', const Size(820, 1180), 1.3),
    ('phone', const Size(390, 844), 1.0),
    ('hi-res', const Size(3000, 2000), 1.0),
  ]) {
    testWidgets(
      'pictures at $mode',
      skip: Platform.environment['UI_REVIEW_CAPTURE'] != '1',
      (tester) async {
        final db = openWorkspaceTestDatabase();
        addTearDown(db.close);
        final weeks = WeekRepository(db);
        for (final back in [0, 7, 14, 21, 28, 35]) {
          final week = weeks.createWeekFor(
            DateTime.now().subtract(Duration(days: back)),
          );
          final staff = StaffRepository(db).getAll();
          for (final (i, d) in weeks.getDays(week.id).indexed) {
            if (d.date.isAfter(today)) continue;
            for (final (j, s) in staff.take(4).indexed) {
              ClientCountRepository(db).saveCount(
                dayId: d.id,
                staffId: s.id,
                newClients: (i + j + back) % 4,
                existingClients: 1 + (j + back ~/ 7) % 3,
              );
            }
          }
        }
        for (var i = 0; i < 40; i++) {
          RevenueRepository(db).add(
            today.subtract(Duration(days: i * 5)),
            800000 + (i % 5) * 250000,
          );
        }
        String long(DateTime d) =>
            '${d.year}-${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
        final buf = StringBuffer(
          'Student name,RTO name,Country,Doc submit date,App submitted date,'
          'Offer letter received date,COE issue date,Status,Assignee\n',
        );
        for (var i = 0; i < 30; i++) {
          final applied = today.subtract(Duration(days: 40 + i * 9));
          final offer = applied.add(const Duration(days: 14));
          final coe = offer.add(const Duration(days: 35));
          final done = i % 3 != 0 && i > 5;
          buf.writeln(
            'Student $i,School ${i % 4},Australia,,${long(applied)},'
            '${i % 2 == 0 || done ? long(offer) : ''},'
            '${done && coe.isBefore(today) ? long(coe) : ''},'
            '${done ? 'ARCHIVED - COE' : (i % 2 == 0 ? 'To pay school fees' : 'Awaiting offer letter')},'
            '${['Ellis', 'Muriel', 'Devon'][i % 3]}',
          );
        }
        ApplicationRepository(db).importCsv(buf.toString());

        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = size;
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
        tester.view.devicePixelRatio = mode == 'hi-res' ? 2 : 1;
        await tester.pumpAndSettle();
        Future<void> shot(String name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-overview360-$name.png'),
        );
        await shot('home');
        await tester.tap(find.byKey(const ValueKey('overview-cards')));
        await tester.pumpAndSettle();
        await shot('customise');
        await tester.tap(find.byKey(const ValueKey('board-done')));
        await tester.pumpAndSettle();

        container.read(navTabProvider.notifier).set(AppTab.reports);
        await tester.pumpAndSettle();
        // On narrow screens the tab is scrolled off to the right.
        await tester.ensureVisible(find.text('Compare'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compare'));
        await tester.pumpAndSettle();
        await shot('compare');

        container.read(navTabProvider.notifier).set(AppTab.revenue);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insights'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('revenue-forecast')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await shot('forecast');
      },
    );
  }
}
