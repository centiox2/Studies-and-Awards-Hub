import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/edit_queue.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// 45: quick edits made offline (comments, steps, snoozes, pins, student
/// changes) wait on the device and are sent, in order, when the
/// connection is back.

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 5,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.admin,
  );
}

/// Someone who can sign out while something is on its way.
class _Someone extends CurrentUserNotifier {
  @override
  AppUser? build() => _person(5);

  static AppUser _person(int id) => AppUser(
    id: id,
    username: 'user$id',
    fullName: 'User $id',
    role: UserRole.admin,
  );

  void become(int id) => state = _person(id);
}

/// The online database: down until [up]; everything asked is kept.
class _Online {
  bool up = false;
  final sent = <(String, Map<String, Object?>)>[];

  /// Codes to refuse, by call name.
  final refuse = <String, String>{};

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    if (!up) throw const SocketException('Failed host lookup');
    final why = refuse[name];
    if (why != null) throw CloudException(why);
    sent.add((name, p ?? const {}));
    return switch (name) {
      'report_comment_add' => [
        {
          'id': 1,
          'body': p!['p_body'],
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'kind': 'comment',
        },
      ],
      'students_update' => {'notes': 'now'},
      _ => {..._task.toJson(), 'id': p?['p_report'] ?? 12},
    };
  }
}

const _task = ActivityReport(
  id: 12,
  userId: 5,
  departmentId: 1,
  description: 'Call the embassy about Ana',
);

void main() {
  late _Online online;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    online = _Online();
    container = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Me.new),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService(online.call),
        ),
        studentsProvider.overrideWithValue(StudentsService(online.call)),
      ],
    );
    addTearDown(container.dispose);
  });

  EditQueueNotifier queue() => container.read(editQueueProvider.notifier);
  List<QueuedEdit> waiting() => container.read(editQueueProvider);

  test('offline: kept on this device, then sent in order', () async {
    container.listen(editQueueProvider, (_, _) {});
    expect(await queue().comment(_task, 'Called, no answer'), isNull);
    expect(
      await queue().checklist(_task, const [
        CheckItem(id: 'a', text: 'Ring', done: true),
      ]),
      isNull,
    );
    expect(waiting().map((q) => q.rpc), [
      'report_comment_add',
      'report_checklist',
    ]);
    expect(waiting().first.label, 'Comment on “Call the embassy about Ana”');
    expect(waiting().first.text, 'Called, no answer');

    // Kept for the next start, per person.
    await queue().stored;
    final prefs = await SharedPreferences.getInstance();
    final kept = jsonDecode(prefs.getString('edit_queue_5')!) as List;
    expect(kept, hasLength(2));

    // Still offline: nothing is lost.
    await queue().flush();
    expect(waiting(), hasLength(2));

    online.up = true;
    await queue().flush();
    expect(waiting(), isEmpty);
    expect(online.sent.map((s) => s.$1), [
      'report_comment_add',
      'report_checklist',
    ]);
    expect(container.read(editsSentProvider), 1);
    expect(container.read(editsSentProvider.notifier).last, {EditArea.reports});
    await queue().stored;
    expect(prefs.getString('edit_queue_5'), isNull);
  });

  test('a newer checklist, snooze or pin replaces the one waiting', () async {
    container.listen(editQueueProvider, (_, _) {});
    await queue().checklist(_task, const [CheckItem(id: 'a', text: 'One')]);
    await queue().checklist(_task, const [
      CheckItem(id: 'a', text: 'One', done: true),
    ]);
    await queue().pin(_task, on: true);
    await queue().pin(_task, on: false);
    await queue().comment(_task, 'First');
    await queue().comment(_task, 'Second');
    expect(waiting().map((q) => q.rpc), [
      'report_checklist',
      'report_pin',
      'report_comment_add',
      'report_comment_add',
    ]);
    expect(waiting()[1].params['p_on'], isFalse);
  });

  test(
    'once online, a new edit waits behind older ones for the task',
    () async {
      container.listen(editQueueProvider, (_, _) {});
      online.refuse['report_comment_add'] = 'not_allowed';
      await queue().comment(_task, 'Offline comment');
      online.up = true;
      // The comment is refused: it stays, with the reason, and the next
      // edit to the same task waits behind it rather than overtaking it.
      expect(await queue().pin(_task, on: true), isNull);
      expect(waiting(), hasLength(2));
      expect(waiting().first.error, contains('can’t do that'));
      expect(online.sent, isEmpty);

      // Another task isn't held up.
      final other = _task.copyWith(id: 13);
      expect(await queue().pin(other, on: true), isNotNull);
      expect(online.sent.single.$2['p_report'], 13);

      // Discarded: the pin behind it goes.
      queue().discard(waiting().first.id);
      await queue().flush();
      expect(waiting(), isEmpty);
      expect(online.sent.last.$1, 'report_pin');
    },
  );

  test(
    'the online database refusing a fresh edit is shown, not kept',
    () async {
      online.up = true;
      online.refuse['report_snooze'] = 'bad_snooze';
      await expectLater(
        queue().snooze(_task, DateTime(2020)),
        throwsA(isA<CloudException>()),
      );
      expect(waiting(), isEmpty);
    },
  );

  test('a task only on this device can’t take quick edits yet', () {
    final local = _task.copyWith(pending: true);
    expect(
      () => queue().pin(local, on: true),
      throwsA(
        isA<CloudException>().having((e) => e.code, 'code', 'not_sent_yet'),
      ),
    );
    expect(
      describeReportError(CloudException('not_sent_yet')),
      contains('still waiting to be sent'),
    );
  });

  test('a student change waits, then reaches Airtable', () async {
    container.listen(editQueueProvider, (_, _) {});
    await expectLater(
      queue().student(
        'recAAA',
        name: 'Doreen Kiptoo',
        what: 'Status: Awaiting COE',
        status: 'Awaiting COE',
      ),
      throwsA(isA<EditWaiting>()),
    );
    await expectLater(
      queue().student(
        'recAAA',
        name: 'Doreen Kiptoo',
        what: 'Status: Visa granted',
        status: 'Visa granted',
      ),
      throwsA(isA<EditWaiting>()),
    );
    await expectLater(
      queue().student(
        'recAAA',
        name: 'Doreen Kiptoo',
        what: 'Note',
        note: 'Docs sent',
      ),
      throwsA(isA<EditWaiting>()),
    );
    // The newer status replaced the older; the note is its own.
    expect(waiting().map((q) => q.label), [
      'Status: Visa granted · Doreen Kiptoo',
      'Note · Doreen Kiptoo',
    ]);
    online.up = true;
    await queue().flush();
    expect(waiting(), isEmpty);
    expect(online.sent.map((s) => s.$2), [
      {'p_id': 'recAAA', 'p_status': 'Visa granted'},
      {'p_id': 'recAAA', 'p_note': 'Docs sent'},
    ]);
    expect(container.read(editsSentProvider.notifier).last, {
      EditArea.students,
    });
    // Online, it goes at once and Airtable's notes come back.
    expect(
      await queue().student('recAAA', name: 'D', what: 'Note', note: 'x'),
      'now',
    );
  });

  test('a busy Airtable is tried again later, not refused', () async {
    container.listen(editQueueProvider, (_, _) {});
    await expectLater(
      queue().student('recA', name: 'A', what: 'Note', note: 'n'),
      throwsA(isA<EditWaiting>()),
    );
    online.up = true;
    online.refuse['students_update'] = 'airtable_limit';
    await queue().flush();
    expect(waiting().single.error, isNull);
  });

  test('trouble with one kind of edit doesn’t hold up the others', () async {
    container.listen(editQueueProvider, (_, _) {});
    await expectLater(
      queue().student('recA', name: 'A', what: 'Note', note: 'n'),
      throwsA(isA<EditWaiting>()),
    );
    expect(await queue().comment(_task, 'Called'), isNull);
    online.up = true;
    for (final code in ['airtable_unsure', 'slow', 'busy']) {
      online.refuse['students_update'] = code;
      await queue().flush();
      expect(waiting().single.area, EditArea.students, reason: code);
      expect(waiting().single.error, isNull);
    }
    expect(online.sent.single.$1, 'report_comment_add');
  });

  test('someone else signing in while an edit is on its way', () async {
    String kept(String id, String key) => jsonEncode([
      QueuedEdit(
        id: id,
        area: EditArea.reports,
        rpc: 'report_comment_add',
        params: {'p_report': 12, 'p_body': id},
        key: key,
        target: '12',
        label: id,
        at: DateTime(2026, 12, 9, 10),
        error: id == 'theirs' ? 'Refused' : null,
      ).toJson(),
    ]);
    SharedPreferences.setMockInitialValues({
      'edit_queue_5': kept('mine', 'a'),
      'edit_queue_6': kept('theirs', 'b'),
    });
    final prefs = await SharedPreferences.getInstance();
    var answer = Completer<Object?>();
    final asked = <Object?>[];
    final c = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Someone.new),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService((name, [p]) {
            asked.add(p?['p_body']);
            return answer.future;
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(editQueueProvider, (_, _) {});
    final edits = c.read(editQueueProvider.notifier);
    final me = c.read(currentUserProvider.notifier) as _Someone;

    // Sent, and answered once someone else is there: it isn't kept to be
    // sent again, and what the other person had waiting stays.
    final sending = edits.flush();
    await pumpEventQueue();
    expect(asked, ['mine']);
    me.become(6);
    c.read(editQueueProvider);
    answer.complete(const <Object?>[]);
    await sending;
    await pumpEventQueue();
    await edits.stored;
    expect(prefs.getString('edit_queue_5'), isNull);
    expect(prefs.getString('edit_queue_6'), contains('theirs'));
    expect(c.read(editQueueProvider).single.label, 'theirs');

    // No connection after all: kept for the one who wrote it.
    me.become(7);
    c.read(editQueueProvider);
    await pumpEventQueue();
    answer = Completer();
    final writing = edits.comment(_task, 'From seven');
    await pumpEventQueue();
    me.become(6);
    c.read(editQueueProvider);
    answer.completeError(const SocketException('gone'));
    expect(await writing, isNull);
    await pumpEventQueue();
    await edits.stored;
    expect(prefs.getString('edit_queue_7'), contains('From seven'));
    expect(prefs.getString('edit_queue_6'), isNot(contains('From seven')));
    expect(c.read(editQueueProvider).single.label, 'theirs');
  });

  test('someone else signing in while a task is on its way', () async {
    String kept(String title) => jsonEncode([
      QueuedTask(
        report: ActivityReport(id: -1, description: title, pending: true),
        payload: {'description': title, 'op': title},
        submit: false,
      ).toJson(),
    ]);
    SharedPreferences.setMockInitialValues({
      'daily_reports_outbox_5': kept('Mine'),
      'daily_reports_outbox_6': kept('Theirs'),
    });
    final prefs = await SharedPreferences.getInstance();
    var answer = Completer<Object?>();
    final asked = <Object?>[];
    final c = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Someone.new),
        accountsEnabledProvider.overrideWithValue(false),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService((name, [p]) {
            if (name != 'report_save') return Future.value();
            asked.add((p!['p_report']! as Map)['description']);
            return answer.future;
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(reportOutboxProvider, (_, _) {});
    final outbox = c.read(reportOutboxProvider.notifier);
    final me = c.read(currentUserProvider.notifier) as _Someone;

    // Sent: not kept to be sent again, and theirs stays waiting.
    final sending = outbox.flush();
    await pumpEventQueue();
    expect(asked, ['Mine']);
    me.become(6);
    c.read(reportOutboxProvider);
    answer.complete({'id': 40, 'description': 'Mine'});
    await sending;
    await pumpEventQueue();
    expect(prefs.getString('daily_reports_outbox_5'), isNull);
    expect(prefs.getString('daily_reports_outbox_6'), contains('Theirs'));
    expect(c.read(reportOutboxProvider).single.report.description, 'Theirs');
    expect(asked, ['Mine']);

    // No connection after all: kept for the one who wrote it.
    me.become(7);
    c.read(reportOutboxProvider);
    await pumpEventQueue();
    answer = Completer();
    final saving = outbox.save(const ActivityReport(description: 'From 7'));
    await pumpEventQueue();
    me.become(6);
    c.read(reportOutboxProvider);
    answer.completeError(const SocketException('gone'));
    expect((await saving).queued, isTrue);
    await pumpEventQueue();
    expect(prefs.getString('daily_reports_outbox_7'), contains('From 7'));
    expect(c.read(reportOutboxProvider).single.report.description, 'Theirs');
  });

  test('waiting steps, snoozes and pins show on the task meanwhile', () {
    QueuedEdit edit(String rpc, Map<String, Object?> p) => QueuedEdit(
      id: rpc,
      area: EditArea.reports,
      rpc: rpc,
      params: p,
      key: rpc,
      target: '12',
      label: '',
      at: DateTime(2026),
    );
    final t = withQueuedEdits(_task, [
      edit('report_checklist', {
        'p_items': [
          {'id': 'a', 'text': 'Ring', 'done': true},
        ],
      }),
      edit('report_snooze', {'p_until': '2026-12-20'}),
      edit('report_pin', {'p_on': true}),
    ], 5);
    expect(t.checklist.single.done, isTrue);
    expect(t.snoozedUntil, DateTime(2026, 12, 20));
    expect(t.pinnedBy, [5]);
    // A refused one doesn't show.
    final refused = edit('report_pin', {'p_on': false}).withError('no');
    expect(withQueuedEdits(t, [refused], 5).pinnedBy, [5]);
  });

  test('kept edits come back after a restart', () async {
    SharedPreferences.setMockInitialValues({
      'edit_queue_5': jsonEncode([
        QueuedEdit(
          id: 'x1',
          area: EditArea.students,
          rpc: 'students_update',
          params: const {'p_id': 'recB', 'p_note': 'Hi'},
          key: 'k',
          target: 'recB',
          label: 'Note · Ben',
          at: DateTime(2026, 12, 9, 10),
        ).toJson(),
      ]),
    });
    final again = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Me.new),
        studentsProvider.overrideWithValue(StudentsService(online.call)),
      ],
    );
    addTearDown(again.dispose);
    again.listen(editQueueProvider, (_, _) {});
    await again.read(editQueueProvider.notifier).flush();
    final kept = again.read(editQueueProvider).single;
    expect(kept.label, 'Note · Ben');
    expect(kept.area, EditArea.students);
    expect(kept.at, DateTime(2026, 12, 9, 10));
  });

  group('on screen', () {
    /// The app on Daily reports with the online database [online].
    Future<void> pumpReports(WidgetTester tester, _Online online) async {
      SharedPreferences.setMockInitialValues({});
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      seedSampleData(db);
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final base = sampleReportsStart();
      final start = ReportsStart(
        meta: base.meta,
        badge: const ReportBadge(),
        tasks: [_task.copyWith(userId: base.meta.myId)],
        submissions: const [],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
            navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
            accountsEnabledProvider.overrideWithValue(true),
            reportViewProvider.overrideWithValue(start),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService((name, [p]) async {
                if (name == 'report_comments' || name == 'report_history') {
                  return <Object?>[];
                }
                if (name == 'report_comment_add' ||
                    name == 'report_checklist') {
                  return online.call(name, p);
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

    testWidgets('a comment written offline waits in the conversation', (
      tester,
    ) async {
      final online = _Online();
      await pumpReports(tester, online);
      await tester.tap(find.byKey(const ValueKey('board-card-12')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('comment-field')),
        'Called, no answer',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('comment-send')));
      await tester.pumpAndSettle();

      // In its bubble, marked as waiting; the field is ready again.
      final waiting = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('timeline-waiting-'),
      );
      expect(waiting, findsOneWidget);
      expect(
        find.descendant(of: waiting, matching: find.text('Waiting to send')),
        findsOneWidget,
      );
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('comment-field')))
            .controller!
            .text,
        isEmpty,
      );

      // One line above the page says so; Review lists it.
      await tester.tap(find.byKey(const ValueKey('detail-close')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('attention-edits-waiting')),
        findsOneWidget,
      );
      expect(
        find.textContaining('1 change made offline is waiting to be sent'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('attention-action-edits-waiting')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('queued-edits-dialog')), findsOneWidget);
      expect(
        find.text('Comment on “Call the embassy about Ana”'),
        findsOneWidget,
      );

      // Back online: Send now sends it, and the line goes.
      online.up = true;
      await tester.tap(find.byKey(const ValueKey('queued-send-now')));
      await tester.pumpAndSettle();
      expect(online.sent.single.$2['p_body'], 'Called, no answer');
      expect(find.text('Everything has been sent.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('attention-edits-waiting')),
        findsNothing,
      );
    });

    testWidgets('a student change made offline waits, then is sent', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final AppDatabase db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      var up = true;
      final updates = <Map<String, Object?>>[];
      final service = StudentsService((name, [p]) async {
        if (name == 'students_read') return _studentsRead;
        if (name == 'students_update') {
          if (!up) throw const SocketException('Failed host lookup');
          updates.add(p!);
          return {'notes': 'now'};
        }
        return <String, Object?>{};
      });
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          studentsProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(body: StudentsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-recAAA111')));
      await tester.pumpAndSettle();

      up = false;
      await tester.enterText(
        find.byKey(const ValueKey('student-note-field')),
        'Docs on the way',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('student-note-add')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('goes to Airtable when you’re back online'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('queued-edits')), findsOneWidget);
      expect(find.text('Waiting to send: 1 change'), findsOneWidget);
      expect(find.text('“Docs on the way”'), findsOneWidget);
      // What was typed is kept in the queue, so the field is ready again.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('student-note-field')))
            .controller!
            .text,
        isEmpty,
      );

      up = true;
      await container.read(editQueueProvider.notifier).flush();
      await tester.pumpAndSettle();
      expect(updates.single, {
        'p_id': 'recAAA111',
        'p_note': 'Docs on the way',
      });
      expect(find.byKey(const ValueKey('queued-edits')), findsNothing);
    });
  });
}

const _studentsRead = {
  'version': 'v1',
  'columns': [
    {'name': 'Student Name', 'type': 'singleLineText'},
    {'name': 'Notes', 'type': 'multilineText'},
    {'name': 'POC', 'type': 'singleSelect'},
    {'name': 'Status', 'type': 'singleSelect'},
  ],
  'shared': <String>[],
  'me': 1,
  'sees_all': false,
  'manages': false,
  'students': [
    {
      'id': 'recAAA111',
      'n': 'Doreen Kiptoo',
      's': 'Ongoing',
      'd': 'Visa',
      'c': 'Admin',
      'u': 1,
      'f': 1,
      'x': {'Notes': 'Docs sent.'},
    },
  ],
};
