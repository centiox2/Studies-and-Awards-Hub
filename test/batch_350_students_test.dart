import 'dart:async';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/applications/application_parts.dart';
import 'package:client_tracker/screens/applications/conversion_panel.dart';
import 'package:client_tracker/screens/students/steps_chart.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/students_checks.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'test_helpers.dart';

/// 3.5.0 Student tracker: changes written back to Airtable, the dates in
/// the notes, saved views, choosing several students, the steps chart by
/// quarter and contact, more data checks, links to applications and the
/// conversion card.

final _today = DateUtils.dateOnly(DateTime.now());
String _day(int daysAgo) =>
    DateFormat('dd/MM/yyyy').format(_today.subtract(Duration(days: daysAgo)));
String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

Map<String, Object?> _one(
  String id,
  String name, {
  String contact = 'Admin',
  int? contactId = 1,
  String status = 'Ongoing',
  String? note,
  String? noteDay,
  bool full = true,
  Map<String, Object?> more = const {},
}) => {
  'id': id,
  'n': name,
  's': status,
  'd': 'Visa',
  'c': contact,
  'u': ?contactId,
  if (full) 'f': 1,
  'nd': ?noteDay,
  if (full) 'x': {'Notes': ?note, ...more},
};

const _columns = [
  {'name': 'Student Name', 'type': 'singleLineText'},
  {'name': 'Notes', 'type': 'multilineText'},
  {
    'name': 'POC',
    'type': 'singleSelect',
    'choices': [
      {'name': 'Admin', 'color': 'blueLight2'},
      {'name': 'Jem', 'color': 'greenLight2'},
      {'name': 'Visa (Tori)', 'color': 'purpleLight2'},
    ],
  },
  {'name': 'Assigned department', 'type': 'singleSelect'},
  {
    'name': 'Status',
    'type': 'singleSelect',
    'choices': [
      {'name': 'Ongoing', 'color': 'blueLight2'},
      {'name': 'Awaiting COE', 'color': 'yellowLight2'},
      {'name': 'Visa granted', 'color': 'greenLight2'},
    ],
  },
  {'name': 'Application date', 'type': 'date'},
  {'name': 'Offer letter received', 'type': 'date'},
  {'name': 'COE date', 'type': 'date'},
  {'name': 'Visa lodge date', 'type': 'date'},
];

Map<String, Object?> _read({
  bool manages = false,
  List<Map<String, Object?>>? students,
}) => {
  'version': 'v1',
  'columns': _columns,
  'shared': <String>[],
  'me': 1,
  'sees_all': manages,
  'manages': manages,
  'airtable': 'appBASE123/tblTABLE456/viwVIEW789',
  'students':
      students ??
      [
        _one(
          'recAAA111',
          'Doreen Kiptoo',
          note: '${_day(3)} Admin - documents sent.',
          more: {
            'Application date': _iso(_today.subtract(const Duration(days: 40))),
          },
        ),
        _one('recBBB222', 'Ivy Bungei', note: '${_day(45)} Admin - waiting.'),
        _one(
          'recCCC333',
          'Kevin Mutai',
          contact: 'Jem',
          contactId: 11,
          note: '${_day(2)} Jem - called.',
        ),
      ],
};

/// What the fake online database was asked.
class _Calls {
  final list = <(String, Map<String, Object?>)>[];
  Object? error;
  Map<String, Object?> read = _read();

  /// A slow connection: a change is answered once this is done.
  Completer<void>? slow;

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    list.add((name, params ?? const {}));
    if (name == 'students_read') return read;
    if (name == 'students_update') await slow?.future;
    if (error != null && name != 'student_links') throw error!;
    if (name == 'students_update') {
      return {'id': params?['p_id'], 'notes': 'note now'};
    }
    if (name == 'students_reassign') {
      return {'changed': (params?['p_ids'] as List).length};
    }
    if (name == 'student_links') return <String, Object?>{};
    return <String, Object?>{};
  }

  Map<String, Object?>? last(String name) =>
      list.where((c) => c.$1 == name).lastOrNull?.$2;
}

void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<ProviderContainer> pump(
    WidgetTester tester,
    _Calls calls, {
    Size size = const Size(1400, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        studentsProvider.overrideWithValue(StudentsService(calls.call)),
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
    return container;
  }

  Future<void> open(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(ValueKey('student-$id')));
    await tester.pumpAndSettle();
  }

  group('dates in the notes', () {
    test('a dated line under an undated first line still counts', () {
      final s = Student.fromJson(
        _one(
          'recX',
          'Ann',
          note: 'Waiting for the bank letter',
          noteDay: _iso(_today.subtract(const Duration(days: 5))),
        ),
      );
      expect(s.latestNoteUndated, isTrue);
      expect(s.noteDate, _today.subtract(const Duration(days: 5)));
      expect(needsFollowUp(s, _today), isFalse);
      // Only the first line read, and it has no date: needs a call.
      final t = Student.fromJson(_one('recY', 'Ben', note: 'Waiting'));
      expect(needsFollowUp(t, _today), isTrue);
    });

    test('the newer of the first line and the rest', () {
      final s = Student.fromJson(
        _one(
          'recX',
          'Ann',
          note: '${_day(1)} Admin - called',
          noteDay: _iso(_today.subtract(const Duration(days: 20))),
        ),
      );
      expect(s.noteDate, _today.subtract(const Duration(days: 1)));
      expect(s.noteText, 'Admin - called');
    });
  });

  group('written back to Airtable', () {
    testWidgets('a dated note goes to the top of their notes', (tester) async {
      final calls = _Calls();
      await pump(tester, calls);
      await open(tester, 'recAAA111');
      expect(find.byKey(const ValueKey('student-note-composer')), findsOne);
      // The date it will carry shows before what's typed.
      expect(find.textContaining(_day(0), findRichText: true), findsWidgets);
      await tester.enterText(
        find.byKey(const ValueKey('student-note-field')),
        'Called the parents,   docs on the way',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('student-note-add')));
      await tester.pumpAndSettle();
      expect(calls.last('students_update'), {
        'p_id': 'recAAA111',
        'p_note': 'Called the parents,   docs on the way',
      });
      // Read again, so the page and the window show it.
      expect(calls.list.where((c) => c.$1 == 'students_read').length, 2);
      expect(find.text('Note added'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('student-note-field')))
            .controller!
            .text,
        isEmpty,
      );
    });

    testWidgets('closed before a note is saved: the list still shows it', (
      tester,
    ) async {
      final calls = _Calls()..slow = Completer<void>();
      final container = await pump(tester, calls);
      final field = find.byKey(const ValueKey('student-note-field'));
      Future<void> noteThenClose() async {
        await open(tester, 'recAAA111');
        await tester.enterText(field, 'Called the parents');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('student-note-add')));
        await tester.pump();
        Navigator.of(tester.element(field)).pop();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(field, findsNothing);
      }

      await noteThenClose();
      calls.read = _read(
        students: [_one('recAAA111', 'Doreen Kiptoo', status: 'Awaiting COE')],
      );
      calls.slow!.complete();
      await tester.pumpAndSettle();
      expect(
        container.read(studentsCacheProvider)!.students.single.status,
        'Awaiting COE',
      );

      // And when it isn't saved, that's said.
      calls
        ..slow = Completer<void>()
        ..error = CloudException('note_too_long');
      await noteThenClose();
      calls.slow!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Doreen Kiptoo: not saved.'), findsOneWidget);
    });

    testWidgets('the status, from the options Airtable has', (tester) async {
      final calls = _Calls();
      await pump(tester, calls);
      await open(tester, 'recAAA111');
      await tester.tap(find.byKey(const ValueKey('student-status-edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('choice-dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('choice-search')),
        'coe',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('choice-Ongoing')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('choice-Awaiting COE')));
      await tester.pumpAndSettle();
      expect(calls.last('students_update'), {
        'p_id': 'recAAA111',
        'p_status': 'Awaiting COE',
      });
    });

    testWidgets('only managers change the contact person', (tester) async {
      final calls = _Calls();
      await pump(tester, calls);
      await open(tester, 'recAAA111');
      // Not a manager: the contact is shown, not a button.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('student-contact-edit')),
          matching: find.byIcon(Icons.edit_outlined),
        ),
        findsNothing,
      );
    });

    testWidgets('a step\'s date, set and cleared, on the timeline', (
      tester,
    ) async {
      final calls = _Calls();
      await pump(tester, calls);
      await open(tester, 'recAAA111');
      expect(find.byKey(const ValueKey('student-timeline')), findsOneWidget);
      // The step after the last one reached is next.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('student-step-Offer letter received')),
          matching: find.text('Next'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('student-step-edit-Offer letter received')),
      );
      await tester.pumpAndSettle();
      // Today, as the date picker starts.
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(calls.last('students_update'), {
        'p_id': 'recAAA111',
        'p_steps': {'Offer letter received': _iso(_today)},
      });
      // One with a date: cleared.
      await tester.tap(
        find.byKey(const ValueKey('student-step-edit-Application date')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('step-clear')));
      await tester.pumpAndSettle();
      expect(calls.last('students_update'), {
        'p_id': 'recAAA111',
        'p_steps': {'Application date': null},
      });
    });

    testWidgets('a token that can\'t write: what to do, plainly', (
      tester,
    ) async {
      final calls = _Calls()..error = CloudException('airtable_write_denied');
      await pump(tester, calls);
      await open(tester, 'recAAA111');
      await tester.enterText(
        find.byKey(const ValueKey('student-note-field')),
        'Called',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('student-note-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-save-error')), findsOneWidget);
      expect(find.textContaining('data.records:write'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      // What was typed is kept, to try again.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('student-note-field')))
            .controller!
            .text,
        'Called',
      );
    });
  });

  group('saved views', () {
    testWidgets('filters saved under a name, back with a tap, kept', (
      tester,
    ) async {
      final calls = _Calls();
      await pump(tester, calls);
      await tester.tap(find.byKey(const ValueKey('students-stage-active')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('students-search')),
        'ivy',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('students-view-save')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('students-view-name')),
        'Ivy only',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('students-view-name-save')));
      await tester.pumpAndSettle();
      expect(find.text('Ivy only'), findsOneWidget);
      // On now: no Save view.
      expect(find.byKey(const ValueKey('students-view-save')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('students-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recAAA111')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('students-view-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recAAA111')), findsNothing);
      expect(find.byKey(const ValueKey('student-recBBB222')), findsOneWidget);
      // Kept on this device.
      expect(UiPrefs(db).get('students.views'), contains('"name":"Ivy only"'));
    });
  });

  group('several students at once', () {
    testWidgets('managers choose some and give them a new contact person', (
      tester,
    ) async {
      final calls = _Calls()..read = _read(manages: true);
      await pump(tester, calls);
      await tester.tap(find.byKey(const ValueKey('students-select-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-bulk')), findsOneWidget);
      // Tapping a row chooses it instead of opening it.
      await tester.tap(find.byKey(const ValueKey('student-recAAA111')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-recBBB222')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-details')), findsNothing);
      expect(find.text('2 chosen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bulk-contact')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('choice-Jem')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('students-reassign-confirm')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('students-reassign-go')));
      await tester.pumpAndSettle();
      final sent = calls.last('students_reassign')!;
      expect(sent['p_contact'], 'Jem');
      expect((sent['p_ids'] as List).toSet(), {'recAAA111', 'recBBB222'});
      expect(find.byKey(const ValueKey('students-bulk')), findsNothing);
    });

    testWidgets('those who don\'t manage choose too, but don\'t give '
        'students to others', (tester) async {
      await pump(tester, _Calls());
      // (3.25: choosing also copies, stars and changes their own
      // students' status.)
      await tester.tap(find.byKey(const ValueKey('students-select-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-bulk')), findsOneWidget);
      expect(find.byKey(const ValueKey('bulk-contact')), findsNothing);
      expect(find.byKey(const ValueKey('bulk-copy')), findsOneWidget);
    });
  });

  group('steps chart', () {
    test('quarters: the last four, this one last', () {
      final b = stepsBuckets(StepsPeriod.quarter, DateTime(2026, 2, 10));
      expect(
        [for (final x in b) x.label],
        ['Q2 ’25', 'Q3 ’25', 'Q4 ’25', 'Q1 ’26'],
      );
      expect(b.last.from, DateTime(2026));
      expect(b.last.to, DateTime(2026, 4));
    });

    test('by step or by who looks after them', () {
      final data = StudentsData.fromJson(_read());
      final buckets = stepsBuckets(StepsPeriod.month, _today);
      final bySteps = stepsCounts(
        data.students,
        data.columns,
        buckets,
        StepsSplit.step,
      );
      final byWho = stepsCounts(
        data.students,
        data.columns,
        buckets,
        StepsSplit.contact,
      );
      int sum(List<Map<String, int>> m) =>
          m.fold(0, (n, x) => n + x.values.fold(0, (a, b) => a + b));
      expect(sum(bySteps), 1);
      expect(sum(byWho), 1);
      expect(byWho.any((m) => m['Admin'] == 1), isTrue);
    });
  });

  group('data check', () {
    test('steps out of order, a missing lodge date, an undated note', () {
      final data = StudentsData.fromJson(
        _read(
          students: [
            _one(
              'rec1',
              'Out Of Order',
              note: '${_day(1)} Admin - ok',
              more: {
                'Offer letter received': '2026-05-01',
                'COE date': '2026-04-01',
              },
            ),
            _one(
              'rec2',
              'Granted Nolodge',
              status: 'Visa granted',
              note: '${_day(1)} Admin - ok',
            ),
            _one('rec3', 'No Date Note', note: 'called them'),
          ],
        ),
      );
      final issues = studentDataIssues(
        data.students,
        trackerColumns: data.columns,
      );
      String names(StudentIssueKind k) => issues
          .where((i) => i.kind == k)
          .expand((i) => i.students)
          .map((s) => s.name)
          .join(',');
      expect(names(StudentIssueKind.stepOrder), 'Out Of Order');
      expect(names(StudentIssueKind.missingStep), 'Granted Nolodge');
      expect(names(StudentIssueKind.undatedNote), 'No Date Note');
    });
  });

  group('applications and students', () {
    Application app(
      String key,
      String student, {
      DateTime? applied,
      DateTime? offer,
      String status = 'Applied',
    }) => Application(
      id: 1,
      key: key,
      student: student,
      appDate: applied,
      offerDate: offer,
      status: status,
    );

    test('linked by hand first, "not this one", else by name', () {
      final data = StudentsData.fromJson(_read());
      final a = app('A1', 'Kiptoo Doreen');
      final b = app('B1', 'Doreen K. Kiptoo');
      expect(
        studentsForApplication(a, data.students, null).single.id,
        'recAAA111',
      );
      // Names differ: linked by hand.
      expect(studentsForApplication(b, data.students, null), isEmpty);
      expect(
        studentsForApplication(b, data.students, {'B1': 'recAAA111'}).single.id,
        'recAAA111',
      );
      // The same name, but not them.
      expect(studentsForApplication(a, data.students, {'A1': null}), isEmpty);
      final doreen = data.students.first;
      expect(
        [
          for (final x in applicationsForStudent(
            doreen,
            [a, b],
            {'A1': null, 'B1': 'recAAA111'},
          ))
            x.key,
        ],
        ['B1'],
      );
    });

    test('conversion: offers, COEs and visas of those applied in the time', () {
      final data = StudentsData.fromJson(
        _read(
          students: [
            _one('recG', 'Grace Wanjiku', status: 'Visa granted'),
            _one('recH', 'Henry Kamau'),
          ],
        ),
      );
      final from = DateTime(2026, 1), to = DateTime(2026, 7);
      final c = conversionOf(
        [
          app(
            '1',
            'Grace Wanjiku',
            applied: DateTime(2026, 2, 1),
            offer: DateTime(2026, 2, 11),
            status: 'COE issued/done',
          ),
          app(
            '2',
            'Henry Kamau',
            applied: DateTime(2026, 3, 1),
            offer: DateTime(2026, 3, 21),
          ),
          app('3', 'Ida Achieng', applied: DateTime(2026, 4, 1)),
          app(
            '4',
            'Old One',
            applied: DateTime(2025, 12, 1),
            offer: DateTime(2025, 12, 5),
          ),
        ],
        from: from,
        to: to,
        students: data.students,
      );
      expect(c.applied, 3);
      expect(c.offers, 2);
      expect(c.coes, 1);
      expect(c.visas, 1);
      expect(c.medianOfferDays, 20);
      expect(Conversion.rate(c.offers, c.applied), closeTo(.667, .001));

      // One granted student with three applications, one with a COE: one
      // visa, never more than the COEs.
      final three = conversionOf(
        [
          app(
            'a',
            'Grace Wanjiku',
            applied: DateTime(2026, 2, 1),
            status: 'COE issued/done',
          ),
          app('b', 'Grace Wanjiku', applied: DateTime(2026, 2, 2)),
          app('c', 'Grace Wanjiku', applied: DateTime(2026, 2, 3)),
        ],
        from: from,
        to: to,
        students: data.students,
      );
      expect(three.coes, 1);
      expect(three.visas, 1);
    });

    test('a big office: the names are looked up, not compared one by one', () {
      // Three words each, all different, half of them granted.
      String name(int i) => [
        for (final n in [i % 26, i ~/ 26 % 26, i ~/ 676])
          'na${String.fromCharCode(97 + n)}me',
      ].join(' ');
      final data = StudentsData.fromJson(
        _read(
          students: [
            for (var i = 0; i < 1500; i++)
              _one(
                'rec$i',
                name(i),
                status: i.isEven ? 'Visa granted' : 'Ongoing',
              ),
          ],
        ),
      );
      final apps = [
        for (var i = 0; i < 2000; i++)
          app(
            '$i',
            // The words the other way round: still the same person.
            name(i).split(' ').reversed.join('  ').toUpperCase(),
            applied: DateTime(2026, 2, 1),
            status: 'COE issued/done',
          ),
      ];
      final clock = Stopwatch()..start();
      final c = conversionOf(
        apps,
        from: DateTime(2026),
        to: DateTime(2026, 7),
        students: data.students,
      );
      // (Compared one by one: three million pairs of names, many seconds.)
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      expect(c.coes, 2000);
      final names = {
        for (final s in data.students)
          if (s.stage == StudentStage.granted)
            (s.name.toLowerCase().split(' ')..sort()).join(' '),
      };
      expect(
        c.visas,
        apps
            .where(
              (a) => names.contains(
                (a.student.toLowerCase().split(RegExp(' +'))..sort()).join(' '),
              ),
            )
            .length,
      );
      expect(c.visas, greaterThan(700));
    });
  });

  group('follow-up reminders', () {
    test('read from the list of notifications', () {
      final n = ReportNotification.fromJson({
        'id': 4,
        'kind': 'follow_up',
        'created_at': '2026-12-08T05:30:00Z',
        'body': 'Ann Njeri has had no dated note for over 30 days.',
        'task': 'Ann Njeri has had no dated note for over 30 days.',
        'student_id': 'recANN',
      });
      expect(n.kind, NotificationKind.followUp);
      expect(n.title, 'Students to follow up');
      expect(n.studentId, 'recANN');
      expect(n.asRead().studentId, 'recANN');
    });

    testWidgets('opening one shows My students to follow up', (tester) async {
      final calls = _Calls();
      final container = await pump(tester, calls);
      await tester.tap(find.text('All students'));
      await tester.pumpAndSettle();
      container
          .read(studentsFocusProvider.notifier)
          .request(
            const StudentsFocus(followUps: true, studentId: 'recBBB222'),
          );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-quiet-chip')), findsOneWidget);
      expect(find.byKey(const ValueKey('student-recAAA111')), findsNothing);
      // The one it was about opens.
      expect(find.byKey(const ValueKey('student-details')), findsOneWidget);
      expect(find.text('Ivy Bungei'), findsWidgets);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the 3.5.0 student screens.
  Future<void> tapRow(WidgetTester tester, String id) async {
    final row = find.byKey(ValueKey('student-$id'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('students-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  for (final (mode, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('tablet-large-text', const Size(820, 1180), 1.3),
    ('phone', const Size(390, 844), 1.0),
    ('hi-res', const Size(3000, 2000), 1.0),
  ]) {
    testWidgets(
      'pictures at $mode',
      skip: Platform.environment['UI_REVIEW_CAPTURE'] != '1',
      (tester) async {
        Future<void> shot(String name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-students350-$name.png'),
        );
        final calls = _Calls()
          ..read = _read(
            manages: true,
            students: [
              _one(
                'recAAA111',
                'Doreen Kiptoo',
                note:
                    '${_day(3)} Admin - documents sent to the school.\n'
                    '${_day(20)} Admin - offer letter in.',
                more: {
                  'Application date': _iso(
                    _today.subtract(const Duration(days: 60)),
                  ),
                  'Offer letter received': _iso(
                    _today.subtract(const Duration(days: 20)),
                  ),
                },
              ),
              _one(
                'recBBB222',
                'Ivy Bungei',
                note: '${_day(45)} Admin - waiting.',
              ),
              _one(
                'recCCC333',
                'Kevin Mutai',
                contact: 'Jem',
                contactId: 11,
                status: 'Awaiting COE',
                note: '${_day(2)} Jem - called.',
                more: {
                  'Application date': _iso(
                    _today.subtract(const Duration(days: 100)),
                  ),
                },
              ),
              _one(
                'recDDD444',
                'Grace Wanjiku',
                contact: 'Visa (Tori)',
                contactId: 12,
                status: 'Visa granted',
                note: '${_day(9)} Tori - granted.',
                more: {
                  'Application date': _iso(
                    _today.subtract(const Duration(days: 150)),
                  ),
                  'Offer letter received': _iso(
                    _today.subtract(const Duration(days: 120)),
                  ),
                  'COE date': _iso(_today.subtract(const Duration(days: 80))),
                  'Visa lodge date': _iso(
                    _today.subtract(const Duration(days: 40)),
                  ),
                },
              ),
            ],
          );
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester, calls, size: size);
        tester.view.devicePixelRatio = mode == 'hi-res' ? 2 : 1;
        await tester.pumpAndSettle();
        await tester.tap(find.text('All students'));
        await tester.pumpAndSettle();
        // (Narrower than a computer, the search is with the filters,
        // and views aren't saved.)
        final search = find.byKey(const ValueKey('students-search'));
        if (size.width >= 1000) {
          await tester.enterText(search, 'i');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('students-view-save')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('students-view-name')),
            'Names with i',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const ValueKey('students-view-name-save')),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const ValueKey('students-clear')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('students-clear')));
          await tester.pumpAndSettle();
        }
        // Phones keep Select in the More menu.
        final select = find.byKey(const ValueKey('students-select-mode'));
        if (select.evaluate().isEmpty) {
          await tester.tap(find.byKey(const ValueKey('students-more')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Select').last);
        } else {
          await tester.ensureVisible(select);
          await tester.tap(select);
        }
        await tester.pumpAndSettle();
        await tapRow(tester, 'recAAA111');
        await tapRow(tester, 'recBBB222');
        final list = find.byKey(const ValueKey('students-list'));
        final state = tester.state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        );
        state.position.jumpTo(0);
        await tester.pumpAndSettle();
        await shot('list');
        await tester.tap(find.byKey(const ValueKey('bulk-done')));
        await tester.pumpAndSettle();
        await tapRow(tester, 'recAAA111');
        await shot('window');
        Navigator.of(
          tester.element(find.byKey(const ValueKey('student-details'))),
        ).pop();
        await tester.pumpAndSettle();
        state.position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Quick view'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('steps-period')));
        await tester.ensureVisible(find.text('Quarters'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Quarters'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('By contact'));
        await tester.pumpAndSettle();
        await shot('quick');
      },
    );
  }
}
