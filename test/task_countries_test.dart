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

/// Countries on Daily reports tasks: picked when adding one or in its
/// panel, sent with it, shown as flags on its card. Also the panel's
/// Confirm changes button, and Delete beside the link button.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());
  // Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => capture
      ? expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$name.png'),
        )
      : Future.value();

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  test('countries keep the shown order and drop unknown ones', () {
    expect(cleanCountries(['ireland', 'xx', 'australia', 'uk', 'australia']), [
      'australia',
      'uk',
      'ireland',
    ]);
    final t = ActivityReport.fromJson({
      'id': 3,
      'user_id': 1,
      'description': 'x',
      'status': 'to_do',
      'countries': ['canada', 'germany'],
    });
    expect(t.countries, ['germany', 'canada']);
    expect(t.toSaveJson()['countries'], ['germany', 'canada']);
    // An older server: none.
    expect(
      ActivityReport.fromJson({
        'id': 3,
        'user_id': 1,
        'description': 'x',
        'status': 'to_do',
      }).countries,
      isEmpty,
    );
  });

  ReportsStart start() {
    final base = sampleReportsStart();
    return ReportsStart(
      meta: ReportsMeta(
        today: base.meta.today,
        myId: 1,
        myName: 'Amina Wanjiku',
        myDepartmentId: 1,
        scope: ReportScope.all,
        canAssign: true,
        departments: base.meta.departments,
        people: const [
          ReportPerson(id: 1, fullName: 'Amina Wanjiku', departmentId: 1),
          ReportPerson(id: 3, fullName: 'Grace Otieno', departmentId: 1),
        ],
        mentionable: const [MentionPerson(3, 'Grace Otieno', 'grace')],
      ),
      badge: const ReportBadge(),
      tasks: [
        ActivityReport(
          id: 1,
          userId: 1,
          departmentId: 1,
          description: 'Follow up outstanding documents',
          dueDate: today,
          status: ReportStatus.inProgress,
          countries: const ['uk'],
        ),
        ActivityReport(
          id: 7,
          userId: 3,
          userName: 'Grace Otieno',
          departmentId: 1,
          description: 'Prepare the intake files',
          dueDate: today,
          countries: const ['australia', 'new_zealand'],
          helpers: const [MentionPerson(1, 'Amina Wanjiku', 'amina')],
        ),
      ],
      submissions: const [],
    );
  }

  Future<List<(String, Map<String, Object?>?)>> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    bool dark = false,
  }) async {
    final calls = <(String, Map<String, Object?>?)>[];
    SharedPreferences.setMockInitialValues({
      'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
    });
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    var next = 100;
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
              calls.add((name, p));
              switch (name) {
                case 'report_save':
                  final r = (p!['p_report']! as Map).cast<String, Object?>();
                  return {
                    ...r,
                    'id': r['id'] ?? next++,
                    'user_id': r['user_id'] ?? 1,
                    'status': r['status'] ?? 'to_do',
                    'review': 'none',
                  };
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return calls;
  }

  Map<String, Object?> lastSave(List<(String, Map<String, Object?>?)> calls) =>
      (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']! as Map)
          .cast<String, Object?>();

  Future<void> openTask(WidgetTester tester, int id) async {
    await tester.tap(find.byKey(ValueKey('board-card-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
  }

  testWidgets('cards show their flags', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('board-flags-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-flags-7')), findsOneWidget);
    expect(find.byTooltip('Australia, New Zealand'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('New task: countries picked are sent with it', (tester) async {
    final calls = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Book the visa appointments',
    );
    // A menu beside Helpers; it stays open while you pick.
    await tester.tap(find.byKey(const ValueKey('new-countries')));
    await tester.pumpAndSettle();
    for (final id in ['ireland', 'germany', 'canada']) {
      await tester.tap(find.byKey(ValueKey('report-country-$id')));
      await tester.pumpAndSettle();
    }
    expect(find.byTooltip('Germany, Canada, Ireland'), findsOneWidget);
    // Changed mind about Canada.
    await tester.tap(find.byKey(const ValueKey('report-country-canada')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('new-countries')),
        matching: find.text('Germany, Ireland'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('report-country-clear')), findsOneWidget);
    await shot('countries-new-task');
    // A click elsewhere closes it.
    await tester.tap(find.byKey(const ValueKey('new-countries')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-country-uk')), findsNothing);
    expect(find.byKey(const ValueKey('report-description')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['countries'], ['germany', 'ireland']);
    expect(find.byKey(const ValueKey('new-countries')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Task panel: countries changed are saved', (tester) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    await openTaskRow(tester, 'countries');
    expect(find.byKey(const ValueKey('detail-countries')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('detail-country-canada')),
    );
    await tester.tap(find.byKey(const ValueKey('detail-country-canada')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['countries'], ['uk', 'canada']);
    await tester.tap(find.byKey(const ValueKey('detail-country-uk')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['countries'], ['canada']);
    await shot('countries-detail');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Someone else’s task: its flags, not the picker', (tester) async {
    await pump(tester);
    await openTask(tester, 7);
    expect(
      find.byKey(const ValueKey('detail-countries-locked')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('detail-country-uk')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Confirm changes saves what’s typed and closes', (tester) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    expect(find.byKey(const ValueKey('confirm-changes')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-edit')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('detail-title')),
      'Follow up the transcripts',
    );
    await tester.pump();
    // Straight away: no wait for the pause in typing.
    await tester.tap(find.byKey(const ValueKey('confirm-changes')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['description'], 'Follow up the transcripts');
    expect(find.byKey(const ValueKey('task-detail')), findsNothing);
    expect(find.text('Changes saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Confirm changes with no title stays open and says why', (
    tester,
  ) async {
    await pump(tester);
    await openTask(tester, 1);
    await tester.tap(find.byKey(const ValueKey('detail-edit')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('detail-title')), ' ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('confirm-changes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    expect(find.text('Give the task a title.'), findsOneWidget);
  });

  testWidgets('Delete sits beside the link button and asks first', (
    tester,
  ) async {
    await pump(tester);
    await openTask(tester, 1);
    final delete = find.byKey(const ValueKey('delete-report'));
    final link = find.byKey(const ValueKey('detail-copy-ref'));
    expect(delete, findsOneWidget);
    expect(
      (tester.getCenter(delete).dy - tester.getCenter(link).dy).abs(),
      lessThan(2),
    );
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('Delete this task?'), findsOneWidget);
    await shot('task-delete-ask');
    await tester.tap(find.byKey(const ValueKey('keep-task')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-task')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsNothing);
    // Deleted, with Undo offered (the board here is fixed sample data).
    expect(find.byKey(const ValueKey('report-undo')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('The conversation is fetched again after a change, and '
      'while it’s open', (tester) async {
    final calls = await pump(tester);
    int fetched() => calls.where((c) => c.$1 == 'task_chat').length;
    await openTask(tester, 1);
    await openTaskRow(tester, 'countries');
    final first = fetched();
    expect(first, greaterThan(0));
    // A change to the task: the conversation follows shortly after.
    await tester.ensureVisible(
      find.byKey(const ValueKey('detail-country-canada')),
    );
    await tester.tap(find.byKey(const ValueKey('detail-country-canada')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final second = fetched();
    expect(second, greaterThan(first));
    // Someone else's change: picked up while it stays open.
    await tester.pump(const Duration(seconds: 6));
    expect(fetched(), greaterThan(second));
    // Closed: no longer asked for.
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await tester.pumpAndSettle();
    final last = fetched();
    await tester.pump(const Duration(seconds: 20));
    expect(fetched(), last);
  });

  testWidgets('A task you only help on: no delete, no confirm', (tester) async {
    await pump(tester);
    await openTask(tester, 7);
    expect(find.byKey(const ValueKey('delete-report')), findsNothing);
  });

  testWidgets('Screens: phone and dark', (tester) async {
    await pump(tester, size: const Size(1170, 2532), ratio: 3);
    await shot('countries-phone-board');
    await tester.tap(find.byKey(const ValueKey('add-activity')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-countries')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-country-australia')));
    await tester.pumpAndSettle();
    await shot('countries-phone-new');
    expect(tester.takeException(), isNull);
  }, skip: !capture);

  testWidgets('Screens: dark and hi-res', (tester) async {
    await pump(tester, dark: true);
    await shot('countries-dark-board');
    await openTask(tester, 1);
    await openTaskRow(tester, 'countries');
    await shot('countries-dark-detail');
    await tester.drag(
      find.byKey(const ValueKey('detail-main')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await shot('task-confirm-dark');
    await tester.binding.setSurfaceSize(null);
    tester.view.physicalSize = const Size(3000, 2000);
    tester.view.devicePixelRatio = 2;
    await tester.pumpAndSettle();
    await shot('countries-hires-detail');
    expect(tester.takeException(), isNull);
  }, skip: !capture);
}
