import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/task_copy.dart';
import 'package:client_tracker/screens/daily_reports/task_detail.dart';
import 'package:client_tracker/screens/home/home_data.dart';
import 'package:client_tracker/screens/settings/hand_over_window.dart';
import 'package:client_tracker/screens/students/client_follow_up.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/follow_ups.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/hand_over.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/page_subline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'grid_fake.dart';

/// 3.48: the day to call a client again, tasks copied and started after
/// another, and someone's work handed over.
class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.admin,
  );
}

class _Role extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.admin;
}

void main() {
  setUpAll(loadShotFonts);

  final today = DateUtils.dateOnly(DateTime.now());
  DateTime day(int n) => DateUtils.addDaysToDate(today, n);
  final meta = ReportsMeta(
    today: today,
    myId: 1,
    myName: 'Amina Wanjiku',
    myDepartmentId: 1,
    scope: ReportScope.all,
    canAssign: true,
    mentionable: const [],
    people: const [ReportPerson(id: 2, fullName: 'Ellis Ndegwa')],
    departments: const [Department(id: 1, name: 'Applications', outputs: [])],
  );
  ActivityReport task({
    int id = 7,
    int owner = 1,
    TaskAfter? after,
    DateTime? due,
  }) => ActivityReport(
    id: id,
    userId: owner,
    userName: owner == 1 ? 'Amina Wanjiku' : 'Ellis Ndegwa',
    departmentId: 1,
    departmentName: 'Applications',
    description: 'Send the visa file',
    details: 'Everything in one PDF.',
    dueDate: due,
    after: after,
    checklist: const [
      CheckItem(id: 'a', text: 'Passport', done: true),
      CheckItem(id: 'b', text: 'Bank letter'),
    ],
  );
  const waiting = TaskAfter(id: 12, title: 'Pay the visa fee');

  /// Every call made, and what answers it.
  late List<(String, Map<String, Object?>)> calls;
  late Future<Object?> Function(String name, Map<String, Object?> p) answer;
  Future<Object?> call(String name, [Map<String, Object?>? p]) {
    calls.add((name, p ?? const {}));
    return answer(name, p ?? const {});
  }

  Map<String, Object?>? sent(String name) =>
      calls.where((c) => c.$1 == name).lastOrNull?.$2;

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    answer = (_, _) async => null;
    db = openInMemoryDatabase();
  });
  tearDown(() => db.close());

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget Function(BuildContext context) child, {
    Size size = const Size(1366, 768),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final chat = FakeChat([]);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(_Role.new),
        currentUserProvider.overrideWith(_Me.new),
        gridServiceProvider.overrideWithValue(GridService(FakeGrid().call)),
        staffDirectoryProvider.overrideWith((ref) async => const []),
        followUpsProvider.overrideWithValue(FollowUpsService(call)),
        handOverProvider.overrideWithValue(HandOverService(call)),
        studentsProvider.overrideWithValue(StudentsService(call)),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService((name, [p]) async {
            if (FakeChat.isChat(name)) return chat.call(name, p!);
            if (name == 'report_files') return const <Object>[];
            return await call(name, p) ?? await sampleReportCalls(name, p);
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
          home: Scaffold(body: Builder(builder: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Widget opens(void Function(BuildContext context) press) => Builder(
    builder: (context) => Center(
      child: TextButton(
        onPressed: () => press(context),
        child: const Text('Open'),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  group('A task that starts after another', () {
    test('isn’t late while it waits, and keeps it on this device', () {
      final t = task(due: day(-3), after: waiting);
      expect(t.startsLater, isTrue);
      expect(t.isOverdue(today), isFalse);
      expect(homeNeeds(now: DateTime.now(), tasks: [t]), isEmpty);
      final back = ActivityReport.fromJson(t.toJson());
      expect(back.after?.id, 12);
      expect(back.copyWith(description: 'Another').after?.title, waiting.title);
      final free = task(
        due: day(-3),
        after: const TaskAfter(id: 12, title: 'Paid', waits: false),
      );
      expect(free.isOverdue(today), isTrue);
      expect(homeNeeds(now: DateTime.now(), tasks: [free]), hasLength(1));
    });

    test('an older database says nothing of it', () {
      expect(ActivityReport.fromJson({'description': 'x'}).after, isNull);
      expect(tasksSubline(null, today), isNull);
    });

    testWidgets('is chosen, changed and freed on the task', (tester) async {
      var now = task();
      answer = (name, p) async {
        if (name == 'report_list') {
          return [
            now.toJson(),
            {...task(id: 12).toJson(), 'description': waiting.title},
          ];
        }
        if (name != 'report_start_after') return null;
        now = task(after: p['p_after'] == null ? null : waiting);
        return now.toJson();
      };
      await pump(
        tester,
        (_) => opens((c) => showReportDetails(c, meta: meta, report: task())),
      );
      await open(tester);
      await tester.ensureVisible(byKey('detail-row-after'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'detail-row-after');
      // Not itself, and not a new one.
      expect(byKey('pick-task-7'), findsNothing);
      expect(byKey('pick-task-new'), findsNothing);
      await tester.tap(find.text(waiting.title));
      await tester.pumpAndSettle();
      expect(sent('report_start_after'), {'p_report': 7, 'p_after': 12});
      expect(find.textContaining('told when it’s finished'), findsOneWidget);

      await tapKey(tester, 'detail-row-after');
      await tester.ensureVisible(byKey('detail-after-clear'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'detail-after-clear');
      expect(sent('report_start_after'), {'p_report': 7, 'p_after': null});
    });
  });

  group('A copy of a task', () {
    test('starts clean', () {
      final copy = copyOfTask(task(owner: 2, due: today, after: waiting));
      expect(copy.id, isNull);
      expect(copy.dueDate, isNull);
      expect(copy.after, isNull);
      expect(copy.checklist.map((i) => i.text), ['Passport', 'Bank letter']);
      expect(copy.checklist.any((i) => i.done), isFalse);
      expect(copy.checklist.first.id, isNot('a'));
    });

    testWidgets('opens as a new task with its details and steps', (
      tester,
    ) async {
      await pump(
        tester,
        (_) => opens((c) => duplicateTask(c, meta: meta, task: task(owner: 2))),
      );
      await open(tester);
      expect(find.text('Send the visa file'), findsOneWidget);
      expect(find.text('Everything in one PDF.'), findsOneWidget);
      expect(find.text('Ellis Ndegwa'), findsWidgets);
    });
  });

  group('Call a client again', () {
    Map<String, Object?> row(int user, DateTime d, [String note = '']) => {
      'rec': 'rec1',
      'user_id': user,
      'user_name': user == 1 ? 'Amina Wanjiku' : 'Ellis Ndegwa',
      'day': d.toIso8601String().substring(0, 10),
      'note': note,
    };

    test('shows on Home from that day', () {
      FollowUp on(int n) => FollowUp(
        rec: 'rec$n',
        userId: 1,
        day: day(n),
        note: 'Ask about the letter',
      );
      final needs = homeNeeds(
        now: DateTime.now(),
        calls: [on(1), on(0), on(-2)],
        names: const {'rec0': 'Wren Hale'},
      );
      expect(needs.map((n) => n.id), ['rec-2', 'rec0']);
      expect(needs.first.late, isTrue);
      expect(needs.last.title, 'Call Wren Hale');
      expect(needs.last.detail, 'For today · Ask about the letter');
    });

    testWidgets('a day is set, and done', (tester) async {
      final rows = [row(2, day(9), 'Her exam')];
      answer = (name, p) async {
        if (name == 'client_follow_up_set') {
          rows.removeWhere((r) => r['user_id'] == 1);
          if (p['p_day'] case final String d) {
            rows.add(row(1, DateTime.parse(d), '${p['p_note']}'));
          }
        }
        return rows;
      };
      final c = await pump(
        tester,
        (_) => const SingleChildScrollView(
          child: ClientFollowUpSection(rec: 'rec1', name: 'Wren Hale'),
        ),
      );
      expect(find.textContaining('Ellis Ndegwa · Her exam'), findsOneWidget);
      await tapKey(tester, 'follow-up-set');
      // Without a day nothing is saved.
      await tapKey(tester, 'follow-up-save');
      expect(find.text('Choose the day'), findsWidgets);
      expect(sent('client_follow_up_set'), isNull);
      await tapKey(tester, 'follow-up-quick-2');
      await tester.enterText(
        find.descendant(
          of: byKey('follow-up-note'),
          matching: find.byType(EditableText),
        ),
        'Bank letter',
      );
      await tapKey(tester, 'follow-up-save');
      expect(sent('client_follow_up_set')!['p_note'], 'Bank letter');
      expect(find.text('Bank letter'), findsOneWidget);
      expect(c.read(myFollowUpsProvider)!.single.note, 'Bank letter');
      await tapKey(tester, 'follow-up-done');
      expect(sent('client_follow_up_set')!['p_day'], isNull);
      expect(c.read(myFollowUpsProvider), isEmpty);
      expect(byKey('follow-up-set'), findsOneWidget);
    });

    testWidgets('says why it can’t be read', (tester) async {
      answer = (_, _) => Future.error(CloudException('no_access'));
      await pump(
        tester,
        (_) => const ClientFollowUpSection(rec: 'rec1', name: 'Wren Hale'),
      );
      expect(byKey('follow-up-error'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('Handing over someone’s work', () {
    const from = AppUser(
      id: 2,
      username: 'ellis',
      fullName: 'Ellis Ndegwa',
      role: UserRole.team,
    );
    const tori = AppUser(
      id: 3,
      username: 'tori',
      fullName: 'Tori Hale',
      role: UserRole.team,
    );
    Map<String, Object?> left(Object? to, {int tasks = 4}) => {
      'tasks': tasks,
      'checks': tasks == 0 ? 0 : 2,
      'groups': 0,
      'follow_ups': tasks == 0 ? 0 : 1,
      'clients': tasks == 0
          ? const <Object>[]
          : [
              for (var i = 0; i < 21; i++)
                {'rec': 'r$i', 'name': 'Client $i', 'visa': false},
              {'rec': 'v1', 'name': 'Client V', 'visa': true},
            ],
      'contact': to == null ? null : 'Tori',
      'visa_contact': null,
    };

    testWidgets('clients go first, then the rest that’s ticked', (
      tester,
    ) async {
      answer = (name, p) async => name == 'hand_over' ? left(p['p_to']) : {};
      AppUser? got;
      await pump(
        tester,
        (_) => opens(
          (c) async =>
              got = await showHandOver(c, from: from, colleagues: [tori]),
        ),
      );
      await open(tester);
      expect(find.text('4 open tasks'), findsOneWidget);
      expect(find.text('22 clients'), findsOneWidget);
      expect(byKey('hand-over-groups'), findsNothing);
      // Nobody chosen yet.
      await tapKey(tester, 'hand-over-do');
      expect(sent('hand_over_do'), isNull);
      await tapKey(tester, 'hand-over-to');
      await tester.tap(find.text('Tori Hale').last);
      await tester.pumpAndSettle();
      expect(sent('hand_over'), {'p_from': 2, 'p_to': 3});
      expect(find.textContaining('1 stay'), findsOneWidget);
      await tapKey(tester, 'hand-over-checks');
      await tapKey(tester, 'hand-over-do');
      final moved = [
        for (final (name, p) in calls)
          if (name == 'students_reassign') p,
      ];
      expect(moved.map((p) => (p['p_ids']! as List).length), [20, 1]);
      expect(moved.every((p) => p['p_contact'] == 'Tori'), isTrue);
      expect(sent('hand_over_do'), {
        'p_from': 2,
        'p_to': 3,
        'p_what': ['tasks', 'follow_ups'],
      });
      expect(calls.last.$1, 'hand_over_do');
      expect(got?.id, 3);
    });

    testWidgets('says what went wrong, with what’s left', (tester) async {
      answer = (name, p) => name == 'students_reassign'
          ? Future.error(CloudException('airtable_limit'))
          : Future.value(left(p['p_to']));
      await pump(
        tester,
        (_) => opens((c) => showHandOver(c, from: from, colleagues: [tori])),
      );
      await open(tester);
      await tapKey(tester, 'hand-over-to');
      await tester.tap(find.text('Tori Hale').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'hand-over-do');
      expect(byKey('hand-over-error'), findsOneWidget);
      expect(sent('hand_over_do'), isNull);
      expect(find.text('Hand over'), findsOneWidget);
    });

    testWidgets('nothing left', (tester) async {
      answer = (_, p) async => left(p['p_to'], tasks: 0);
      await pump(
        tester,
        (_) => opens((c) => showHandOver(c, from: from, colleagues: [tori])),
      );
      await open(tester);
      expect(find.text('Nothing to hand over'), findsOneWidget);
      expect(byKey('hand-over-do'), findsNothing);
    });

    for (final (name, size, ratio, text, brightness) in [
      ('laptop-light', const Size(1366, 768), 1.0, 1.0, Brightness.light),
      ('hires-dark', const Size(3000, 2000), 2.0, 1.0, Brightness.dark),
      (
        'tablet-portrait-dark',
        const Size(1080, 1728),
        1.5,
        1.15,
        Brightness.dark,
      ),
      ('phone-light', const Size(1080, 2400), 3.0, 1.0, Brightness.light),
    ]) {
      testWidgets('pictures $name', skip: !captureShots, (tester) async {
        Future<void> shot(String what) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/work-$name-$what.png'),
        );
        answer = (n, p) async => switch (n) {
          'hand_over' => left(p['p_to']),
          'client_follow_ups' || 'client_follow_up_set' => [
            {
              'rec': 'rec1',
              'user_id': 1,
              'user_name': 'Amina Wanjiku',
              'day': '$today'.substring(0, 10),
              'note': 'Ask about the bank letter',
            },
            {
              'rec': 'rec1',
              'user_id': 2,
              'user_name': 'Ellis Ndegwa',
              'day': '${day(9)}'.substring(0, 10),
              'note': 'After the exam',
            },
          ],
          _ => null,
        };
        late BuildContext page;
        await pump(
          tester,
          size: size,
          ratio: ratio,
          text: text,
          brightness: brightness,
          (context) {
            page = context;
            return const SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: ClientFollowUpSection(rec: 'rec1', name: 'Wren Hale'),
            );
          },
        );
        await shot('call-again');
        // (On a phone its buttons are in its middle.)
        await tester.tap(find.text('Ask about the bank letter'));
        await tester.pumpAndSettle();
        await shot('call-again-window');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        showHandOver(page, from: from, colleagues: [tori]).ignore();
        await tester.pumpAndSettle();
        await tapKey(tester, 'hand-over-to');
        await tester.tap(find.text('Tori Hale').last);
        await tester.pumpAndSettle();
        await shot('hand-over');
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
        showReportDetails(
          page,
          meta: meta,
          report: task(after: waiting, due: day(-1)),
        ).ignore();
        await tester.pumpAndSettle();
        await tester.ensureVisible(byKey('detail-row-after'));
        await tester.pumpAndSettle();
        await tapKey(tester, 'detail-row-after');
        await tester.ensureVisible(byKey('detail-after-clear'));
        await tester.pumpAndSettle();
        await shot('starts-after');
      });
    }
  });
}
