// Home, the page the app opens on: what it says needs the person and in
// which order, what each role finds there, and what can be done from it.
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/screens/bar_actions.dart';
import 'package:client_tracker/screens/home/home_actions.dart';
import 'package:client_tracker/screens/home/home_data.dart';
import 'package:client_tracker/screens/home/home_hero.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/favourites_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/leave_service.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/services/student_documents.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'news_test.dart' show FakeNewsBackend;
import 'review_fonts.dart';
import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

class _Start extends ReportStartNotifier {
  _Start(this.start);
  final ReportsStart? start;
  @override
  ReportsStart? build() => start;
}

/// Counts as read from [online] straight away, without its minute timer.
class _Badge extends ReportBadgeNotifier {
  _Badge(this.online);
  final _Online online;

  @override
  ReportBadge? build() {
    ref.watch(reportsChangedProvider);
    if (online.offline) return null;
    return ReportBadge.fromJson({
      ...online.badge,
      'to_review': 2 - online.approved.length,
    });
  }

  @override
  Future<void> refresh() async => ref.invalidateSelf();
}

class _Students extends StudentsCache {
  _Students(this.data);
  final StudentsData data;
  @override
  StudentsData? build() => data;
}

class _Tables extends GridTablesNotifier {
  _Tables(this.tables);
  final List<GridTable> tables;
  @override
  List<GridTable> build() => tables;
}

class _Documents extends ExpiringDocuments {
  _Documents(this.documents);
  final List<StudentDocument> documents;
  @override
  List<StudentDocument>? build() => documents;
}

/// The sample students, theirs with no note since long ago.
Map<String, Object?> _quietStudents() {
  final data = sampleStudents();
  for (final s in data['students']! as List) {
    final more = (s as Map)['x'];
    if (more is Map) more['Notes'] = '01/02/2026 Admin - rang the student.';
  }
  return data;
}

AppUser _user(
  UserRole role, {
  int id = 1,
  String name = 'Amina Wanjiku',
  Set<String>? pages,
}) => AppUser(
  id: id,
  username: 'amina',
  fullName: name,
  role: role,
  pages: pages,
);

const _tables = [
  GridTable(id: 1, name: 'Universities', group: 'Admissions', level: 3),
  GridTable(id: 2, name: 'Agents', group: 'Admissions', level: 2),
  GridTable(id: 3, name: 'Price list', group: 'Office'),
];

/// The online calls Home makes: one waiting for review, one mention,
/// someone away and one leave to decide. [calls] keeps what was asked.
class _Online {
  final calls = <(String, Map<String, Object?>?)>[];
  Map<String, Object?> badge = {
    'unread': 1,
    'to_review': 2,
    'needs_report': true,
    'submitted_today': false,
  };
  final approved = <int>{};

  /// Besides the mention in a task.
  final more = <Map<String, Object?>>[];
  bool offline = false;

  int count(String name) => calls.where((c) => c.$1 == name).length;

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add((name, p));
    if (offline) throw CloudException('offline');
    // (The office's day, as the page has it.)
    final now = homeNow();
    String day(int from) =>
        DateUtils.dateOnly(now)
            .add(Duration(days: from))
            .toIso8601String()
            .substring(0, 10);
    switch (name) {
      case 'report_list':
        return [
          for (final t in sampleTeamTasks())
            if (t['review'] == 'submitted' && !approved.contains(t['id'])) t,
        ];
      case 'report_review':
        approved.add(p!['p_report']! as int);
        return {
          ...sampleTeamTasks().firstWhere((t) => t['id'] == p['p_report']),
          'review': 'approved',
        };
      case 'report_notifications':
        return [
          {
            'id': 7,
            'kind': 'mention',
            'created_at': now
                .subtract(const Duration(minutes: 20))
                .toUtc()
                .toIso8601String(),
            'report_id': 21,
            'body': 'Can you check the slots?',
            'read': badge['unread'] == 0,
            'actor_name': 'Ellis',
            'task': 'Call the embassy about visa slots',
          },
          ...more,
        ];
      case 'report_notifications_read':
        badge['unread'] = 0;
        return null;
      case 'leave_list':
        return {
          'me': {'id': 1, 'admin': true, 'approver': true},
          'today': day(0),
          'mine': <Object?>[],
          'to_approve': [
            {
              'id': 3,
              'user_id': 9,
              'name': 'Tori Barasa',
              'type': 'annual',
              'start_date': day(9),
              'end_date': day(11),
              'status': 'pending',
            },
          ],
          'team': [
            {
              'id': 4,
              'user_id': 8,
              'name': 'Devon Kiprono',
              'start_date': day(-1),
              'end_date': day(1),
            },
          ],
        };
    }
    throw CloudException('offline');
  }
}

void main() {
  setUpAll(loadReviewFonts);

  final today = DateTime(2026, 11, 18);
  final now = DateTime(2026, 11, 18, 10, 30);

  ActivityReport task(
    int id, {
    String? title,
    DateTime? due,
    int? minute,
    ReportStatus status = ReportStatus.inProgress,
    ReviewState review = ReviewState.none,
    DateTime? snoozed,
    String note = '',
  }) => ActivityReport(
    id: id,
    userId: 1,
    departmentId: 1,
    description: title ?? 'Task $id',
    dueDate: due,
    dueMinute: minute,
    status: status,
    review: review,
    snoozedUntil: snoozed,
    lastReviewNote: note,
  );

  group('what needs you', () {
    test('the most pressing first, whatever it came from', () {
      final needs = homeNeeds(
        now: now,
        tasks: [
          task(1, due: today),
          task(2, due: today.subtract(const Duration(days: 2))),
          task(3, due: today.subtract(const Duration(days: 5))),
          task(4, review: ReviewState.returned, note: 'Add the date'),
          task(5, due: today.add(const Duration(days: 1))),
          task(6),
          task(7, due: today, minute: 9 * 60),
          task(8, due: today, minute: 15 * 60 + 30),
          task(
            9,
            due: today.subtract(const Duration(days: 1)),
            snoozed: today.add(const Duration(days: 1)),
          ),
          task(10, due: today, status: ReportStatus.done),
        ],
        leave: [
          LeaveRequest(
            id: 3,
            userId: 9,
            name: 'Tori',
            type: LeaveType.annual,
            start: DateTime(2026, 12, 1),
            end: DateTime(2026, 12, 2),
          ),
        ],
      );
      expect(needs.map((n) => n.key), [
        'overdue-3',
        'overdue-2',
        'overdue-7',
        'returned-4',
        'dueToday-8',
        'dueToday-1',
        'leave-3',
      ]);
      expect(needs[0].detail, 'Overdue · was due 13 Nov');
      expect(needs[2].detail, 'Overdue · was due 9 am');
      expect(needs[3].detail, 'Returned: Add the date');
      expect(needs[4].detail, 'Due today, 3:30 pm');
      expect(needs[6].title, 'Tori asked for leave');
      expect(
        homeSummary(needs, reviews: 0, todos: 0),
        '3 tasks overdue, 2 due today, 1 returned to you',
      );
    });

    test('reviews show one by one, or how many when they can’t be read', () {
      final one = homeNeeds(
        now: now,
        reviews: [task(5, review: ReviewState.submitted)],
        toReview: 1,
      );
      expect(one.single.key, 'review-5');
      final many = homeNeeds(now: now, reviews: null, toReview: 4);
      expect(many.single.title, '4 tasks to look over');
      expect(many.single.task, isNull);
      expect(homeNeeds(now: now, reviews: null), isEmpty);
      expect(
        homeSummary(many, reviews: 4, todos: 1),
        '4 waiting for your review, 1 to-do for today',
      );
    });

    test('documents: the soonest three, then how many more', () {
      StudentDocument doc(int id, int days) => StudentDocument(
        id: id,
        rec: 'r$id',
        kind: DocKind.passport,
        expiresOn: today.add(Duration(days: days)),
      );
      List<HomeNeed> of(int n) => homeNeeds(
        now: now,
        documents: [for (var i = n; i > 0; i--) doc(i, i)],
        names: {'r1': 'Ellis'},
      );
      expect(of(4), hasLength(4), reason: 'never “1 more”');
      final many = of(9);
      expect(many, hasLength(4));
      expect(many.first.title, 'Ellis: Passport');
      expect(many.last.title, '6 more documents expiring');
    });

    test('nothing waiting says so', () {
      expect(homeNeeds(now: now), isEmpty);
      expect(
        homeSummary(const [], reviews: 0, todos: 0),
        'Nothing’s waiting for you',
      );
    });

    test('hello by the time in Nairobi, with the first name', () {
      expect(
        homeGreeting(DateTime(2026, 1, 1, 8), 'Ellis Kim'),
        'Good morning, Ellis',
      );
      expect(homeGreeting(DateTime(2026, 1, 1, 12), ' '), 'Good afternoon');
      expect(homeGreeting(DateTime(2026, 1, 1, 17), null), 'Good evening');
      // Nine at night in London (winter) is midnight in Nairobi.
      expect(
        homeNow(DateTime.utc(2026, 1, 1, 21, 5)),
        DateTime(2026, 1, 2, 0, 5),
      );
    });
  });

  late AppDatabase db;
  late _Online online;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
    online = _Online();
  });
  tearDown(() => db.close());

  List<Override> overrides(
    AppUser user, {
    bool students = false,
    List<GridTable> tables = const [],
    ReportsStart? start,
    List<Override> more = const [],
  }) => [
    databaseProvider.overrideWithValue(db),
    accountsEnabledProvider.overrideWithValue(true),
    currentUserProvider.overrideWith(() => _Person(user)),
    reportStartProvider.overrideWith(() => _Start(start)),
    dailyReportsProvider.overrideWith(
      (ref) => DailyReportsService(
        online.call,
        onChanged: () => ref.read(reportsChangedProvider.notifier).bump(),
      ),
    ),
    reportBadgeProvider.overrideWith(() => _Badge(online)),
    if (students)
      studentsCacheProvider.overrideWith(
        () => _Students(StudentsData.fromJson(_quietStudents())),
      ),
    leaveServiceProvider.overrideWithValue(LeaveService(online.call)),
    gridTablesProvider.overrideWith(() => _Tables(tables)),
    aiSummaryAccessProvider.overrideWith((ref) async => false),
    newsHighlightsProvider.overrideWith(
      (ref) async => [
        for (final (i, title) in const [
          'Student visa: new financial evidence levels from January',
          'Graduate route applications open earlier this year',
          'Embassy closed over the holidays',
        ].indexed)
          NewsArticle.fromJson(FakeNewsBackend.article(i + 1, title: title)),
      ],
    ),
    favouritesServiceProvider.overrideWithValue(
      FavouritesService(
        (name, [p]) async => name == 'favourites_list' ? <Object?>[] : null,
      ),
    ),
    studentsProvider.overrideWithValue(
      StudentsService(
        (name, [p]) async =>
            students ? sampleStudents() : throw CloudException('offline'),
      ),
    ),
    ...more,
  ];

  Future<ProviderContainer> pumpHome(
    WidgetTester tester, {
    AppUser? user,
    Size size = const Size(1440, 1400),
    bool students = false,
    List<GridTable> tables = const [],
    bool noStart = false,
    List<Override> more = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(
          user ?? _user(UserRole.admin),
          students: students,
          tables: tables,
          start: noStart ? null : sampleReportsStart(on: homeNow()),
          more: more,
        ),
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> tap(WidgetTester tester, String k) async {
    if (k.startsWith('home-action-') && key(k).evaluate().isEmpty) {
      await tester.tap(key('home-actions-more'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  group('the first page', () {
    for (final role in UserRole.values) {
      testWidgets('is Home for ${role.name}, with their own pages', (
        tester,
      ) async {
        // (The card of pages is for phones: a computer has the menu.)
        final container = await pumpHome(
          tester,
          user: _user(role),
          size: const Size(390, 4000),
        );
        expect(container.read(navTabProvider), AppTab.start);
        expect(key('home-page'), findsOneWidget);
        // Every page of their menu is there, and no other.
        final menu = container.read(menuEntriesProvider);
        expect(menu.first.page, MenuPage.home);
        for (final t in AppTab.values) {
          expect(
            key('home-page-${t.name}'),
            t != AppTab.start && menu.any((e) => e.lead == t)
                ? findsOneWidget
                : findsNothing,
            reason: t.name,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('is still there for someone given one page only', (
      tester,
    ) async {
      final container = await pumpHome(
        tester,
        user: _user(UserRole.team, pages: {'todo'}),
      );
      expect(container.read(availableAppTabsProvider), [
        AppTab.start,
        AppTab.inbox,
        AppTab.todo,
        AppTab.converter,
        AppTab.settings,
      ]);
      expect(key('home-day'), findsOneWidget);
      for (final hidden in ['home-report', 'home-figures', 'home-news']) {
        expect(key(hidden), findsNothing, reason: hidden);
      }
      expect(key('home-action-new-task'), findsNothing);
      expect(key('home-action-new-todo'), findsOneWidget);
      // Nothing was asked for a page they don't have.
      expect(online.count('report_list'), 0);
    });

    testWidgets('a page taken away goes back to Home', (tester) async {
      final container = await pumpHome(tester);
      container.read(navTabProvider.notifier).set(AppTab.revenue);
      await tester.pumpAndSettle();
      container
          .read(currentUserProvider.notifier)
          .update(_user(UserRole.admin, pages: {'todo'}));
      await tester.pumpAndSettle();
      expect(key('home-page'), findsOneWidget);
    });

    testWidgets('Ctrl+1 is Home, and the rest in the menu’s order', (
      tester,
    ) async {
      final container = await pumpHome(tester);
      Future<void> ctrl(LogicalKeyboardKey k) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(k);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await ctrl(LogicalKeyboardKey.digit2);
      expect(container.read(navTabProvider), AppTab.inbox);
      await ctrl(LogicalKeyboardKey.digit3);
      expect(container.read(navTabProvider), AppTab.dailyReports);
      await ctrl(LogicalKeyboardKey.digit4);
      expect(container.read(navTabProvider), AppTab.week);
      await ctrl(LogicalKeyboardKey.digit1);
      expect(container.read(navTabProvider), AppTab.start);
    });
  });

  group('Needs you', () {
    testWidgets('lists tasks, reviews, leave and mentions', (tester) async {
      await pumpHome(tester);
      for (final k in [
        'overdue-2',
        'returned-5',
        'dueToday-1',
        'review-25',
        'review-26',
        'leave-3',
        'mention-7',
      ]) {
        expect(key('home-need-$k'), findsOneWidget, reason: k);
      }
      // Blocked work can't be sent as it is: opened instead.
      expect(key('home-done-overdue-2'), findsNothing);
      expect(key('home-done-dueToday-1'), findsOneWidget);
      expect(
        find.textContaining('1 task overdue, 1 due today, 1 returned to you'),
        findsOneWidget,
      );
    });

    testWidgets('approving takes it off the list', (tester) async {
      await pumpHome(tester);
      await tap(tester, 'home-approve-review-25');
      final sent = online.calls.lastWhere((c) => c.$1 == 'report_review').$2!;
      expect(sent['p_report'], 25);
      expect(sent['p_decision'], 'approved');
      expect(key('home-need-review-25'), findsNothing);
      expect(key('home-need-review-26'), findsOneWidget);
    });

    testWidgets('approving that fails says so and keeps it', (tester) async {
      await pumpHome(tester);
      online.offline = true;
      await tap(tester, 'home-approve-review-25');
      expect(find.textContaining('That didn’t work'), findsOneWidget);
      expect(key('home-need-review-25'), findsOneWidget);
      expect(online.approved, isEmpty);
    });

    testWidgets('a mention marked as read is gone', (tester) async {
      await pumpHome(tester);
      await tap(tester, 'home-read-mention-7');
      expect(online.count('report_notifications_read'), 1);
      expect(key('home-need-mention-7'), findsNothing);
    });

    testWidgets('mentions in Tables count, and comments don’t', (tester) async {
      for (final (id, words) in [
        (8, 'mentioned you on'),
        (9, 'commented on'),
      ]) {
        online.more.add({
          'id': id,
          'kind': 'grid_comment',
          'title': 'Jem $words Bank slip',
          'link': 'sahub://table/1/rec00000000000001/comments',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'body': 'Is this one done?',
          'read': false,
          'actor_name': 'Jem',
        });
      }
      await pumpHome(tester);
      await tap(tester, 'home-needs-all'); // More than the card shows.
      expect(key('home-need-mention-7'), findsOneWidget);
      expect(key('home-need-mention-8'), findsOneWidget);
      expect(key('home-need-mention-9'), findsNothing);
    });

    testWidgets('leave opens the approvals', (tester) async {
      await pumpHome(tester);
      await tap(tester, 'home-need-leave-3');
      expect(find.byType(Dialog), findsWidgets);
      expect(find.textContaining('Tori Barasa'), findsWidgets);
    });

    testWidgets('students to follow up open the Student tracker', (
      tester,
    ) async {
      final container = await pumpHome(tester, students: true);
      expect(container.read(studentsCacheProvider), isNotNull);
      final row = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'home-need-followUp-',
            ),
      );
      if (key('home-needs-all').evaluate().isNotEmpty) {
        await tap(tester, 'home-needs-all');
      }
      expect(row, findsOneWidget);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.students);
    });

    testWidgets('offline without tasks here: said plainly', (tester) async {
      online.offline = true;
      await pumpHome(tester, noStart: true);
      expect(find.textContaining('You’re offline'), findsOneWidget);
      expect(find.textContaining('all caught up'), findsNothing);
      expect(find.textContaining('waiting for you'), findsNothing);
      // What's on the device works as always.
      expect(key('home-todo-input'), findsOneWidget);
    });
  });

  group('My day', () {
    testWidgets('a to-do is added, ticked off and brought back', (
      tester,
    ) async {
      final container = await pumpHome(tester);
      List<TodoItem> list() => container.read(todoListProvider);
      await tester.enterText(key('home-todo-input'), 'Ring the bank');
      await tap(tester, 'home-todo-add');
      expect(list().single.title, 'Ring the bank');
      expect(
        tester.widget<TextField>(key('home-todo-input')).controller!.text,
        isEmpty,
      );
      final id = list().single.key;
      await tap(tester, 'home-tick-$id');
      expect(list().single.done, isTrue);
      expect(key('home-todo-$id'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(list().single.done, isFalse);
      expect(key('home-todo-$id'), findsOneWidget);
    });

    testWidgets('one for another day says where it went; undoing a '
        'repeating one leaves no copy', (tester) async {
      final container = await pumpHome(tester);
      await tester.enterText(key('home-todo-input'), 'Ring the bank tomorrow');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining('Added “Ring the bank” for'), findsOneWidget);
      expect(find.text('No to-dos for today.'), findsOneWidget);

      await tester.enterText(
        key('home-todo-input'),
        'File the slips every day',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      List<TodoItem> slips() => [
        for (final t in container.read(todoListProvider))
          if (t.title.startsWith('File the slips') && !t.deleted) t,
      ];
      final id = slips().single.key;
      expect(slips().single.repeat, isNot(TodoRepeat.none));
      await tap(tester, 'home-tick-$id');
      expect(slips(), hasLength(2));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(slips().single.done, isFalse);
      expect(slips().single.spawned, isNull);
    });

    testWidgets('what was typed is still there after another page', (
      tester,
    ) async {
      final container = await pumpHome(tester);
      await tester.enterText(key('home-todo-input'), 'Half a th');
      final nav = container.read(navTabProvider.notifier);
      // More pages than are kept, so Home is built again.
      for (final t in [
        AppTab.home,
        AppTab.todo,
        AppTab.week,
        AppTab.revenue,
        AppTab.history,
        AppTab.staff,
        AppTab.settings,
        AppTab.start,
      ]) {
        nav.set(t);
        await tester.pumpAndSettle();
      }
      expect(find.text('Half a th'), findsOneWidget);
    });

    testWidgets('today’s report: not sent with a button, then sent', (
      tester,
    ) async {
      final container = await pumpHome(tester);
      expect(find.text('Not sent yet'), findsOneWidget);
      await tap(tester, 'home-write-report');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final badge = container.read(reportBadgeProvider.notifier);
      badge.set(
        const ReportBadge(submittedToday: true, needsReport: true),
        asked: badge.reads,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sent'), findsOneWidget);
      expect(key('home-write-report'), findsNothing);
    });

    testWidgets('who’s away today opens Leave', (tester) async {
      await pumpHome(tester);
      expect(find.text('1 away today'), findsOneWidget);
      expect(find.text('Devon Kiprono'), findsOneWidget);
      await tap(tester, 'home-away');
      expect(find.byType(Dialog), findsWidgets);
    });
  });

  group('Quick actions', () {
    List<String> actionsFor(AppUser user, {List<GridTable> tables = const []}) {
      final c = ProviderContainer(
        overrides: overrides(
          user,
          tables: tables,
          start: sampleReportsStart(on: homeNow()),
        ),
      );
      addTearDown(c.dispose);
      final sub = c.listen(homeActionsProvider, (_, _) {});
      addTearDown(sub.close);
      return [for (final BarAction a in sub.read()) a.key];
    }

    test('go by what the person may do', () {
      final admin = actionsFor(_user(UserRole.admin), tables: _tables);
      expect(
        admin,
        containsAll([
          'new-task',
          'new-todo',
          'assign-task',
          'enter-clients',
          'add-record',
          'ask-leave',
        ]),
      );
      final staff = actionsFor(_user(UserRole.team));
      expect(staff, containsAll(['new-task', 'new-todo', 'ask-leave']));
      expect(staff, isNot(contains('enter-clients')));
      expect(staff, isNot(contains('scan-payments')));
      expect(staff, isNot(contains('add-record')));
      expect(
        actionsFor(_user(UserRole.team), tables: [_tables.last]),
        isNot(contains('add-record')),
        reason: 'a table they may only look at',
      );
      expect(actionsFor(_user(UserRole.team, pages: {})), ['ask-leave']);
    });

    testWidgets('Add a record asks which table, those they may change', (
      tester,
    ) async {
      final container = await pumpHome(tester, tables: _tables);
      await tap(tester, 'home-action-add-record');
      final picker = key('home-table-picker');
      expect(picker, findsOneWidget);
      Finder inPicker(String t) =>
          find.descendant(of: picker, matching: find.text(t));
      expect(inPicker('Universities'), findsOneWidget);
      expect(inPicker('Agents'), findsOneWidget);
      expect(inPicker('Price list'), findsNothing);
      await tester.tap(inPicker('Agents'));
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.tables);
    });

    testWidgets('one button stands out, two follow, the rest wait in More', (
      tester,
    ) async {
      await pumpHome(tester);
      final shown = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('home-action-'),
      );
      expect(shown, findsNWidgets(3));
      expect(key('home-actions-more'), findsOneWidget);
      // One search on a computer: the menu's.
      expect(key('home-search'), findsNothing);
    });

    test('a report that is due comes first', () {
      BarAction a(String k) => BarAction(k, Icons.add, k, (_, _) {});
      final all = [a('new-task'), a('write-report'), a('new-todo')];
      List<String> order({required bool due}) => [
        for (final x in HomeHero.inOrder(all, reportDue: due)) x.key,
      ];
      expect(order(due: true), ['write-report', 'new-task', 'new-todo']);
      expect(order(due: false), ['new-task', 'write-report', 'new-todo']);
    });
  });

  group('Continue where you left off', () {
    test('is each person’s own, and only what they may still open', () {
      final c = ProviderContainer(
        overrides: overrides(_user(UserRole.admin), tables: _tables),
      );
      addTearDown(c.dispose);
      final sub = c.listen(homeRecentProvider, (_, _) {});
      addTearDown(sub.close);
      final recent = c.read(recentlyViewedProvider.notifier);
      recent
        ..note(const AppLink(LinkKind.task, '4'), 'A task')
        ..note(const AppLink(LinkKind.table, '2'), 'Old name')
        ..note(const AppLink(LinkKind.table, '99'), 'Gone')
        ..note(const AppLink(LinkKind.client, 'nobody'), 'Deleted client');
      // The table by its name now; what's gone isn't named.
      expect(sub.read().map((r) => r.title), ['Agents', 'A task']);

      // Someone else on this PC sees none of it.
      final people = c.read(currentUserProvider.notifier);
      people.signedIn(_user(UserRole.admin, id: 2, name: 'Ellis'));
      expect(sub.read(), isEmpty);

      // Back, with fewer pages: only what's left.
      people.signedIn(_user(UserRole.team, pages: {'todo'}));
      expect(sub.read().map((r) => r.title), ['Agents']);
      people.signedIn(_user(UserRole.team));
      expect(sub.read().map((r) => r.title), ['Agents', 'A task']);
    });

    testWidgets('the card shows once something was opened', (tester) async {
      final container = await pumpHome(tester, tables: _tables);
      expect(key('home-recent'), findsNothing);
      container
          .read(recentlyViewedProvider.notifier)
          .note(const AppLink(LinkKind.table, '1'), 'Universities');
      await tester.pumpAndSettle();
      expect(key('home-recent'), findsOneWidget);
      await tap(tester, 'home-recent-sahub://table/1');
      expect(container.read(navTabProvider), AppTab.tables);
    });
  });

  group('Made your own', () {
    testWidgets('parts can be hidden, quick actions too', (tester) async {
      await pumpHome(tester, size: const Size(390, 3600));
      await tap(tester, 'home-customise');
      expect(key('board-picker'), findsOneWidget);
      await tap(tester, 'board-show-pages');
      await tap(tester, 'board-show-actions');
      await tester.tap(
        find.descendant(of: key('board-picker'), matching: find.text('Done')),
      );
      await tester.pumpAndSettle();
      expect(key('home-pages'), findsNothing);
      expect(key('home-action-new-task'), findsNothing);
      expect(key('home-needs'), findsOneWidget);
    });

    testWidgets('starred pages come first; a starred tab has its own row', (
      tester,
    ) async {
      // On phones: a computer has the menu beside the page.
      final container = await pumpHome(tester, size: const Size(390, 3600));
      await container
          .read(favouritesProvider.notifier)
          .toggle(FavouriteKind.page, AppTab.revenue.name);
      await container
          .read(favouritesProvider.notifier)
          .toggle(FavouriteKind.page, AppTab.history.name);
      await tester.pumpAndSettle();
      final star = tester.getCenter(key('home-page-revenue'));
      final next = tester.getCenter(key('home-page-inbox'));
      expect(star.dy, next.dy);
      expect(star.dx, lessThan(next.dx));
      await tap(tester, 'home-page-history');
      expect(container.read(navTabProvider), AppTab.history);
    });
  });

  testWidgets('two columns when there’s room, one on a phone, and big '
      'enough to touch', (tester) async {
    await pumpHome(tester, size: const Size(1440, 1400));
    expect(
      tester.getTopLeft(key('home-day')).dy,
      tester.getTopLeft(key('home-needs')).dy,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    await pumpHome(tester, size: const Size(375, 2600));
    expect(
      tester.getTopLeft(key('home-day')).dy,
      greaterThan(tester.getTopLeft(key('home-needs')).dy),
    );
    expect(tester.takeException(), isNull);
    // Hello is the page's large title there.
    expect(find.textContaining('Good '), findsWidgets);
    // (Its search is in the header.)
    for (final k in ['home-todo-add', 'home-write-report']) {
      expect(
        tester.getSize(key(k)).height,
        greaterThanOrEqualTo(48),
        reason: k,
      );
    }
  });

  // UI_REVIEW_CAPTURE=1: pictures of the page.
  for (final (mode, size, text, ratio, dark) in [
    ('desktop', const Size(1440, 900), 1.0, 1.0, false),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, true),
    ('desktop-tall', const Size(1440, 1900), 1.0, 1.0, false),
    ('tablet', const Size(720, 1152), 1.15, 1.0, false),
    ('tablet-dark', const Size(720, 1152), 1.15, 1.0, true),
    ('phone', const Size(375, 812), 1.0, 1.0, false),
    ('phone-tall', const Size(375, 2900), 1.0, 1.0, false),
    ('phone-dark-tall', const Size(390, 2900), 1.0, 1.0, true),
    ('hi-res', const Size(3000, 2000), 1.0, 2.0, false),
    ('hi-res-dark', const Size(3000, 2000), 1.0, 2.0, true),
  ]) {
    for (final role in [UserRole.admin, UserRole.team, UserRole.director]) {
      testWidgets('pictures at $mode for ${role.name}', skip: !reviewCapture, (
        tester,
      ) async {
        if (size.width > 1000) {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        }
        SharedPreferences.setMockInitialValues({
          'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
        });
        seedSampleData(db);
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final day = DateUtils.dateOnly(DateTime.now());
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = ratio;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: overrides(
              _user(role),
              students: true,
              tables: role == UserRole.team ? const [] : _tables,
              start: sampleReportsStart(on: homeNow()),
              more: [
                expiringDocumentsProvider.overrideWith(
                  () => _Documents([
                    StudentDocument(
                      id: 1,
                      rec: 'r1',
                      kind: DocKind.passport,
                      expiresOn: day.add(const Duration(days: 6)),
                    ),
                  ]),
                ),
              ],
            ),
            child: const ClientTrackerApp(),
          ),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeShell)),
        );
        container.read(todoListProvider.notifier).addLines([
          'Call the embassy about visa documents',
          'Confirm outstanding university offer letters at 16:00',
          'Prepare the department summary',
        ]);
        container.read(recentlyViewedProvider.notifier)
          ..note(
            const AppLink(LinkKind.student, 'r1'),
            'Doreen Kiptoo',
            subtitle: 'Student · Ongoing',
          )
          ..note(
            const AppLink(LinkKind.task, '1'),
            'Follow up outstanding university application documents',
            subtitle: 'Task',
          )
          ..note(
            const AppLink(LinkKind.table, '1'),
            'Universities',
            subtitle: 'Table',
          );
        await container
            .read(favouritesProvider.notifier)
            .toggle(FavouriteKind.page, AppTab.applications.name);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-home-${role.name}.png'),
        );
        if (role == UserRole.admin && !mode.contains('tall')) {
          await tap(tester, 'home-customise');
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-home-customise.png'),
          );
        }
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
