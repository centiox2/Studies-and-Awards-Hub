import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'test_helpers.dart';

/// Every Daily reports list of names (helpers, students, who it's for, who
/// to give it to): it opens right against its field, above it when there's
/// more room above, and stays on screen, on a computer, a phone and in
/// dark mode. (The helpers list used to float at the top of the panel.)
///
/// UI_REVIEW_CAPTURE=1 … --update-goldens saves tool/shots/pickers/*.png.
void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  setUpAll(() async {
    if (!capture) return;
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  ReportsStart start() {
    final base = sampleReportsStart();
    final m = base.meta;
    return ReportsStart(
      meta: ReportsMeta(
        today: m.today,
        myId: m.myId,
        myName: m.myName,
        myDepartmentId: m.myDepartmentId,
        scope: m.scope,
        departments: m.departments,
        people: [
          for (final (i, n) in const [
            'Bernard Achieng',
            'Conrad Mutua',
            'Cyrus Njeri',
            'Denzel Omondi',
            'Elodie Wambui',
            'Ivo Kiprop',
            'Jem Achieng',
            'Ellis Ndegwa',
            'Grace Otieno',
            'Brian Kamau',
          ].indexed)
            ReportPerson(id: i + 2, fullName: n, departmentId: 1),
        ],
        canAssign: true,
        heads: m.heads,
        deadlineMinute: m.deadlineMinute,
        mentionable: const [
          MentionPerson(9, 'Ellis Ndegwa', 'ellis'),
          MentionPerson(10, 'Grace Otieno', 'grace'),
          MentionPerson(11, 'Brian Kamau', 'brian'),
        ],
      ),
      badge: base.badge,
      tasks: base.tasks,
      submissions: base.submissions,
    );
  }

  Future<void> pump(WidgetTester tester, Size size, {bool dark = false}) async {
    SharedPreferences.setMockInitialValues({if (dark) 'theme_mode': 'dark'});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (dark) {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(start()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key)).first;
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// The list [list] is against [field] (just under or just above it)
  /// and wholly on screen.
  void besideField(WidgetTester tester, Finder list, Finder field, Size size) {
    expect(list, findsOneWidget);
    final l = tester.getRect(list);
    final f = tester.getRect(field);
    final under = (l.top - f.bottom).abs() <= 8;
    final over = (f.top - l.bottom).abs() <= 8;
    expect(
      under || over,
      isTrue,
      reason: 'list $l should touch field $f (above or below)',
    );
    expect(l.top, greaterThanOrEqualTo(0));
    expect(l.left, greaterThanOrEqualTo(0));
    expect(l.right, lessThanOrEqualTo(size.width));
    expect(l.bottom, lessThanOrEqualTo(size.height));
    expect((l.left - f.left).abs(), lessThan(2), reason: 'lined up');
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (!capture) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/pickers/$name.png'),
    );
  }

  const desktop = Size(1440, 900);
  const phone = Size(390, 844);

  for (final (mode, size, dark) in [
    ('desktop', desktop, false),
    ('phone', phone, false),
    ('dark', desktop, true),
  ]) {
    testWidgets('$mode: helpers in the task panel', (tester) async {
      await pump(tester, size, dark: dark);
      await tapKey(tester, 'board-card-1');
      await openTaskRow(tester, 'helpers');
      await tapKey(tester, 'detail-helper-field');
      await tester.enterText(
        find.byKey(const ValueKey('detail-helper-field')),
        'e',
      );
      await tester.pumpAndSettle();
      besideField(
        tester,
        find.byKey(const ValueKey('detail-helper-options')),
        find.byKey(const ValueKey('detail-helper-field')),
        size,
      );
      await shot(tester, '$mode-detail-helpers');
      // Picking a name closes the list.
      await tester.tap(find.byKey(const ValueKey('detail-helper-option-6')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-helper-options')), findsNothing);
    });

    testWidgets('$mode: students in the task panel', (tester) async {
      await pump(tester, size, dark: dark);
      await tapKey(tester, 'board-card-1');
      await openTaskRow(tester, 'students');
      await tapKey(tester, 'detail-student-field');
      await tester.enterText(
        find.byKey(const ValueKey('detail-student-field')),
        'b',
      );
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('detail-student-options'));
      if (list.evaluate().isNotEmpty) {
        besideField(
          tester,
          list,
          find.byKey(const ValueKey('detail-student-field')),
          size,
        );
      }
      await shot(tester, '$mode-detail-students');
    });

    testWidgets('$mode: helpers and students in New task', (tester) async {
      await pump(tester, size, dark: dark);
      await tapKey(tester, 'add-activity');
      await tapKey(tester, 'new-helpers');
      await tapKey(tester, 'report-helper-field');
      await tester.enterText(
        find.byKey(const ValueKey('report-helper-field')),
        'e',
      );
      await tester.pumpAndSettle();
      besideField(
        tester,
        find.byKey(const ValueKey('report-helper-options')),
        find.byKey(const ValueKey('report-helper-field')),
        size,
      );
      await shot(tester, '$mode-new-helpers');
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
    });

    testWidgets('$mode: who it’s for, in Assign a task', (tester) async {
      await pump(tester, size, dark: dark);
      // A phone has it in the ⋯ menu over My week; a computer at the top.
      final top = find.byKey(const ValueKey('assign-task-top'));
      if (top.evaluate().isNotEmpty) {
        await tapKey(tester, 'assign-task-top');
      } else {
        await tapKey(tester, 'board-more');
        await tapKey(tester, 'assign-task-mine');
      }
      await tapKey(tester, 'assign-person');
      await shot(tester, '$mode-assign-for');
      final first = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                RegExp(r'^assign-\d+$')
                    .hasMatch((w.key! as ValueKey<String>).value),
          )
          .first;
      expect(first, findsOneWidget);
      final menu = tester.getRect(
        find.ancestor(of: first, matching: find.byType(Material)).last,
      );
      expect(menu.bottom, lessThanOrEqualTo(size.height));
      expect(menu.right, lessThanOrEqualTo(size.width));
      expect(menu.top, greaterThanOrEqualTo(0));
      await shot(tester, '$mode-assign-for');
    });

    testWidgets('$mode: give it to someone else', (tester) async {
      await pump(tester, size, dark: dark);
      await tapKey(tester, 'board-card-1');
      await openTaskRow(tester, 'owner');
      await tapKey(tester, 'detail-give');
      final dialog = find.byType(Dialog);
      expect(dialog, findsWidgets);
      final r = tester.getRect(dialog.last);
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(size.height));
      await shot(tester, '$mode-give');
    });
  }
}
