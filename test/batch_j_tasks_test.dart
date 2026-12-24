import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/daily_reports/comment_reactions.dart';
import 'package:client_tracker/screens/daily_reports/month_view.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/drafts.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// Batch J for tasks: templates (use one, save one, manage them), the
/// Month layout (grid, navigation, a day's tasks, the phone's list),
/// reactions and replies in a task's conversation, and drafts kept on this
/// device until they're sent.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());
  DateTime day(int n) => DateTime(today.year, today.month, today.day + n);
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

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
        today: today,
        myId: 1,
        myName: 'Amina Wanjiku',
        myDepartmentId: 1,
        scope: ReportScope.all,
        canAssign: true,
        departments: base.meta.departments,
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
          dueDate: today,
          status: ReportStatus.inProgress,
        ),
        ActivityReport(
          id: 2,
          userId: 1,
          departmentId: 1,
          description: 'Call the bank about the deposit',
          dueDate: today,
          urgency: TaskUrgency.urgent,
        ),
        ActivityReport(
          id: 3,
          userId: 1,
          departmentId: 1,
          description: 'Book visa appointments',
          dueDate: today,
          status: ReportStatus.blocked,
          blocker: 'Portal down',
        ),
        ActivityReport(
          id: 4,
          userId: 1,
          departmentId: 1,
          description: 'Send the weekly summary',
          dueDate: today,
          dueMinute: 16 * 60,
        ),
        ActivityReport(
          id: 5,
          userId: 1,
          departmentId: 1,
          description: 'Prepare offer letters',
          dueDate: day(2),
          status: ReportStatus.waiting,
          blocker: 'Grace',
        ),
        ActivityReport(
          id: 6,
          userId: 1,
          departmentId: 1,
          description: 'Check passport copies',
          dueDate: day(-3),
        ),
      ],
      submissions: [
        ActivityReport(
          id: 7,
          userId: 1,
          departmentId: 1,
          description: 'Filed the admissions report',
          dueDate: day(-1),
          date: day(-1),
          status: ReportStatus.done,
          review: ReviewState.submitted,
        ),
      ],
    );
  }

  Map<String, Object?> template(
    int id,
    String name, {
    String scope = 'mine',
    bool mine = true,
    String owner = 'Amina Wanjiku',
    Map<String, Object?> body = const {},
  }) => {
    'id': id,
    'name': name,
    'scope': scope,
    'department_id': scope == 'department' ? 1 : null,
    'department_name': scope == 'department' ? 'Applications' : null,
    'owner_id': mine ? 1 : 9,
    'owner_name': owner,
    'mine': mine,
    'can_edit': mine,
    'body': body,
  };

  final templates = [
    template(
      1,
      'Weekly follow-up',
      body: {
        'title': 'Follow up this week’s applications',
        'details': 'Call each school that hasn’t answered.',
        'checklist': ['Check the portal', 'Email the school', 'Update notes'],
        'urgency': 'high',
        'people': [2, 3],
        'helpers': [3],
        'due_days': 2,
        'due_minute': 600,
        'repeat': 'weekly',
      },
    ),
    template(2, 'Deposit chase', body: {'title': 'Chase the deposit'}),
    template(
      3,
      'New intake call',
      scope: 'department',
      mine: false,
      owner: 'Hana Head',
      body: {
        'title': 'Intake call',
        'checklist': ['Introduce', 'Book visit'],
        'due_days': 0,
      },
    ),
    template(
      4,
      'Month-end tidy',
      scope: 'office',
      mine: false,
      owner: 'Ada Admin',
      body: {'title': 'Tidy shared drive', 'repeat': 'monthly'},
    ),
  ];

  String iso(DateTime t) => t.toUtc().toIso8601String();
  List<Map<String, Object?>> comments() => [
    {
      'id': 50,
      'report_id': 1,
      'user_id': 2,
      'user_name': 'Ellis Ndegwa',
      'kind': 'comment',
      'body': 'Can you check whether the transcripts arrived?',
      'created_at': iso(DateTime.now().subtract(const Duration(hours: 3))),
      'parent_id': null,
      'reactions': [
        {
          'emoji': '👍',
          'user_ids': [3, 4],
          'names': ['Grace Otieno', 'Brian Kamau'],
        },
        {
          'emoji': '👀',
          'user_ids': [1],
          'names': ['Amina Wanjiku'],
        },
      ],
    },
    {
      'id': 51,
      'report_id': 1,
      'user_id': 1,
      'user_name': 'Amina Wanjiku',
      'kind': 'comment',
      'body': 'One came in this morning, the other is on its way.',
      'created_at': iso(DateTime.now().subtract(const Duration(hours: 2))),
      'parent_id': 50,
      'reactions': [
        {
          'emoji': '🙏',
          'user_ids': [2],
          'names': ['Ellis Ndegwa'],
        },
      ],
    },
    {
      'id': 52,
      'report_id': 1,
      'user_id': 3,
      'user_name': 'Grace Otieno',
      'kind': 'comment',
      'body': 'I can collect it from the post office tomorrow.',
      'created_at': iso(DateTime.now().subtract(const Duration(hours: 1))),
      'parent_id': 50,
      'reactions': const [],
    },
    {
      'id': 53,
      'report_id': 1,
      'user_id': 1,
      'user_name': 'Amina Wanjiku',
      'kind': 'comment',
      'body': 'Thanks both. I’ll send it for review once it’s here.',
      'created_at': iso(DateTime.now().subtract(const Duration(minutes: 20))),
      'parent_id': null,
      'reactions': [
        {
          'emoji': '🎉',
          'user_ids': [2, 3],
          'names': ['Ellis Ndegwa', 'Grace Otieno'],
        },
      ],
    },
  ];

  late List<Map<String, Object?>> feed;

  Future<List<(String, Map<String, Object?>?)>> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    bool dark = false,
    Map<String, Object> prefs = const {},
    List<Map<String, Object?>>? templateList,
  }) async {
    final calls = <(String, Map<String, Object?>?)>[];
    feed = comments();
    final list = [...(templateList ?? templates)];
    SharedPreferences.setMockInitialValues({
      'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
      ...prefs,
    });
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final first = start();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(first),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              calls.add((name, p));
              switch (name) {
                case 'task_templates':
                  return {
                    'me': {
                      'admin': false,
                      'head': true,
                      'department_id': 1,
                      'can_share': true,
                    },
                    'templates': list,
                  };
                case 'task_template_save':
                  final t = (p!['p_template']! as Map).cast<String, Object?>();
                  final saved = {
                    ...template(
                      (t['id'] as int?) ?? 90,
                      t['name'] as String,
                      scope: t['scope'] as String,
                      body: ((t['body'] as Map?) ?? const {})
                          .cast<String, Object?>(),
                    ),
                  };
                  list
                    ..removeWhere((x) => x['id'] == saved['id'])
                    ..add(saved);
                  return saved;
                case 'task_template_delete':
                  list.removeWhere((x) => x['id'] == p!['p_id']);
                  return null;
                case 'report_save':
                  final r = (p!['p_report']! as Map).cast<String, Object?>();
                  return {
                    ...first.tasks.first.toJson(),
                    ...r,
                    'id': r['id'] ?? 100,
                    'user_id': r['user_id'] ?? 1,
                    'status': r['status'] ?? 'to_do',
                    'review': 'none',
                  };
                case 'report_comments':
                  return p!['p_report'] == 1 ? feed : <Object?>[];
                case 'report_comment_add':
                  feed.add({
                    'id': 60,
                    'report_id': p!['p_report'],
                    'user_id': 1,
                    'user_name': 'Amina Wanjiku',
                    'kind': 'comment',
                    'body': p['p_body'],
                    'created_at': iso(DateTime.now()),
                  });
                  return feed;
                case 'report_comment_reply':
                  feed.add({
                    'id': 61,
                    'report_id': 1,
                    'user_id': 1,
                    'user_name': 'Amina Wanjiku',
                    'kind': 'comment',
                    'body': p!['p_body'],
                    'parent_id': p['p_comment'],
                    'created_at': iso(DateTime.now()),
                  });
                  return feed;
                case 'report_comment_react':
                  final c = feed.firstWhere((c) => c['id'] == p!['p_comment']);
                  final emoji = p!['p_emoji'] as String;
                  final rs = [
                    for (final r in (c['reactions'] as List? ?? const []))
                      (r as Map).cast<String, Object?>(),
                  ];
                  final r = rs.where((r) => r['emoji'] == emoji).firstOrNull;
                  if (r == null) {
                    rs.add({
                      'emoji': emoji,
                      'user_ids': [1],
                      'names': ['Amina Wanjiku'],
                    });
                  } else {
                    final ids = [...(r['user_ids'] as List).cast<int>()];
                    ids.contains(1) ? ids.remove(1) : ids.add(1);
                    r['user_ids'] = ids;
                    r['names'] = [for (final _ in ids) ''];
                    if (ids.isEmpty) rs.remove(r);
                  }
                  c['reactions'] = rs;
                  return feed;
                case 'report_history':
                case 'report_files':
                  return <Object?>[];
                case 'report_open':
                  return null;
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

  Future<void> newTask(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

  group('models', () {
    test('a template reads and writes its contents within the limits', () {
      final b = TemplateBody.fromJson(
        (templates.first['body'] as Map).cast<String, Object?>(),
      );
      expect(b.checklist, hasLength(3));
      expect(b.urgency, TaskUrgency.high);
      expect(b.repeat, TaskRepeat.weekly);
      expect(b.dueText, 'Due in 2 days at 10:00');
      expect(b.dueOn(DateTime(2027, 1, 30)), DateTime(2027, 2, 1));
      expect(const TemplateBody(dueDays: 0).dueText, 'Due the same day');
      expect(const TemplateBody().dueOn(today), isNull);
      final long = TemplateBody(
        checklist: [for (var i = 0; i < 60; i++) 'Step $i', '  '],
        dueMinute: 600,
      ).toJson();
      expect((long['checklist'] as List).length, TemplateBody.maxSteps);
      expect(long['due_minute'], isNull, reason: 'no day, no time');
      final list = TemplateList.fromJson({
        'me': {'admin': false, 'can_share': true, 'department_id': 1},
        'templates': templates,
      });
      expect(list.canShare, isTrue);
      expect(list.mine.map((t) => t.id), [1, 2]);
      expect(list.department.single.sharedWith, 'Applications');
      expect(list.office.single.sharedWith, 'Whole office');
    });

    test('comments read replies and reactions; toggling is shown at once', () {
      final all = [for (final c in comments()) ReportComment.fromJson(c)];
      expect(all[1].isReply, isTrue);
      expect(all[1].parentId, 50);
      expect(all[0].reactions.first.count, 2);
      expect(all[0].reacted('👀', 1), isTrue);
      expect(all[0].reacted('👍', 1), isFalse);

      final added = toggledReaction(all[0], '👍', 1);
      expect(added.reactions.first.userIds, [3, 4, 1]);
      final removed = toggledReaction(added, '👍', 1);
      expect(removed.reactions.first.userIds, [3, 4]);
      final none = toggledReaction(all[0], '👀', 1);
      expect(none.reactions.map((r) => r.emoji), ['👍']);
      // A new one goes in the set's order.
      final heart = toggledReaction(all[0], '❤️', 1);
      expect(heart.reactions.map((r) => r.emoji), ['👍', '👀', '❤️']);

      final meta = start().meta;
      expect(
        reactedBy(all[0].reactions.first, meta),
        'Grace Otieno and Brian Kamau',
      );
      expect(
        reactedBy(added.reactions.first, meta),
        'You, Grace Otieno and Brian Kamau',
      );
    });

    test('the month grid runs Monday to Sunday over whole weeks', () {
      // February 2027 starts on a Monday and ends on a Sunday.
      final feb = monthGridDays(DateTime(2027, 2));
      expect(feb.first, DateTime(2027, 2, 1));
      expect(feb.last, DateTime(2027, 2, 28));
      expect(feb, hasLength(28));
      final dec = monthGridDays(DateTime(2026, 12));
      expect(dec.first, DateTime(2026, 11, 30));
      expect(dec.first.weekday, DateTime.monday);
      expect(dec.last, DateTime(2027, 1, 3));
      expect(dec.last.weekday, DateTime.sunday);
      expect(dec.length % 7, 0);

      final s = start();
      final byDay = tasksByDay(s.tasks, s.submissions);
      // Urgent first, then by time, then by title.
      expect(byDay[today]!.first.id, 2);
      expect(byDay[today]!.map((t) => t.id).toSet(), {1, 2, 3, 4});
      expect(byDay[day(-1)]!.single.id, 7, reason: 'sent: the day reported');
    });

    test(
      'drafts: kept, read back, cleared, and dropped after 30 days',
      () async {
        SharedPreferences.setMockInitialValues({});
        var now = DateTime(2027, 1, 10, 9);
        final store = DraftStore(user: 1, clock: () => now);
        await store.save('task-new', {'title': 'Call', 'details': ''});
        expect((await store.read('task-new'))!['title'], 'Call');
        expect(
          await DraftStore(user: 2).read('task-new'),
          isNull,
          reason: 'each person their own',
        );
        await store.save('task-new', {'title': '  ', 'details': ''});
        expect(
          await store.read('task-new'),
          isNull,
          reason: 'blank: forgotten',
        );
        await store.save('comment-4', {'body': 'Half a thought'});
        now = now.add(const Duration(days: 31));
        expect(await store.read('comment-4'), isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('drafts_1'), isNull, reason: 'old ones removed');

        // The keeper saves a moment after typing, and forgets when sent.
        var typed = '';
        final keeper = DraftKeeper(
          store: store,
          key: 'todo-new',
          read: () => {'title': typed},
          delay: const Duration(milliseconds: 10),
        );
        // Nothing different yet (the cursor moved): nothing kept.
        keeper.changed();
        typed = 'First';
        keeper.changed();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect((await keeper.load())!['title'], 'First');
        typed = 'Second';
        keeper.changed();
        // Closed before the delay: what's waiting is still kept.
        keeper.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect((await store.read('todo-new'))!['title'], 'Second');
        await DraftKeeper(store: store, key: 'todo-new', read: () => {}).done();
        expect(await store.read('todo-new'), isNull);
        expect(jsonDecode(prefs.getString('drafts_1') ?? '{}'), isEmpty);
      },
    );
  });

  group('templates', () {
    testWidgets('Use a template fills the form; Save as template keeps one', (
      tester,
    ) async {
      final calls = await pump(tester);
      await newTask(tester);
      await tester.tap(find.byKey(const ValueKey('template-use')));
      await tester.pumpAndSettle();
      expect(find.text('Use a template'), findsWidgets);
      expect(find.byKey(const ValueKey('templates-group-mine')), findsOne);
      expect(
        find.byKey(const ValueKey('templates-group-department')),
        findsOne,
      );
      expect(find.byKey(const ValueKey('templates-group-office')), findsOne);
      expect(
        find.text('Due in 2 days at 10:00', findRichText: true),
        findsNothing,
      );
      expect(find.textContaining('3 steps · Due in 2 days at 10:00'), findsOne);

      await tester.tap(find.byKey(const ValueKey('template-1')));
      await tester.pumpAndSettle();
      expect(
        text(tester, 'report-description'),
        'Follow up this week’s applications',
      );
      expect(
        text(tester, 'report-details'),
        'Call each school that hasn’t answered.',
      );
      expect(find.byKey(const ValueKey('template-used')), findsOne);
      expect(find.text('Check the portal'), findsWidgets);
      // Its helpers came with it (a task of one's own).
      expect(find.byKey(const ValueKey('report-helpers')), findsOne);

      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      final saved =
          (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']!
                  as Map)
              .cast<String, Object?>();
      expect(saved['urgency'], 'high');
      expect(saved['repeat'], 'weekly');
      expect(saved['due_date'], dateKey(day(2)));
      expect((saved['checklist'] as List).length, 3);

      // A filled form saved as a template, shared with the department.
      await newTask(tester);
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        'Renew the office licence',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('template-save')));
      await tester.pumpAndSettle();
      expect(text(tester, 'template-name'), 'Renew the office licence');
      await tester.tap(find.byKey(const ValueKey('template-scope-department')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('template-due-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('template-save-confirm')));
      await tester.pumpAndSettle();
      final t =
          (calls
                      .lastWhere((c) => c.$1 == 'task_template_save')
                      .$2!['p_template']!
                  as Map)
              .cast<String, Object?>();
      expect(t['name'], 'Renew the office licence');
      expect(t['scope'], 'department');
      expect((t['body'] as Map)['title'], 'Renew the office licence');
      expect((t['body'] as Map)['due_days'], 7);
      expect(find.byKey(const ValueKey('template-used')), findsOne);
    });

    testWidgets('search, manage: rename and delete one’s own only', (
      tester,
    ) async {
      final calls = await pump(
        tester,
        templateList: [
          ...templates,
          template(5, 'Airport pickup'),
          template(6, 'Bank letter'),
        ],
      );
      await newTask(tester);
      await tester.tap(find.byKey(const ValueKey('template-use')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('templates-search')),
        'tidy',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('template-4')), findsOne);
      expect(find.byKey(const ValueKey('template-1')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('templates-search')),
        '',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('templates-manage')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('template-edit-1')), findsOne);
      expect(
        find.byKey(const ValueKey('template-edit-3')),
        findsNothing,
        reason: 'shared by someone else',
      );
      await tester.tap(find.byKey(const ValueKey('template-edit-2')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('template-name')),
        'Deposit reminder',
      );
      await tester.tap(find.byKey(const ValueKey('template-save-confirm')));
      await tester.pumpAndSettle();
      final renamed = calls.lastWhere((c) => c.$1 == 'task_template_save').$2!;
      expect((renamed['p_template']! as Map)['id'], 2);
      expect(find.text('Deposit reminder'), findsOne);

      await tester.tap(find.byKey(const ValueKey('template-delete-5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('template-delete-confirm')));
      await tester.pumpAndSettle();
      expect(calls.last.$1, 'task_templates');
      expect(calls.any((c) => c.$1 == 'task_template_delete'), isTrue);
      expect(find.byKey(const ValueKey('template-5')), findsNothing);
    });
  });

  group('month', () {
    testWidgets('a grid by due day: navigation, chips, +N more, a day', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('layout-month')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('month-view')), findsOne);
      final title = find.byKey(const ValueKey('month-title'));
      String shown() => tester.widget<Text>(title).data!;
      expect(shown(), DateFormat('MMMM y').format(today));
      // Today has four: two chips and "+2 more".
      expect(find.byKey(ValueKey('month-more-${dateKey(today)}')), findsOne);
      expect(find.byKey(const ValueKey('month-chip-2')), findsOne);
      // Today's tasks are listed below.
      expect(
        find.byKey(ValueKey('month-day-panel-${dateKey(today)}')),
        findsOne,
      );
      expect(find.byKey(const ValueKey('month-row-4')), findsOne);

      await tester.tap(find.byKey(const ValueKey('month-next')));
      await tester.pumpAndSettle();
      expect(
        shown(),
        DateFormat('MMMM y').format(DateTime(today.year, today.month + 1)),
      );
      expect(find.byKey(const ValueKey('month-chip-2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('month-prev')));
      await tester.tap(find.byKey(const ValueKey('month-prev')));
      await tester.pumpAndSettle();
      expect(
        shown(),
        DateFormat('MMMM y').format(DateTime(today.year, today.month - 1)),
      );
      await tester.tap(find.byKey(const ValueKey('month-today')));
      await tester.pumpAndSettle();
      expect(shown(), DateFormat('MMMM y').format(today));

      // A chip opens its task.
      await tester.tap(find.byKey(const ValueKey('month-chip-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-detail')), findsOne);
    });

    testWidgets('phones: the month as a list by day', (tester) async {
      await pump(tester, size: const Size(390, 844));
      await tester.tap(find.byKey(const ValueKey('layout-month')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('month-agenda')), findsOne);
      expect(find.byKey(const ValueKey('month-grid')), findsNothing);
      expect(find.byKey(ValueKey('month-agenda-${dateKey(today)}')), findsOne);
      expect(find.byKey(const ValueKey('month-row-2')), findsOne);
    });
  });

  group('conversation', () {
    Future<void> openTask(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('board-card-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-detail')), findsOne);
    }

    testWidgets('reactions show counts and toggle; replies sit under', (
      tester,
    ) async {
      final calls = await pump(tester);
      await openTask(tester);
      expect(find.text('👍 2'), findsOne);
      expect(find.byKey(const ValueKey('replies-50')), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('replies-50')),
          matching: find.byKey(const ValueKey('reply-comment-52')),
        ),
        findsOne,
      );
      // Replies can't be answered.
      expect(find.byKey(const ValueKey('reply-51')), findsNothing);
      expect(find.byKey(const ValueKey('reply-50')), findsOne);

      await tester.ensureVisible(find.byKey(const ValueKey('reaction-50-👍')));
      await tester.tap(find.byKey(const ValueKey('reaction-50-👍')));
      await tester.pumpAndSettle();
      expect(find.text('👍 3'), findsOne);
      final react = calls.lastWhere((c) => c.$1 == 'report_comment_react').$2!;
      expect(react, {'p_comment': 50, 'p_emoji': '👍'});

      // A new one from the picker.
      await tester.tap(find.byKey(const ValueKey('react-53')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('react-53-❤️')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reaction-53-❤️')), findsOne);

      await tester.ensureVisible(find.byKey(const ValueKey('reply-50')));
      await tester.tap(find.byKey(const ValueKey('reply-50')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('reply-field')),
        'Collected, thank you!',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('reply-send')));
      await tester.pumpAndSettle();
      final reply = calls.lastWhere((c) => c.$1 == 'report_comment_reply').$2!;
      expect(reply, {'p_comment': 50, 'p_body': 'Collected, thank you!'});
      expect(find.byKey(const ValueKey('reply-comment-61')), findsOne);
      expect(find.byKey(const ValueKey('reply-box')), findsNothing);
    });
  });

  group('drafts', () {
    test('sent as the form closes: the draft doesn’t come back', () async {
      SharedPreferences.setMockInitialValues({});
      final store = DraftStore(user: 1);
      var text = '';
      final keeper = DraftKeeper(
        store: store,
        key: 'comment:1',
        read: () => {'text': text},
      );
      text = 'On its way';
      keeper.changed();
      keeper.dispose(); // Closed while sending: kept for now…
      await keeper.done(); // …and cleared once it's sent.
      expect(await store.read('comment:1'), isNull);
    });

    test('changes at the same time don’t lose each other', () async {
      SharedPreferences.setMockInitialValues({});
      final a = DraftStore(user: 1);
      final b = DraftStore(user: 1);
      await a.save('one', {'text': '1'});
      await Future.wait([
        a.save('two', {'text': '2'}),
        b.save('three', {'text': '3'}),
        a.clear('one'),
      ]);
      expect(await a.read('one'), isNull);
      expect((await a.read('two'))?['text'], '2');
      expect((await a.read('three'))?['text'], '3');
    });

    testWidgets('a new task’s text comes back until it’s added', (
      tester,
    ) async {
      await pump(tester);
      await newTask(tester);
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        'Ring the embassy',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byKey(const ValueKey('report-close')));
      await tester.pumpAndSettle();

      await newTask(tester);
      expect(text(tester, 'report-description'), 'Ring the embassy');
      expect(find.byKey(const ValueKey('task-draft-restored')), findsOne);
      await tester.tap(find.byKey(const ValueKey('task-draft-discard')));
      await tester.pumpAndSettle();
      expect(text(tester, 'report-description'), '');
      await tester.tap(find.byKey(const ValueKey('report-close')));
      await tester.pumpAndSettle();
      await newTask(tester);
      expect(find.byKey(const ValueKey('task-draft-restored')), findsNothing);

      // Added: nothing comes back.
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        'Order toner',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      await newTask(tester);
      expect(text(tester, 'report-description'), '');
    });

    testWidgets('a comment’s text comes back on its task until sent', (
      tester,
    ) async {
      final calls = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('board-card-1')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('comment-field')),
        'Waiting on the courier',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-detail')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('board-card-1')));
      await tester.pumpAndSettle();
      expect(text(tester, 'comment-field'), 'Waiting on the courier');
      expect(find.byKey(const ValueKey('comment-draft-restored')), findsOne);
      await tester.tap(find.byKey(const ValueKey('comment-send')));
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'report_comment_add'), isTrue);
      expect(
        find.byKey(const ValueKey('comment-draft-restored')),
        findsNothing,
      );
      final prefs = await SharedPreferences.getInstance();
      final kept = prefs.getString('drafts_local') ?? '{}';
      expect((jsonDecode(kept) as Map).containsKey('comment-1'), isFalse);
    });

    testWidgets('so does an unsent reply, under its comment', (tester) async {
      final calls = await pump(tester);
      Future<void> open() async {
        await tester.tap(find.byKey(const ValueKey('board-card-1')));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.ensureVisible(find.byKey(const ValueKey('reply-50')));
      await tester.tap(find.byKey(const ValueKey('reply-50')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('reply-field')),
        'Collected on Monday',
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await open();
      expect(text(tester, 'reply-field'), 'Collected on Monday');
      await tester.ensureVisible(find.byKey(const ValueKey('reply-send')));
      await tester.tap(find.byKey(const ValueKey('reply-send')));
      await tester.pumpAndSettle();
      final reply = calls.lastWhere((c) => c.$1 == 'report_comment_reply').$2!;
      expect(reply, {'p_comment': 50, 'p_body': 'Collected on Monday'});
      await tester.pump(const Duration(milliseconds: 600));
      final prefs = await SharedPreferences.getInstance();
      final kept = prefs.getString('drafts_local') ?? '{}';
      expect((jsonDecode(kept) as Map).containsKey('reply-1'), isFalse);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the template picker, the month, the
  // conversation with reactions and replies, and a restored draft.
  for (final (mode, size, ratio, scale, dark) in [
    ('desktop', const Size(1440, 1000), 1.0, 1.0, false),
    ('hi-res', const Size(3000, 2000), 2.0, 1.0, false),
    ('phone', const Size(390, 844), 1.0, 1.0, false),
    ('tablet-portrait-dark', const Size(720, 1152), 1.0, 1.15, true),
  ]) {
    testWidgets('pictures at $mode', skip: !capture, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-tasks-j-$name.png'),
      );
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, size: size, ratio: ratio, dark: dark);
      final phone = size.width / ratio < 600;

      await tester.tap(find.byKey(const ValueKey('layout-month')));
      await tester.pumpAndSettle();
      await shot('month');
      await tester.tap(find.byKey(const ValueKey('layout-board')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('board-card-1')).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('replies-50')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reply-50')));
      await tester.pumpAndSettle();
      await shot('comments');
      await tester.enterText(
        find.byKey(const ValueKey('comment-field')),
        'Following up with the courier now',
      );
      await tester.pump(const Duration(milliseconds: 600));
      if (phone) {
        await tester.pageBack();
      } else {
        await tester.tapAt(const Offset(10, 10));
      }
      await tester.pumpAndSettle();

      await newTask(tester);
      await tester.tap(find.byKey(const ValueKey('template-use')));
      await tester.pumpAndSettle();
      await shot('template-picker');
      await tester.tap(find.byKey(const ValueKey('template-1')));
      await tester.pumpAndSettle();
      await shot('template-used');
      await tester.tap(find.byKey(const ValueKey('template-save')));
      await tester.pumpAndSettle();
      await shot('template-save');
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('report-close')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('board-card-1')).first);
      await tester.pumpAndSettle();
      // The "Not saved" note from closing the form goes first.
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('comment-draft-restored')),
      );
      await tester.pumpAndSettle();
      await shot('comment-draft');
    });
  }
}
