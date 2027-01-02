import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// The whole notes, as students_notes sends them.
const _notes = {
  'r1':
      'Tori-01/12/2026-started IELTS classes.\n'
      'Tori-20/11/2026-paid the agency fee.',
  'r2': 'Visa granted.',
  'r3': 'Jem’s private note.',
};

/// What students_read sends [me] (short rows: n name, s status, d
/// department, c contact, u their account, v visa stage, f everything, x
/// the other columns with notes cut to the latest entry). Mirrors the
/// online database: everything only for the contact's own students unless
/// [seesAll]; finished ones only [withFinished].
Map<String, Object?> _read({
  required int me,
  bool seesAll = false,
  bool manages = false,
  bool withFinished = false,
}) {
  Map<String, Object?>? student(
    String id,
    String name,
    String contact,
    int? contactId, {
    String status = 'Ongoing',
    String department = 'Visa',
    bool visa = false,
    Map<String, Object?> more = const {},
  }) {
    final done = contact.startsWith('NO FURTHER TRACKING');
    if (done && !withFinished) return null;
    final full = seesAll || contactId == me;
    return {
      'id': id,
      'n': name,
      's': status,
      'd': department,
      'c': contact,
      'u': ?contactId,
      if (visa) 'v': 1,
      if (full) 'f': 1,
      if (full && more.isNotEmpty) 'x': more,
    };
  }

  return {
    'version': 'v-$me-$withFinished',
    'columns': [
      {'name': 'Student Name', 'type': 'singleLineText'},
      {'name': 'Notes', 'type': 'multilineText'},
      {'name': 'POC', 'type': 'singleSelect'},
      {'name': 'Assigned department', 'type': 'singleSelect'},
      {
        'name': 'Status',
        'type': 'singleSelect',
        'choices': [
          {'name': 'Ongoing', 'color': 'cyanBright'},
          {'name': 'On hold', 'color': 'greenBright'},
        ],
      },
      {'name': 'Whatsapp', 'type': 'checkbox'},
      {'name': 'Portal', 'type': 'checkbox'},
      {'name': 'Application date', 'type': 'date'},
      {'name': 'Visa lodge date', 'type': 'date'},
      {'name': 'COE Deferral', 'type': 'singleSelect'},
    ],
    'shared': <String>[],
    'me': me,
    'sees_all': seesAll,
    'manages': manages,
    'with_finished': withFinished,
    'finished': 1,
    'finished_mine': 0,
    'last_ok_at': '2026-12-06T10:00:00Z',
    'calls_this_month': manages ? 145 : null,
    'students': [
      ?student(
        'r1',
        'Doreen Kiptoo',
        'Tori',
        15,
        more: {
          'Notes': 'Tori-01/12/2026-started IELTS classes.',
          'Whatsapp': true,
          'Application date': '2026-08-18',
          'Visa lodge date': '2026-11-03',
          'COE Deferral': 'completed',
        },
      ),
      ?student(
        'r2',
        'Ivy Bungei',
        'Tori',
        15,
        visa: true,
        status: 'Visa granted',
        more: {'Notes': 'Visa granted.'},
      ),
      ?student(
        'r3',
        'Brian Otieno',
        'Jem',
        11,
        status: 'On hold',
        department: 'Refund',
        more: {'Notes': 'Jem’s private note.'},
      ),
      ?student(
        'r4',
        'Amina Hassan',
        'NO FURTHER TRACKING NEEDED',
        null,
        status: 'Withdrawn',
      ),
      ?student('r5', 'New Student', 'Unassigned', null, department: 'IELTS'),
    ],
  };
}

void main() {
  late List<(String, Map<String, Object?>?)> calls;
  late Map<String, Object?> Function(bool withFinished) reader;
  late AppDatabase db;

  setUp(() {
    calls = [];
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  Future<Object?> server(String name, [Map<String, Object?>? params]) async {
    // (Asked beside the students; not what these tests are about.)
    if (name != 'client_questions') calls.add((name, params));
    switch (name) {
      case 'students_read':
        final r = reader(params?['p_finished'] == true);
        if (params?['p_version'] == r['version']) {
          return {...r, 'students': null, 'columns': null, 'unchanged': true};
        }
        return r;
      case 'students_notes':
        final id = '${params?['p_id']}';
        return _notes.containsKey(id) ? {'Notes': _notes[id]} : {};
      case 'students_access':
        return {
          'calls_this_month': 145,
          'people': [
            {
              'id': 7,
              'name': 'Jensen',
              'role': 'director',
              'access': 'manager',
              'sees_all': false,
            },
            {
              'id': 10,
              'name': 'Kira',
              'role': 'team',
              'access': 'employee',
              'sees_all': false,
            },
            {
              'id': 15,
              'name': 'Tori',
              'role': 'team',
              'access': 'employee',
              'sees_all': false,
            },
          ],
          'contacts': [
            {'name': 'Tori', 'students': 2, 'user_id': 15, 'by_hand': false},
            {'name': 'Jem', 'students': 1, 'user_id': 11, 'by_hand': false},
            {
              'name': 'Director',
              'students': 1,
              'user_id': null,
              'by_hand': false,
            },
            {
              'name': 'NO FURTHER TRACKING NEEDED',
              'students': 1,
              'user_id': null,
              'by_hand': false,
            },
          ],
        };
      case 'students_sync_now':
        return {'read': 2, 'calls': 1, 'full': false};
    }
    return null;
  }

  final container = ValueNotifier<ProviderContainer?>(null);

  Future<void> pump(WidgetTester tester, {bool show = true}) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container.value!,
        child: MaterialApp(
          home: Scaffold(
            body: show ? const StudentsScreen() : const Text('elsewhere'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void newContainer() {
    container.value = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        studentsProvider.overrideWithValue(StudentsService(server)),
      ],
    );
    addTearDown(container.value!.dispose);
  }

  testWidgets('staff see their own students in full, and the rest as a '
      'list', (tester) async {
    reader = (f) => _read(me: 15, withFinished: f);
    newContainer();
    await pump(tester);

    // Opens on My students: Tori's two, including the visa-stage one.
    expect(find.text('My students'), findsWidgets);
    expect(find.byKey(const ValueKey('student-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r2')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r3')), findsNothing);
    expect(find.byKey(const ValueKey('students-manage')), findsNothing);
    expect(find.text('Visa stage'), findsOneWidget);
    // The furthest step reached and the newest note show in the list.
    expect(find.textContaining('Visa lodge date 3 Nov'), findsOneWidget);
    expect(find.text('Tori-01/12/2026-started IELTS classes.'), findsOneWidget);
    // The four counts: one in progress, one with a visa.
    final inProgress = find.byKey(const ValueKey('students-stage-active'));
    expect(
      find.descendant(of: inProgress, matching: find.text('1')),
      findsOneWidget,
    );

    // One of hers: everything, and the whole notes once opened.
    await tester.tap(find.byKey(const ValueKey('student-r1')));
    await tester.pumpAndSettle();
    // (Its links to applications are read too.)
    expect(calls.lastWhere((c) => c.$1 == 'students_notes').$2, {'p_id': 'r1'});
    expect(find.textContaining('paid the agency fee'), findsOneWidget);
    expect(find.byKey(const ValueKey('check-Whatsapp')), findsOneWidget);
    expect(find.text('1 of 2 done'), findsOneWidget);
    expect(find.text('2 of 2 steps'), findsOneWidget);
    expect(find.text('COE Deferral'), findsOneWidget);
    expect(find.byKey(const ValueKey('student-limited')), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // All students: everyone not finished; someone else's is the basics.
    await tester.tap(find.text('All students'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r4')), findsNothing);
    expect(find.text('No contact person'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('student-r3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-limited')), findsOneWidget);
    expect(find.text('Jem’s private note.'), findsNothing);
    // Their notes aren't asked for.
    expect(calls.where((c) => c.$1 == 'students_notes').length, 1);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // A count lists only those; tapping it again shows everyone.
    final hold = find.byKey(const ValueKey('students-stage-hold'));
    await tester.tap(hold);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r1')), findsNothing);
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    await tester.tap(hold);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r1')), findsOneWidget);

    // Finished ones are read when asked for, and shown on their own.
    await tester.tap(find.byKey(const ValueKey('students-finished')));
    await tester.pumpAndSettle();
    expect(calls.last.$2?['p_finished'], isTrue);
    expect(find.byKey(const ValueKey('student-r4')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('students-finished')));
    await tester.pumpAndSettle();

    // Search by name.
    await tester.enterText(
      find.byKey(const ValueKey('students-search')),
      'brian',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('students-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r1')), findsOneWidget);

    // Sorted by name, one flat list with each status shown.
    await tester.tap(find.byKey(const ValueKey('students-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Student name (A–Z)').last);
    await tester.pumpAndSettle();
    final names = [
      for (final id in ['r3', 'r1', 'r2', 'r5'])
        tester.getTopLeft(find.byKey(ValueKey('student-$id'))).dy,
    ];
    expect(names, orderedEquals([...names]..sort()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('coming back opens at once and only asks what changed', (
    tester,
  ) async {
    reader = (f) => _read(me: 15, withFinished: f);
    newContainer();
    await pump(tester);
    expect(calls.single.$2?['p_version'], isNull);

    await pump(tester, show: false);
    await pump(tester);
    // The students show from memory; the database said "unchanged".
    expect(calls.length, 2);
    expect(calls.last.$2?['p_version'], 'v-15-false');
    expect(find.byKey(const ValueKey('student-r1')), findsOneWidget);
    expect(find.textContaining('Synced from Airtable'), findsOneWidget);
  });

  testWidgets('managers choose who sees what and can read Airtable now', (
    tester,
  ) async {
    reader = (f) => _read(me: 7, seesAll: true, manages: true, withFinished: f);
    newContainer();
    await pump(tester);
    // Nobody is theirs: opens on All students.
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('students-manage')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('145 of 100,000 Airtable calls'),
      findsOneWidget,
    );
    // Managers always see everything: their chip can't be changed.
    expect(
      tester
          .widget<FilterChip>(find.byKey(const ValueKey('sees-all-7')))
          .onSelected,
      isNull,
    );
    // Finished and unassigned aren't contact names to match.
    expect(
      find.byKey(const ValueKey('contact-NO FURTHER TRACKING NEEDED')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('share-Notes')));
    await tester.tap(find.byKey(const ValueKey('sees-all-10')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('contact-Director')));
    await tester.tap(find.byKey(const ValueKey('contact-Director')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jensen').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('students-sync')));
    await tester.tap(find.byKey(const ValueKey('students-sync')));
    await tester.pumpAndSettle();
    expect(find.text('2 students updated from Airtable.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('students-manage-save')));
    await tester.pumpAndSettle();

    final save = calls.lastWhere((c) => c.$1 == 'students_settings_save').$2!;
    expect(save['p_shared'], ['Notes']);
    expect(save['p_people'], [
      {'id': 10, 'sees_all': true},
    ]);
    expect(save['p_contacts'], [
      {'name': 'Director', 'user_id': 7},
    ]);
    expect(find.text('Students access saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a link to a finished student opens them', (tester) async {
    reader = (f) => _read(me: 15, withFinished: f);
    newContainer();
    await pump(tester);
    final focus = container.value!.read(studentsFocusProvider.notifier);
    focus.request(const StudentsFocus(studentId: 'r4'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-details')), findsOneWidget);
    expect(find.text('Amina Hassan'), findsWidgets);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Someone who isn't there at all: said, rather than nothing.
    focus.request(const StudentsFocus(studentId: 'gone'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-details')), findsNothing);
    expect(find.textContaining('isn’t in the list'), findsOneWidget);
  });

  testWidgets('no access says so, with a way to try again', (tester) async {
    container.value = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        studentsProvider.overrideWithValue(
          StudentsService((name, [params]) async => throw Exception('x')),
        ),
      ],
    );
    addTearDown(container.value!.dispose);
    await pump(tester);
    expect(find.byKey(const ValueKey('students-retry')), findsOneWidget);
  });

  test('status groups', () {
    expect(StudentStage.of('Ongoing'), StudentStage.active);
    expect(StudentStage.of('Resume-Jan'), StudentStage.active);
    expect(StudentStage.of('On hold'), StudentStage.hold);
    expect(StudentStage.of('Unreachable'), StudentStage.hold);
    expect(StudentStage.of('UK visa granted'), StudentStage.granted);
    expect(StudentStage.of('Enrolled in KI'), StudentStage.granted);
    expect(StudentStage.of('Fee & OSHC Refund'), StudentStage.closed);
    expect(StudentStage.of('Visa denied'), StudentStage.closed);
    expect(StudentStage.of('Withdrawing'), StudentStage.closed);
    final s = Student.fromJson({
      'id': 'r',
      'n': 'A',
      'x': {'Notes': '25/11/2026 Yuri - followed up'},
    });
    expect(s.noteDate, DateTime(2026, 11, 25));
  });
}
