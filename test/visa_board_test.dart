import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/daily_report.dart';
import 'package:client_tracker/screens/visa_board/visa_board.dart';
import 'package:client_tracker/screens/visa_board/visa_board_data.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

Map<String, Object?> _doc(String id, String text, bool done) => {
  'id': id,
  'text': text,
  'done': done,
  'match': [text.split(' ').first.toLowerCase()],
};

/// Five open visa tasks: two countries, three people, one folder gone, one
/// never checked, one ticked by hand, one with every document in.
List<Map<String, Object?>> _visaTasks() {
  final today = DateUtils.dateOnly(DateTime.now());
  final now = DateTime.now().toUtc();
  return [
    {
      'id': 41,
      'user_id': 10,
      'user_name': 'Grace Otieno',
      'description': 'Visa: Amina Hassan (UK)',
      'status': 'in_progress',
      'due_date': _day(today.add(const Duration(days: 6))),
      'countries': ['uk'],
      'checklist': [
        _doc('a', 'Passport bio page', true),
        _doc('b', 'CAS letter', true),
        _doc('c', 'Bank statements (28 days)', false),
        _doc('d', 'TB test certificate', false),
        _doc('e', 'Academic transcripts', true),
        {'id': 'f', 'text': 'Book biometrics', 'done': false},
      ],
      'visa': {
        'type': 'Student visa',
        'client': 'Amina Hassan',
        'folder_id': 'folderAmina0001',
        'checked_at': now.subtract(const Duration(hours: 2)).toIso8601String(),
      },
    },
    {
      'id': 42,
      'user_id': 11,
      'user_name': 'Joy Achieng',
      'description': 'Visa: Brian Kamau (Canada)',
      'status': 'blocked',
      'due_date': _day(today.subtract(const Duration(days: 2))),
      'countries': ['canada'],
      'checklist': [
        _doc('a', 'Passport bio page', true),
        _doc('b', 'Letter of acceptance', false),
        _doc('c', 'Proof of funds', false),
        _doc('d', 'Police clearance', false),
        _doc('e', 'Medical exam', false),
      ],
      'visa': {
        'type': 'Study permit',
        'client': 'Brian Kamau',
        'folder_id': 'folderBrian0001',
        'checked_at': now.subtract(const Duration(days: 3)).toIso8601String(),
        'check_error': 'folder_missing',
      },
    },
    {
      'id': 43,
      'user_id': 10,
      'user_name': 'Grace Otieno',
      'description': 'Visa: Wanjiku Mwangi (Australia)',
      'status': 'to_do',
      'due_date': _day(today),
      'countries': ['australia'],
      'checklist': [
        _doc('a', 'Passport bio page', false),
        _doc('b', 'CoE', false),
        _doc('c', 'OSHC policy', false),
      ],
      'visa': {
        'type': 'Subclass 500',
        'client': 'Wanjiku Mwangi',
        'folder_id': 'folderWanjiku01',
      },
    },
    {
      'id': 44,
      'user_id': 12,
      'user_name': 'Brian Kamau',
      'description': 'Visa: Peter Njoroge (UK)',
      'status': 'waiting',
      'due_date': _day(today.add(const Duration(days: 12))),
      'countries': ['uk'],
      'checklist': [
        _doc('a', 'Passport bio page', true),
        _doc('b', 'CAS letter', true),
        _doc('c', 'Bank statements', true),
      ],
      'visa': {
        'type': 'Student visa',
        'client': 'Peter Njoroge',
        'folder_id': 'folderPeter0001',
        'checked_at': now
            .subtract(const Duration(minutes: 20))
            .toIso8601String(),
      },
    },
    {
      'id': 45,
      'user_id': 11,
      'user_name': 'Joy Achieng',
      'description': 'Visa: Faith Wambui (Canada)',
      'status': 'to_do',
      'review': 'returned',
      'countries': ['canada'],
      'checklist': [
        {'id': 'a', 'text': 'Passport copy', 'done': true},
        {'id': 'b', 'text': 'Photos', 'done': false},
      ],
      'visa': {'type': 'Visitor visa', 'client': 'Faith Wambui'},
    },
  ];
}

List<VisaBoardItem> _items() => [
  for (final j in _visaTasks()) ?VisaBoardItem.of(ActivityReport.fromJson(j)),
];

List<int?> _ids(List<VisaBoardItem> l) => [for (final i in l) i.task.id];

void main() {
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

  group('board data', () {
    test('every step counts, documents and the rest alike', () {
      final items = {for (final i in _items()) i.task.id: i};
      final amina = items[41]!;
      expect(amina.total, 6);
      expect(amina.ticked, 3);
      expect(amina.missing, [
        'Bank statements (28 days)',
        'TB test certificate',
        'Book biometrics',
      ]);
      expect(amina.progress, closeTo(0.5, 1e-9));
      final faith = items[45]!;
      expect(faith.total, 2);
      expect(faith.missing, ['Photos']);
      expect(faith.hasFolder, isFalse);
      expect(faith.checkedAt, isNull);
      expect(items[44]!.complete, isTrue);
      expect(items[42]!.checkError, 'folder_missing');
      expect(
        VisaBoardItem.of(ActivityReport.fromJson({'id': 1})),
        isNull,
        reason: 'not a visa task',
      );
    });

    test('sorts: due, missing most, stalest check, client', () {
      final items = _items();
      expect(_ids(arrangeVisaBoard(items, const VisaBoardView())), [
        42, 43, 41, 44, 45, // no due day last
      ]);
      expect(
        _ids(
          arrangeVisaBoard(
            items,
            const VisaBoardView(sort: VisaSort.missingMost),
          ),
        ),
        [42, 43, 41, 45, 44],
      );
      // Never checked first, then the oldest check; ticked by hand last.
      expect(
        _ids(
          arrangeVisaBoard(items, const VisaBoardView(sort: VisaSort.stalest)),
        ),
        [43, 42, 41, 44, 45],
      );
      expect(
        _ids(
          arrangeVisaBoard(items, const VisaBoardView(sort: VisaSort.client)),
        ),
        [41, 42, 45, 44, 43],
      );
    });

    test('filters: country, person, folder problems, words', () {
      final items = _items();
      expect(
        _ids(arrangeVisaBoard(items, const VisaBoardView(country: 'uk'))),
        [41, 44],
      );
      expect(_ids(arrangeVisaBoard(items, const VisaBoardView(assignee: 11))), [
        42,
        45,
      ]);
      expect(
        _ids(arrangeVisaBoard(items, const VisaBoardView(problemsOnly: true))),
        [42],
      );
      // A missing document finds the tasks waiting on it.
      expect(
        _ids(arrangeVisaBoard(items, const VisaBoardView(query: 'tb test'))),
        [41],
      );
      expect(
        _ids(
          arrangeVisaBoard(
            items,
            const VisaBoardView(country: 'canada', query: 'photos'),
          ),
        ),
        [45],
      );
      const view = VisaBoardView(country: 'uk', assignee: 3);
      expect(view.copyWith(country: null).country, isNull);
      expect(view.copyWith(sort: VisaSort.client).assignee, 3);
      expect(view.filtered, isTrue);
      expect(const VisaBoardView().filtered, isFalse);
    });

    test('totals', () {
      final t = visaBoardTotals(_items());
      expect(t.tasks, 5);
      expect(t.ticked, 3 + 1 + 0 + 3 + 1);
      expect(t.total, 6 + 5 + 3 + 3 + 2);
      expect(t.problems, 1);
      expect(t.ready, 1);
    });

    test(
      'reads visa_board; before it is online, the open tasks list',
      () async {
        final calls = <String>[];
        final online = await loadVisaTasks(
          DailyReportsService((name, [p]) async {
            calls.add(name);
            return _visaTasks();
          }),
        );
        expect(calls, ['visa_board']);
        expect(online.map((t) => t.id), [41, 42, 43, 44, 45]);

        calls.clear();
        final fallback = await loadVisaTasks(
          DailyReportsService((name, [p]) async {
            calls.add(name);
            if (name == 'visa_board') throw CloudException('needs_update');
            expect((p!['p_filter']! as Map)['open_only'], isTrue);
            return [
              ..._visaTasks(),
              {'id': 99, 'description': 'Not a visa task'},
            ];
          }),
        );
        expect(calls, ['visa_board', 'report_list']);
        expect(fallback.map((t) => t.id), [41, 42, 43, 44, 45]);

        // Any other refusal is shown, not hidden by the fallback.
        expect(
          loadVisaTasks(
            DailyReportsService((name, [p]) async {
              throw CloudException('not_allowed');
            }),
          ),
          throwsA(isA<CloudException>()),
        );
      },
    );
  });

  group('board screen', () {
    Future<void> pump(
      WidgetTester tester, {
      Size size = const Size(1280, 860),
      double ratio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
      Future<Object?> Function(String name, [Map<String, Object?>? p])? call,
    }) async {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final meta = sampleReportsStart().meta;
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService(
                call ??
                    (name, [p]) async {
                      if (name == 'visa_board') return _visaTasks();
                      if (name == 'report_files') return [];
                      if (name == 'report_comments') return [];
                      if (name == 'report_history') return [];
                      return sampleReportCalls(name, p);
                    },
              ),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) =>
                    Center(child: VisaBoardButton(meta: meta)),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('visa-board-open')));
      await tester.pumpAndSettle();
    }

    Finder card(int id) => find.byKey(ValueKey('visa-card-$id'));

    testWidgets('shows every open visa task with its documents', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('visa-board')), findsOneWidget);
      for (final id in [41, 42, 43, 44, 45]) {
        expect(card(id), findsOneWidget);
      }
      expect(find.text('Amina Hassan'), findsOneWidget);
      expect(find.byKey(const ValueKey('visa-progress-41')), findsOneWidget);
      expect(find.text('3 / 6 steps'), findsOneWidget);
      expect(
        find.textContaining(
          'Bank statements (28 days), TB test certificate, Book biometrics',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('visa-check-error-42')), findsOneWidget);
      expect(find.text('Folder missing'), findsOneWidget);
      expect(find.byKey(const ValueKey('visa-unchecked-43')), findsOneWidget);
      expect(find.text('Ticked by hand'), findsOneWidget);
      expect(find.text('Every step is done'), findsOneWidget);
      expect(find.text('Due today'), findsOneWidget);
      expect(find.textContaining('Overdue'), findsOneWidget);
      expect(find.text('Returned'), findsOneWidget);
      // 8 of 19 steps done.
      expect(find.text('42%'), findsOneWidget);
      expect(find.text('8 of 19'), findsOneWidget);
      if (capture) await shot('visa-board-desktop');
      expect(tester.takeException(), isNull);
    });

    testWidgets('filters by country and person, and sorts', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('visa-board-country')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Canada').last);
      await tester.pumpAndSettle();
      expect(card(42), findsOneWidget);
      expect(card(45), findsOneWidget);
      expect(card(41), findsNothing);
      // The totals are of what's shown: 2 tasks, 2 of 7 steps.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('visa-stat-open')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(find.text('2 of 7'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('visa-board-person')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Joy Achieng').last);
      await tester.pumpAndSettle();
      expect(card(42), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('visa-board-problems')));
      await tester.pumpAndSettle();
      expect(card(42), findsOneWidget);
      expect(card(45), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('visa-board-search')),
        'nothing like this',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('visa-board-none-match')),
        findsOneWidget,
      );
      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      for (final id in [41, 42, 43, 44, 45]) {
        expect(card(id), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('visa-board-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stalest check').last);
      await tester.pumpAndSettle();
      final tops = [
        for (final id in [43, 42, 41, 44, 45]) tester.getTopLeft(card(id)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a task opens it', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Amina Hassan'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
      expect(find.text('Visa: Amina Hassan (UK)'), findsWidgets);
    });

    testWidgets('empty, and a load that fails can be tried again', (
      tester,
    ) async {
      var fail = true;
      await pump(
        tester,
        call: (name, [p]) async {
          if (fail) throw Exception('offline');
          return [];
        },
      );
      expect(find.byKey(const ValueKey('visa-board-error')), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('visa-board-empty')), findsOneWidget);
    });

    testWidgets('says when only the first 1,000 are shown', (tester) async {
      await pump(
        tester,
        call: (name, [p]) async => [
          for (var i = 0; i < visaBoardLimit; i++)
            {..._visaTasks().first, 'id': 1000 + i},
        ],
      );
      expect(
        find.text('Showing the first 1,000 open visa tasks you can see.'),
        findsOneWidget,
      );
    });

    testWidgets('phone: stacked cards, page with a back arrow', (tester) async {
      await pump(tester, size: const Size(390, 844));
      expect(find.byKey(const ValueKey('phone-page')), findsOneWidget);
      // The soonest due first, under the header and filters.
      expect(card(42), findsOneWidget);
      if (capture) await shot('visa-board-phone');
      expect(tester.takeException(), isNull);
      // Scrolls to the last one without overflow.
      await tester.dragUntilVisible(
        card(45),
        find.byKey(const ValueKey('visa-board-list')),
        const Offset(0, -300),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Samsung tablet portrait, dark, bigger text', (tester) async {
      await pump(
        tester,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      expect(card(41), findsOneWidget);
      if (capture) await shot('tablet-portrait-dark-visa-board');
      expect(tester.takeException(), isNull);
    });

    testWidgets('high-resolution screen', (tester) async {
      await pump(tester, size: const Size(1500, 1000), ratio: 2);
      expect(card(41), findsOneWidget);
      if (capture) await shot('hi-res-visa-board');
      expect(tester.takeException(), isNull);
    });

    testWidgets('dark desktop', (tester) async {
      await pump(tester, brightness: Brightness.dark);
      if (capture) await shot('visa-board-desktop-dark');
      expect(tester.takeException(), isNull);
    });
  });
}
