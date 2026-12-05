import 'dart:io';
import 'dart:convert';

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

/// The online calls the Daily reports side panel makes: two
/// notifications; anything else is offline, as before.
Future<Object?> _reportCalls(String name, [Map<String, Object?>? p]) async {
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
    for (final tab in AppTab.values) (tab, tab.name, []),
    (AppTab.revenue, 'revenue-all', ['All']),
    (AppTab.revenue, 'revenue-insights', ['Insights']),
    (AppTab.applications, 'applications-list', ['All applications']),
    (AppTab.applications, 'applications-table', ['Table']),
    (AppTab.reports, 'reports-details', ['Clients']),
    (AppTab.reports, 'reports-applications', ['Applications']),
    (AppTab.reports, 'reports-revenue', ['Revenue']),
    (AppTab.reports, 'reports-trends', ['Trends']),
    (AppTab.settings, 'settings-workspace', ['Workspace']),
    (AppTab.settings, 'settings-data', ['Data']),
    (AppTab.settings, 'settings-team', ['Team']),
    (AppTab.settings, 'settings-ai', ['Team']),
    (AppTab.aiSummary, 'ai-detailed-report', []),
    (AppTab.settings, 'settings-about', ['About']),
    (AppTab.settings, 'settings-diagnostics', ['Diagnostics']),
    (AppTab.dailyReports, 'daily-board', []),
    (AppTab.dailyReports, 'daily-submissions', ['Sent for review']),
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
    (AppTab.settings, 'navigation-editor', ['Customize bottom bar']),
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
        // Your day as a board (on screens wide enough for one).
        ReportBoardNotifier.byDefault = name == 'daily-board';
        addTearDown(() => ReportBoardNotifier.byDefault = false);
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
                    tab == AppTab.aiSummary ||
                    name == 'settings-ai',
              ),
              reportViewProvider.overrideWithValue(_reports()),
              dailyReportsProvider.overrideWithValue(
                DailyReportsService(_reportCalls),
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
          if (label == 'All' && size.width >= 600) label = 'All transactions';
          if (label == 'Sent for review' && size.width < 600) label = 'Sent';
          final target = label == 'Customize bottom bar'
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
            find.byKey(const ValueKey('tab-Team')).hitTestable(),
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
