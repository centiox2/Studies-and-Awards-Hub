import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'test_helpers.dart';

/// The @mention menu in every Daily reports writing box: it opens on "@",
/// narrows as you type, stays on screen (above the comment box at the
/// bottom, inside a phone's width) and a tap puts the @name in and closes.
void main() {
  ReportsStart start() {
    final base = sampleReportsStart();
    final m = base.meta;
    return ReportsStart(
      meta: ReportsMeta(
        today: m.today,
        myId: m.myId,
        myName: m.myName,
        myDepartmentId: m.myDepartmentId,
        scope: m.scope,
        departments: m.departments,
        people: m.people,
        canAssign: m.canAssign,
        heads: m.heads,
        deadlineMinute: m.deadlineMinute,
        mentionable: const [
          MentionPerson(2, 'Ellis Ndegwa', 'ellis'),
          MentionPerson(3, 'Grace Otieno', 'grace'),
          MentionPerson(4, 'Brian Kamau', 'brian'),
        ],
      ),
      badge: base.badge,
      tasks: base.tasks,
      submissions: base.submissions,
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    List<Object?> comments = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
              if (name == 'task_chat') {
                return chatReply([
                  for (final c in comments) (c! as Map).cast<String, Object?>(),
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
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f.first);
    await tester.pumpAndSettle();
    await tester.tap(f.first);
    await tester.pumpAndSettle();
  }

  Future<void> typeIn(WidgetTester tester, String key, String text) async {
    final f = find.byKey(ValueKey(key)).first;
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
    await tester.enterText(f, text);
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String key) {
    final f = find.descendant(
      of: find.byKey(ValueKey(key)).first,
      matching: find.byType(EditableText),
    );
    return tester.widget<EditableText>(f.first).controller.text;
  }

  /// Picks [user] from the menu with [prefix], and checks it went in.
  Future<void> pick(
    WidgetTester tester, {
    required String prefix,
    required String field,
    required String user,
  }) async {
    await tester.tap(find.byKey(ValueKey('$prefix-$user')));
    await tester.pumpAndSettle();
    expect(textOf(tester, field), contains('@$user'));
    expect(find.byKey(ValueKey('$prefix-list')), findsNothing);
  }

  testWidgets('comment: everyone on "@", fewer as you type, above the box', (
    tester,
  ) async {
    await pump(tester);
    await tapKey(tester, 'board-card-1');
    await typeIn(tester, 'comment-field', '@');
    final list = find.byKey(const ValueKey('mention-list'));
    expect(list, findsOneWidget);
    for (final u in ['ellis', 'grace', 'brian']) {
      expect(find.byKey(ValueKey('mention-$u')), findsOneWidget);
    }
    // The box is at the bottom of the panel, so the menu opens upwards
    // and is wholly on screen.
    final box = tester.getRect(find.byKey(const ValueKey('comment-field')));
    final menu = tester.getRect(list);
    expect(menu.bottom, lessThanOrEqualTo(box.top));
    expect(menu.top, greaterThanOrEqualTo(0));

    await typeIn(tester, 'comment-field', 'Thanks @gr');
    expect(find.byKey(const ValueKey('mention-grace')), findsOneWidget);
    expect(find.byKey(const ValueKey('mention-ellis')), findsNothing);
    await pick(
      tester,
      prefix: 'mention',
      field: 'comment-field',
      user: 'grace',
    );
    expect(textOf(tester, 'comment-field'), startsWith('Thanks @grace'));
  });

  testWidgets('task details: the menu while editing them', (tester) async {
    await pump(tester);
    await tapKey(tester, 'board-card-1');
    await tapKey(tester, 'detail-edit');
    await typeIn(tester, 'detail-details', 'Ask @');
    expect(find.byKey(const ValueKey('detail-mention-list')), findsOneWidget);
    await pick(
      tester,
      prefix: 'detail-mention',
      field: 'detail-details',
      user: 'ellis',
    );
  });

  testWidgets('new task details: the menu', (tester) async {
    await pump(tester);
    await tapKey(tester, 'add-activity');
    await typeIn(tester, 'report-details', 'See @');
    expect(find.byKey(const ValueKey('report-mention-list')), findsOneWidget);
    await pick(
      tester,
      prefix: 'report-mention',
      field: 'report-details',
      user: 'brian',
    );
  });

  testWidgets('assign a task details: the menu', (tester) async {
    await pump(tester);
    await tapKey(tester, 'assign-task-top');
    await typeIn(tester, 'report-details', 'With @');
    expect(find.byKey(const ValueKey('report-mention-list')), findsOneWidget);
    await pick(
      tester,
      prefix: 'report-mention',
      field: 'report-details',
      user: 'grace',
    );
  });

  testWidgets('phone: the menu fits the screen and a tap picks', (
    tester,
  ) async {
    const phone = Size(390, 844);
    await pump(tester, size: phone);
    await tapKey(tester, 'board-card-1');
    await openTalkTab(tester);
    await typeIn(tester, 'comment-field', '@');
    final menu = tester.getRect(find.byKey(const ValueKey('mention-list')));
    expect(menu.left, greaterThanOrEqualTo(0));
    expect(menu.right, lessThanOrEqualTo(phone.width));
    expect(menu.top, greaterThanOrEqualTo(0));
    expect(menu.bottom, lessThanOrEqualTo(phone.height));
    await pick(
      tester,
      prefix: 'mention',
      field: 'comment-field',
      user: 'ellis',
    );
  });

  testWidgets('returning a task: the note can @mention someone', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Team').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tasks').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'return-25');
    await typeIn(tester, 'review-comment', 'Ask @');
    expect(find.byKey(const ValueKey('review-mention-list')), findsOneWidget);
    await pick(
      tester,
      prefix: 'review-mention',
      field: 'review-comment',
      user: 'ellis',
    );
  });

  testWidgets('returned: the note heads the banner and is a bubble in the '
      'conversation', (tester) async {
    final at = DateTime.now().toUtc().subtract(const Duration(hours: 2));
    await pump(
      tester,
      comments: [
        {
          'id': 40,
          'report_id': 5,
          'user_id': 2,
          'user_name': 'Ellis Ndegwa',
          'kind': 'returned',
          'body': 'Add the passport expiry date, @grace knows it',
          'created_at': at.toIso8601String(),
        },
      ],
    );
    await tapKey(tester, 'board-card-5');
    // In the banner, not a box of its own.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('detail-banner')),
        matching: find.byKey(const ValueKey('detail-return-note')),
      ),
      findsOneWidget,
    );
    // In the conversation: the line saying what happened, and the note as
    // a bubble (not a small quote under it).
    final note = find.byKey(const ValueKey('timeline-note-returned-40'));
    expect(note, findsOneWidget);
    expect(
      find.descendant(
        of: note,
        matching: find.textContaining(
          'Add the passport expiry date',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('task-detail')),
        matching: find.textContaining('“Add the passport'),
      ),
      findsNothing,
    );
  });
}
