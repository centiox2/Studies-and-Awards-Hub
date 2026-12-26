import 'dart:async';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// Tasks and reports, the round of fixes after 3.13.0: several reviewers,
/// the title's pencil, Confirm changes only with changes, two hours to take
/// a task back, tags in steps, the new-task form, filters, the team board
/// for staff, days with nothing due, and the notifications panel.
void main() {
  final today = DateUtils.dateOnly(DateTime.now());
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

  ReportsStart start({
    ReportScope scope = ReportScope.all,
    List<ActivityReport>? tasks,
    List<ActivityReport> sent = const [],
  }) {
    final base = sampleReportsStart();
    return ReportsStart(
      meta: ReportsMeta(
        today: base.meta.today,
        myId: 1,
        myName: 'Amina Wanjiku',
        myDepartmentId: 1,
        scope: scope,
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
      tasks:
          tasks ??
          [
            ActivityReport(
              id: 1,
              userId: 1,
              departmentId: 1,
              description: 'Follow up outstanding documents',
              details: 'Ask the registrar for the two missing transcripts.',
              dueDate: today,
              status: ReportStatus.inProgress,
            ),
          ],
      submissions: sent,
    );
  }

  Future<List<(String, Map<String, Object?>?)>> pump(
    WidgetTester tester, {
    ReportsStart? begin,
    Size size = const Size(1440, 1000),
    double ratio = 1,
    Completer<void>? holdSaves,
  }) async {
    final calls = <(String, Map<String, Object?>?)>[];
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final first = begin ?? start();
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
                case 'report_save':
                  await holdSaves?.future;
                  final r = (p!['p_report']! as Map).cast<String, Object?>();
                  final ids = (r['reviewer_ids'] as List?)?.cast<int>();
                  return {
                    ...first.tasks.first.toJson(),
                    ...r,
                    'id': r['id'] ?? 100,
                    'user_id': r['user_id'] ?? 1,
                    'status': r['status'] ?? 'to_do',
                    'review': 'none',
                    if (ids != null)
                      'reviewers': [
                        for (final id in ids)
                          {
                            'id': id,
                            'full_name': people
                                .firstWhere((x) => x.id == id)
                                .fullName,
                          },
                      ],
                  };
                case 'report_ask_take_back':
                  return [
                    {
                      'id': 9,
                      'report_id': p!['p_report'],
                      'user_id': 1,
                      'kind': 'comment',
                      'body': 'Asked to take this back: wrong file',
                      'created_at': DateTime.now().toUtc().toIso8601String(),
                    },
                  ];
                case 'report_comments':
                case 'report_history':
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
    return calls;
  }

  Future<void> openReportsTab(WidgetTester tester, String label) async {
    final tab = find.descendant(
      of: find.byKey(const ValueKey('section-tabs')),
      matching: find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').startsWith(label),
      ),
    );
    await tester.ensureVisible(tab);
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
  }

  Map<String, Object?> lastSave(List<(String, Map<String, Object?>?)> calls) =>
      (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']! as Map)
          .cast<String, Object?>();

  Future<void> openTask(WidgetTester tester, int id) async {
    await tester.tap(find.byKey(ValueKey('board-card-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
  }

  group('model', () {
    test('several reviewers: the first is reviewer_id, all are sent', () {
      final t = ActivityReport.fromJson({
        'id': 5,
        'user_id': 1,
        'description': 'x',
        'reviewer_id': 2,
        'reviewer_name': 'Ellis Ndegwa',
        'reviewers': [
          {'id': 2, 'full_name': 'Ellis Ndegwa'},
          {'id': 3, 'full_name': 'Grace Otieno'},
        ],
      });
      expect(t.reviewerIds, [2, 3]);
      expect(t.isReviewer(3), isTrue);
      expect(t.isReviewer(4), isFalse);
      final none = t.copyWith(reviewerId: null);
      expect(none.reviewerIds, isEmpty);
      expect(none.toSaveJson()['reviewer_ids'], isEmpty);
      final kept = t.copyWith(
        moreReviewers: const [MentionPerson(4, 'Brian Kamau', 'brian')],
      );
      expect(kept.toSaveJson()['reviewer_ids'], [2, 4]);
      // Kept on this device and read back.
      expect(ActivityReport.fromJson(kept.toJson()).reviewerIds, [2, 4]);
    });

    test('a day with nothing due isn’t missed and isn’t counted', () {
      expect(DayState.of('none'), DayState.none);
      expect(DayState.none.expected, isFalse);
      expect(DayState.off.expected, isFalse);
      expect(DayState.missed.expected, isTrue);
      final p = PersonDays(
        id: 1,
        name: 'Amina',
        departmentId: 1,
        departmentName: 'Team',
        days: [
          TeamReportDay(today, DayState.none),
          TeamReportDay(today.add(const Duration(days: 1)), DayState.sent),
        ],
      );
      expect(p.expected, 1);
      expect(p.reported, 1);
    });

    test('taking back: two hours after sending, then asking', () {
      final sent = ActivityReport(
        id: 3,
        userId: 1,
        description: 'Sent',
        review: ReviewState.submitted,
        status: ReportStatus.done,
        submittedAt: DateTime.now().subtract(const Duration(minutes: 30)),
      );
      final r = TaskRights(sent, me: 1);
      expect(r.takeBack, isTrue);
      expect(r.askTakeBack, isFalse);
      final later = DateTime.now().add(const Duration(hours: 2));
      expect(r.takeBackAt(later), isFalse);
      expect(r.askTakeBackAt(later), isTrue);
    });
  });

  testWidgets('the title is text with a pencil; Confirm changes waits for '
      'a change', (tester) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    expect(find.byKey(const ValueKey('detail-title')), findsNothing);
    expect(find.byKey(const ValueKey('detail-title-text')), findsOneWidget);
    final confirm = find.byKey(const ValueKey('confirm-changes'));
    expect(tester.widget<OutlinedButton>(confirm).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('detail-title-edit')));
    await tester.pump();
    expect(find.byKey(const ValueKey('detail-title')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('detail-title')),
      'Follow up the transcripts',
    );
    await tester.pump();
    expect(tester.widget<OutlinedButton>(confirm).onPressed, isNotNull);
    if (capture) await shot('round-title-editing');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(lastSave(calls)['description'], 'Follow up the transcripts');
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick changes one after another are all kept, also ones made '
      'while a save is on its way', (tester) async {
    final hold = Completer<void>();
    final calls = await pump(tester, holdSaves: hold);
    await openTask(tester, 1);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 50));
    }

    final more = find.descendant(
      of: find.byKey(const ValueKey('detail-count-applications_submitted')),
      matching: find.byTooltip('One more'),
    );
    await tap(more);
    await tap(find.byKey(const ValueKey('detail-status-to_do')));
    await tap(find.byKey(const ValueKey('detail-due-none')));
    await tap(more);
    hold.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final last = lastSave(calls);
    expect(last['outputs'], {'applications_submitted': 2});
    expect(last['status'], 'to_do');
    expect(last['due_date'], isNull);
    // Closing right after a count still saves it.
    await tap(more);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsNothing);
    expect(lastSave(calls)['outputs'], {'applications_submitted': 3});
    expect(tester.takeException(), isNull);
  });

  testWidgets('several reviewers, chosen from names that open under the '
      'field', (tester) async {
    final calls = await pump(tester);
    await openTask(tester, 1);
    final field = find.byKey(const ValueKey('detail-reviewer-field'));
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final options = find.byKey(const ValueKey('detail-reviewer-options'));
    expect(options, findsOneWidget);
    // Never yourself (Amina is doing it): the others.
    expect(
      find.byKey(const ValueKey('detail-reviewer-option-1')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('detail-reviewer-option-2')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['reviewer_ids'], [2]);
    await tester.tap(field);
    await tester.pumpAndSettle();
    // The list doesn't cover who's chosen.
    final chip = tester.getRect(
      find.byKey(const ValueKey('detail-reviewer-chip-2')),
    );
    final menu = tester.getRect(options);
    expect(menu.overlaps(chip), isFalse);
    await tester.tap(find.byKey(const ValueKey('detail-reviewer-option-3')));
    await tester.pumpAndSettle();
    expect(lastSave(calls)['reviewer_ids'], [2, 3]);
    expect(lastSave(calls)['reviewer_id'], 2);
    expect(
      find.text('Any of them can approve it or return it.'),
      findsOneWidget,
    );
    if (capture) await shot('round-reviewers');
  });

  testWidgets('sent less than two hours ago: a countdown over Take back; '
      'later, asking the reviewer', (tester) async {
    final sent = ActivityReport(
      id: 1,
      userId: 1,
      departmentId: 1,
      description: 'Sent this morning',
      status: ReportStatus.done,
      review: ReviewState.submitted,
      date: today,
      dueDate: today,
      submittedAt: DateTime.now().subtract(const Duration(minutes: 30)),
    );
    final late = ActivityReport(
      id: 2,
      userId: 1,
      departmentId: 1,
      description: 'Sent yesterday',
      status: ReportStatus.done,
      review: ReviewState.submitted,
      date: today,
      dueDate: today,
      submittedAt: DateTime.now().subtract(const Duration(hours: 3)),
    );
    final calls = await pump(
      tester,
      begin: start(tasks: [], sent: [sent, late]),
    );
    await openTask(tester, 1);
    expect(find.byKey(const ValueKey('take-back-countdown')), findsOneWidget);
    expect(find.textContaining('You can take it back for 1:'), findsOneWidget);
    expect(find.byKey(const ValueKey('withdraw-report')), findsOneWidget);
    if (capture) await shot('round-take-back');
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await tester.pumpAndSettle();

    await openTask(tester, 2);
    expect(find.byKey(const ValueKey('withdraw-report')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ask-take-back')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('ask-take-back-note')),
      'wrong file',
    );
    await tester.tap(find.byKey(const ValueKey('ask-take-back-send')));
    await tester.pumpAndSettle();
    final ask = calls.lastWhere((c) => c.$1 == 'report_ask_take_back').$2!;
    expect(ask['p_report'], 2);
    expect(ask['p_note'], 'wrong file');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('steps can tag people', (tester) async {
    await pump(tester);
    await openTask(tester, 1);
    final add = find.byKey(const ValueKey('checklist-add'));
    await tester.ensureVisible(add);
    await tester.enterText(add, 'Send it to @el');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('checklist-mention-ellis')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('checklist-mention-ellis')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(add).controller!.text,
      startsWith('Send it to @ellis'),
    );
  });

  testWidgets('new task: a ✕ closes Students and Helpers; arrows move the '
      'week', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-student')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-students')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-students-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-students')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('new-helpers')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-helpers')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-helpers-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-helpers')), findsNothing);

    // ‹ can't go before this week; › moves on and ‹ comes back.
    final back = find.byKey(const ValueKey('due-earlier-week'));
    final next = find.byKey(const ValueKey('due-next-week'));
    expect(tester.widget<IconButton>(back).onPressed, isNull);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(back).onPressed, isNotNull);
    expect(find.text('Next week ›'), findsNothing);
    if (capture) await shot('round-new-task');
  });

  testWidgets('Assign a task: the search is in the "Choose a person" box', (
    tester,
  ) async {
    await pump(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('assign-task-top')));
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('assign-person'));
    expect(
      tester.widget<TextField>(box).decoration!.hintText,
      startsWith('Choose a person'),
    );
    await tester.enterText(box, 'gra');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assign-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('assign-2')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('assign-3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assigned-3')), findsOneWidget);
    if (capture) await shot('round-assign-search');
  });

  testWidgets('Team: back to "Any urgency" clears the urgency', (tester) async {
    final calls = await pump(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('team-tasks-tab')));
    await tester.pumpAndSettle();
    // The board's open tasks (not the count of what's waiting for review).
    Map<String, Object?> lastList() =>
        (calls
                    .lastWhere(
                      (c) =>
                          c.$1 == 'report_list' &&
                          (c.$2!['p_filter']! as Map)['open_only'] == true,
                    )
                    .$2!['p_filter']!
                as Map)
            .cast<String, Object?>();
    await tester.tap(find.byKey(const ValueKey('team-urgency')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-urgency-urgent')));
    await tester.pumpAndSettle();
    expect(lastList()['urgency'], 'urgent');
    await tester.tap(find.byKey(const ValueKey('team-urgency')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-urgency-any')));
    await tester.pumpAndSettle();
    expect(lastList().containsKey('urgency'), isFalse);
    expect(find.text('Any urgency'), findsOneWidget);
  });

  testWidgets('staff who see only their own work: the team board asks for '
      'what they gave or review', (tester) async {
    final calls = await pump(tester, begin: start(scope: ReportScope.own));
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('team-tasks-tab')));
    await tester.pumpAndSettle();
    final lists = [
      for (final c in calls)
        if (c.$1 == 'report_list')
          (c.$2!['p_filter']! as Map).cast<String, Object?>(),
    ];
    expect(lists, isNotEmpty);
    expect(lists.where((f) => f['oversee'] == true), isNotEmpty);
  });

  testWidgets('notifications: a full panel with its own footer', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('report-bell')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notifications-settings')), findsOne);
    expect(find.byKey(const ValueKey('notifications-read-all')), findsOne);
    await tester.tap(find.byKey(const ValueKey('notifications-filter-unread')));
    await tester.pump(const Duration(milliseconds: 200));
    // No ink left fading on the one before.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('notifications-filter-all')),
        matching: find.byType(InkWell),
      ),
      findsOneWidget,
    );
    final ink = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('notifications-filter-all')),
        matching: find.byType(InkWell),
      ),
    );
    expect(ink.splashFactory, NoSplash.splashFactory);
    expect(ink.highlightColor, Colors.transparent);
    if (capture) await shot('round-notifications');
    expect(tester.takeException(), isNull);
  });

  testWidgets('hi-res: the task panel at 200%', (tester) async {
    await pump(tester, size: const Size(3000, 2000), ratio: 2);
    await openTask(tester, 1);
    expect(find.byKey(const ValueKey('detail-title-edit')), findsOneWidget);
    if (capture) await shot('round-panel-hires');
    expect(tester.takeException(), isNull);
  });
}
