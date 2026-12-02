import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/reports/reports_screen.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/card_board.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'test_helpers.dart';

void main() {
  group('TrendSeries', () {
    final months = [for (var m = 1; m <= 5; m++) DateTime(2026, m)];

    test('this month is projected from its working days so far', () {
      // Fri 15 May 2026: 11 of May's 21 working days gone.
      final s = TrendSeries(
        months: months,
        values: [10, 20, 30, 40, 22],
        today: DateTime(2026, 5, 15),
      );
      expect(s.soFar, 22);
      expect(s.complete, [10, 20, 30, 40]);
      expect(s.projected, closeTo(22 * 21 / 11, 0.001));
      expect(s.slope, closeTo(10, 0.001));
      expect(s.direction, 'up');
      // Last 3 complete months average 30, moved 3 months on at +10.
      expect(s.nextEstimate, closeTo(60, 0.001));
    });

    test('too early in the month, or too little history, says nothing', () {
      final early = TrendSeries(
        months: months,
        values: [10, 20, 30, 40, 1],
        today: DateTime(2026, 5, 1),
      );
      expect(early.projected, isNull);
      final short = TrendSeries(
        months: months.sublist(3),
        values: [40, 22],
        today: DateTime(2026, 5, 15),
      );
      expect(short.slope, isNull);
      expect(short.nextEstimate, isNull);
      expect(short.projected, isNotNull);
    });

    test('a flat history is steady and estimates never go below zero', () {
      final flat = TrendSeries(
        months: months,
        values: [20, 21, 20, 20, 10],
        today: DateTime(2026, 5, 15),
      );
      expect(flat.direction, 'steady');
      final falling = TrendSeries(
        months: months,
        values: [30, 15, 3, 0, 0],
        today: DateTime(2026, 5, 15),
      );
      expect(falling.direction, 'down');
      expect(falling.nextEstimate, 0);
    });
  });

  group('Reports tabs', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<ProviderContainer> pumpReports(
      WidgetTester tester, {
      bool admin = true,
    }) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(
              admin ? SignedInSession.new : DirectorSession.new,
            ),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeShell)),
      );
      container.read(navTabProvider.notifier).set(AppTab.reports);
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> openTab(WidgetTester tester, String tab) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('reports-view')),
          matching: find.text(tab),
        ),
      );
      await tester.pumpAndSettle();
    }

    void seedApplications() {
      final now = DateTime.now();
      String long(DateTime d) => DateFormat('MMMM d, y').format(d);
      final header = File('test/fixtures/applications_sample.csv')
          .readAsLinesSync()
          .first;
      final rows = StringBuffer(header)..writeln();
      final week = now.subtract(Duration(days: now.weekday - 1));
      rows
        ..writeln(
          'Offer One,RTO,Australia,,"${long(week)}","${long(now)}",,'
          'To pay school fees,Ellis,,,,,,,',
        )
        ..writeln(
          'Coe One,RTO,UK,,,,"${long(now)}",COE issued/done,Devon,,,,,,,',
        )
        ..writeln(
          'Waiting,RTO,Canada,"${long(now)}",,,,Statement building,,,,,,,,',
        );
      ApplicationRepository(db).importCsv(rows.toString());
    }

    testWidgets('Reports has Clients, Applications, Revenue and Trends', (
      tester,
    ) async {
      await pumpReports(tester);
      final tabs = find.byKey(const ValueKey('reports-view'));
      for (final label in ['Clients', 'Applications', 'Revenue', 'Trends']) {
        expect(
          find.descendant(of: tabs, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: tabs, matching: find.text('Quick view')),
        findsNothing,
      );
      // No AI access in this workspace: no AI tab.
      expect(
        find.descendant(of: tabs, matching: find.text('AI summary')),
        findsNothing,
      );
    });

    testWidgets('the Director sees no Revenue tab without revenue rights', (
      tester,
    ) async {
      // The director sees revenue; the Team (no revenue) is covered by
      // the navigation rules: here, check the tab follows seesRevenue.
      final container = await pumpReports(tester, admin: false);
      final hasTab = find
          .descendant(
            of: find.byKey(const ValueKey('reports-view')),
            matching: find.text('Revenue'),
          )
          .evaluate()
          .isNotEmpty;
      expect(hasTab, container.read(seesRevenueProvider));
    });

    testWidgets('Applications: the week’s offers and COEs, and the pipeline', (
      tester,
    ) async {
      seedApplications();
      await pumpReports(tester);
      await openTab(tester, 'Applications');
      final report = find.byKey(const ValueKey('applications-report'));
      expect(report, findsOneWidget);
      Finder tile(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_Tile',
        ),
      );
      expect(
        find.descendant(of: tile('Offer letters'), matching: find.text('1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile('COEs'), matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.text('Where applications stand now'), findsOneWidget);
      expect(find.text('3 in the tracker'), findsOneWidget);
      expect(find.text('Who handles them'), findsOneWidget);
      expect(find.text('Destinations in progress'), findsOneWidget);
      expect(find.text('Waiting for an offer letter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Revenue: total, payments, refunds and what it was for', (
      tester,
    ) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final repo = RevenueRepository(db);
      repo.add(today, 500000, purpose: 'Application fee');
      repo.add(today, 300000, note: 'M-Pesa · Jane');
      repo.add(today, -100000);
      await pumpReports(tester);
      await openTab(tester, 'Revenue');
      expect(find.byKey(const ValueKey('revenue-report')), findsOneWidget);
      expect(find.text('KSh 7,000'), findsWidgets); // net
      expect(find.text('What it was for'), findsOneWidget);
      expect(find.text('Application fee · 1'), findsOneWidget);
      expect(find.text('How it was paid'), findsOneWidget);
      expect(find.text('M-Pesa · 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Clients shows how many staff were active each day', (
      tester,
    ) async {
      final weeks = WeekRepository(db);
      final week = weeks.createWeekFor(DateTime.now());
      final day = weeks.getDays(week.id).first;
      final staff = StaffRepository(db).getAll();
      for (final p in staff.take(2)) {
        ClientCountRepository(db).saveCount(
          dayId: day.id,
          staffId: p.id,
          newClients: 1,
          existingClients: 1,
          log: false,
        );
      }
      await pumpReports(tester);
      final panel = find.byKey(const ValueKey('reports-active-staff'));
      expect(panel, findsOneWidget);
      expect(
        find.descendant(
          of: panel,
          matching: find.text('2 of ${staff.where((s) => s.active).length}'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Trends adds the outlook, applications and revenue', (
      tester,
    ) async {
      final weeks = WeekRepository(db);
      final week = weeks.createWeekFor(DateTime.now());
      ClientCountRepository(db).saveCount(
        dayId: weeks.getDays(week.id).first.id,
        staffId: StaffRepository(db).getAll().first.id,
        newClients: 3,
        existingClients: 2,
        log: false,
      );
      seedApplications();
      RevenueRepository(db).add(DateUtils.dateOnly(DateTime.now()), 100000);
      await pumpReports(tester);
      await openTab(tester, 'Trends');
      expect(find.text('Outlook'), findsOneWidget);
      for (final key in [
        'trend-clients',
        'trend-revenue',
        'trend-applications',
        'trend-offers',
        'trend-coes',
      ]) {
        await tester.ensureVisible(find.byKey(ValueKey(key)));
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Trends charts have a value axis, and cards can be moved', (
      tester,
    ) async {
      final weeks = WeekRepository(db);
      final week = weeks.createWeekFor(DateTime.now());
      ClientCountRepository(db).saveCount(
        dayId: weeks.getDays(week.id).first.id,
        staffId: StaffRepository(db).getAll().first.id,
        newClients: 7,
        existingClients: 4,
        log: false,
      );
      seedApplications();
      await pumpReports(tester);
      await openTab(tester, 'Trends');
      // Round steps from 0 up, whatever the day of the month.
      final clients = find.byKey(const ValueKey('trend-clients'));
      final ticks = tester
          .widgetList<Text>(
            find.descendant(
              of: clients,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Text &&
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'chart-axis-',
                    ),
              ),
            ),
          )
          .map((t) => int.parse(t.data!))
          .toList();
      expect(ticks.first, 0);
      expect(ticks.length, greaterThanOrEqualTo(3));
      final step = ticks[1] - ticks[0];
      expect([1, 2, 5].any((m) => step % m == 0), isTrue);
      for (var k = 1; k < ticks.length; k++) {
        expect(ticks[k] - ticks[k - 1], step);
      }

      Offset at(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('board-card-$id')));
      expect(at('trend-staff').dy, greaterThan(at('trend-clients').dy));
      await tester.ensureVisible(
        find.byKey(const ValueKey('board-card-trend-staff')),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('board-card-trend-staff'))),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: CardBoard.holdMs + 50));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveTo(
        tester.getTopLeft(
              find.byKey(const ValueKey('board-card-trend-clients')),
            ) +
            const Offset(40, 40),
      );
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(at('trend-staff').dy, lessThan(at('trend-clients').dy));
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });
}
