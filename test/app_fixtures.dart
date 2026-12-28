// Sample data shared by the screenshot review and the bug sweep.
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_fake.dart';

class InitialTab extends NavTabNotifier {
  InitialTab(this.tab);
  final AppTab tab;
  @override
  AppTab build() => tab;
}

void seedSampleData(AppDatabase db) {
  final today = DateUtils.dateOnly(DateTime.now());
  final weeks = WeekRepository(db);
  final counts = ClientCountRepository(db);
  final staff = StaffRepository(db).getAll();
  for (final offset in [7, 0]) {
    final week = weeks.createWeekFor(today.subtract(Duration(days: offset)));
    for (final day in weeks.getDays(week.id)) {
      if (day.date.isAfter(today)) continue;
      for (final person in staff) {
        counts.saveCount(
          dayId: day.id,
          staffId: person.id,
          newClients: 2,
          existingClients: 3,
          log: false,
        );
      }
    }
  }
  ApplicationRepository(
    db,
  ).importCsv(File('test/fixtures/applications_sample.csv').readAsStringSync());
  RevenueRepository(db)
      .add(today, 1250000, note: 'M-Pesa · Brian Sample · UK123ABCDEFG');
}

/// The team's tasks on the Team board: open, blocked, waiting for review
/// and approved, from three people.
List<Map<String, Object?>> sampleTeamTasks() {
  final now = DateTime.now().toUtc();
  final today = DateUtils.dateOnly(DateTime.now());
  String day(int ago) =>
      today.subtract(Duration(days: ago)).toIso8601String().substring(0, 10);
  Map<String, Object?> task(
    int id,
    String who,
    String what, {
    String status = 'todo',
    String review = 'none',
    String urgency = 'normal',
    int? due,
    String blocker = '',
    String details = '',
    int hoursAgo = 2,
  }) => {
    'id': id,
    'user_id': id % 3 + 10,
    'user_name': who,
    'department_id': 1,
    'department_name': 'Applications',
    'description': what,
    'details': details,
    'status': status,
    'review': review,
    'urgency': urgency,
    'blocker': blocker,
    if (due != null) 'due_date': day(-due),
    if (review != 'none') 'report_date': day(0),
    if (review != 'none')
      'submitted_at': now.subtract(Duration(hours: hoursAgo)).toIso8601String(),
    if (review == 'approved')
      'reviewed_at': now.subtract(const Duration(hours: 1)).toIso8601String(),
  };
  return [
    task(
      21,
      'Grace Otieno',
      'Call the embassy about visa slots',
      due: 0,
      urgency: 'high',
      status: 'in_progress',
    ),
    task(22, 'Brian Kamau', 'Collect transcripts for three students', due: -1),
    task(
      23,
      'Jem Achieng',
      'Book IELTS dates for the March intake',
      due: 3,
      urgency: 'low',
    ),
    task(
      24,
      'Brian Kamau',
      'Confirm accommodation for Aisha',
      status: 'blocked',
      blocker: 'Waiting for the landlord',
      urgency: 'urgent',
    ),
    task(
      25,
      'Grace Otieno',
      'Lodged four student visas',
      status: 'done',
      review: 'submitted',
      details: 'Two for Canada, two for the UK.',
      hoursAgo: 5,
    ),
    task(
      26,
      'Jem Achieng',
      'Sent offer letters to the Nairobi group',
      status: 'done',
      review: 'submitted',
      hoursAgo: 1,
    ),
    task(
      27,
      'Brian Kamau',
      'Updated the applications tracker',
      status: 'done',
      review: 'approved',
    ),
  ];
}

/// The online calls the Daily reports page makes here: two
/// notifications, the team's tasks and the figures; anything else is
/// offline, as before.
Future<Object?> sampleReportCalls(
  String name, [
  Map<String, Object?>? p,
]) async {
  if (name == 'task_chat') return chatReply(const []);
  if (name == 'report_list') return sampleTeamTasks();
  if (name == 'report_days') return sampleReportDays(p);
  if (name == 'report_summary') {
    final today = DateUtils.dateOnly(DateTime.now())
        .toIso8601String()
        .substring(0, 10);
    return {
      'from': today,
      'to': today,
      'today': today,
      'working_days': 1,
      'status': {'todo': 2, 'in_progress': 1, 'blocked': 1, 'done': 3},
      'review': {'submitted': 2, 'approved': 1},
      'departments': [],
      'compliance': [
        {
          'id': 10,
          'full_name': 'Grace Otieno',
          'department_name': 'Applications',
          'submitted_today': true,
          'entries': 1,
          'open': 1,
        },
        {
          'id': 11,
          'full_name': 'Jem Achieng',
          'department_name': 'Applications',
          'submitted_today': true,
          'entries': 1,
          'open': 1,
        },
        {
          'id': 12,
          'full_name': 'Brian Kamau',
          'department_name': 'Applications',
          'open': 2,
        },
      ],
    };
  }
  if (name != 'report_notifications') throw Exception('offline');
  final now = DateTime.now().toUtc();
  return [
    {
      'id': 2,
      'kind': 'returned',
      'created_at': now.subtract(const Duration(minutes: 40)).toIso8601String(),
      'report_id': 5,
      'body': 'Add the passport expiry date',
      'read': false,
      'actor_name': 'Ellis',
      'task': 'Update student file for Grace Otieno',
    },
    {
      'id': 1,
      'kind': 'assigned',
      'created_at': now.subtract(const Duration(hours: 3)).toIso8601String(),
      'report_id': 4,
      'read': true,
      'actor_name': 'Ellis',
      'task': 'Prepare visa checklist for Brian Sample',
    },
  ];
}

ReportsStart sampleReportsStart({DateTime? on}) {
  final today = DateUtils.dateOnly(on ?? DateTime.now());
  return ReportsStart(
    meta: ReportsMeta(
      today: today,
      myId: 1,
      myName: 'Amina Wanjiku',
      myDepartmentId: 1,
      scope: ReportScope.all,
      canAssign: true,
      departments: const [
        Department(
          id: 1,
          name: 'Applications',
          outputs: [
            OutputField('applications_submitted', 'Applications submitted'),
            OutputField('offers_received', 'Offers received'),
          ],
        ),
      ],
      people: const [],
    ),
    badge: const ReportBadge(),
    tasks: [
      ActivityReport(
        id: 1,
        userId: 1,
        departmentId: 1,
        description: 'Follow up outstanding university application documents',
        dueDate: today,
        status: ReportStatus.inProgress,
      ),
      ActivityReport(
        id: 2,
        userId: 1,
        departmentId: 1,
        description: 'Confirm offer letter with the admissions team',
        dueDate: today.subtract(const Duration(days: 1)),
        status: ReportStatus.blocked,
        urgency: TaskUrgency.high,
        blocker: 'Waiting for confirmation',
      ),
      ActivityReport(
        id: 4,
        userId: 1,
        departmentId: 1,
        description: 'Prepare visa checklist for Brian Sample',
        dueDate: today.add(const Duration(days: 2)),
        assignedBy: 2,
        assignedByName: 'Ellis',
      ),
      ActivityReport(
        id: 5,
        userId: 1,
        departmentId: 1,
        description: 'Update student file for Grace Otieno',
        status: ReportStatus.inProgress,
        review: ReviewState.returned,
        reviewedByName: 'Ellis',
        lastReviewNote: 'Add the passport expiry date',
      ),
    ],
    submissions: [
      ActivityReport(
        id: 3,
        userId: 1,
        departmentId: 1,
        description: 'Submitted student visa application',
        date: today,
        status: ReportStatus.done,
        review: ReviewState.submitted,
        outputs: const {'applications_submitted': 1},
        submittedAt: DateTime.now(),
      ),
      ActivityReport(
        id: 6,
        userId: 1,
        departmentId: 1,
        description: 'Sent three offer letters to students',
        date: today.subtract(const Duration(days: 1)),
        status: ReportStatus.done,
        review: ReviewState.approved,
        outputs: const {'offers_received': 3},
        commentCount: 2,
      ),
    ],
  );
}

/// A few students as the online database sends them, for screenshots.
Map<String, Object?> sampleStudents({
  bool seesAll = false,
  bool messy = false,
}) {
  Map<String, Object?> one(
    String id,
    String name,
    String contact,
    int? contactId,
    String status,
    String department, {
    Map<String, Object?> more = const {},
  }) => {
    'id': id,
    'n': name,
    's': status,
    'd': department,
    'c': contact,
    'u': contactId,
    if (contactId == 1 || seesAll) 'f': 1,
    if (contactId == 1 || seesAll) 'x': more,
  };
  return {
    'version': 'v1',
    'columns': [
      for (final (n, t) in [
        ('Student Name', 'singleLineText'),
        ('Notes', 'multilineText'),
        ('POC', 'singleSelect'),
        ('Assigned department', 'singleSelect'),
        ('Status', 'singleSelect'),
        ('Whatsapp', 'checkbox'),
        ('Portal', 'checkbox'),
        ('Receipt', 'checkbox'),
        ('Application date', 'date'),
        ('Offer letter received', 'date'),
        ('Fee payment', 'date'),
        ('COE date', 'date'),
        ('Visa lodge date', 'date'),
      ])
        {
          'name': n,
          'type': t,
          if (n == 'Status')
            'choices': [
              {'name': 'Ongoing', 'color': 'cyanBright'},
              {'name': 'On hold', 'color': 'greenBright'},
              {'name': 'Visa granted', 'color': 'pinkLight2'},
              {'name': 'Refunded', 'color': 'orangeBright'},
            ],
          if (n == 'Assigned department')
            'choices': [
              {'name': 'Application- Australia', 'color': 'pinkDark1'},
              {'name': 'Documentation', 'color': 'yellowLight1'},
              {'name': 'Visa', 'color': 'orangeLight1'},
              {'name': 'Refund', 'color': 'redDark1'},
            ],
        },
    ],
    'shared': <String>[],
    'me': 1,
    'sees_all': seesAll,
    'manages': false,
    'finished': 3,
    'finished_mine': 1,
    'last_ok_at': '2026-12-06T10:00:00Z',
    'students': [
      one(
        'r1',
        'Doreen Kiptoo',
        'Admin',
        1,
        'Ongoing',
        'Application- Australia',
        more: {
          'Notes': '01/12/2026 Admin - documents sent to the university.',
          'Whatsapp': true,
          'Portal': true,
          'Application date': '2026-08-18',
          'Offer letter received': '2026-09-04',
        },
      ),
      one(
        'r2',
        'Ivy Jepchumba Bungei',
        'Admin',
        1,
        'On hold',
        'Documentation',
        more: {
          'Notes': '28/11/2026 Admin - waiting for the bank statement.',
          'Whatsapp': true,
        },
      ),
      one('r3', 'Brian Otieno', 'Jem', 11, 'Visa granted', 'Visa'),
      one('r4', 'Amina Hassan', 'Tori', 15, 'Refunded', 'Refund'),
      one('r5', 'Kevin Mutai', 'Jem', 11, 'Ongoing', 'Documentation'),
      if (messy) ...[
        // What the data check finds: a stray space, two spellings, a
        // student listed twice.
        one('r6', 'Kevin  Mutai', 'Jem', 11, 'Ongoing ', 'Documentation'),
        one('r7', 'Grace Wanjiru', 'Wesley', null, 'Ongoing', 'Visa'),
        one('r8', 'Paul Kiprop', 'Wesly', null, 'On hold', 'Visa'),
        one('r9', 'Mercy Achieng', 'Wesley', null, 'Ongoing', 'Visa'),
      ],
    ],
  };
}

/// Doreen's whole notes, newest first as the team writes them.
const sampleStudentNotes = {
  'Notes':
      '01/12/2026 Admin - documents sent to the university.\n'
      '20/11/2026 Admin - offer letter conditions explained to the student.\n'
      '04/09/2026 Admin - offer letter received.',
};

/// Who reported each working day from p_from to p_to, made up the same
/// way every time: most on time, a few late, the odd day missed or off;
/// today, about a third still to send.
Map<String, Object?> sampleReportDays(Map<String, Object?>? p) {
  final today = DateUtils.dateOnly(DateTime.now());
  final from = DateTime.parse('${p?['p_from']}');
  final to = DateTime.parse('${p?['p_to']}');
  const people = [
    (10, 'Grace Otieno', 1, 'Applications'),
    (11, 'Jem Achieng', 1, 'Applications'),
    (12, 'Brian Kamau', 1, 'Applications'),
    (13, 'Rolf Mwangi', 2, 'Admissions'),
    (14, 'Cyrus Njeri', 2, 'Admissions'),
    (15, 'Elodie Wambui', 2, 'Admissions'),
    (16, 'Peter Ochieng', 3, 'Visas'),
    (17, 'Mary Wanjiku', 3, 'Visas'),
    (18, 'Samuel Kiptoo', 3, 'Visas'),
  ];
  String key(DateTime d) => d.toIso8601String().substring(0, 10);
  return {
    'today': key(today),
    'deadline': '17:30',
    'approved': 42,
    'returned': 3,
    'people': [
      for (final (id, name, dept, deptName) in people)
        {
          'id': id,
          'name': name,
          'department_id': dept,
          'department_name': deptName,
          'days': [
            for (
              var d = from;
              !d.isAfter(to) && !d.isAfter(today);
              d = DateTime(d.year, d.month, d.day + 1)
            )
              if (d.weekday <= DateTime.friday)
                () {
                  final n = (id * 7 + d.day * 3) % 17;
                  String at(int h, int m) => DateTime(
                    d.year,
                    d.month,
                    d.day,
                    h,
                    m,
                  ).toUtc().toIso8601String();
                  if (d == today) {
                    return n % 3 == 0
                        ? {'day': key(d), 'state': 'not_yet'}
                        : {
                            'day': key(d),
                            'state': 'sent',
                            'at': at(9 + n % 7, 5 * (n % 12)),
                          };
                  }
                  if (n == 0) return {'day': key(d), 'state': 'missed'};
                  if (n == 1) return {'day': key(d), 'state': 'off'};
                  if (n == 2 || n == 3) {
                    return {
                      'day': key(d),
                      'state': 'late',
                      'at': at(18, 5 + 10 * (n - 2)),
                    };
                  }
                  return {
                    'day': key(d),
                    'state': 'sent',
                    'at': at(15 + n % 3, 5 * (n % 12)),
                  };
                }(),
          ],
        },
    ],
  };
}
