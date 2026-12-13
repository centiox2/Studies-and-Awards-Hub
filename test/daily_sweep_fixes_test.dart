import 'dart:convert';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// What the Daily reports bug sweep found (every button pressed on every
/// view): dialogs in the page's ink style, counts whose names fit, the
/// words on an approved task, helpers locked once it's sent, and room
/// for today's Remind button.
void main() {
  // The app's own font, so widths are measured as people see them (the
  // test font's letters are wider).
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  final today = DateUtils.dateOnly(DateTime.now());

  ReportsStart start() {
    final base = sampleReportsStart();
    return ReportsStart(
      meta: base.meta,
      badge: base.badge,
      tasks: base.tasks,
      submissions: [
        ...base.submissions,
        ActivityReport(
          id: 20,
          userId: 1,
          departmentId: 1,
          description: 'Approved without a reviewer name',
          date: today.subtract(const Duration(days: 2)),
          status: ReportStatus.done,
          review: ReviewState.approved,
        ),
      ],
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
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
              if (name == 'report_comments' || name == 'report_history') {
                return <Object?>[];
              }
              final id = p?['p_report'];
              if (name == 'report_files') {
                return [
                  if (id == 1)
                    {
                      'id': 1,
                      'report_id': 1,
                      'name': 'transcript-request.txt',
                      'size': 182000,
                      'mime': 'text/plain',
                      'user_id': 1,
                      'user_name': 'Amina Wanjiku',
                      'created_at': DateTime.now().toUtc().toIso8601String(),
                    },
                ];
              }
              if (name == 'report_file_get') {
                return {'data': base64Encode(utf8.encode('Sample notes'))};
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

  Color? filledBackground(WidgetTester tester, Finder button) {
    final b = tester.widget<ButtonStyleButton>(button);
    final style =
        b.style ?? Theme.of(tester.element(button)).filledButtonTheme.style;
    return style?.backgroundColor?.resolve({});
  }

  testWidgets('Send for review: the ink button, not the app’s navy', (
    tester,
  ) async {
    await pump(tester);
    // The card's tick: Mark done and send for review.
    await tester.tap(find.byKey(const ValueKey('submit-1')));
    await tester.pumpAndSettle();
    final send = find.byKey(const ValueKey('submit-confirm'));
    expect(send, findsOneWidget);
    final ink = Clarity.of(Theme.of(tester.element(send))).text;
    // Inside the dialog the accent is ink, so the button and focus lines
    // match the rest of Daily reports.
    expect(Theme.of(tester.element(send)).colorScheme.primary, ink);
    final bg =
        filledBackground(tester, send) ??
        Theme.of(tester.element(send)).colorScheme.primary;
    expect(bg, ink);
  });

  testWidgets('Wrap up: each count shows its whole name', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('wrap-up')));
    await tester.pumpAndSettle();
    final dialog = find.byKey(const ValueKey('wrap-submit'));
    expect(dialog, findsOneWidget);
    // The name is a line of its own beside a small number box, not a
    // label cut short inside the box.
    final name = find.descendant(
      of: find.byType(Dialog),
      matching: find.text('Applications submitted'),
    );
    expect(name, findsWidgets);
    final text = tester.widget<Text>(name.first);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    final size = tester.getSize(name.first);
    final painter = TextPainter(
      text: TextSpan(text: 'Applications submitted', style: text.style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(tester.element(name.first)),
    )..layout();
    expect(size.width, greaterThanOrEqualTo(painter.width - 0.5));
  });

  testWidgets('an approved task without a reviewer name: management', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-20')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Someone'), findsNothing);
    expect(
      find.textContaining('Approved by management', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('with the reviewer'), findsNothing);
    expect(find.textContaining('Final once approved'), findsWidgets);
    // Helpers can't be changed on a finished task.
    expect(find.byKey(const ValueKey('detail-helpers')), findsNothing);
  });

  test('helpers are set while it’s being worked on, not after', () {
    final meta = sampleReportsStart().meta;
    TaskRights of(ReviewState review) => TaskRights.of(
      ActivityReport(
        id: 9,
        userId: meta.myId,
        departmentId: 1,
        description: 'x',
        review: review,
      ),
      meta,
    );
    expect(of(ReviewState.none).manageHelpers, isTrue);
    expect(of(ReviewState.returned).manageHelpers, isTrue);
    expect(of(ReviewState.submitted).manageHelpers, isFalse);
    expect(of(ReviewState.approved).manageHelpers, isFalse);
  });

  Future<void> openCard(WidgetTester tester, int id) async {
    final card = find.byKey(ValueKey('board-card-$id'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
  }

  // On a phone (390 wide).
  const phone = Size(390, 844);

  /// [finder]'s text is shown whole on its line, not cut short.
  void wholeLine(WidgetTester tester, Finder finder) {
    final p = tester.renderObject<RenderParagraph>(finder);
    expect(p.didExceedMaxLines, isFalse);
  }

  testWidgets('phone: the role at the top of a task isn’t cut short', (
    tester,
  ) async {
    await pump(tester, size: phone);
    await openCard(tester, 1);
    final role = find.descendant(
      of: find.byKey(const ValueKey('detail-role')),
      matching: find.byType(Text),
    );
    wholeLine(tester, role);
    expect(tester.widget<Text>(role).data, 'Your own task');
  });

  testWidgets('phone: a file’s name and size read across, buttons below', (
    tester,
  ) async {
    await pump(tester, size: phone);
    await openCard(tester, 1);
    final file = find.byKey(const ValueKey('file-1'));
    await tester.ensureVisible(file);
    await tester.pumpAndSettle();
    await tester.tap(file);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('file-preview')), findsOneWidget);
    final name = find.descendant(
      of: find.byKey(const ValueKey('file-preview')),
      matching: find.text('transcript-request.txt'),
    );
    expect(name, findsOneWidget);
    // Was squeezed to one letter a line beside the buttons.
    wholeLine(tester, name);
    expect(tester.getSize(name).height, lessThan(30));
    final save = tester.getRect(
      find.byKey(const ValueKey('file-preview-save')),
    );
    expect(save.top, greaterThanOrEqualTo(tester.getRect(name).bottom));
    final open = tester.getRect(
      find.byKey(const ValueKey('file-preview-open')),
    );
    expect(open.right, lessThanOrEqualTo(phone.width));
    await tester.tap(find.byKey(const ValueKey('file-preview-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('phone: Select puts the count on top and actions underneath', (
    tester,
  ) async {
    await pump(tester, size: phone);
    // On a phone, Select several is in the ⋯ menu.
    await tester.tap(find.byKey(const ValueKey('board-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-select-mode')));
    await tester.pumpAndSettle();
    final count = tester.getRect(find.byKey(const ValueKey('bulk-count')));
    final done = tester.getRect(find.byKey(const ValueKey('bulk-done')));
    // The count and close share the top line.
    expect((count.center.dy - done.center.dy).abs(), lessThan(8));
    // Every action starts at the left, under the count.
    final send = tester.getRect(find.text('Send for review').first);
    expect(send.top, greaterThan(count.bottom));
    expect(send.left, lessThan(count.left + 40));
  });
}
