import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

/// The counts, as the test has them; marking read goes the usual way.
class _Badge extends ReportBadgeNotifier {
  _Badge(this.first);
  final ReportBadge first;

  @override
  ReportBadge? build() => first;
  void say(ReportBadge badge) => state = badge;
}

/// The number on a task with news that wasn't opened yet, and that opening
/// it (or reading its conversation) makes it go.
void main() {
  setUpAll(loadShotFonts);

  final today = DateUtils.dateOnly(DateTime.now());
  late Map<int, int> waiting;
  late int latest;
  late List<int> opened;
  late _Badge badge;
  var offline = false;

  ReportBadge counts() => ReportBadge(
    unread: waiting.values.fold(0, (a, b) => a + b),
    latest: latest,
    tasks: {...waiting},
  );

  setUp(() {
    waiting = {1: 3, 2: 1, 3: 12};
    latest = 40;
    opened = [];
    offline = false;
  });

  ReportsStart start() {
    final base = sampleReportsStart();
    ActivityReport task(
      int id,
      String what, {
      TaskUrgency urgency = TaskUrgency.normal,
      ReportStatus status = ReportStatus.toDo,
      int? by,
    }) => ActivityReport(
      id: id,
      userId: 1,
      departmentId: 1,
      description: what,
      dueDate: today,
      urgency: urgency,
      status: status,
      assignedBy: by,
      assignedByName: by == null ? '' : 'Ellis Ndegwa',
    );
    return ReportsStart(
      meta: base.meta,
      badge: counts(),
      tasks: [
        task(
          1,
          'Follow up outstanding documents',
          urgency: TaskUrgency.high,
          status: ReportStatus.inProgress,
        ),
        task(2, 'Book the visa appointment for the March group', by: 2),
        task(3, 'Call the registrar', urgency: TaskUrgency.urgent),
        task(4, 'Send the offer letters'),
      ],
      submissions: const [],
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    Brightness brightness = Brightness.light,
  }) async {
    final chat = FakeChat([
      {
        'id': 50,
        'report_id': 1,
        'user_id': 2,
        'user_name': 'Ellis Ndegwa',
        'kind': 'comment',
        'body': 'The letter came',
        'created_at': FakeChat.now(),
      },
    ]);
    SharedPreferences.setMockInitialValues({
      'themeMode':
          (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
              .index,
    });
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(start()),
          reportBadgeProvider.overrideWith(() => badge = _Badge(counts())),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (FakeChat.isChat(name)) return chat.call(name, p!);
              switch (name) {
                case 'report_task_opened':
                  final id = p!['p_report']! as int;
                  opened.add(id);
                  if (offline) throw Exception('offline');
                  return waiting.remove(id) ?? 0;
                case 'report_badge':
                  return counts().toJson();
                case 'report_files':
                  return <Object?>[];
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey(k));
  int? number(WidgetTester tester, int id) {
    final badge = find.descendant(
      of: key('task-news-$id'),
      matching: find.byType(CountBadge),
    );
    return badge.evaluate().isEmpty
        ? null
        : tester.widget<CountBadge>(badge.first).count;
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k).first);
    await tester.pumpAndSettle();
    await tester.tap(key(k).first);
    await tester.pumpAndSettle();
  }

  Future<void> layout(WidgetTester tester, String name) async {
    if (key('layout-$name').evaluate().isEmpty) {
      await tester.tap(
        find.descendant(
          of: key('layout-switch'),
          matching: find.byIcon(Icons.expand_more),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tap(tester, 'layout-$name');
  }

  test('the counts: read, written, and a task opened', () {
    final b = ReportBadge.fromJson({
      'unread': 9,
      'messages': 2,
      'tasks': {'14': 3, '15': 1, 'x': 1},
    });
    expect(b.tasks, {14: 3, 15: 1});
    expect(ReportBadge.fromJson(b.toJson()), b);
    expect(b, isNot(ReportBadge.fromJson({'unread': 9, 'messages': 2})));
    final after = b.withTaskOpened(14);
    expect(after.unread, 4);
    expect(after.messages, 2);
    expect(after.tasks, {15: 1});
    expect(after.withUnread(0).tasks, isEmpty);
    expect(after.withChatRead().tasks, {15: 1});
    // An online database from before this.
    expect(ReportBadge.fromJson({'unread': 1}).tasks, isEmpty);
  });

  testWidgets('each task has its number until it is opened', (tester) async {
    await pump(tester);
    expect(number(tester, 1), 3);
    expect(number(tester, 2), 1);
    expect(number(tester, 3), 12);
    expect(number(tester, 4), isNull);
    expect(find.bySemanticsLabel(RegExp('3 new notifications')), findsOne);
    expect(find.bySemanticsLabel(RegExp(r'\b1 new notification\b')), findsOne);

    await tap(tester, 'board-card-1');
    expect(key('task-detail'), findsOne);
    expect(opened, [1]);
    expect(number(tester, 1), isNull);
    expect(number(tester, 2), 1, reason: 'not opened');
    expect(badge.state!.unread, 13);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the week and the month have it too', (tester) async {
    await pump(tester);
    await layout(tester, 'week');
    expect(number(tester, 1), 3);
    await layout(tester, 'month');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a message while its conversation is read is read', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'board-card-1');
    expect(opened, [1]);
    final container = ProviderScope.containerOf(
      tester.element(key('task-detail')),
    );
    expect(container.read(openTaskTalkProvider), 1);
    waiting[1] = 1;
    latest = 41;
    badge.say(counts());
    await tester.pumpAndSettle();
    expect(opened, [1, 1]);
    expect(badge.state!.tasks.containsKey(1), isFalse);

    // Another task's stays.
    waiting[2] = 2;
    latest = 42;
    badge.say(counts());
    await tester.pumpAndSettle();
    expect(opened, [1, 1]);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(key('task-detail'), findsNothing);
    expect(container.read(openTaskTalkProvider), isNull);
  });

  testWidgets('offline: asked once, and the number comes back', (tester) async {
    offline = true;
    await pump(tester);
    await tap(tester, 'board-card-1');
    await tester.pump(const Duration(seconds: 2));
    expect(opened, [1]);
    expect(badge.state!.tasks[1], 3);
  });

  testWidgets('phone: what comes while its details show waits for the '
      'conversation', (tester) async {
    await pump(tester, size: const Size(390, 844));
    expect(number(tester, 1), 3);
    await tap(tester, 'board-card-1');
    expect(opened, [1]);
    waiting[1] = 2;
    latest = 41;
    badge.say(counts());
    await tester.pumpAndSettle();
    expect(opened, [1]);
    await openTalkTab(tester);
    expect(opened, [1, 1]);
    expect(badge.state!.tasks.containsKey(1), isFalse);
    expect(tester.takeException(), isNull);
  });

  // UI_REVIEW_CAPTURE=1: the number wherever tasks are listed.
  for (final (mode, size, scale, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-news-$name.png'),
      );
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, size: size, ratio: ratio, brightness: brightness);
      await shot('board');
      await layout(tester, 'week');
      await shot('week');
      await layout(tester, 'month');
      await shot('month');
      expect(tester.takeException(), isNull);
    });
  }
}
