// Before the office starts: what one person does shows for the next one, a
// change made on an older copy isn't lost or refused, and whoever gives out
// work sees who is on leave.
import 'dart:async';
import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/report_editor.dart';
import 'package:client_tracker/screens/daily_reports/task_detail.dart';
import 'package:client_tracker/screens/daily_reports/task_files.dart';
import 'package:client_tracker/screens/todo/quick_todo.dart';
import 'package:client_tracker/screens/todo/todo_send.dart' show sentLabel;
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/leave_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_fake.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;

import 'package:client_tracker/models/dates.dart';

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 5,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.team,
  );
}

class _Badge extends ReportBadgeNotifier {
  @override
  ReportBadge? build() => const ReportBadge(latest: 0);

  @override
  Future<void> refresh() async {}

  void now(ReportBadge b) => state = b;
}

const _today = '2027-01-04';

Map<String, Object?> _row(ActivityReport t, {DateTime? at}) => {
  ...t.toJson(),
  'updated_at': (at ?? DateTime.now()).toUtc().toIso8601String(),
};

/// The online database, with one task in it and the rules for who changes
/// what on it.
class _Online {
  _Online([ActivityReport? task]) {
    if (task != null) tasks[task.id!] = _row(task, at: DateTime(2027, 1, 4, 8));
  }

  final tasks = <int, Map<String, Object?>>{};
  final asked = <(String, Map<String, Object?>)>[];
  final chat = <Map<String, Object?>>[];
  List<Map<String, Object?>> team = [];
  bool up = true;
  bool filesDown = false;

  /// Held until it's done, to change something meanwhile.
  Completer<void>? hold;
  int _next = 100;

  List<Map<String, Object?>> of(String rpc) => [
    for (final (name, p) in asked)
      if (name == rpc) p,
  ];

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    if (!up) throw const SocketException('Failed host lookup');
    asked.add((name, p ?? const {}));
    switch (name) {
      case 'report_start':
        return {
          'meta': {
            'today': _today,
            'me': {'id': 5, 'full_name': 'Amina Wanjiku', 'department_id': 1},
          },
          'badge': {'unread': 0, 'latest': 0},
          'tasks': <Object?>[],
          'submissions': <Object?>[],
        };
      case 'report_list':
        final search = '${(p!['p_filter'] as Map)['search'] ?? ''}';
        final id = int.tryParse(search.replaceFirst('#', ''));
        return [?tasks[id]];
      case 'report_save':
        await hold?.future;
        final r = (p!['p_report'] as Map).cast<String, Object?>();
        final id = r['id'] as int?;
        final before = tasks[id];
        if (before != null) {
          if (before['assigned_by'] == 5 &&
              before['user_id'] != 5 &&
              r['status'] != before['status']) {
            throw CloudException('status_by_doer');
          }
          if (before['assigned_by'] != null &&
              before['assigned_by'] != 5 &&
              (r['due_date'] != before['due_date'] ||
                  r['details'] != before['details'])) {
            throw CloudException('set_by_assigner');
          }
        }
        final made = {
          ...?before,
          ...r,
          'id': id ?? _next++,
          'user_id': r['user_id'] ?? 5,
          if (r['submit'] == true) 'review': 'submitted',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };
        tasks[made['id']! as int] = made;
        return made;
      case 'report_delete':
        tasks.remove(p!['p_report']);
        return null;
      case 'report_files':
        if (filesDown) throw CloudException('server_error');
        return [
          {'id': 3, 'report_id': 13, 'name': 'January files.pdf', 'size': 900},
        ];
      case 'task_chat':
        return chatReply(chat);
      case 'leave_list':
        return {
          'me': {'id': 5},
          'today': _today,
          'team': team,
        };
      default:
        return const <Object?>[];
    }
  }
}

Map<String, Object?> _leave(int user, String name, DateTime from, DateTime to) {
  String day(DateTime d) => dateKey(d);
  return {
    'id': user * 10,
    'user_id': user,
    'name': name,
    'start_date': day(from),
    'end_date': day(to),
  };
}

const _given = ActivityReport(
  id: 12,
  userId: 7,
  userName: 'Brian Otieno',
  assignedBy: 5,
  assignedByName: 'Amina Wanjiku',
  departmentId: 1,
  description: 'Call the embassy',
  checklist: [CheckItem(id: 'a', text: 'Ring')],
);

const _got = ActivityReport(
  id: 13,
  userId: 5,
  userName: 'Amina Wanjiku',
  assignedBy: 9,
  assignedByName: 'Grace Achieng',
  departmentId: 1,
  description: 'Audit the January files',
  details: 'All forty of them',
);

ReportsMeta _meta({List<OutputField> outputs = const []}) => ReportsMeta(
  today: DateTime(2027, 1, 4),
  myId: 5,
  myName: 'Amina Wanjiku',
  myDepartmentId: 1,
  scope: ReportScope.department,
  canAssign: true,
  departments: [Department(id: 1, name: 'Applications', outputs: outputs)],
  people: const [
    ReportPerson(id: 5, fullName: 'Amina Wanjiku', departmentId: 1),
    ReportPerson(id: 7, fullName: 'Brian Otieno', departmentId: 1),
    ReportPerson(id: 8, fullName: 'Halima Noor', departmentId: 1),
  ],
);

void main() {
  setUpAll(loadShotFonts);
  late _Online online;
  late ProviderContainer container;

  ProviderContainer start(_Online o) {
    SharedPreferences.setMockInitialValues({});
    online = o;
    late final ProviderContainer made;
    made = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Me.new),
        accountsEnabledProvider.overrideWithValue(true),
        reportBadgeProvider.overrideWith(_Badge.new),
        dailyReportsProvider.overrideWith(
          (ref) => DailyReportsService(
            online.call,
            onChanged: () => ref.read(reportsChangedProvider.notifier).bump(),
          ),
        ),
        leaveServiceProvider.overrideWithValue(LeaveService(online.call)),
      ],
    );
    addTearDown(made.dispose);
    return container = made;
  }

  ReportOutboxNotifier outbox() =>
      container.read(reportOutboxProvider.notifier);

  group('the counts', () {
    test('a message, or a chat read, is news for the menu', () {
      const none = ReportBadge(latest: 4);
      expect(none == const ReportBadge(latest: 4, inbox: 1), isFalse);
      expect(none == const ReportBadge(latest: 4, messages: 1), isFalse);
      expect(none, const ReportBadge(latest: 4));
      expect(none.hashCode, const ReportBadge(latest: 4).hashCode);
    });

    test('a message alone isn’t news about work', () {
      const before = ReportBadge(latest: 4, unread: 1);
      const message = ReportBadge(latest: 5, unread: 1, messages: 1, inbox: 1);
      const task = ReportBadge(latest: 5, unread: 2);
      expect(message.workSince(before), isFalse);
      expect(task.workSince(before), isTrue);
      // Sent for review or taken back: the count alone says it.
      expect(
        const ReportBadge(latest: 4, unread: 1, toReview: 1).workSince(before),
        isTrue,
      );
      // Reading one isn't.
      expect(const ReportBadge(latest: 3).workSince(before), isFalse);
    });

    test('news makes tasks and leave be read again, on any page', () async {
      start(_Online());
      final tasks = <int>[], leave = <int>[];
      container
        ..listen(reportsChangedProvider, (_, n) => tasks.add(n))
        ..listen(leaveVersionProvider, (_, n) => leave.add(n))
        ..listen(reportStartProvider, (_, _) {});
      await container.read(reportStartProvider.notifier).refresh();
      final badge = container.read(reportBadgeProvider.notifier) as _Badge;
      badge.now(const ReportBadge(latest: 3, unread: 1));
      await pumpEventQueue();
      expect(tasks, hasLength(1));
      expect(leave, hasLength(1));
      // A message: neither.
      badge.now(const ReportBadge(latest: 4, unread: 1, messages: 1, inbox: 1));
      await pumpEventQueue();
      expect(tasks, hasLength(1));
      expect(leave, hasLength(1));
    });
  });

  test('Refresh reads the team’s tasks again too', () async {
    start(_Online());
    final told = <int>[];
    container
      ..listen(reportsChangedProvider, (_, n) => told.add(n))
      ..listen(reportStartProvider, (_, _) {});
    final tasks = container.read(reportStartProvider.notifier);
    await tasks.refresh();
    await pumpEventQueue();
    expect(told, isEmpty);
    final before = online.of('report_start').length;
    await tasks.reload();
    await pumpEventQueue();
    expect(told, hasLength(1));
    // Once, not twice.
    expect(online.of('report_start'), hasLength(before + 1));
  });

  test(
    'a to-do sent while offline follows its task once it’s online',
    () async {
      start(_Online());
      container.listen(todoListProvider, (_, _) {});
      await pumpEventQueue();
      final list = container.read(todoListProvider.notifier);
      final item = list.add(const TodoItem(id: 0, title: 'Call the school'));
      online.up = false;
      final o = await outbox().save(
        const ActivityReport(description: 'Call the school'),
      );
      list.markSent(item.key, waitingSentId(o.task.clientOp!));
      expect(sentLabel(list.byKey(item.key)!), 'Waiting to send');
      online.up = true;
      await outbox().flush();
      await pumpEventQueue();
      final id = online.tasks.values.last['id']! as int;
      expect(list.byKey(item.key)!.sentId, id);
    },
  );

  test('one whose task was discarded is an ordinary to-do again', () async {
    start(_Online());
    container.listen(todoListProvider, (_, _) {});
    await pumpEventQueue();
    final list = container.read(todoListProvider.notifier);
    final item = list.add(const TodoItem(id: 0, title: 'Call the school'));
    online.up = false;
    Future<SaveOutcome> send() async {
      final o = await outbox().save(
        const ActivityReport(description: 'Call the school'),
      );
      list.markSent(item.key, waitingSentId(o.task.clientOp!));
      return o;
    }

    final o = await send();
    expect(outbox().cancel(o.task.id!), isTrue);
    await pumpEventQueue();
    expect(list.byKey(item.key)!.sent, isFalse);
    expect(sentLabel(list.byKey(item.key)!), isNull);
    // It can be sent again, and then follows that task.
    await send();
    online.up = true;
    await outbox().flush();
    await pumpEventQueue();
    final id = online.tasks.values.last['id']! as int;
    expect(list.byKey(item.key)!.sentId, id);
  });

  group('a change on an older copy', () {
    test('whoever gave it changes the day: the doer’s status stays', () async {
      start(_Online(_given));
      online.tasks[12]!['status'] = 'in_progress';
      final o = await outbox().save(
        _given.copyWith(dueDate: DateTime(2027, 1, 9)),
      );
      expect(o.queued, isFalse);
      expect(online.tasks[12]!['status'], 'in_progress');
      expect(online.tasks[12]!['due_date'], '2027-01-09');
    });

    test('the doer starts it: the new day stays', () async {
      start(_Online(_got));
      online.tasks[13]!['due_date'] = '2027-01-20';
      await outbox().save(_got.withStatus(ReportStatus.inProgress));
      expect(online.tasks[13]!['status'], 'in_progress');
      expect(online.tasks[13]!['due_date'], '2027-01-20');
    });

    test('other refusals are still said', () async {
      final gone = _Refusing('already_submitted');
      final other = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith(_Me.new),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(gone.call),
          ),
        ],
      );
      addTearDown(other.dispose);
      await expectLater(
        other.read(reportOutboxProvider.notifier).save(_got),
        throwsA(isA<CloudException>()),
      );
      expect(gone.asked, ['report_save']);
    });

    test('steps ticked meanwhile aren’t undone', () async {
      start(_Online(_given));
      online.tasks[12]!['checklist'] = [
        {'id': 'a', 'text': 'Ring', 'done': true},
      ];
      await outbox().save(_given.copyWith(urgency: TaskUrgency.high));
      expect(
        (online.of('report_save').last['p_report']! as Map).containsKey(
          'checklist',
        ),
        isFalse,
      );
      expect(online.tasks[12]!['urgency'], 'high');
      expect(
        ((online.tasks[12]!['checklist']! as List).single as Map)['done'],
        true,
      );
      // A new task's steps go with it.
      expect(
        const ActivityReport(
          description: 'New',
          checklist: [CheckItem(id: 'b', text: 'One')],
        ).toSaveJson(steps: false)['checklist'],
        hasLength(1),
      );
    });

    test('one kept offline finds its way too', () async {
      start(_Online(_got));
      online.up = false;
      final o = await outbox().save(_got.withStatus(ReportStatus.inProgress));
      expect(o.queued, isTrue);
      online
        ..up = true
        ..tasks[13]!['due_date'] = '2027-01-20';
      await outbox().flush();
      expect(container.read(reportOutboxProvider), isEmpty);
      expect(online.tasks[13]!['status'], 'in_progress');
      expect(online.tasks[13]!['due_date'], '2027-01-20');
    });
  });

  group('while it’s being sent', () {
    test('a new task changed again: the change goes to the same one', () async {
      start(_Online());
      online.up = false;
      final first = await outbox().save(
        const ActivityReport(description: 'Ring the college'),
      );
      online
        ..up = true
        ..hold = Completer();
      final sending = outbox().flush();
      await pumpEventQueue();
      await outbox().save(first.task.copyWith(description: 'Ring the bank'));
      online.hold!.complete();
      await sending;
      final left = container.read(reportOutboxProvider).single;
      expect(left.payload['id'], 100);
      expect(left.payload.containsKey('op'), isFalse);
      await outbox().flush();
      expect(online.tasks, hasLength(1));
      expect(online.tasks[100]!['description'], 'Ring the bank');
      expect(container.read(reportOutboxProvider), isEmpty);
    });

    test('taken back just then: it goes online too', () async {
      start(_Online());
      online.up = false;
      final first = await outbox().save(
        const ActivityReport(description: 'Ring the college'),
      );
      online
        ..up = true
        ..hold = Completer();
      final sending = outbox().flush();
      await pumpEventQueue();
      expect(outbox().cancel(first.task.id!), isTrue);
      online.hold!.complete();
      await sending;
      expect(online.tasks, isEmpty);
    });
  });

  group('on leave', () {
    final today = DateTime(2027, 1, 4);
    LeaveRequest leave(int from, int to, {HalfDay? half}) => LeaveRequest(
      id: 1,
      userId: 7,
      name: 'Brian Otieno',
      start: DateTime(2027, 1, from),
      end: DateTime(2027, 1, to),
      half: half,
    );

    test('in words', () {
      expect(awayText(leave(4, 4), today), 'Away today');
      expect(awayText(leave(2, 8), today), 'Away until Fri 8 Jan');
      expect(awayText(leave(12, 15), today), 'Away 12 – 15 Jan');
      expect(
        awayText(leave(12, 12, half: HalfDay.morning), today),
        'Away Tue 12 Jan, morning',
      );
    });

    test('the first that touches the days asked about', () {
      final team = [leave(20, 22), leave(8, 9)];
      expect(firstAway(team, 7, today, DateTime(2027, 1, 30)), team[1]);
      expect(firstAway(team, 7, today, DateTime(2027, 1, 7)), isNull);
      expect(firstAway(team, 8, today, DateTime(2027, 1, 30)), isNull);
    });
  });

  Future<void> pump(
    WidgetTester tester,
    Future<Object?> Function(BuildContext) open, {
    Size size = const Size(1200, 1000),
    double ratio = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => open(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('work someone gave you: what you did goes in the note', (
    tester,
  ) async {
    start(_Online(_got));
    await pump(
      tester,
      (context) => showSubmitDialog(context, meta: _meta(), task: _got),
    );
    // What was asked for is shown, not typed over.
    expect(find.text('All forty of them'), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-details')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('submit-note')),
      'Checked them all',
    );
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submit-error')), findsNothing);
    final sent = online.of('report_save').single['p_report']! as Map;
    expect(sent['note'], 'Checked them all');
    expect(sent['details'], 'All forty of them');
    expect(online.tasks[13]!['review'], 'submitted');
  });

  testWidgets('giving out work says who is on leave before it’s due', (
    tester,
  ) async {
    final today = nairobiToday();
    start(_Online());
    online.team = [
      _leave(7, 'Brian Otieno', today, today.add(const Duration(days: 2))),
    ];
    await pump(
      tester,
      (context) => showReportEditor(context, meta: _meta(), assign: true),
    );
    await tester.tap(find.byKey(const ValueKey('assign-person')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('away-line-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('away-line-8')), findsNothing);
    expect(find.byKey(const ValueKey('away-note')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('assign-7')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('away-note')), findsOneWidget);
    expect(find.textContaining('Brian Otieno · Away until'), findsOneWidget);
  });

  testWidgets('an open task shows what someone else changed', (tester) async {
    start(_Online(_given));
    await pump(
      tester,
      (context) => showReportDetails(
        context,
        meta: _meta(),
        report: ActivityReport.fromJson(online.tasks[12]!),
      ),
    );
    expect(find.text('Call the embassy'), findsWidgets);
    online.tasks[12] = _row(
      _given.copyWith(description: 'Call the embassy again'),
      at: DateTime(2027, 1, 4, 9),
    );
    container.read(reportsChangedProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(find.text('Call the embassy again'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an article’s title is only words in a to-do', (tester) async {
    start(_Online());
    await pump(
      tester,
      (context) => showQuickTodo(context, title: 'Read: Fees go up on Monday'),
    );
    container.listen(todoListProvider, (_, _) {});
    await tester.enterText(
      find.byKey(const ValueKey('quick-todo-input')),
      'Read: Fees go up on Monday tomorrow',
    );
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-todo-add')));
    await tester.pumpAndSettle();
    final made = container.read(todoListProvider).single;
    expect(made.title, 'Read: Fees go up on Monday');
    final today = todoToday();
    expect(made.day, DateTime(today.year, today.month, today.day + 1));
    // (It's sent online a moment after.)
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('files that couldn’t be read say so, and Try again reads them', (
    tester,
  ) async {
    start(_Online(_got));
    online.filesDown = true;
    await pump(
      tester,
      (context) => showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: TaskFiles(task: _got, meta: _meta(), admin: false),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('files-error')), findsOneWidget);
    expect(find.textContaining('None yet'), findsNothing);
    expect(find.byKey(const ValueKey('file-attach')), findsNothing);
    online.filesDown = false;
    await tester.tap(find.byKey(const ValueKey('files-again')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files-error')), findsNothing);
    expect(find.text('January files.pdf'), findsOneWidget);
    expect(find.byKey(const ValueKey('file-attach')), findsOneWidget);
  });
  // UI_REVIEW_CAPTURE=1: pictures of what's new here, at each size.
  for (final (mode, size, _, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-people-$name.png'),
      );
      final today = nairobiToday();
      start(_Online(_got));
      online.team = [
        _leave(7, 'Brian Otieno', today, today.add(const Duration(days: 2))),
      ];
      Future<void> open(Future<Object?> Function(BuildContext) what) async {
        await tester.pumpWidget(const SizedBox());
        await pump(
          tester,
          what,
          size: size,
          ratio: ratio,
          brightness: brightness,
        );
      }

      await open(
        (context) => showReportEditor(context, meta: _meta(), assign: true),
      );
      await tester.tap(find.byKey(const ValueKey('assign-person')));
      await tester.pumpAndSettle();
      await shot('assign-choose');
      await tester.tap(find.byKey(const ValueKey('assign-7')));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await shot('assign-away');
      await open(
        (context) => showSubmitDialog(context, meta: _meta(), task: _got),
      );
      await shot('submit');
      online.filesDown = true;
      await open(
        (context) => showDialog<void>(
          context: context,
          builder: (_) => Dialog(
            child: TaskFiles(task: _got, meta: _meta(), admin: false),
          ),
        ),
      );
      await shot('files-failed');
    });
  }
}

/// Refuses every save.
class _Refusing {
  _Refusing(this.code);
  final String code;
  final asked = <String>[];

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    asked.add(name);
    throw CloudException(code);
  }
}
