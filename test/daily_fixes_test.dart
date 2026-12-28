import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/daily_reports/student_refs_field.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/spell_check.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/mentions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'test_helpers.dart';

/// The Daily reports fixes (3.9.0): every task reviewed, Assign a task for
/// everyone, helpers, several students, the task panel's header and
/// fields, notes of date changes, mentions, cards and Insights.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());
  // Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    if (!capture) return;
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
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

  const people = [
    MentionPerson(2, 'Ellis Ndegwa', 'ellis'),
    MentionPerson(3, 'Grace Otieno', 'grace'),
    MentionPerson(4, 'Brian Kamau', 'brian'),
  ];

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
        departments: [
          ...base.meta.departments,
          const Department(id: 2, name: 'Admissions'),
        ],
        people: const [
          ReportPerson(id: 1, fullName: 'Amina Wanjiku', departmentId: 1),
          ReportPerson(id: 2, fullName: 'Ellis Ndegwa', departmentId: 1),
          ReportPerson(id: 3, fullName: 'Grace Otieno', departmentId: 1),
          ReportPerson(id: 4, fullName: 'Brian Kamau', departmentId: 1),
        ],
        mentionable: people,
      ),
      badge: const ReportBadge(),
      tasks: [
        ActivityReport(
          id: 1,
          userId: 1,
          departmentId: 1,
          description: 'Follow up outstanding documents',
          details: 'Ask the registrar for the two missing transcripts.',
          dueDate: today,
          status: ReportStatus.inProgress,
          reference: 'Student tracker: Ben Mwangi',
        ),
        ActivityReport(
          id: 7,
          userId: 3,
          userName: 'Grace Otieno',
          departmentId: 1,
          description: 'Prepare the Canada intake files',
          dueDate: today,
          helpers: const [MentionPerson(1, 'Amina Wanjiku', 'amina')],
        ),
      ],
      submissions: const [],
    );
  }

  /// The app on Daily reports; every call is kept.
  Future<List<(String, Map<String, Object?>?)>> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    List<Map<String, Object?>> comments = const [],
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
                    'collaborators': [
                      for (final id in (r['collaborators'] as List?) ?? [])
                        {
                          'id': id,
                          'full_name': people
                              .firstWhere((x) => x.id == id)
                              .fullName,
                        },
                    ],
                  };
                case 'report_collaborators_set':
                  final ids = (p!['p_users']! as List).cast<int>();
                  return {
                    ...start().tasks.first.toJson(),
                    'collaborators': [
                      for (final id in ids)
                        {
                          'id': id,
                          'full_name': people
                              .firstWhere((x) => x.id == id)
                              .fullName,
                        },
                    ],
                  };
                case 'task_chat':
                  return chatReply([
                    for (final c in comments)
                      (c! as Map).cast<String, Object?>(),
                  ]);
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

  testWidgets('My week opens on the board; cards show their description', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('task-board')), findsOneWidget);
    expect(
      find.text('Ask the registrar for the two missing transcripts.'),
      findsOneWidget,
    );
    // A task you help on says whose it is.
    expect(find.byKey(const ValueKey('board-helping-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Assign a task sits beside New task; on Team it replaces it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('assign-task-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-activity')), findsOneWidget);
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assign-task-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-activity')), findsNothing);
    // The "who has reported today" line is gone.
    expect(find.byKey(const ValueKey('reported-today')), findsNothing);
    expect(find.textContaining('have reported today'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('assign-task-top')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'Assign a task'), findsOneWidget);
  });

  testWidgets('New task: no "For me", a line under the title, helpers and '
      'several students', (tester) async {
    final calls = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-for')), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Divider),
      ),
      findsWidgets,
    );
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Plan the open day',
    );
    // Helpers: typed, picked from the suggestions.
    await tester.tap(find.byKey(const ValueKey('new-helpers')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-helper-field')),
      'gra',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-helper-option-3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-helper-chip-3')), findsOneWidget);
    // Students: two, typed (not on either page, so as typed).
    await tester.tap(find.byKey(const ValueKey('new-student')));
    await tester.pumpAndSettle();
    for (final name in ['Ben Mwangi', 'Cara Kaplan']) {
      await tester.enterText(
        find.byKey(const ValueKey('report-student-field')),
        name,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    expect(
      find.byKey(const ValueKey('report-student-chip-Cara Kaplan')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await tester.pumpAndSettle();
    final saved = lastSave(calls);
    expect(saved['collaborators'], [3]);
    expect(saved['reference'], 'Student tracker: Ben Mwangi · Cara Kaplan');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Student suggestions come from Applications as you type', (
    tester,
  ) async {
    await pump(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final name = container
        .read(applicationRepositoryProvider)
        .all()
        .map((a) => a.student.trim())
        .firstWhere((n) => n.length > 3);
    await openTask(tester, 1);
    await openTaskRow(tester, 'students');
    expect(
      find.byKey(const ValueKey('detail-student-chip-Ben Mwangi')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('detail-student-field')),
      name.substring(0, 3),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('detail-student-options')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('detail-student-option-$name')), findsOneWidget);
    expect(
      matchStudents([
        (name: 'Ben Mwangi', tracker: true),
        (name: 'Cara', tracker: false),
      ], 'mwa').single.name,
      'Ben Mwangi',
    );
  });

  testWidgets('Task panel: the link, delete and close buttons at the right '
      'edge; '
      'giving it away is a separate, confirmed step', (tester) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    final panel = tester.getRect(find.byKey(const ValueKey('task-detail')));
    final close = tester.getRect(find.byKey(const ValueKey('detail-close')));
    final link = tester.getRect(find.byKey(const ValueKey('detail-copy-ref')));
    final delete = tester.getRect(find.byKey(const ValueKey('delete-report')));
    expect(panel.right - close.right, lessThan(30));
    // Link, delete, close: side by side.
    expect(delete.left - link.right, lessThan(16));
    expect(close.left - delete.right, lessThan(16));
    // "Done by" can't be changed by accident.
    expect(find.byKey(const ValueKey('detail-owner')), findsOneWidget);
    await openTaskRow(tester, 'owner');
    await tester.ensureVisible(find.byKey(const ValueKey('detail-give')));
    await tester.tap(find.byKey(const ValueKey('detail-give')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('give-dialog')), findsOneWidget);
    final give = find.byKey(const ValueKey('give-confirm'));
    expect(tester.widget<FilledButton>(give).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('give-4')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('give-note')), findsOneWidget);
    await tester.tap(give);
    await tester.pumpAndSettle();
    expect(lastSave(calls)['user_id'], 4);
  });

  testWidgets('Reviewer: management or someone else, never yourself', (
    tester,
  ) async {
    await pump(tester);
    await openTask(tester, 1);
    // Nothing reviews it by default: management does.
    expect(
      find.textContaining('Any director or admin', findRichText: true),
      findsOneWidget,
    );
    await openTaskRow(tester, 'reviewer');
    final picker = find.byKey(const ValueKey('detail-reviewer-field'));
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    // Nobody chosen: management. Neither the person doing it nor you are
    // offered.
    expect(
      find.text('Nobody chosen: any director or admin approves it.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('detail-reviewer-options')), findsOne);
    expect(find.text('Amina Wanjiku'), findsNothing);
    expect(find.text('Ellis Ndegwa'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-done')), findsOneWidget);
    expect(find.text('Mark done'), findsNothing);
  });

  testWidgets('A new due date and a snooze show in the conversation', (
    tester,
  ) async {
    final at = DateTime.now().toUtc().toIso8601String();
    await pump(
      tester,
      comments: [
        {
          'id': 1,
          'kind': 'due_changed',
          'body': 'Fri 11 Dec, 3:00 pm',
          'created_at': at,
          'user_id': 2,
          'user_name': 'Ellis Ndegwa',
        },
        {
          'id': 2,
          'kind': 'snoozed',
          'body': 'Mon 14 Dec',
          'created_at': at,
          'user_id': 1,
          'user_name': 'Amina Wanjiku',
        },
        {
          'id': 3,
          'kind': 'helpers_added',
          'body': 'Grace Otieno',
          'created_at': at,
          'user_id': 1,
          'user_name': 'Amina Wanjiku',
        },
      ],
    );
    await openTask(tester, 1);
    expect(
      find.textContaining('moved the due date to Fri 11 Dec, 3:00 pm'),
      findsOneWidget,
    );
    expect(find.textContaining('snoozed it until Mon 14 Dec'), findsOneWidget);
    expect(find.text('You added Grace'), findsOneWidget);
  });

  testWidgets('Helpers on a task: added from the panel; a helper can leave', (
    tester,
  ) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    await openTaskRow(tester, 'helpers');
    final field = find.byKey(const ValueKey('detail-helper-field'));
    await tester.ensureVisible(field);
    await tester.enterText(field, 'bri');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-helper-option-4')));
    await tester.pumpAndSettle();
    final set = calls.lastWhere((c) => c.$1 == 'report_collaborators_set');
    expect(set.$2!['p_users'], [4]);
    expect(find.byKey(const ValueKey('detail-helper-chip-4')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await tester.pumpAndSettle();

    await openTask(tester, 7);
    expect(find.text('You’re helping Grace'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-leave-helping')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-done')), findsNothing);
  });

  testWidgets('Closing a card’s ⋯ menu leaves the card unfocused', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('board-menu-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-open-1')), findsOneWidget);
    await tester.tapAt(const Offset(1400, 980));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-open-1')), findsNothing);
    final card = tester.element(find.byKey(const ValueKey('board-card-1')));
    final focused = FocusManager.instance.primaryFocus?.context;
    // Focus went back to the ⋯ button, not to the card.
    expect(focused == null || focused == card, isFalse);
  });

  testWidgets('Insights: All departments can be picked again', (tester) async {
    final calls = await pump(tester);
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insights-department')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insights-department-1')));
    await tester.pumpAndSettle();
    expect(
      calls.where((c) => c.$1 == 'report_days').last.$2!['p_department'],
      1,
    );
    await tester.tap(find.byKey(const ValueKey('insights-department')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insights-department-all')));
    await tester.pumpAndSettle();
    expect(
      calls.where((c) => c.$1 == 'report_days').last.$2!['p_department'],
      isNull,
    );
    // Back on My week and Insights again: what was shown is there at once.
    await tester.tap(find.text('My week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Insights'));
    await tester.pump();
    expect(find.byKey(const ValueKey('insights-sent')), findsOneWidget);
  });

  test('every task needs review; helpers tick steps and comment', () {
    final own = ActivityReport(id: 1, userId: 1, description: 'x');
    expect(TaskRights(own, me: 1).sendForReview, isTrue);
    final helped = ActivityReport(
      id: 2,
      userId: 3,
      description: 'y',
      helpers: const [MentionPerson(1, 'Amina', 'amina')],
    );
    final h = TaskRights(helped, me: 1);
    expect(h.role, TaskRole.helper);
    expect(h.tickSteps && h.addSteps && h.comment && h.leaveHelping, isTrue);
    expect(h.setStatus || h.editContent || h.sendForReview, isFalse);
    expect(h.manageHelpers, isFalse);
    expect(
      helped.toSaveJson().containsKey('collaborators'),
      isFalse,
      reason: 'saved tasks set their helpers on their own',
    );
  });

  test('mentions: readable blue in light and dark, and on your bubble', () {
    final light = ThemeData(brightness: Brightness.light);
    final dark = ThemeData(brightness: Brightness.dark);
    expect(mentionStyle(light, null).color, const Color(0xFF1D4ED8));
    expect(mentionStyle(dark, null).color, const Color(0xFFA9C3FF));
    expect(
      mentionStyle(light, null, inverse: true).color,
      const Color(0xFFA9C3FF),
    );
  });

  test(
    'spell check: Windows suggestions, leaving out @mentions and links',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('sahub/spell-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'check');
            return [
              {
                'start': 0,
                'end': 5,
                'suggestions': ['Hello'],
              },
              {'start': 7, 'end': 12, 'suggestions': <String>[]},
              {'start': 13, 'end': 30, 'suggestions': <String>[]},
            ];
          });
      final spans = await WindowsSpellCheckService(channel)
          .fetchSpellCheckSuggestions(
            const Locale('en'),
            'Helo, @grace www.example.com',
          );
      expect(spans, hasLength(1));
      expect(spans!.single.range, const TextRange(start: 0, end: 5));
      expect(spans.single.suggestions, ['Hello']);
    },
  );

  group('screenshots', () {
    for (final (label, size, ratio) in [
      ('desktop', const Size(1440, 1000), 1.0),
      ('hires', const Size(3000, 2000), 2.0),
      ('tablet', const Size(1024, 768), 1.0),
      ('phone', const Size(1170, 2532), 3.0),
    ]) {
      for (final dark in [false, true]) {
        final tag = '3.9-$label-${dark ? 'dark' : 'light'}';
        testWidgets('Daily reports pages: $tag', (tester) async {
          final at = DateTime.now().toUtc().toIso8601String();
          await pump(
            tester,
            size: size,
            ratio: ratio,
            dark: dark,
            comments: [
              {
                'id': 1,
                'kind': 'comment',
                'body': 'Can @grace check the Nairobi transcripts too?',
                'created_at': at,
                'user_id': 2,
                'user_name': 'Ellis Ndegwa',
              },
              {
                'id': 2,
                'kind': 'due_changed',
                'body': 'Fri 11 Dec, 3:00 pm',
                'created_at': at,
                'user_id': 2,
                'user_name': 'Ellis Ndegwa',
              },
            ],
          );
          await shot('$tag-board');
          final phone = label == 'phone';
          if (!phone) {
            await tester.tap(find.byKey(const ValueKey('add-activity')));
          } else {
            await tester.tap(find.byKey(const ValueKey('add-activity')).first);
          }
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('new-helpers')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('new-student')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('report-student-field')),
            'Ben Mwangi',
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          await shot('$tag-new-task');
          await tester.tap(find.byKey(const ValueKey('report-close')));
          await tester.pumpAndSettle();
          final card = find.byKey(const ValueKey('board-card-1'));
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          await tester.tap(card);
          await tester.pumpAndSettle();
          await shot('$tag-task');
          await tester.tap(find.byKey(const ValueKey('detail-close')));
          await tester.pumpAndSettle();
          if (!phone) {
            await tester.tap(find.text('Team'));
            await tester.pumpAndSettle();
            await shot('$tag-team');
            await tester.tap(find.text('Insights'));
            await tester.pumpAndSettle();
            await shot('$tag-insights');
          }
          expect(tester.takeException(), isNull);
        }, skip: !capture);
      }
    }
  });
}
