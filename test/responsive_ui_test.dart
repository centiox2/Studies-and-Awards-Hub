import 'dart:io';
import 'dart:convert';

import 'package:client_tracker/services/student_history.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';
import 'ai_summary_test.dart' show templateFixture;

import 'package:client_tracker/services/ai_summary_service.dart';

class _InitialTab extends NavTabNotifier {
  _InitialTab(this.tab);
  final AppTab tab;
  @override
  AppTab build() => tab;
}

void _seed(AppDatabase db) {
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
List<Map<String, Object?>> _teamTasks() {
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
      'Joy Achieng',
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
      'Joy Achieng',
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
Future<Object?> _reportCalls(String name, [Map<String, Object?>? p]) async {
  if (name == 'report_list') return _teamTasks();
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
          'full_name': 'Joy Achieng',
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

ReportsStart _reports() {
  final today = DateUtils.dateOnly(DateTime.now());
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

void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable)
            .parent
            .parent
            .parent
            .parent
            .parent
            .path;
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await icons.load();
  });

  final views = <(AppTab, String, List<String>)>[
    // News is online-only (it would open Overview here); news_test.dart
    // captures it instead.
    for (final tab in AppTab.values)
      if (tab != AppTab.news) (tab, tab.name, []),
    (AppTab.revenue, 'revenue-all', ['All']),
    (AppTab.revenue, 'revenue-insights', ['Insights']),
    (AppTab.applications, 'applications-list', ['All applications']),
    (AppTab.applications, 'applications-table', ['Table']),
    // Table is for wider screens; phones keep the list.
    (AppTab.students, 'students-table', ['Table']),
    (AppTab.students, 'students-workload', ['Workload']),
    (AppTab.students, 'students-check', ['Check data']),
    (AppTab.reports, 'reports-details', ['Clients']),
    (AppTab.reports, 'reports-applications', ['Applications']),
    (AppTab.reports, 'reports-revenue', ['Revenue']),
    (AppTab.reports, 'reports-trends', ['Trends']),
    (AppTab.reports, 'reports-students', ['Students']),
    (AppTab.settings, 'settings-business', ['Business']),
    (AppTab.settings, 'settings-appearance', ['Appearance']),
    (AppTab.settings, 'settings-data', ['Data']),
    (AppTab.settings, 'settings-people', ['People']),
    (AppTab.settings, 'settings-ai', ['Connections']),
    (AppTab.aiSummary, 'ai-detailed-report', []),
    (AppTab.settings, 'settings-help', ['Help']),
    (AppTab.dailyReports, 'daily-board', []),
    (AppTab.dailyReports, 'daily-team-board', ['Team board']),
    (AppTab.dailyReports, 'task-form-dialog', ['More details']),
    (
      AppTab.dailyReports,
      'daily-task-detail',
      ['Follow up outstanding university application documents'],
    ),
    (AppTab.history, 'new-week-dialog', ['New week']),
    (AppTab.home, 'report-staff-dialog', ['Ellis']),
    (AppTab.todo, 'todo-history', ['History']),
    (AppTab.applications, 'application-details', ['Brian Sample']),
    (AppTab.students, 'student-details', ['Doreen Kiptoo']),
    // The menu: the sidebar opened (desktop), or More (phones).
    (AppTab.students, 'menu', ['menu']),
    (
      AppTab.settings,
      'navigation-editor',
      ['Appearance', 'Customize bottom bar'],
    ),
    (AppTab.home, 'overview-empty', []),
  ];
  for (final (mode, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('tablet', const Size(820, 1180), 1.0),
    ('phone', const Size(390, 844), 1.0),
    ('small', const Size(360, 740), 1.0),
    ('large-text', const Size(390, 844), 1.3),
    ('max-text', const Size(320, 680), 2.0),
    ('dark', const Size(1440, 1000), 1.0),
    ('phone-dark', const Size(390, 844), 1.0),
    ('landscape', const Size(740, 390), 1.0),
  ]) {
    for (final (tab, name, steps) in views) {
      testWidgets('$name at $mode has no layout errors', (tester) async {
        final previousErrorHandler = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exceptionAsString().contains('overflow')) {
            debugPrint(details.toString());
          }
          previousErrorHandler?.call(details);
        };
        addTearDown(() => FlutterError.onError = previousErrorHandler);
        final today = DateUtils.dateOnly(DateTime.now());
        SharedPreferences.setMockInitialValues({
          // Both themes are reviewed, whatever the app's default.
          'themeMode': mode.contains('dark')
              ? ThemeMode.dark.index
              : ThemeMode.light.index,
          'todo_list_device': jsonEncode({
            'team': 'Applications',
            'team_id': 1,
            'items': [
              for (final item in [
                TodoItem(
                  id: 1,
                  title: 'Call the embassy about visa documents',
                  day: today,
                  starred: true,
                ),
                TodoItem(
                  id: 2,
                  title: 'Confirm outstanding university offer letters',
                  day: today,
                  due: today.subtract(const Duration(days: 1)),
                ),
                TodoItem(
                  id: 3,
                  title: 'Prepare the department weekly performance summary',
                  day: today,
                  team: true,
                ),
              ])
                item.toJson(),
            ],
          }),
        });
        final db = openInMemoryDatabase();
        addTearDown(db.close);
        if (name != 'overview-empty') _seed(db);
        if (name == 'report-staff-dialog') {
          // The same name appears in the staff card and Latest Updates.
          db.raw.execute(
            'UPDATE client_counts SET updated_at = CASE WHEN staff_id = '
            '(SELECT id FROM staff WHERE name = ?) THEN ? ELSE ? END;',
            [
              'Ellis',
              today.toIso8601String(),
              today.subtract(const Duration(days: 1)).toIso8601String(),
            ],
          );
        }
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        tester.platformDispatcher.platformBrightnessTestValue =
            mode.contains('dark') ? Brightness.dark : Brightness.light;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              adminSessionProvider.overrideWith(SignedInSession.new),
              navTabProvider.overrideWith(() => _InitialTab(tab)),
              accountsEnabledProvider.overrideWithValue(
                tab == AppTab.dailyReports ||
                    tab == AppTab.students ||
                    name == 'reports-students' ||
                    tab == AppTab.aiSummary ||
                    name == 'settings-ai',
              ),
              reportViewProvider.overrideWithValue(_reports()),
              dailyReportsProvider.overrideWithValue(
                DailyReportsService(_reportCalls),
              ),
              studentsProvider.overrideWithValue(
                StudentsService(
                  (call, [params]) async => call == 'students_notes'
                      ? _studentNotes
                      : _students(
                          seesAll: name == 'students-workload',
                          messy: name == 'students-check',
                        ),
                ),
              ),
              // Three weeks of recorded stages (made up, for the picture).
              studentStageHistoryProvider.overrideWith(
                (ref) async => [
                  for (var i = 0; i < 15; i++)
                    StudentStageDay(DateTime(2026, 11, 16 + i + (i ~/ 5) * 2), {
                      StudentStage.active: 250 + i * 2,
                      StudentStage.hold: 190 - i,
                      StudentStage.granted: 1 + i ~/ 6,
                      StudentStage.closed: 105 + i ~/ 2,
                    }),
                ],
              ),
              aiSummaryAccessProvider.overrideWith((ref) async => true),
              aiSummariesProvider.overrideWith(
                (ref) async => templateFixture(),
              ),
              aiSummarySettingsProvider.overrideWith(
                (ref) async => {
                  'enabled': false,
                  'configured': false,
                  'model': 'gemini-3.8-flash',
                  'users': [],
                },
              ),
            ],
            child: const ClientTrackerApp(),
          ),
        );
        await tester.pumpAndSettle();
        for (var label in steps) {
          if (name == 'students-table' && size.width < 600) break;
          if (label == 'All' && size.width >= 600) label = 'All transactions';
          if (label == 'Team board' && size.width < 600) label = 'Team';
          final target = label == 'menu'
              ? (find.byKey(const ValueKey('sidebar-expand')).evaluate().isEmpty
                    ? find.text('More')
                    : find.byKey(const ValueKey('sidebar-expand')))
              : label == 'Customize bottom bar'
              ? find.byKey(const ValueKey('customize-navigation'))
              // A task's title, after its urgency bars.
              : name == 'daily-task-detail'
              ? find.textContaining(label, findRichText: true).last
              : tab == AppTab.settings
              ? find.byKey(ValueKey('settings-cat-${label.toLowerCase()}'))
              : tab == AppTab.todo
              ? find.byKey(const ValueKey('todo-history'))
              : tab == AppTab.reports
              ? find.descendant(
                  of: find.byKey(const ValueKey('reports-view')),
                  matching: find.text(label),
                )
              : name == 'report-staff-dialog'
              ? find.descendant(
                  of: find.byKey(const ValueKey('quick-client-activity')),
                  matching: find.text(label),
                )
              : find.text(label).last;
          if (tab == AppTab.students && label != 'menu') {
            // The list builds rows as they scroll into view.
            await tester.scrollUntilVisible(
              find.text(label),
              300,
              scrollable: find
                  .descendant(
                    of: find.byKey(const ValueKey('students-list')),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          }
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          if (name == 'report-staff-dialog') {
            expect(target.hitTestable(), findsOneWidget);
          }
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
        if (name == 'home') {
          expect(
            find.text('Call the embassy about visa documents'),
            findsOneWidget,
          );
          expect(
            find.text('Confirm outstanding university offer letters'),
            findsOneWidget,
          );
          expect(
            find.text('Prepare the department weekly performance summary'),
            findsOneWidget,
          );
          expect(find.text('Recent weeks'), findsNothing);
          expect(find.text('Staff performance'), findsNothing);
        }
        if (name == 'settings-ai') {
          await tester.ensureVisible(find.text('AI daily summary'));
          await tester.pumpAndSettle();
        }
        if (name == 'dailyReports' && mode == 'max-text') {
          expect(
            find
                .byKey(
                  ValueKey(size.width < 600 ? 'tab-Team' : 'tab-Team board'),
                )
                .hitTestable(),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        if (mode == 'max-text' && (name == 'staff' || name == 'history')) {
          final heading = name == 'staff'
              ? find.text('Team')
              : find.textContaining(RegExp(r'^[A-Za-z]+ [0-9]{4}$')).first;
          final paragraph = tester.renderObject<RenderParagraph>(heading);
          final firstWord = paragraph.text.toPlainText().split(' ').first;
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: firstWord.length),
          );
          expect(
            boxes.map((box) => box.top).toSet(),
            hasLength(1),
            reason: 'The count beside the title must not split a word across lines.',
          );
        }
        if (name == 'report-staff-dialog') {
          final caption = find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Average per day worked'),
          );
          expect(caption, findsOneWidget);
          expect(
            tester.renderObject<RenderParagraph>(caption).didExceedMaxLines,
            isFalse,
          );
        }
        if (name == 'new-week-dialog') {
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(find.text('Change week'), findsOneWidget);
        }
        if (name == 'application-details') {
          final status = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Awaiting offer letter'),
          );
          expect(
            tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
            isFalse,
            reason: 'The full application status must remain readable.',
          );
        }
        if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-$name.png'),
          );
        }
        // Exercise the remainder of each page, including controls below the fold.
        final scrollables = find.byType(Scrollable);
        var scrolled = false;
        for (final element in scrollables.evaluate().toList()) {
          if (!element.mounted) continue;
          final state = (element as StatefulElement).state as ScrollableState;
          if (state.position.axis == Axis.vertical &&
              state.position.maxScrollExtent > 0) {
            state.position.jumpTo(state.position.maxScrollExtent);
            scrolled = true;
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }
        if (scrolled && Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-$name-end.png'),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}

/// A few students as the online database sends them, for screenshots.
Map<String, Object?> _students({bool seesAll = false, bool messy = false}) {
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
      one('r3', 'Brian Otieno', 'Joy', 11, 'Visa granted', 'Visa'),
      one('r4', 'Amina Hassan', 'Tina', 15, 'Refunded', 'Refund'),
      one('r5', 'Kevin Mutai', 'Joy', 11, 'Ongoing', 'Documentation'),
      if (messy) ...[
        // What the data check finds: a stray space, two spellings, a
        // student listed twice.
        one('r6', 'Kevin  Mutai', 'Joy', 11, 'Ongoing ', 'Documentation'),
        one('r7', 'Grace Wanjiru', 'Whitney', null, 'Ongoing', 'Visa'),
        one('r8', 'Paul Kiprop', 'Witney', null, 'On hold', 'Visa'),
        one('r9', 'Mercy Achieng', 'Whitney', null, 'Ongoing', 'Visa'),
      ],
    ],
  };
}

/// Doreen's whole notes, newest first as the team writes them.
const _studentNotes = {
  'Notes':
      '01/12/2026 Admin - documents sent to the university.\n'
      '20/11/2026 Admin - offer letter conditions explained to the student.\n'
      '04/09/2026 Admin - offer letter received.',
};
