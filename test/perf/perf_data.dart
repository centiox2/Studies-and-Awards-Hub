// A big office's worth of pretend data, for timing the app: half a year of
// tracker counts, 1,500 applications, 2,000 payments and 150 extra tasks.
// Shared by test/perf (debug timings) and integration_test (the real app).
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';

import '../app_fixtures.dart';

const _header =
    'Student name,RTO name,Country,Doc submit date,App submitted date,'
    'Offer letter received date,COE issue date,Status,Assignee,To do list,'
    'Follow up update,Compliance and Verification Tracker (Student name),'
    'Compliance and Verification Tracker (RTO name),GSR/SOP Tracker,'
    'Application Conversion Tracker,Application Conversion Tracker 2';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

void seedBigOffice(AppDatabase db) {
  final today = DateUtils.dateOnly(DateTime.now());
  final weeks = WeekRepository(db);
  final counts = ClientCountRepository(db);
  final staff = StaffRepository(db).getAll();
  for (var w = 26; w >= 0; w--) {
    final week = weeks.createWeekFor(today.subtract(Duration(days: 7 * w)));
    for (final day in weeks.getDays(week.id)) {
      if (day.date.isAfter(today)) continue;
      for (final person in staff) {
        counts.saveCount(
          dayId: day.id,
          staffId: person.id,
          newClients: (day.date.day + person.id) % 5,
          existingClients: (day.date.day * person.id) % 7,
          log: false,
        );
      }
    }
  }
  const countries = ['Australia', 'Canada', 'UK', 'USA', 'Ireland'];
  const statuses = [
    'Statement building',
    'Application submitted',
    'Offer received',
    'COE issued',
    'On hold',
  ];
  String date(DateTime d) => '"${_months[d.month - 1]} ${d.day}, ${d.year}"';
  final rows = StringBuffer(_header)..writeln();
  for (var i = 0; i < 1500; i++) {
    final doc = today.subtract(Duration(days: i % 300 + 20));
    final app = doc.add(const Duration(days: 7));
    final offer = i % 3 == 0 ? date(app.add(const Duration(days: 14))) : '';
    rows.writeln(
      'Student $i,RTO ${i % 40},${countries[i % 5]},${date(doc)},'
      '${date(app)},$offer,,${statuses[i % 5]},Staff ${i % 6},'
      '"Call back about the documents",'
      '"${_plain(today.subtract(Duration(days: i % 30)))} - spoke to the '
      'student",,,,,',
    );
  }
  ApplicationRepository(db).importCsv(rows.toString());
  final revenue = RevenueRepository(db);
  for (var i = 0; i < 2000; i++) {
    revenue.add(
      today.subtract(Duration(days: i % 365)),
      50000 + (i * 997) % 400000,
      note: 'M-Pesa · Client $i · UK${100000 + i}',
    );
  }
}

/// A day as written inside a note: 03/11/2026.
String _plain(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/'
    '${d.month.toString().padLeft(2, '0')}/${d.year}';

/// Daily reports with 150 more tasks on your board.
ReportsStart bigReportsStart() {
  final base = sampleReportsStart();
  final today = base.meta.today;
  return ReportsStart(
    meta: base.meta,
    badge: base.badge,
    tasks: [
      ...base.tasks,
      for (var i = 0; i < 150; i++)
        ActivityReport(
          id: 1000 + i,
          userId: 1,
          departmentId: 1,
          description: 'Follow up student $i about their documents',
          details: 'Ask for the passport copy and the transcripts.',
          dueDate: today.add(Duration(days: i % 9 - 3)),
          status: ReportStatus.values[i % 3],
        ),
    ],
    submissions: base.submissions,
  );
}
