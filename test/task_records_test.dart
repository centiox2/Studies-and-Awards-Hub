import 'dart:async';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/report_editor.dart';
import 'package:client_tracker/screens/daily_reports/task_detail.dart';
import 'package:client_tracker/screens/tables/grid_undo.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/services/task_records.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'grid_fake.dart';

/// Records of the Tables page linked to tasks: shown and changed in the
/// task's window, found and linked, given to a new task, and the tasks a
/// record is linked to (docs/tables.md).

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.team,
  );
}

class _Role extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

void main() {
  setUpAll(loadShotFonts);

  final today = DateUtils.dateOnly(DateTime.now());
  final meta = ReportsMeta(
    today: today,
    myId: 1,
    myName: 'Amina Wanjiku',
    myDepartmentId: 1,
    scope: ReportScope.own,
    canAssign: true,
    mentionable: const [MentionPerson(2, 'Ellis Ndegwa', 'ellis')],
    people: const [],
    departments: const [Department(id: 1, name: 'Applications', outputs: [])],
  );
  final task = ActivityReport(
    id: 7,
    userId: 1,
    userName: 'Amina Wanjiku',
    departmentId: 1,
    departmentName: 'Applications',
    description: 'Take the bank slip to town',
    details: 'Ask for a stamped copy.',
    status: ReportStatus.inProgress,
    dueDate: today,
    createdAt: today,
    assignedBy: 2,
    assignedByName: 'Ellis Ndegwa',
  );

  late FakeGrid grid;
  late AppDatabase db;
  late ProviderContainer container;
  late List<Map<String, Object?>> saves;

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1366, 768),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
    void Function(BuildContext context)? press,
  }) async {
    SharedPreferences.setMockInitialValues({});
    db = openInMemoryDatabase();
    addTearDown(db.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    saves = [];
    final chat = FakeChat([])
      ..people = [
        {'id': 1, 'name': 'Amina Wanjiku', 'upto': 0},
      ];
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(_Role.new),
        currentUserProvider.overrideWith(_Me.new),
        gridServiceProvider.overrideWithValue(GridService(grid.call)),
        staffDirectoryProvider.overrideWith((ref) async => const []),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService((name, [p]) async {
            if (FakeChat.isChat(name)) return chat.call(name, p!);
            if (name == 'report_files') return const <Object>[];
            if (name == 'report_save') {
              saves.add((p!['p_report']! as Map).cast());
              return {...task.toJson(), 'id': 90 + saves.length};
            }
            return sampleReportCalls(name, p);
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => press == null
                      ? showReportDetails(context, meta: meta, report: task)
                      : press(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String key) async {
    await tester.ensureVisible(byKey(key));
    await tester.pumpAndSettle();
    await tapKey(tester, key);
  }

  final one = fakeRec(1), two = fakeRec(2);
  int asked(String name) => grid.sent(name).length;

  /// Its messages leave by themselves.
  Future<void> quiet(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('a field is changed without reading the table, and undone', (
    tester,
  ) async {
    grid = FakeGrid(level: 2)
      ..linked[7] = [(1, one)]
      ..linkedElsewhere = 2;
    await start(tester);
    expect(find.text('Post office for Devon'), findsOneWidget);
    expect(find.textContaining('2 more from Airtable'), findsOneWidget);
    expect(find.text('To do'), findsWidgets);

    await press(tester, 'task-field-12-$one');
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(grid.cells(one)['12'], 's4');
    expect(grid.sent('grid_save').single['p_changes'], {
      '12': {'from': 's1', 'to': 's4'},
    });
    // In the window, not behind it.
    expect(
      find.descendant(
        of: byKey('task-window'),
        matching: find.text('Status saved in Errands'),
      ),
      findsOneWidget,
    );
    // The table is still not in memory; its page can take this back too.
    expect(asked('grid_read'), 0);
    expect(container.exists(gridDataProvider(1)), isFalse);
    expect(container.read(gridUndoProvider(1)).last, isNotNull);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(grid.cells(one)['12'], 's1');
    expect(container.read(gridUndoProvider(1)).last, isNull);
    expect(asked('grid_read'), 0);
    await quiet(tester);
  });

  testWidgets('a tick, a number, and who may only look', (tester) async {
    grid = FakeGrid(level: 2)..linked[7] = [(1, one)];
    await start(tester);
    await press(tester, 'task-field-16-$one');
    expect(grid.cells(one)['16'], true);
    await press(tester, 'task-field-15-$one');
    await tester.enterText(find.byType(TextField).last, '1,250');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(grid.cells(one)['15'], 1250);
    expect(find.text('KSh 1,250'), findsOneWidget);
    await quiet(tester);

    grid = FakeGrid(level: 1)..linked[7] = [(1, one)];
    await tester.pumpWidget(const SizedBox());
    await start(tester);
    await press(tester, 'task-field-16-$one');
    expect(asked('grid_save'), 0);
  });

  testWidgets('someone else changed it first', (tester) async {
    grid = FakeGrid(level: 2)..linked[7] = [(1, one)];
    await start(tester);
    grid.cells(one)['12'] = 's3';
    await press(tester, 'task-field-12-$one');
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(byKey('grid-clash'), findsOneWidget);
    expect(find.textContaining('Waiting for an answer'), findsWidgets);
    expect(grid.cells(one)['12'], 's3');
    await tapKey(tester, 'grid-clash-mine');
    expect(grid.cells(one)['12'], 's4');
    await quiet(tester);
  });

  testWidgets('a change that is refused goes back', (tester) async {
    grid = FakeGrid(level: 2)..linked[7] = [(1, one)];
    await start(tester);
    grid.next['grid_save'] = [CloudException('airtable_bad_value')];
    await press(tester, 'task-field-12-$one');
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('nothing was saved'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    expect(container.read(gridUndoProvider(1)).last, isNull);
    await quiet(tester);
  });

  testWidgets('all of a record is opened, and changed with its table', (
    tester,
  ) async {
    grid = FakeGrid(level: 2)..linked[7] = [(1, one)];
    await start(tester);
    await press(tester, 'task-record-all-$one');
    expect(byKey('grid-record-dialog'), findsOneWidget);
    expect(asked('grid_read'), 1);
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    await press(tester, 'task-field-12-$one');
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(grid.cells(one)['12'], 's4');
    // The table read has it too.
    final data = container.read(gridDataProvider(1)).value!;
    expect(data.rowByRec[one]!.cells['12'], 's4');
    await quiet(tester);
  });

  testWidgets('a record is found, linked, and taken off', (tester) async {
    grid = FakeGrid(level: 1);
    await start(tester);
    expect(byKey('detail-records-7'), findsNothing);
    await press(tester, 'detail-row-records');
    await tester.enterText(byKey('grid-find-text'), 'courier for jem');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-find-1-${fakeRec(3)}');
    expect(grid.linked[7], [(1, fakeRec(3))]);
    expect(byKey('detail-records-7'), findsOneWidget);
    expect(byKey('detail-row-records'), findsNothing);

    await press(tester, 'task-record-more-${fakeRec(3)}');
    await tapKey(tester, 'task-record-off');
    expect(grid.linked[7], isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(grid.linked[7], [(1, fakeRec(3))]);
    await quiet(tester);
  });

  testWidgets('records that can’t be read are tried again', (tester) async {
    grid = FakeGrid()..linked[7] = [(1, one)];
    grid.next['task_records'] = [TimeoutException('offline')];
    await start(tester);
    expect(find.text('Couldn’t be read'), findsOneWidget);
    await press(tester, 'detail-row-records');
    expect(find.text('Post office for Devon'), findsOneWidget);
  });

  testWidgets('who has no tables sees nothing of them', (tester) async {
    grid = FakeGrid();
    grid.tables.clear();
    await start(tester);
    expect(byKey('detail-row-records'), findsNothing);
    expect(find.text('Airtable'), findsNothing);
  });

  testWidgets('a new task takes its records along', (tester) async {
    grid = FakeGrid(level: 2);
    await start(
      tester,
      press: (context) => showReportEditor(
        context,
        meta: meta,
        records: [
          TaskRecordRef(
            table: 1,
            rec: one,
            name: 'Post office for Devon',
            tableName: 'Errands',
          ),
        ],
      ),
    );
    expect(byKey('report-record-$one'), findsOneWidget);
    await press(tester, 'report-records-add');
    await tester.enterText(byKey('grid-find-text'), 'stamp for tori');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-find-1-$two');
    await tester.enterText(find.byType(TextField).first, 'Collect both');
    await tester.pumpAndSettle();
    await press(tester, 'report-save');
    expect(saves.single['records'], [
      {'table': 1, 'rec': one},
      {'table': 1, 'rec': two},
    ]);
  });

  test('a task kept on this device keeps its records', () {
    final t = ActivityReport(
      description: 'x',
      newRecords: [
        TaskRecordRef(table: 1, rec: one, name: 'A', tableName: 'B'),
      ],
    );
    final back = ActivityReport.fromJson(t.toJson());
    expect(back.newRecords.single.name, 'A');
    expect(back.copyWith(description: 'y').newRecords, hasLength(1));
    // Saved already: linked on their own.
    expect(task.toSaveJson().containsKey('records'), isFalse);
  });

  test('a refresh doesn’t put an older record back', () async {
    grid = FakeGrid(level: 2)..linked[7] = [(1, one)];
    final c = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Me.new),
        gridServiceProvider.overrideWithValue(GridService(grid.call)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(taskRecordsProvider(7), (_, _) {});
    final read = await c.read(taskRecordsProvider(7).future);
    final old = await grid.call('task_records', {'p_report': 7});
    final t = read.tables.single;
    await c
        .read(taskRecordsProvider(7).notifier)
        .change(1, t.data.rows.single, t.data.fields[1], 's4', label: 'x');
    grid.next['task_records'] = [old!];
    c.read(reportsChangedProvider.notifier).bump();
    await pumpEventQueue();
    final now = c.read(taskRecordsProvider(7)).value!.tables.single.data;
    expect(now.rows.single.cells['12'], 's4');
  });

  testWidgets('a record shows its tasks, and makes one', (tester) async {
    db = openInMemoryDatabase();
    addTearDown(db.close);
    grid = FakeGrid(level: 2)
      ..recordTasks = [
        for (var i = 1; i < 6; i++)
          {
            'id': i,
            'title': 'Task $i',
            'user': 'Ellis Ndegwa',
            'status': 'in_progress',
            'review': i == 5 ? 'approved' : 'none',
          },
      ];
    await pumpGrid(
      tester,
      db,
      grid,
      overrides: [
        dailyReportsProvider.overrideWithValue(
          DailyReportsService(
            (name, [p]) async => name == 'reports_meta'
                ? {
                    'today': '2027-01-05',
                    'me': {'id': 1, 'full_name': 'Ellis Moss', 'scope': 'own'},
                  }
                : sampleReportCalls(name, p),
          ),
        ),
      ],
    );
    await tapKey(tester, 'grid-open-$one');
    expect(byKey('grid-record-tasks'), findsOneWidget);
    expect(find.text('Task 3'), findsOneWidget);
    expect(find.text('Task 4'), findsNothing);
    await tapKey(tester, 'grid-record-tasks-all');
    expect(find.text('Ellis Ndegwa · Approved'), findsOneWidget);
    await tapKey(tester, 'grid-record-task-new');
    expect(byKey('report-record-$one'), findsOneWidget);
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures: records of a task, $mode', (tester) async {
      grid = FakeGrid(level: 2)
        ..linked[7] = [(1, one), (1, fakeRec(4))]
        ..linkedElsewhere = 1;
      Future<void> shot(String part) async {
        expect(tester.takeException(), isNull, reason: '$mode, $part');
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/records-$mode-$part.png'),
        );
      }

      await start(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await shot('1-task');
      await tester.ensureVisible(byKey('task-records-link'));
      await tester.pumpAndSettle();
      await shot('2-records');
      await press(tester, 'task-field-12-$one');
      await shot('3-choosing');
      await tester.tap(find.text('Done').last);
      await tester.pumpAndSettle();
      await shot('4-changed');
      await quiet(tester);
      // More than two are closed at first; none is a line of its own.
      grid.linked[7]!.addAll([(1, fakeRec(8)), (1, fakeRec(13))]);
      grid.recordTasks = [
        {
          'id': 3,
          'title': 'Take the bank slip to town',
          'user': 'Amina Wanjiku',
          'status': 'in_progress',
          'review': 'none',
        },
      ];
      await press(tester, 'task-record-all-$one');
      await shot('5-record');
      await tester.tap(
        find.byTooltip(size.width < 600 ? 'Back' : 'Close').last,
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await start(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await tester.ensureVisible(byKey('task-records-link'));
      await tester.pumpAndSettle();
      await shot('6-many');
      await tester.pumpWidget(const SizedBox());
      grid.linked.clear();
      grid.linkedElsewhere = 0;
      await start(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await tester.ensureVisible(byKey('detail-row-records'));
      await tester.pumpAndSettle();
      await shot('7-none');
      await press(tester, 'detail-row-records');
      await tester.enterText(byKey('grid-find-text'), 'devon');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await shot('8-find');
      await tester.pumpWidget(const SizedBox());
      await start(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        press: (context) => showReportEditor(
          context,
          meta: meta,
          title: 'Collect the stamped slip',
          records: [
            TaskRecordRef(
              table: 1,
              rec: one,
              name: 'Post office for Devon',
              tableName: 'Errands',
            ),
          ],
        ),
      );
      await shot('9-new-task-top');
      await tester.ensureVisible(byKey('report-records-add'));
      await tester.pumpAndSettle();
      await shot('9-new-task');
      await press(tester, 'report-more');
      await tester.enterText(byKey('checklist-add'), 'Buy a stamp');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.enterText(byKey('checklist-add'), 'Ask for a copy');
      await press(tester, 'checklist-attach');
      await shot('9-step-attach');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await start(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        press: (context) => showReportEditor(
          context,
          meta: ReportsMeta(
            today: today,
            myId: 1,
            myName: 'Amina Wanjiku',
            myDepartmentId: 1,
            scope: ReportScope.own,
            canAssign: true,
            people: const [
              ReportPerson(id: 2, fullName: 'Ellis Ndegwa', departmentId: 1),
              ReportPerson(id: 3, fullName: 'Grace Otieno', departmentId: 1),
            ],
            departments: const [
              Department(id: 1, name: 'Applications', outputs: []),
            ],
          ),
          assign: true,
          assignTo: 2,
          title: 'Collect the stamped slip',
        ),
      );
      await shot('9-assign');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
