import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/phone_alerts.dart';
import 'package:client_tracker/services/todo_model.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';
import 'test_helpers.dart';

/// Android: notifications with the app closed (a background check every
/// 15 minutes or so, and to-dos Android shows when their time comes).
void main() {
  setUpAll(loadReviewFonts);
  Map<String, Object?> note(
    int id,
    String kind, {
    bool read = false,
    String task = 'Visa file',
  }) => {
    'id': id,
    'kind': kind,
    'created_at': '2026-12-07T09:00:00Z',
    'read': read,
    'actor_name': 'Grace',
    'task': task,
  };

  group('which notifications pop up', () {
    List<ReportNotification> parse(List<Map<String, Object?>> rows) => [
      for (final r in rows) ReportNotification.fromJson(r),
    ];

    test('none the first time on a device, then only new ones of the '
        'kinds that matter', () {
      final items = parse([
        note(5, 'assigned'),
        note(4, 'comment'),
        note(3, 'returned', read: true),
        note(2, 'mention'),
      ]);
      expect(alertsToShow(items, null), isEmpty);
      final shown = alertsToShow(items, 1);
      expect(shown.map((a) => a.id), [5, 4, 2]);
      expect(shown.first.title, 'Tasks: Grace assigned you a task');
      expect(shown.first.body, 'Visa file');
      expect(alertsToShow(items, 5), isEmpty);
      expect(newestId(items), 5);
    });

    test('more than three come as one', () {
      final items = parse([
        for (var i = 10; i > 5; i--) note(i, 'assigned', task: 'Task $i'),
      ]);
      final shown = alertsToShow(items, 1);
      expect(shown, hasLength(1));
      expect(shown.single.title, '5 new notifications');
      expect(
        shown.single.body,
        'Tasks: Grace assigned you a task\n'
        'Tasks: Grace assigned you a task\n'
        'Tasks: Grace assigned you a task',
      );
    });

    test('each says which part of the app it is from', () {
      String title(String kind, {String own = '', String link = ''}) =>
          alertsToShow([
            ReportNotification.fromJson({
              ...note(9, kind),
              'title': own,
              'link': link,
              'pops_up': true,
            }),
          ], 1).single.title;
      expect(
        title('message', own: 'Ellis · Visa team', link: 'sahub://chat/3/8'),
        'Inbox: Ellis · Visa team',
      );
      expect(title('grid_comment'), 'Tables: Grace commented on a record');
      expect(title('follow_up'), 'Students: Students to follow up');
      expect(title('leave_request'), 'Leave: Grace asked for leave');
      // About the person, not a page.
      expect(title('digest'), 'Your morning summary');
      // Newer than this version: by where it leads.
      expect(
        title('grid_later', own: 'New', link: 'sahub://table/4'),
        'Tables: New',
      );
    });
  });

  group('the background check', () {
    late Map<String, int> last;
    late List<String> shown;
    late List<String> asked;

    setUp(() {
      last = {};
      shown = [];
      asked = [];
    });

    Future<void> check({
      bool on = true,
      String? account = 'grace\ntoken-1',
      List<Map<String, Object?>> rows = const [],
    }) => backgroundCheck(
      isOn: () async => on,
      account: () async => account,
      fetch: (token) async {
        asked.add(token);
        return rows;
      },
      show: (id, title, body, {link, sound = true}) async =>
          shown.add('$id $title'),
      lastShown: (user) async => last[user],
      setLastShown: (user, id) async => last[user] = id,
    );

    test('switched off, or nobody kept signed in: nothing is asked', () async {
      await check(on: false);
      await check(account: null);
      await check(account: 'no-token');
      expect(asked, isEmpty);
    });

    test('notes where things are, then shows what is new, once', () async {
      await check(rows: [note(7, 'assigned')]);
      expect(asked, ['token-1']);
      expect(shown, isEmpty);
      expect(last['grace'], 7);

      await check(rows: [note(9, 'mention'), note(8, 'comment')]);
      expect(shown, [
        '9 Tasks: Grace mentioned you in a comment',
        '8 Tasks: Grace commented on a task',
      ]);
      await check(rows: [note(9, 'mention'), note(8, 'comment')]);
      expect(shown, hasLength(2));
    });

    test('an answer that is not a list (signed out online) is left', () async {
      last['grace'] = 1;
      await backgroundCheck(
        isOn: () async => true,
        account: () async => 'grace\nold',
        fetch: (_) async => null,
        show: (id, title, body, {link, sound = true}) async => shown.add(title),
        lastShown: (user) async => last[user],
        setLastShown: (user, id) async => last[user] = id,
      );
      expect(shown, isEmpty);
    });
  });

  group('to-dos Android shows when their time comes', () {
    final now = DateTime(2026, 12, 7, 9);
    TodoItem todo(
      int id,
      DateTime? due, {
      bool time = true,
      bool done = false,
      bool team = false,
    }) => TodoItem(
      id: id,
      title: 'To-do $id',
      due: due,
      dueTime: time,
      done: done,
      team: team,
    );

    test('timed, open, your own, in the next two weeks; soonest first', () {
      final list = upcomingTodos([
        todo(1, now.add(const Duration(hours: 3))),
        todo(2, now.add(const Duration(hours: 1))),
        todo(3, now.subtract(const Duration(hours: 1))),
        todo(4, now.add(const Duration(hours: 2)), time: false),
        todo(5, now.add(const Duration(hours: 2)), done: true),
        todo(6, now.add(const Duration(hours: 2)), team: true),
        todo(7, now.add(const Duration(days: 20))),
        todo(8, null),
      ], now: now);
      expect(list.map((t) => t.id), [2, 1]);

      final many = upcomingTodos([
        for (var i = 0; i < 30; i++) todo(i, now.add(Duration(hours: i + 1))),
      ], now: now);
      expect(many, hasLength(20));
    });

    test('a to-do keeps its number; a new time gets a new one', () {
      final at = now.add(const Duration(hours: 1));
      final a = todoAlertId(todo(1, at));
      expect(todoAlertId(todo(1, at)), a);
      expect(todoAlertId(todo(1, at.add(const Duration(hours: 1)))), isNot(a));
      expect(a, greaterThanOrEqualTo(1000000000));
      expect(a, lessThan(2000000000));
    });
  });

  testWidgets('Settings on a phone: "Phone notifications"', (tester) async {
    PhoneAlerts.enabled = true;
    addTearDown(() => PhoneAlerts.enabled = false);
    final AppDatabase db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          availableAppTabsProvider.overrideWithValue(const [AppTab.todo]),
          desktopToasterProvider.overrideWith(
            (ref) async => (id, title, body, {link, sound = true}) async {},
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(child: NotificationsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (reviewCapture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../tool/shots/review/phone-settings-notifications.png',
        ),
      );
    }
    expect(find.text('Phone notifications'), findsOneWidget);
    expect(find.text('Windows notifications'), findsNothing);
    final tile = find.byKey(const ValueKey('notify-desktop'));
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(desktopAlertsOn(UiPrefs(db)), isFalse);
    expect(tester.takeException(), isNull);
  });
}
