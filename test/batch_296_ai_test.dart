// 2.9.6 AI summary: Daily reports and Student tracker in the report for
// admins and managers (#63), and asking questions about the data (#64).
import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/ai_summary/ai_summary_screen.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _summaries({
  bool fullAccess = true,
  bool restricted = true,
}) => {
  'can_generate': false,
  'enabled': true,
  'configured': true,
  'today': '2026-12-06',
  'status': 'ready',
  'full_access': fullAccess,
  'summaries': [
    {
      'summary_date': '2026-12-06',
      'cutoff_at': '2026-12-06T14:05:00Z',
      'generated_at': '2026-12-06T14:05:30Z',
      'model': 'gemini-test',
      'content': {
        'brief': 'A steady day.',
        'highlights': <String>[],
        'risks': <String>[],
        'actions': <String>[],
        'sections': <Map>[],
        'template': {
          'version': 1,
          'meta': 'Sunday, 6 December 2026',
          'quick': <Map>[],
          'detailed': [
            {'kind': 'heading', 'text': '1. Summary'},
            {
              'kind': 'table',
              'columns': ['Measure', 'Today'],
              'rows': [
                ['Clients served', '5'],
              ],
            },
            {'kind': 'heading', 'text': '8. Staff Activity'},
            {'kind': 'text', 'text': 'Two people recorded work.'},
            {'kind': 'heading', 'text': '10. Data Notes'},
            {'kind': 'text', 'text': 'Figures reflect the report cutoff.'},
            // The server adds these after the shared report for admins and
            // managers only (template.restricted).
            if (restricted) ...[
              {'kind': 'heading', 'text': 'Daily Reports'},
              {
                'kind': 'table',
                'columns': ['Measure', 'Count'],
                'rows': [
                  ['Open tasks', '12'],
                  ['Overdue', '2'],
                ],
              },
              {'kind': 'label', 'text': 'By person'},
              {
                'kind': 'table',
                'columns': [
                  'Person',
                  'Open',
                  'Overdue',
                  'Blocked',
                  'Done today',
                ],
                'rows': [
                  ['Jordan', '6', '2', '1', '1'],
                ],
              },
              {'kind': 'heading', 'text': 'Student Tracker'},
              {
                'kind': 'text',
                'text':
                    '40 students being tracked · 12 with no note in 30 days',
              },
              {
                'kind': 'table',
                'columns': ['Stage', 'Students'],
                'rows': [
                  ['On hold', '10'],
                ],
              },
            ],
          ],
        },
      },
    },
  ],
};

class _FakeServer {
  _FakeServer({this.enabled = true});
  bool enabled;
  final asked = <String>[];
  final calls = <String>[];
  List<Map<String, Object?>> questions = [];
  String? refuse;

  Future<Object?> call(String method, [Map<String, Object?>? args]) async {
    calls.add(method);
    switch (method) {
      case 'ai_ask_list':
        return {
          'enabled': enabled,
          'limit': 20,
          'used_today': questions.length,
          'questions': questions,
        };
      case 'ai_ask':
        if (refuse != null) throw CloudException(refuse!, refuse);
        final q = args!['p_question'] as String;
        asked.add(q);
        questions = [
          {
            'id': 'q${asked.length}',
            'question': q,
            'status': 'ready',
            'answer': {
              'answer': '10 students are on hold.',
              'basis': ['student_tracker.by_stage.hold'],
            },
            'error_message': null,
            'asked_at': '2026-12-06T15:00:00Z',
          },
          ...questions,
        ];
        return {'status': 'queued', 'id': 'q${asked.length}'};
    }
    throw StateError('unexpected $method');
  }
}

Future<void> _pump(
  WidgetTester tester,
  Map<String, dynamic> data, [
  _FakeServer? server,
]) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = server ?? _FakeServer(enabled: false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiSummaryAccessProvider.overrideWith((ref) async => true),
        aiSummariesProvider.overrideWith((ref) async => data),
        aiSummaryServiceProvider.overrideWithValue(AiSummaryService(fake.call)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(body: AiSummaryScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
final _capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
Future<void> _shot(String name) async {
  if (!_capture) return;
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/desktop-$name.png'),
  );
}

void main() {
  setUpAll(() async {
    if (!_capture) return;
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable)
            .parent
            .parent
            .parent
            .parent
            .parent
            .path;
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

  testWidgets('admins and managers read Daily reports and Student tracker '
      'before Data notes', (tester) async {
    await _pump(tester, _summaries());
    final titles = [
      'Summary',
      'Staff activity',
      'Daily reports',
      'Student tracker',
      'Data notes',
    ];
    for (final t in titles) {
      expect(find.byKey(ValueKey('report-jump-$t')), findsOneWidget);
    }
    final tops = [
      for (final t in titles)
        tester.getTopLeft(find.byKey(ValueKey('report-jump-$t'))).dy,
    ];
    expect(tops, [...tops]..sort());
    await tester.tap(find.byKey(const ValueKey('report-jump-Daily reports')));
    await tester.pumpAndSettle();
    await _shot('ai-296-restricted-sections');
    expect(find.text('Jordan'), findsOneWidget);
    expect(
      find.text('40 students being tracked · 12 with no note in 30 days'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a report without those sections (everyone else, or an older '
      'report) renders as before', (tester) async {
    await _pump(tester, _summaries(fullAccess: false, restricted: false));
    expect(find.byKey(const ValueKey('report-jump-Summary')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('report-jump-Data notes')),
      findsOneWidget,
    );
    expect(find.text('Daily reports'), findsNothing);
    expect(find.text('Student tracker'), findsNothing);
    expect(find.byKey(const ValueKey('ai-ask-open')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no Ask button for someone without full access, and the list '
      'is never requested', (tester) async {
    final server = _FakeServer();
    await _pump(tester, _summaries(fullAccess: false), server);
    expect(find.byKey(const ValueKey('ai-ask-open')), findsNothing);
    expect(server.calls, isNot(contains('ai_ask_list')));
  });

  testWidgets('no Ask button until asking is switched on', (tester) async {
    final server = _FakeServer(enabled: false);
    await _pump(tester, _summaries(), server);
    expect(server.calls, contains('ai_ask_list'));
    expect(find.byKey(const ValueKey('ai-ask-open')), findsNothing);
  });

  testWidgets('asking sends the question and shows the stored answer', (
    tester,
  ) async {
    final server = _FakeServer();
    await _pump(tester, _summaries(), server);
    await tester.tap(find.byKey(const ValueKey('ai-ask-open')));
    await tester.pumpAndSettle();
    expect(find.text('20 of 20 questions left today'), findsOneWidget);

    // Too short: refused before anything is sent.
    await tester.enterText(find.byKey(const ValueKey('ai-ask-question')), 'hi');
    await tester.tap(find.byKey(const ValueKey('ai-ask-send')));
    await tester.pumpAndSettle();
    expect(
      find.text('Write a question of 5 to 300 characters.'),
      findsOneWidget,
    );
    expect(server.asked, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('ai-ask-question')),
      '  How many students are on hold?  ',
    );
    await tester.tap(find.byKey(const ValueKey('ai-ask-send')));
    await tester.pumpAndSettle();
    expect(server.asked, ['How many students are on hold?']);
    expect(find.text('10 students are on hold.'), findsOneWidget);
    expect(
      find.text('Based on: student_tracker.by_stage.hold'),
      findsOneWidget,
    );
    expect(find.text('19 of 20 questions left today'), findsOneWidget);
    await _shot('ai-296-ask');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a refused question says why', (tester) async {
    final server = _FakeServer()..refuse = 'ask_limit';
    await _pump(tester, _summaries(), server);
    await tester.tap(find.byKey(const ValueKey('ai-ask-open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('ai-ask-question')),
      'How many applications are open?',
    );
    await tester.tap(find.byKey(const ValueKey('ai-ask-send')));
    await tester.pumpAndSettle();
    expect(
      find.text('You’ve asked 20 questions today. Try again tomorrow.'),
      findsOneWidget,
    );
  });

  testWidgets('a question being answered disables asking again', (
    tester,
  ) async {
    final server = _FakeServer()
      ..questions = [
        {
          'id': 'q1',
          'question': 'How many COEs this month?',
          'status': 'running',
          'answer': null,
          'error_message': null,
          'asked_at': '2026-12-06T15:00:00Z',
        },
      ];
    await _pump(tester, _summaries(), server);
    await tester.tap(find.byKey(const ValueKey('ai-ask-open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final send = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('ai-ask-send')),
    );
    expect(send.onPressed, isNull);
    expect(find.text('Answering…'), findsWidgets);
    // Leave the 3-second recheck behind.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  test('refusals map to plain messages', () {
    expect(askError(CloudException('ask_busy')), contains('still being'));
    expect(askError(CloudException('ask_length')), contains('5 to 300'));
    expect(askError(CloudException('ask_not_ready')), contains('switched on'));
    expect(askError(CloudException('access_denied')), contains('managers'));
    expect(askError(StateError('x')), contains('internet'));
  });
}
