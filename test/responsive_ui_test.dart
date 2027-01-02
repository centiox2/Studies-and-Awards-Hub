import 'dart:io';
import 'dart:convert';

import 'package:client_tracker/services/student_history.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/app_dialog.dart';
import 'package:client_tracker/widgets/detail_pane.dart';
import 'package:client_tracker/widgets/phone_bits.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';
import 'ai_summary_test.dart' show templateFixture;

import 'package:client_tracker/services/ai_summary_service.dart';

/// A record's window, or on a phone its page.
final detailsWindow = find.byWidgetPredicate(
  (w) => w is Dialog || w is PhonePageFrame,
);

void main() {
  setUpAll(() async {
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-400.ttf'))).load();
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
    (AppTab.students, 'students-quick', ['Quick view']),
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
    (AppTab.settings, 'settings-updates', ['Updates']),
    (AppTab.dailyReports, 'daily-board', []),
    (AppTab.dailyReports, 'daily-board-view', ['Board']),
    (AppTab.dailyReports, 'daily-week-view', ['Board', 'Week']),
    (AppTab.dailyReports, 'daily-team-board', ['Team', 'People']),
    (AppTab.dailyReports, 'daily-team-tasks', ['Team', 'Tasks']),
    (AppTab.dailyReports, 'daily-reporting', ['Insights']),
    (AppTab.dailyReports, 'task-form-dialog', ['New task']),
    (
      AppTab.dailyReports,
      'daily-task-detail',
      ['Follow up outstanding university application documents'],
    ),
    (
      AppTab.dailyReports,
      'daily-task-returned',
      ['Update student file for Grace Otieno'],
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
      ['Appearance', 'Change the bottom bar'],
    ),
    (AppTab.home, 'overview-empty', []),
  ];
  for (final (mode, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('tablet', const Size(820, 1180), 1.0),
    // A tablet with a bigger text size (as some Android tablets come).
    ('tablet-large-text', const Size(820, 1180), 1.3),
    // An Android tablet held upright (Galaxy Tab S10 FE: 1440 px across at
    // 2× is 720), with Samsung's slightly bigger text, in the dark.
    ('tablet-portrait-dark', const Size(720, 1152), 1.15),
    ('phone', const Size(390, 844), 1.0),
    ('small', const Size(360, 740), 1.0),
    ('large-text', const Size(390, 844), 1.3),
    ('max-text', const Size(320, 680), 2.0),
    ('dark', const Size(1440, 1000), 1.0),
    ('phone-dark', const Size(390, 844), 1.0),
    ('landscape', const Size(740, 390), 1.0),
    // A 3000×2000 screen at Windows' usual 200% scaling: laid out at
    // 1500×1000, drawn at double density.
    ('hi-res', const Size(3000, 2000), 1.0),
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
        if (name != 'overview-empty') seedSampleData(db);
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
        // Phones and tablets are used with a finger, as main() says there.
        TouchScreen.enabled = !const {
          'desktop',
          'dark',
          'hi-res',
        }.contains(mode);
        addTearDown(() => TouchScreen.enabled = false);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = mode == 'hi-res' ? 2 : 1;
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
              navTabProvider.overrideWith(
                () => InitialTab(tab == AppTab.staff ? AppTab.settings : tab),
              ),
              accountsEnabledProvider.overrideWithValue(
                tab == AppTab.start ||
                    tab == AppTab.dailyReports ||
                    tab == AppTab.students ||
                    name == 'reports-students' ||
                    tab == AppTab.aiSummary ||
                    name == 'settings-ai',
              ),
              reportViewProvider.overrideWithValue(sampleReportsStart()),
              dailyReportsProvider.overrideWithValue(
                DailyReportsService(sampleReportCalls),
              ),
              studentsProvider.overrideWithValue(
                StudentsService(
                  (call, [params]) async => call == 'students_notes'
                      ? sampleStudentNotes
                      : sampleStudents(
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
        // A part of Settings: opened the way the app does.
        if (tab == AppTab.staff) await openView(tester, tab);
        for (var label in steps) {
          // Phones have no table (the list instead).
          if ((name == 'students-table' || name == 'applications-table') &&
              size.width < 600) {
            break;
          }
          if (label == 'All' && size.width >= 600) label = 'All transactions';
          // Phones choose the view of Tasks from its one line.
          if (size.width < 600 &&
              (tab == AppTab.todo ||
                  tab == AppTab.dailyReports &&
                      const {
                        'Board',
                        'Week',
                        'People',
                        'Tasks',
                      }.contains(label))) {
            await tester.tap(
              find.descendant(
                of: find.byWidgetPredicate((w) => w is PhoneChoice),
                matching: find.byIcon(Icons.expand_more),
              ),
            );
            await tester.pumpAndSettle();
            label =
                const {'Board': 'Everything', 'Tasks': 'To review'}[label] ??
                label;
          }
          // Phones keep the Students tools behind ⋯: open it first.
          // (At large text it's below the fold: scroll the list to it.)
          // Tablets held upright too, with the table.
          final upright = size.width < 900 && size.height > size.width;
          final inMenu =
              tab == AppTab.students &&
              (size.width < 600 || upright) &&
              const {'Workload', 'Check data', 'Table'}.contains(label);
          if (inMenu && label == 'Table') label = 'Show as a table';
          if (inMenu) {
            await tester.scrollUntilVisible(
              find.byType(PhoneMoreMenu),
              300,
              scrollable: find
                  .descendant(
                    of: find.byKey(const ValueKey('students-list')),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            await tester.pumpAndSettle();
            await tester.tap(find.byType(PhoneMoreMenu).first);
            await tester.pumpAndSettle();
          }
          final target = label == 'menu'
              ? (find.byKey(const ValueKey('sidebar-expand')).evaluate().isEmpty
                    ? find.text('More')
                    : find.byKey(const ValueKey('sidebar-expand')))
              : label == 'Change the bottom bar'
              ? find.byKey(const ValueKey('customize-navigation'))
              // A task's title, after its urgency bars.
              : name == 'daily-task-detail' || name == 'daily-task-returned'
              ? find.textContaining(label, findRichText: true).last
              : tab == AppTab.settings
              ? find.byKey(ValueKey('settings-cat-${label.toLowerCase()}'))
              : tab == AppTab.todo
              ? find.byKey(const ValueKey('todo-history'))
              : tab == AppTab.reports
              ? find.descendant(
                  of: find.byKey(const ValueKey('section-tabs')),
                  matching: find.text(label),
                )
              : name == 'report-staff-dialog'
              ? find.descendant(
                  of: find.byKey(const ValueKey('quick-client-activity')),
                  matching: find.text(label),
                )
              : find.text(label).last;
          if (tab == AppTab.students && label != 'menu' && !inMenu) {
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
          if (label == 'New week' && find.text(label).evaluate().isEmpty) {
            // Phones have it in the calendar's menu.
            await tester.tap(find.byKey(const ValueKey('week-picker')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('new-week-menu')));
            await tester.pumpAndSettle();
            continue;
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
          // The tabs scroll sideways: the third is a swipe away.
          final team = find.byKey(const ValueKey('tab-Team'));
          await tester.ensureVisible(team);
          await tester.pumpAndSettle();
          expect(team.hitTestable(), findsOneWidget);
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
            of: detailsWindow,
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
            of: detailsWindow,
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
