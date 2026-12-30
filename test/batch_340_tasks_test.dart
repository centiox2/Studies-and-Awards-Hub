import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/checklist.dart';
import 'package:client_tracker/screens/daily_reports/file_preview.dart';
import 'package:client_tracker/screens/daily_reports/report_ui.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/mentions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tasks 3.4.0', () {
    test('a checklist, a snooze and a place on the board survive the '
        'copy kept on this device', () {
      final t = ActivityReport.fromJson({
        'id': 5,
        'description': 'Visa pack',
        'status': 'waiting',
        'blocker': 'the embassy',
        'checklist': [
          {'id': 'a', 'text': 'Passport', 'done': true},
          {'id': 'b', 'text': 'Photos', 'done': false},
          'not an item',
        ],
        'snoozed_until': '2026-12-14',
        'board_rank': 3,
      });
      expect(t.status, ReportStatus.waiting);
      expect(t.isWaiting, isTrue);
      expect(t.checklist, hasLength(2));
      expect(t.checkedCount, 1);
      expect(t.snoozedUntil, DateTime(2026, 12, 14));
      expect(t.boardRank, 3);
      expect(t.isSnoozedOn(DateTime(2026, 12, 13)), isTrue);
      expect(t.isSnoozedOn(DateTime(2026, 12, 14)), isFalse);
      final back = ActivityReport.fromJson(t.toJson());
      expect(back.checklist, t.checklist);
      expect(back.snoozedUntil, t.snoozedUntil);
      expect(back.boardRank, 3);
      // Sent with every save, so an edit offline keeps it.
      expect(t.toSaveJson()['checklist'], [
        for (final (id, text, done) in [
          ('a', 'Passport', true),
          ('b', 'Photos', false),
        ])
          // Records and files always go: a step without them has had its
          // own taken off.
          {'id': id, 'text': text, 'done': done, 'records': [], 'files': []},
      ]);
      expect(reasonLine(t), 'Waiting on the embassy');
    });

    test('Waiting needs a reason, like Blocked; To do and Doing don\'t', () {
      expect(ReportStatus.waiting.needsReason, isTrue);
      expect(ReportStatus.blocked.needsReason, isTrue);
      expect(ReportStatus.toDo.needsReason, isFalse);
      expect(ReportStatus.working, contains(ReportStatus.waiting));
    });

    test('snooze choices: tomorrow, next Monday unless that is tomorrow, '
        'a week', () {
      // A Wednesday.
      final wed = DateTime(2026, 12, 9);
      expect(snoozeChoices(wed), [
        ('Tomorrow', DateTime(2026, 12, 10)),
        ('Next Monday', DateTime(2026, 12, 14)),
        ('In a week', DateTime(2026, 12, 16)),
      ]);
      // A Sunday: Monday is tomorrow, so it's only there once.
      final sun = DateTime(2026, 12, 13);
      expect(
        [for (final (l, _) in snoozeChoices(sun)) l],
        ['Tomorrow', 'In a week'],
      );
      // Over the month's end.
      expect(snoozeChoices(DateTime(2026, 12, 31)).first.$2, DateTime(2027));
    });

    test('@mentions: names, not email addresses', () {
      String names(String s) =>
          [for (final m in mentionPattern.allMatches(s)) m.group(1)!].join(',');
      expect(names('Ask @mary and @j.otieno.'), 'mary,j.otieno');
      expect(names('mail ellis@school.ac.ke'), '');
      expect(names('@a'), 'a');
      expect(names('(@sam)'), 'sam');
    });

    test('what shows in a preview', () {
      expect(previewKindOf('scan.JPG'), PreviewKind.image);
      expect(previewKindOf('offer.pdf'), PreviewKind.pdf);
      expect(previewKindOf('notes.txt'), PreviewKind.text);
      expect(previewKindOf('sheet.xlsx'), PreviewKind.none);
      expect(previewKindOf('README'), PreviewKind.none);
    });

    testWidgets('mention text: only the @name is highlighted', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: MentionText('Call @mary today')),
        ),
      );
      final rich = tester.widget<RichText>(find.byType(RichText).first);
      final spans = <TextSpan>[];
      rich.text.visitChildren((s) {
        if (s is TextSpan && s.text != null) spans.add(s);
        return true;
      });
      expect([for (final s in spans) s.text], ['Call ', '@mary', ' today']);
      expect(spans[1].style?.backgroundColor, isNotNull);
      expect(spans[0].style?.backgroundColor, isNull);
    });

    testWidgets('mention list: arrows move, Tab picks, Esc closes', (
      tester,
    ) async {
      final c = MentionController();
      const people = [
        MentionPerson(1, 'Mary Wanjiru', 'mary'),
        MentionPerson(2, 'Martin Otieno', 'martin'),
        MentionPerson(3, 'Sam Kip', 'sam'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: MentionAutocomplete(
                controller: c,
                people: people,
                child: TextField(controller: c),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'hi @ma');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mention-mary')), findsOneWidget);
      expect(find.byKey(const ValueKey('mention-martin')), findsOneWidget);
      expect(find.byKey(const ValueKey('mention-sam')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(c.text, 'hi @martin ');
      expect(find.byKey(const ValueKey('mention-list')), findsNothing);

      await tester.enterText(find.byType(TextField), 'and @s');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mention-sam')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mention-list')), findsNothing);
      expect(c.text, 'and @s');
    });

    testWidgets('checklist: several pasted lines become several items; '
        'locked, it only shows', (tester) async {
      var items = <CheckItem>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ChecklistEditor(
                items: items,
                onChanged: (next) => setState(() => items = next),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('checklist-add')),
        'One\nTwo\n\nThree',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect([for (final i in items) i.text], ['One', 'Two', 'Three']);
      expect(find.text('0 of 3'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: ChecklistEditor(
              items: items,
              enabled: false,
              disabledNote: 'Locked while it waits for review.',
              onChanged: (_) => fail('locked'),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('checklist-add')), findsNothing);
      expect(find.text('Locked while it waits for review.'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
    });
  });
}
