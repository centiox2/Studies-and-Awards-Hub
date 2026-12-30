import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/student_history.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/detail_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_summary_test.dart' show templateFixture;
import 'app_fixtures.dart';
import 'test_helpers.dart';

/// Opening another tab of a page changes what's under the tabs and nothing
/// else: the row stays exactly where it was.
void main() {
  for (final (size, touch) in [
    (const Size(1440, 900), false),
    (const Size(1100, 800), false),
    (const Size(820, 1180), true),
  ]) {
    for (final (tab, row, labels) in [
      (AppTab.dailyReports, 'section-tabs', ['To-do', 'Team', 'Insights']),
      (
        AppTab.home,
        'section-tabs',
        ['Clients', 'Applications', 'Revenue', 'Students', 'Trends'],
      ),
      (AppTab.week, 'section-tabs', ['Past weeks']),
      (AppTab.revenue, 'revenue-view', ['All transactions', 'Insights']),
      (AppTab.applications, 'applications-view', ['All applications', 'Table']),
      (AppTab.students, 'students-tabs', ['All students', 'Quick view']),
    ]) {
      testWidgets('${tab.name} at ${size.width.round()}: the tabs stay put', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final db = openInMemoryDatabase();
        addTearDown(db.close);
        seedSampleData(db);
        TouchScreen.enabled = touch;
        addTearDown(() => TouchScreen.enabled = false);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              adminSessionProvider.overrideWith(SignedInSession.new),
              navTabProvider.overrideWith(() => InitialTab(tab)),
              accountsEnabledProvider.overrideWithValue(true),
              reportViewProvider.overrideWithValue(sampleReportsStart()),
              dailyReportsProvider.overrideWithValue(
                DailyReportsService(sampleReportCalls),
              ),
              studentsProvider.overrideWithValue(
                StudentsService(
                  (call, [params]) async => call == 'students_notes'
                      ? sampleStudentNotes
                      : sampleStudents(seesAll: true, messy: false),
                ),
              ),
              studentStageHistoryProvider.overrideWith((ref) async => []),
              aiSummaryAccessProvider.overrideWith((ref) async => true),
              aiSummariesProvider.overrideWith(
                (ref) async => templateFixture(),
              ),
            ],
            child: const ClientTrackerApp(),
          ),
        );
        await tester.pumpAndSettle();
        final tabs = find.byKey(ValueKey(row));
        final before = tester.getRect(tabs);
        final opened = <String>[];
        for (final label in labels) {
          final to = find.descendant(
            of: tabs,
            matching: find.byKey(ValueKey('tab-$label')),
          );
          // One this size doesn't have.
          if (to.evaluate().isEmpty) continue;
          // (It scrolls the page too, so only when the tab is out of sight.)
          if (to.hitTestable().evaluate().isEmpty) {
            await tester.ensureVisible(to);
          }
          await tester.tap(to);
          // Not once on the way there either.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          expect(tester.getRect(tabs), before, reason: '$label, opening');
          await tester.pumpAndSettle();
          expect(tester.getRect(tabs), before, reason: label);
          opened.add(label);
        }
        expect(opened, isNotEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
