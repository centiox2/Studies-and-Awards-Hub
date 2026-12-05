import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/report_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/time_off_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// The quicker reads (History's totals in one go, the report's dates and
/// cells) give exactly what the old, slower ones gave.
void main() {
  late AppDatabase db;
  late List<int> weekIds;

  setUp(() {
    db = openInMemoryDatabase();
    final staffRepo = StaffRepository(db);
    for (var i = 0; i < 6; i++) {
      staffRepo.add('P$i');
    }
    final staff = staffRepo.getAll();
    final weeks = WeekRepository(db);
    final counts = ClientCountRepository(db);
    final off = TimeOffRepository(db);
    final now = DateTime.now();
    weekIds = [];
    // Past weeks, this week and next week (numbers typed ahead).
    for (var w = -1; w < 9; w++) {
      final week = weeks.createWeekFor(now.subtract(Duration(days: 7 * w)));
      weekIds.add(week.id);
      final days = weeks.getDays(week.id);
      for (final (di, day) in days.indexed) {
        for (final s in staff) {
          counts.saveCount(
            dayId: day.id,
            staffId: s.id,
            newClients: (s.id + di + w) % 4,
            existingClients: (s.id * 3 + w) % 5,
          );
          // Some people off; on one day of week 3, everyone.
          if ((s.id + di + w) % 7 == 0 || (w == 3 && di == 2)) {
            off.setDay(dayId: day.id, staffId: s.id, off: true);
          }
        }
      }
    }
    // A week with no counts at all.
    weekIds.add(
      weeks.createWeekFor(now.subtract(const Duration(days: 140))).id,
    );
    final revenue = RevenueRepository(db);
    for (var i = 0; i < 60; i++) {
      revenue.add(now.subtract(Duration(days: i * 3)), (i + 1) * 1000);
    }
  });
  tearDown(() => db.close());

  test('every week\'s totals at once match each week\'s own', () {
    final counts = ClientCountRepository(db);
    final all = counts.allWeekTotals();
    for (final id in weekIds) {
      final old = _oldWeekTotals(db, id);
      final one = counts.weekTotals(id);
      final batch =
          all[id] ??
          const WeekTotals(
            newClients: 0,
            existingClients: 0,
            dailyAverage: 0,
            perDay: {},
          );
      for (final t in [one, batch]) {
        expect(t.newClients, old.newClients, reason: 'week $id');
        expect(t.existingClients, old.existingClients, reason: 'week $id');
        expect(t.dailyAverage, old.dailyAverage, reason: 'week $id');
        expect(t.perDay.keys.toSet(), old.perDay.keys.toSet());
        for (final k in old.perDay.keys) {
          expect(t.perDay[k]!.newClients, old.perDay[k]!.newClients);
          expect(t.perDay[k]!.existingClients, old.perDay[k]!.existingClients);
        }
      }
    }
  });

  test('a report reads the same dates, cells and activity', () {
    final now = DateTime.now();
    final r = ReportRepository(db).report(
      now.subtract(const Duration(days: 80)),
      now.add(const Duration(days: 9)),
    );
    final rows = db.raw.select(
      'SELECT cc.staff_id AS s, cc.day_id AS d, cc.new_clients AS n, '
      'cc.existing_clients AS e, cc.updated_at AS at, wd.date AS date '
      'FROM client_counts cc JOIN work_days wd ON wd.id = cc.day_id '
      'WHERE wd.date BETWEEN ? AND ?;',
      [
        _key(now.subtract(const Duration(days: 80))),
        _key(now.add(const Duration(days: 9))),
      ],
    );
    expect(rows, isNotEmpty);
    for (final row in rows) {
      final cell = r.cellFor(row['s']! as int, row['d']! as int)!;
      expect(cell.newClients, row['n']);
      expect(cell.existingClients, row['e']);
    }
    for (final d in r.days) {
      final date =
          db.raw.select('SELECT date FROM work_days WHERE id = ?;', [
                d.dayId,
              ]).first['date']!
              as String;
      expect(d.date, DateTime.parse(date));
    }
    // Newest first, dated as DateTime.parse dates them.
    final stamps = [
      for (final row in rows)
        if ((row['n']! as int) + (row['e']! as int) > 0 &&
            db.raw.select(
              'SELECT 1 FROM staff_day_off WHERE day_id = ? AND staff_id = ?;',
              [row['d'], row['s']],
            ).isEmpty)
          DateTime.parse(row['at']! as String),
    ]..sort((a, b) => b.compareTo(a));
    expect([for (final a in r.activity) a.updatedAt], stamps);
    expect(r.lastUpdated, stamps.first);
  });

  test('revenue by day and month: every day, oldest first', () {
    final repo = RevenueRepository(db);
    final from = DateTime(2026, 2, 25);
    final to = DateTime(2026, 3, 3);
    final days = repo.daysBetween(from, to);
    expect(
      [for (final d in days) d.date],
      [for (var i = 0; i < 7; i++) DateTime(2026, 2, 25 + i)],
    );
    final months = repo.monthsBetween(
      DateTime(2025, 11, 9),
      DateTime(2026, 2, 1),
    );
    expect(
      [for (final m in months) m.date],
      [
        DateTime(2025, 11),
        DateTime(2025, 12),
        DateTime(2026),
        DateTime(2026, 2),
      ],
    );
  });
}

String _key(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The week totals as they were read before (two queries per week).
WeekTotals _oldWeekTotals(AppDatabase db, int weekId) {
  const notOff = '''
    NOT EXISTS (SELECT 1 FROM staff_day_off sdo
                WHERE sdo.day_id = cc.day_id
                  AND sdo.staff_id = cc.staff_id)''';
  final dayRows = db.raw.select(
    '''
      SELECT wd.id AS day_id, MIN(wd.date) AS date,
             COALESCE(SUM(cc.new_clients), 0) AS new_total,
             COALESCE(SUM(cc.existing_clients), 0) AS existing_total
      FROM work_days wd
      LEFT JOIN client_counts cc ON cc.day_id = wd.id
      WHERE wd.week_id = ? AND (cc.id IS NULL OR $notOff)
      GROUP BY wd.id ORDER BY MIN(wd.date);''',
    [weekId],
  );
  final today = _key(DateTime.now());
  final perDay = <int, DayTotals>{};
  var n0 = 0, e0 = 0, soFar = 0;
  for (final r in dayRows) {
    final n = r['new_total']! as int;
    final e = r['existing_total']! as int;
    perDay[r['day_id']! as int] = DayTotals(newClients: n, existingClients: e);
    n0 += n;
    e0 += e;
    if ((r['date']! as String).compareTo(today) <= 0) soFar += n + e;
  }
  final days =
      db.raw.select(
            'SELECT COUNT(*) AS c FROM work_days wd '
            'WHERE wd.week_id = ? AND wd.date <= ? AND EXISTS (SELECT 1 FROM '
            'client_counts cc WHERE cc.day_id = wd.id AND $notOff);',
            [weekId, today],
          ).first['c']!
          as int;
  return WeekTotals(
    newClients: n0,
    existingClients: e0,
    dailyAverage: days == 0 ? 0 : soFar / days,
    perDay: perDay,
  );
}
