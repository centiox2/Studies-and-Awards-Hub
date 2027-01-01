import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/checklist.dart';
import 'package:client_tracker/screens/daily_reports/report_editor.dart';
import 'package:client_tracker/screens/daily_reports/visa_assign.dart';
import 'package:client_tracker/screens/daily_reports/visa_panel.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// What students_read sends: three clients.
Map<String, Object?> _students() {
  Map<String, Object?> s(String id, String name, String dept) => {
    'id': id,
    'n': name,
    's': 'Ongoing',
    'd': dept,
    'c': 'Tori',
    'u': 15,
    'f': 1,
  };
  return {
    'version': 'v1',
    'columns': [
      {'name': 'Student Name', 'type': 'singleLineText'},
      {'name': 'Notes', 'type': 'multilineText'},
      {'name': 'POC', 'type': 'singleSelect'},
      {'name': 'Assigned department', 'type': 'singleSelect'},
      {'name': 'Status', 'type': 'singleSelect'},
    ],
    'shared': <String>[],
    'me': 15,
    'sees_all': true,
    'manages': false,
    'with_finished': false,
    'finished': 0,
    'finished_mine': 0,
    'last_ok_at': '2026-12-11T10:00:00Z',
    'students': [
      s('recDoreen0001', 'Doreen Kiptoo', 'Application- UK'),
      s('recIvy0000001', 'Ivy Bungei', 'Visa'),
    ],
  };
}

/// The google-drive function: Doreen's folder is linked; Ivy has none.
class _Drive {
  final calls = <Map<String, Object?>>[];
  bool connected = true;
  Map<String, Object?>? checked;

  Future<Object?> call(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(body);
    switch (body['action']) {
      case 'status':
        return {
          'configured': true,
          'connected': connected,
          'email': 'office@example.com',
          'root': connected
              ? {'id': 'rootClients001', 'name': 'Clients'}
              : null,
          'admin': false,
        };
      case 'student':
        final doreen = body['rec'] == 'recDoreen0001';
        return {
          'student': {'rec': body['rec'], 'name': doreen ? 'Doreen' : 'Ivy'},
          'folder': doreen
              ? {
                  'id': 'folderDoreen01',
                  'name': 'DOREEN KIPTOO',
                  'destination': 'UK',
                }
              : null,
          'matches': [],
          'destinations': [],
          'files': [],
        };
      case 'visa_folder':
        if (!'${body['folder']}'.contains('folderIvy00001')) {
          throw CloudException('not_allowed');
        }
        return {
          'folder': {
            'id': 'folderIvy00001',
            'name': 'Ivy Bungei',
            'path': ['Clients', 'UK', 'Ivy Bungei'],
          },
        };
      case 'visa_check':
        return {'task': checked};
    }
    throw CloudException('bad_request');
  }
}

ReportsMeta _meta() {
  final m = sampleReportsStart().meta;
  return ReportsMeta(
    today: m.today,
    myId: 1,
    myName: 'Amina Wanjiku',
    myDepartmentId: 1,
    scope: ReportScope.all,
    canAssign: true,
    departments: m.departments,
    people: const [
      ReportPerson(id: 1, fullName: 'Amina Wanjiku', departmentId: 1),
      ReportPerson(id: 7, fullName: 'Tori Achieng', departmentId: 1),
    ],
  );
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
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

  group('the model', () {
    test('steps keep their match words and Drive ticks', () {
      final i = CheckItem.fromJson({
        'id': 'p',
        'text': 'Passport',
        'done': true,
        'match': ['passport', ' bio page ', '', 3],
        'auto': true,
      });
      expect(i.match, ['passport', 'bio page']);
      expect(i.isDocument, isTrue);
      expect(i.auto, isTrue);
      expect(i.toJson(), {
        'id': 'p',
        'text': 'Passport',
        'done': true,
        'records': <Object?>[],
        'files': <Object?>[],
        'match': ['passport', 'bio page'],
        'auto': true,
      });
      // A person's tick is never the Drive check's.
      expect(i.ticked(false).auto, isFalse);
      expect(i.ticked(true).auto, isFalse);
      expect(CheckItem.fromJson({'id': 'x', 'text': 'Call'}).toJson(), {
        'id': 'x',
        'text': 'Call',
        'done': false,
        'records': <Object?>[],
        'files': <Object?>[],
      });
    });

    test('a visa task reads, keeps and sends its visa', () {
      final t = ActivityReport.fromJson({
        'id': 3,
        'description': 'Visa review',
        'countries': ['uk'],
        'visa': {
          'type': 'Student visa',
          'rec': 'recDoreen0001',
          'client': 'Doreen Kiptoo',
          'folder_id': 'folderDoreen01',
          'folder_name': 'DOREEN KIPTOO',
          'folder_path': 'Clients › UK › DOREEN KIPTOO',
          'checked_at': '2026-12-12T07:00:00Z',
          'check_error': 'folder_missing',
        },
      });
      final v = t.visa!;
      expect(v.client, 'Doreen Kiptoo');
      expect(v.checkedAt, DateTime.utc(2026, 12, 12, 7).toLocal());
      expect(v.checkError, 'folder_missing');
      expect(
        v.folderUrl.toString(),
        'https://drive.google.com/drive/folders/folderDoreen01',
      );
      // Kept on this device as it came; sent without what the server sets.
      expect(ActivityReport.fromJson(t.toJson()).visa, v);
      expect(t.toSaveJson()['visa'], {
        'type': 'Student visa',
        'rec': 'recDoreen0001',
        'client': 'Doreen Kiptoo',
        'folder_id': 'folderDoreen01',
        'folder_name': 'DOREEN KIPTOO',
        'folder_path': 'Clients › UK › DOREEN KIPTOO',
      });
      // Other changes keep it; an ordinary task sends none.
      expect(t.copyWith(description: 'x').visa, v);
      expect(t.copyWith(visa: null).visa, isNull);
      expect(
        ActivityReport(description: 'x').toSaveJson().containsKey('visa'),
        isFalse,
      );
    });

    test('match words typed, and the ones a new document starts with', () {
      expect(parseMatchWords(' passport, Bio  page,,PASSPORT, '), [
        'passport',
        'Bio page',
      ]);
      expect(
        parseMatchWords(List.generate(12, (i) => 'w$i').join(',')).length,
        8,
      );
      expect(defaultMatchWords('Bank statement (6 months)'), [
        'bank statement',
      ]);
      expect(defaultMatchWords('Passport'), ['passport']);
      expect(defaultMatchWords('Proof of funds for the whole course'), isEmpty);
      expect(defaultMatchWords('  '), isEmpty);
    });

    test('a department names the visa country', () {
      expect(countryOfDepartment('Application- UK'), 'uk');
      expect(countryOfDepartment('Visa - New Zealand'), 'new_zealand');
      expect(countryOfDepartment('Australia'), 'australia');
      // "uk" inside another word isn't the UK.
      expect(countryOfDepartment('Ukulele club'), isNull);
      expect(countryOfDepartment('Visa'), isNull);
    });

    test('the Visa tab says what is missing and names the task', () {
      final v = VisaController();
      expect(v.problem, 'Choose the client.');
      v.client = (rec: 'recDoreen0001', name: 'Doreen Kiptoo', department: '');
      expect(v.title, 'Visa review: Doreen Kiptoo');
      expect(v.problem, 'Pick the country the visa is for.');
      v.country = 'uk';
      // Every visa is a student visa: nothing to choose.
      expect(v.type, 'Student visa');
      expect(v.title, 'Visa review: Doreen Kiptoo (UK)');
      expect(v.problem, 'Add the documents to check.');
      v.useList(
        const VisaList(
          id: 1,
          country: 'uk',
          type: 'Student visa',
          items: [
            VisaItem('Passport', ['passport']),
          ],
        ),
      );
      expect(v.problem, isNull);
      expect(v.changedFromList, isFalse);
      v.items = [...v.items, const CheckItem(id: 'n', text: 'CAS')];
      expect(v.changedFromList, isTrue);
      v.dispose();
    });
  });

  group('Assign a task › Visa', () {
    late AppDatabase db;
    late _Drive drive;
    late List<(String, Map<String, Object?>?)> calls;
    late List<Map<String, Object?>> lists;
    setUp(() {
      db = openWorkspaceTestDatabase();
      drive = _Drive();
      calls = [];
      lists = [
        {
          'id': 1,
          'country': 'uk',
          'type': 'Student visa',
          'items': [
            {
              'text': 'Passport',
              'match': ['passport'],
            },
            {
              'text': 'CAS letter',
              'match': ['cas'],
            },
            {'text': 'Confirm travel history'},
          ],
        },
      ];
    });
    tearDown(() => db.close());

    var studentReads = 0;
    var studentsDown = false;
    List<Override> extra = [];
    // Someone who opens Daily reports and Student tracker (unless [extra]
    // says otherwise).
    List<Override> overrides() => [
      if (extra.isEmpty)
        availableAppTabsProvider.overrideWithValue(const [
          AppTab.dailyReports,
          AppTab.students,
        ]),
      ...extra,
      databaseProvider.overrideWithValue(db),
      studentsProvider.overrideWithValue(
        StudentsService((name, [p]) async {
          if (name == 'students_read') {
            studentReads++;
            if (studentsDown) throw CloudException('network');
            return _students();
          }
          return null;
        }),
      ),
      driveProvider.overrideWithValue(DriveService(drive.call)),
      driveStatusProvider.overrideWith(
        (ref) => ref.read(driveProvider).status(),
      ),
      dailyReportsProvider.overrideWithValue(
        DailyReportsService((name, [p]) async {
          calls.add((name, p));
          switch (name) {
            case 'visa_lists':
              return lists;
            case 'visa_list_save':
              final l = {...(p!['p'] as Map).cast<String, Object?>(), 'id': 2};
              lists.add(l);
              return l;
            case 'report_save':
              final r = (p!['p_report'] as Map).cast<String, Object?>();
              return {...r, 'id': 90 + calls.length};
          }
          return sampleReportCalls(name, p);
        }),
      ),
    ];

    Future<void> openAssign(
      WidgetTester tester, {
      Size size = const Size(1100, 1500),
      Brightness brightness = Brightness.light,
      double text = 1,
      double ratio = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: overrides(),
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    key: const ValueKey('open'),
                    onPressed: () =>
                        showReportEditor(context, meta: _meta(), assign: true),
                    child: const Text('Assign'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assign-kind-visa')));
      await tester.pumpAndSettle();
    }

    Future<void> pickPerson(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('assign-person')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assign-7')));
      await tester.pumpAndSettle();
    }

    Future<void> pickClient(
      WidgetTester tester,
      String typed,
      String rec,
    ) async {
      await tester.enterText(
        find.byKey(const ValueKey('visa-client-field')),
        typed,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('visa-client-option-$rec')));
      await tester.pumpAndSettle();
    }

    testWidgets('the country goes with the client it was filled in for', (
      tester,
    ) async {
      await openAssign(tester);
      await pickClient(tester, 'dor', 'recDoreen0001');
      String title() => tester
          .widget<TextField>(find.byKey(const ValueKey('report-description')))
          .controller!
          .text;
      expect(title(), 'Visa review: Doreen Kiptoo (UK)');
      await tester.tap(find.byKey(const ValueKey('visa-client-clear')));
      await tester.pumpAndSettle();
      expect(title(), isEmpty);
      await pickClient(tester, 'ivy', 'recIvy0000001');
      expect(title(), 'Visa review: Ivy Bungei');
      // One that was typed is nobody else's to change.
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        'Ivy’s visa, before Friday',
      );
      await tester.tap(find.byKey(const ValueKey('visa-client-clear')));
      await tester.pumpAndSettle();
      expect(title(), 'Ivy’s visa, before Friday');
    });

    testWidgets('a client, their folder and a saved list become a visa task', (
      tester,
    ) async {
      await openAssign(tester);
      expect(find.byKey(const ValueKey('visa-fields')), findsOneWidget);
      // Nothing chosen: it says what's missing first.
      await pickPerson(tester);
      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      expect(find.text('Choose the client.'), findsOneWidget);

      await pickClient(tester, 'dor', 'recDoreen0001');
      // Their department names the UK; their linked folder is found.
      expect(find.byKey(const ValueKey('visa-client')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('visa-folder-path')))
            .data,
        'Clients › UK › DOREEN KIPTOO',
      );
      await tester.pumpAndSettle();
      // The country's saved list fills the documents; the title follows.
      expect(find.text('CAS letter'), findsOneWidget);
      expect(find.text('Looks for “cas”'), findsOneWidget);
      expect(
        find.text('Ticked by hand · add words to find it in Drive'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('visa-list-same')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('report-description')))
            .controller!
            .text,
        'Visa review: Doreen Kiptoo (UK)',
      );
      // A document added for this client gets words from its name.
      await tester.enterText(
        find.byKey(const ValueKey('checklist-add')),
        'Bank statement (6 months)',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Looks for “bank statement”'), findsOneWidget);
      expect(find.text('Changed from the saved list.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('report-details')),
        'Her sponsor changed in October.',
      );
      await tester.pumpAndSettle();
      if (capture) await shot('visa-assign');

      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      final saved = calls.lastWhere((c) => c.$1 == 'report_save').$2!;
      final r = (saved['p_report'] as Map).cast<String, Object?>();
      expect(r['user_id'], 7);
      expect(r['description'], 'Visa review: Doreen Kiptoo (UK)');
      expect(r['details'], 'Her sponsor changed in October.');
      expect(r['reference'], 'Student tracker: Doreen Kiptoo');
      expect(r['countries'], ['uk']);
      expect(r['visa'], {
        'type': 'Student visa',
        'rec': 'recDoreen0001',
        'client': 'Doreen Kiptoo',
        'folder_id': 'folderDoreen01',
        'folder_name': 'DOREEN KIPTOO',
        'folder_path': 'Clients › UK › DOREEN KIPTOO',
      });
      final steps = [
        for (final i in r['checklist'] as List)
          '${(i as Map)['text']} | ${(i['match'] as List?)?.join(',')}',
      ];
      expect(steps, [
        'Passport | passport',
        'CAS letter | cas',
        'Confirm travel history | null',
        'Bank statement (6 months) | bank statement',
      ]);
      expect(find.byKey(const ValueKey('visa-fields')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no folder linked: paste one; and save the list', (
      tester,
    ) async {
      await openAssign(tester, brightness: Brightness.dark);
      await pickClient(tester, 'ivy', 'recIvy0000001');
      expect(find.byKey(const ValueKey('visa-folder-none')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('visa-folder-paste')));
      await tester.pumpAndSettle();
      // A folder outside the clients folder is refused.
      await tester.enterText(
        find.byKey(const ValueKey('visa-folder-link')),
        'https://drive.google.com/drive/folders/elsewhere0001',
      );
      await tester.tap(find.byKey(const ValueKey('visa-folder-use')));
      await tester.pumpAndSettle();
      expect(
        find.text('That folder isn’t inside the clients folder in Drive.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('visa-folder-link')),
        'https://drive.google.com/drive/folders/folderIvy00001?usp=sharing',
      );
      await tester.tap(find.byKey(const ValueKey('visa-folder-use')));
      await tester.pumpAndSettle();
      expect(find.text('Clients › UK › Ivy Bungei'), findsOneWidget);

      // Ivy's department names no country: pick it.
      await tester.tap(find.byKey(const ValueKey('visa-country-canada')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('checklist-add')),
        'Passport',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      if (capture) await shot('visa-assign-paste-dark');
      await tester.tap(find.byKey(const ValueKey('visa-list-save')));
      await tester.pumpAndSettle();
      final p = calls.lastWhere((c) => c.$1 == 'visa_list_save').$2!['p'];
      expect(p, {
        'country': 'canada',
        'type': 'Student visa',
        'items': [
          {
            'text': 'Passport',
            'match': ['passport'],
          },
        ],
      });
      expect(find.text('Saved as the Canada list.'), findsOneWidget);

      // The UK picked by mistake and changed: its list, untouched, gives
      // way to Canada's, and back again.
      for (final (country, cas) in const [
        ('uk', findsOneWidget),
        ('canada', findsNothing),
        ('uk', findsOneWidget),
      ]) {
        await tester.tap(find.byKey(ValueKey('visa-country-$country')));
        await tester.pumpAndSettle();
        expect(find.text('CAS letter'), cas);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Student tracker unreadable: says so once, Try again reads '
        'it', (tester) async {
      studentReads = 0;
      studentsDown = true;
      await openAssign(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('visa-client-failed')), findsOneWidget);
      // Not asked again on its own.
      expect(studentReads, 1);
      studentsDown = false;
      await tester.tap(find.byKey(const ValueKey('visa-client-retry')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(studentReads, 2);
      expect(find.byKey(const ValueKey('visa-client-field')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no Student tracker access: says why', (tester) async {
      extra = [
        availableAppTabsProvider.overrideWithValue(const [AppTab.dailyReports]),
      ];
      addTearDown(() => extra = []);
      await openAssign(tester);
      expect(
        find.byKey(const ValueKey('visa-client-no-access')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Drive not connected: still assignable, ticked by hand', (
      tester,
    ) async {
      drive.connected = false;
      await openAssign(tester);
      await pickPerson(tester);
      await pickClient(tester, 'dor', 'recDoreen0001');
      expect(find.byKey(const ValueKey('visa-folder-offline')), findsOneWidget);
      expect(drive.calls.map((c) => c['action']), isNot(contains('student')));
      await tester.enterText(
        find.byKey(const ValueKey('checklist-add')),
        'Passport',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      final r =
          (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']
              as Map);
      expect((r['visa'] as Map).containsKey('folder_id'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('back to Task: an ordinary task, without the visa', (
      tester,
    ) async {
      await openAssign(tester);
      await pickPerson(tester);
      await pickClient(tester, 'dor', 'recDoreen0001');
      await tester.tap(find.byKey(const ValueKey('assign-kind-task')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('visa-fields')), findsNothing);
      // The title the Visa tab filled in went with it.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('report-description')))
            .controller!
            .text,
        '',
      );
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        'Call the embassy',
      );
      await tester.tap(find.byKey(const ValueKey('report-save')));
      await tester.pumpAndSettle();
      final r =
          (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']
              as Map);
      expect(r.containsKey('visa'), isFalse);
      expect(r['description'], 'Call the embassy');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Visa tab on a 3000×2000 screen at 200%', (tester) async {
      await openAssign(tester, size: const Size(3000, 2000), ratio: 2);
      await pickPerson(tester);
      await pickClient(tester, 'dor', 'recDoreen0001');
      await tester.pumpAndSettle();
      if (capture) await shot('hi-res-visa-assign');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Visa tab at Samsung tablet portrait, dark, bigger text', (
      tester,
    ) async {
      await openAssign(
        tester,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      await pickClient(tester, 'dor', 'recDoreen0001');
      await tester.pumpAndSettle();
      if (capture) await shot('tablet-portrait-dark-visa-assign');
      expect(tester.takeException(), isNull);
    });
  });

  group('a visa task’s panel', () {
    late _Drive drive;
    setUp(() => drive = _Drive());

    ActivityReport task({String? error, bool done = false}) =>
        ActivityReport.fromJson({
          'id': 40,
          'user_id': 7,
          'assigned_by': 1,
          'description': 'Visa review: Doreen Kiptoo (UK)',
          'countries': ['uk'],
          'checklist': [
            {
              'id': 'p',
              'text': 'Passport',
              'done': true,
              'auto': true,
              'match': ['passport'],
            },
            {
              'id': 'c',
              'text': 'CAS letter',
              'done': false,
              'match': ['cas'],
            },
            {'id': 't', 'text': 'Confirm travel history', 'done': done},
          ],
          'visa': {
            'type': 'Student visa',
            'rec': 'recDoreen0001',
            'client': 'Doreen Kiptoo',
            'folder_id': 'folderDoreen01',
            'folder_name': 'DOREEN KIPTOO',
            'folder_path': 'Clients › UK › DOREEN KIPTOO',
            'checked_at': DateTime.now().toUtc().toIso8601String(),
            'check_error': ?error,
          },
        });

    Future<ActivityReport?> pump(
      WidgetTester tester,
      ActivityReport t, {
      bool canChange = false,
      Brightness brightness = Brightness.light,
      Size size = const Size(700, 900),
    }) async {
      ActivityReport? checked;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            driveProvider.overrideWithValue(DriveService(drive.call)),
          ],
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    VisaPanel(
                      task: t,
                      canChange: canChange,
                      onChecked: (s) => checked = s,
                      onFolder: (_) async {},
                    ),
                    const SizedBox(height: 20),
                    ChecklistEditor(
                      items: t.checklist,
                      documents: true,
                      title: 'Documents to check',
                      canTick: true,
                      canAdd: false,
                      canChange: canChange,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return checked;
    }

    testWidgets('shows the folder and what Drive found; Check now', (
      tester,
    ) async {
      final t = task();
      await pump(tester, t);
      expect(find.text('Doreen Kiptoo'), findsOneWidget);
      expect(find.text('Clients › UK › DOREEN KIPTOO'), findsOneWidget);
      expect(find.textContaining('Drive checked at'), findsOneWidget);
      expect(find.byKey(const ValueKey('checklist-found-p')), findsOneWidget);
      expect(find.byKey(const ValueKey('checklist-found-c')), findsNothing);
      expect(find.text('Ticked by hand'), findsOneWidget);
      // Only whoever gave it changes the folder.
      expect(find.byKey(const ValueKey('visa-panel-change')), findsNothing);
      if (capture) await shot('visa-panel');

      drive.checked = {
        ...t.toJson(),
        'checklist': [
          for (final i in t.checklist)
            i.id == 'c'
                ? i.copyWith(done: true, auto: true).toJson()
                : i.toJson(),
        ],
      };
      await tester.tap(find.byKey(const ValueKey('visa-panel-check')));
      await tester.pumpAndSettle();
      expect(drive.calls.last, {'action': 'visa_check', 'report': 40});
      expect(find.text('Checked just now: 1 more ticked.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a folder that has gone says so; whoever gave it can '
        'choose again', (tester) async {
      await pump(
        tester,
        task(error: 'folder_missing'),
        canChange: true,
        brightness: Brightness.dark,
      );
      expect(find.byKey(const ValueKey('visa-panel-missing')), findsOneWidget);
      expect(find.byKey(const ValueKey('visa-panel-change')), findsOneWidget);
      // Whoever gave it changes a document's words.
      await tester.tap(find.byKey(const ValueKey('checklist-words-c')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('match-words-field')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      if (capture) await shot('visa-panel-missing-dark');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a folder of a client not everyone may see says why', (
      tester,
    ) async {
      await pump(tester, task(error: 'no_access'), canChange: false);
      expect(
        find.byKey(const ValueKey('visa-panel-not-theirs')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('visa-panel-missing')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('panel at Samsung tablet portrait, dark, bigger text', (
      tester,
    ) async {
      await pump(
        tester,
        task(),
        brightness: Brightness.dark,
        size: const Size(720, 1152),
      );
      if (capture) await shot('tablet-portrait-dark-visa-panel');
      expect(tester.takeException(), isNull);
    });
  });
}
