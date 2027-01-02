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
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';

import '../app_fixtures.dart';
import '../inbox_fake.dart';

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

void seedBigOffice(
  AppDatabase db, {
  int applications = 1500,
  int payments = 2000,
}) {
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
  for (var i = 0; i < applications; i++) {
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
  for (var i = 0; i < payments; i++) {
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

/// Daily reports with 150 more tasks on your board (or [tasks]).
ReportsStart bigReportsStart({int tasks = 150}) {
  final base = sampleReportsStart();
  final today = base.meta.today;
  return ReportsStart(
    meta: base.meta,
    badge: base.badge,
    tasks: [
      ...base.tasks,
      for (var i = 0; i < tasks; i++)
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

/// A big table (T1 of the Tables tab): 800 records with 32 columns of all
/// kinds, as `grid_list` and `grid_read` answer. Asked again, there is
/// nothing new.
Future<Object?> bigTableCalls(String name, [Map<String, Object?>? p]) =>
    tableCalls(800, name, p);

/// The same with [records] of them.
Future<Object?> tableCalls(
  int records,
  String name, [
  Map<String, Object?>? p,
]) async {
  const kinds = [
    'text',
    'choice',
    'date',
    'number',
    'text',
    'checkbox',
    'choices',
    'long_text',
  ];
  const colours = ['tealBright', 'greenLight1', 'blueBright', 'redLight2'];
  final fields = [
    for (var i = 0; i < 32; i++)
      <String, Object?>{
        'id': 11 + i,
        'name': i == 0 ? 'Record name' : 'Column $i',
        'type': kinds[i % kinds.length],
        'options': {
          if (kinds[i % kinds.length].startsWith('choice'))
            'choices': [
              for (final (n, c) in colours.indexed)
                {'id': 's$n', 'name': 'Option number $n', 'color': c},
            ],
        },
      },
  ];
  Object? value(int r, int i) => switch (kinds[i % kinds.length]) {
    'choice' => 's${r % 4}',
    'choices' => ['s${r % 4}', 's${(r + 1) % 4}'],
    'date' => '2026-${'${r % 12 + 1}'.padLeft(2, '0')}-15',
    'number' => 50000 + r * 125.5,
    'checkbox' => r % 3 == 0 ? true : null,
    'long_text' => 'Chase the college about $r.\nSend the transcripts.',
    _ => 'Pretend words $r of column $i',
  };
  final again = p?['p_since'] != null;
  return switch (name) {
    'grid_list' => [
      {'id': 1, 'name': 'Big table', 'source': 'app', 'level': 3},
    ],
    'grid_read' => {
      'version': 5,
      'stamp': '1:3',
      'level': 3,
      'full': !again,
      'source': 'app',
      'fields': fields,
      'views': <Object?>[],
      'rows': [
        if (!again)
          for (var r = 0; r < records; r++)
            {
              'rec': 'rec${'$r'.padLeft(14, '0')}',
              'v': 5,
              'pos': r,
              'cells': {for (var i = 0; i < 32; i++) '${11 + i}': ?value(r, i)},
            },
      ],
      'gone': <Object?>[],
    },
    _ => throw UnsupportedError(name),
  };
}

/// 800 students, a third with their visa.
StudentsData manyStudents() => StudentsData.fromJson(studentsAnswer(800));

/// [count] of them, as `students_read` answers.
Map<String, Object?> studentsAnswer(int count) => {
  'version': 'v1',
  'columns': [
    {'name': 'Student Name', 'type': 'singleLineText'},
  ],
  'shared': <String>[],
  'me': 1,
  'sees_all': true,
  'manages': true,
  'students': [
    for (var i = 0; i < count; i++)
      {
        'id': 'rec$i',
        'n': 'Client ${String.fromCharCodes([97 + i % 26, 97 + i ~/ 26])}',
        's': i % 3 == 0 ? 'Visa granted' : 'Ongoing',
        'd': 'Visa',
        'c': 'Admin',
      },
  ],
};

/// Who is signed in while the app is timed and weighed. Without an account
/// there is no Inbox, and Tables shows nothing.
class PerfPerson extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'somebody',
    fullName: 'Somebody',
    role: UserRole.admin,
  );
}

/// The Inbox of [PerfPerson], with made-up chats.
final perfInbox = InboxService(sampleInbox().call);
