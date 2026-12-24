import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/report_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/dashboard/dashboard_screen.dart'
    show moneyDeltaVsLast;
import 'package:client_tracker/screens/reports/reports_screen.dart';
import 'package:client_tracker/widgets/clarity.dart' show DeltaTone;
import 'package:flutter_test/flutter_test.dart';

/// The figures the code review found off: comparisons, short money, the
/// money in a week's file, averages with numbers typed ahead.
void main() {
  group('the period before', () {
    test('a finished month is compared with the whole month before', () {
      final (from, to) = previousReportRange(ReportPeriod.month, (
        DateTime(2026, 2, 1),
        DateTime(2026, 2, 28),
      ), today: DateTime(2026, 3, 10));
      expect(from, DateTime(2026, 1, 1));
      expect(to, DateTime(2026, 1, 31));
    });

    test('a running month is compared up to the same day', () {
      final (from, to) = previousReportRange(ReportPeriod.month, (
        DateTime(2026, 3, 1),
        DateTime(2026, 3, 31),
      ), today: DateTime(2026, 3, 10));
      expect(from, DateTime(2026, 2, 1));
      expect(to, DateTime(2026, 2, 10));
    });

    test('against last year, a finished February has all of its days', () {
      final (from, to) = previousReportRange(
        ReportPeriod.month,
        (DateTime(2025, 2, 1), DateTime(2025, 2, 28)),
        today: DateTime(2026, 3, 10),
        vsLastYear: true,
      );
      expect(from, DateTime(2024, 2, 1));
      expect(to, DateTime(2024, 2, 29));
    });
  });

  test('a Monday–Friday week file has the weekend money too', () {
    // 2026-12-14 is a Monday.
    expect(
      moneyEnd(DateTime(2026, 12, 14), DateTime(2026, 12, 18)),
      DateTime(2026, 12, 20),
    );
    // A whole week, a month or a single day: as they are.
    expect(
      moneyEnd(DateTime(2026, 12, 14), DateTime(2026, 12, 20)),
      DateTime(2026, 12, 20),
    );
    expect(
      moneyEnd(DateTime(2026, 12, 1), DateTime(2026, 12, 31)),
      DateTime(2026, 12, 31),
    );
    expect(
      moneyEnd(DateTime(2026, 12, 18), DateTime(2026, 12, 18)),
      DateTime(2026, 12, 18),
    );
  });

  test('a month still running is told apart', () {
    expect(bucketRunning(DateTime(2026, 12), DateTime(2026, 12, 16)), isTrue);
    expect(bucketRunning(DateTime(2026, 11), DateTime(2026, 12, 16)), isFalse);
    expect(bucketRunning(DateTime(2027, 1), DateTime(2026, 12, 16)), isFalse);
  });

  test('short money: refunds keep their sign, no "1000k"', () {
    expect(formatMoneyShort(4570000, 'KSh'), 'KSh 45.7k');
    expect(formatMoneyShort(-250000, 'KSh'), 'KSh -2.5k');
    expect(formatMoneyShort(-50000, 'KSh'), 'KSh -500');
    expect(formatMoneyShort(99995000, 'KSh'), 'KSh 1M');
    expect(formatMoneyShort(99950, 'KSh'), 'KSh 1k');
    expect(formatMoneyShort(120000000, 'KSh'), 'KSh 1.2M');
    expect(formatMoneyShort(-120000000, 'KSh'), 'KSh -1.2M');
  });

  test('the money change reads as money, a percentage only from above 0', () {
    expect(moneyDeltaVsLast(5000000, 4000000, 'KSh', vs: 'last month'), (
      '↑ KSh 10,000 (25%) vs last month',
      DeltaTone.up,
    ));
    expect(moneyDeltaVsLast(1000000, -500000, 'KSh', vs: 'last month'), (
      '↑ KSh 15,000 vs last month',
      DeltaTone.up,
    ));
    expect(
      moneyDeltaVsLast(300000, 300000, 'KSh', vs: 'last month').$1,
      'Same as last month',
    );
  });

  group('with a database', () {
    late AppDatabase db;
    setUp(() => db = openInMemoryDatabase());
    tearDown(() => db.close());

    test('monthly money keeps to the range asked for', () {
      final repo = RevenueRepository(db);
      repo.add(DateTime(2026, 1, 5), 100000);
      repo.add(DateTime(2026, 1, 20), 200000);
      repo.add(DateTime(2026, 4, 10), 300000);
      repo.add(DateTime(2026, 4, 25), 400000);
      final months = repo.monthsBetween(
        DateTime(2026, 1, 15),
        DateTime(2026, 4, 20),
      );
      expect([for (final m in months) m.totalCents], [200000, 0, 0, 300000]);
    });

    test('refunds are not counted as payments in a comparison', () {
      final repo = RevenueRepository(db);
      final day = DateTime(2026, 11, 2);
      repo.add(day, 100000);
      repo.add(day, 50000);
      repo.add(day, -30000);
      final figures = compareFigures(
        ReportRepository(db).report(day, day),
        money: repo.entriesBetween(day, day),
      );
      expect(figures.payments, 2);
      expect(figures.revenueCents, 120000);
    });

    test('numbers typed ahead on a future day stay out of averages', () {
      final staff = StaffRepository(db)..add('Tori Review');
      final tori = staff.getAll().singleWhere((s) => s.name == 'Tori Review');
      final weeks = WeekRepository(db);
      final counts = ClientCountRepository(db);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // Today and a day well ahead, in their own weeks if need be.
      final ahead = today.add(const Duration(days: 14));
      for (final d in [today, ahead]) {
        final week = weeks.createWeekFor(d);
        final day = weeks
            .getDays(week.id)
            .where((x) => x.date.weekday == d.weekday)
            .firstOrNull;
        if (day == null) continue;
        counts.saveCount(
          dayId: day.id,
          staffId: tori.id,
          newClients: d == today ? 4 : 40,
          existingClients: 0,
        );
      }
      // At a weekend today has no tracker day: nothing to average.
      if (today.weekday > DateTime.friday) return;
      final r = ReportRepository(db).report(today, ahead);
      expect(r.total, 44, reason: 'totals still show everything entered');
      expect(r.dailyAverage, 4);
      expect(r.staff.singleWhere((s) => s.staffId == tori.id).dailyAverage, 4);
      expect(r.months.first.dailyAverage, 4);
    });
  });
}
