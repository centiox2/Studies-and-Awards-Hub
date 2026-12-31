import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/screens/students/students_tools.dart';
import 'package:client_tracker/services/students_checks.dart';
import 'package:client_tracker/services/students_export.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'test_helpers.dart';

/// 2.9.5 Student tracker: the 30-day flag, Open in Airtable, Excel, the
/// table, workload and the Airtable data check.

final _today = DateUtils.dateOnly(DateTime.now());
String _noteOn(int daysAgo, String text) =>
    '${DateFormat('dd/MM/yyyy').format(_today.subtract(Duration(days: daysAgo)))} '
    'Admin - $text';

Map<String, Object?> _one(
  String id,
  String name, {
  String contact = 'Admin',
  int? contactId = 1,
  String status = 'Ongoing',
  String department = 'Visa',
  String? note,
  bool full = true,
  Map<String, Object?> more = const {},
}) => {
  'id': id,
  'n': name,
  's': status,
  'd': department,
  'c': contact,
  'u': ?contactId,
  if (full) 'f': 1,
  if (full) 'x': {'Notes': ?note, ...more},
};

Map<String, Object?> _read({
  bool seesAll = false,
  String? airtable = 'appBASE123/tblTABLE456/viwVIEW789',
  List<Map<String, Object?>>? students,
}) => {
  'version': 'v1',
  'columns': [
    {'name': 'Student Name', 'type': 'singleLineText'},
    {'name': 'Notes', 'type': 'multilineText'},
    {'name': 'POC', 'type': 'singleSelect'},
    {'name': 'Assigned department', 'type': 'singleSelect'},
    {'name': 'Status', 'type': 'singleSelect'},
    {'name': 'Whatsapp', 'type': 'checkbox'},
    {'name': 'Application date', 'type': 'date'},
  ],
  'shared': <String>[],
  'me': 1,
  'sees_all': seesAll,
  'manages': false,
  'airtable': ?airtable,
  'students':
      students ??
      [
        _one(
          'recAAA111',
          'Doreen Kiptoo',
          note: _noteOn(3, 'documents sent.'),
          more: {'Whatsapp': true, 'Application date': '2026-08-18'},
        ),
        _one('recBBB222', 'Ivy Bungei', note: _noteOn(45, 'waiting.')),
        _one(
          'recCCC333',
          'Peter Granted',
          status: 'Visa granted',
          note: _noteOn(90, 'granted.'),
        ),
        _one(
          'recDDD444',
          'Brian Otieno',
          contact: 'Jem',
          contactId: 11,
          status: 'On hold',
          full: seesAll,
          note: _noteOn(60, 'on hold.'),
        ),
        _one(
          'recEEE555',
          'Kevin Mutai',
          contact: 'Jem',
          contactId: 11,
          full: seesAll,
          note: _noteOn(2, 'called.'),
        ),
      ],
};

void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Map<String, Object?> read, {
    List<Uri>? opened,
    bool admin = true,
    Size size = const Size(1400, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(
          admin ? SignedInSession.new : DirectorSession.new,
        ),
        studentsProvider.overrideWithValue(
          StudentsService((name, [params]) async {
            if (name == 'students_read') return read;
            return <String, Object?>{};
          }),
        ),
        studentLinkOpenerProvider.overrideWithValue((uri) async {
          opened?.add(uri);
          return true;
        }),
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

  group('no update in 30 days', () {
    testWidgets('a count for My students that lists them, and a flag on '
        'each', (tester) async {
      await pump(tester, _read());
      final tile = find.byKey(const ValueKey('students-quiet'));
      expect(tile, findsOneWidget);
      // Ivy (45 days). Doreen is recent; Peter's visa is granted.
      expect(
        find.descendant(of: tile, matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('student-quiet-recBBB222')), findsOne);
      expect(
        find.byKey(const ValueKey('student-quiet-recAAA111')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('student-quiet-recCCC333')),
        findsNothing,
      );

      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recBBB222')), findsOneWidget);
      expect(find.byKey(const ValueKey('student-recAAA111')), findsNothing);
      expect(find.byKey(const ValueKey('students-quiet-chip')), findsOne);
      await tester.tap(find.byKey(const ValueKey('students-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recAAA111')), findsOneWidget);
    });

    test('someone whose notes can’t be seen is never flagged', () {
      final data = StudentsData.fromJson(_read());
      final brian = data.students.firstWhere((s) => s.name == 'Brian Otieno');
      expect(brian.full, isFalse);
      expect(data.quiet(brian, _today), isFalse);
      final ivy = data.students.firstWhere((s) => s.name == 'Ivy Bungei');
      expect(data.quiet(ivy, _today), isTrue);
    });
  });

  group('Open in Airtable', () {
    test('the record’s address, only from real ids', () {
      final data = StudentsData.fromJson(_read());
      expect(
        data.airtableUrl(data.students.first).toString(),
        'https://airtable.com/appBASE123/tblTABLE456/viwVIEW789/recAAA111',
      );
      expect(
        StudentsData.fromJson(_read(airtable: null))
            .airtableUrl(data.students.first),
        isNull,
      );
      expect(
        StudentsData.fromJson(_read(airtable: 'javascript:alert(1)'))
            .airtableUrl(data.students.first),
        isNull,
      );
      // An unchanged read keeps it.
      expect(data.withMeta({'version': 'v1'}).airtablePath, data.airtablePath);
    });

    test('filled from the app’s own table: the record there', () {
      final data = StudentsData.fromJson({
        ..._read(airtable: null),
        'table': {'id': 4, 'source': 'app'},
      });
      expect(data.recordOpens(data.students.first), isTrue);
      expect(data.recordLabel, 'Open the record');
      expect(data.ownTable, isTrue);
      final kept = data.withMeta({'version': 'v1'});
      expect([kept.tableId, kept.ownTable], [4, true]);
      final before = StudentsData.fromJson(_read(airtable: null));
      expect(before.recordOpens(before.students.first), isFalse);
    });

    testWidgets('the button opens the app’s own record', (tester) async {
      final opened = <Uri>[];
      await pump(tester, {
        ..._read(),
        'table': {'id': 4, 'source': 'airtable'},
      }, opened: opened);
      await tester.tap(find.text('Doreen Kiptoo'));
      await tester.pumpAndSettle();
      expect(find.text('Open the record'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('student-airtable')));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
    });

    testWidgets('the student’s window opens their record', (tester) async {
      final opened = <Uri>[];
      await pump(tester, _read(), opened: opened);
      await tester.tap(find.text('Doreen Kiptoo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-airtable')));
      await tester.pumpAndSettle();
      expect(
        opened.single.path,
        '/appBASE123/tblTABLE456/viwVIEW789/recAAA111',
      );
    });

    testWidgets('no button when the online database hasn’t said where', (
      tester,
    ) async {
      await pump(tester, _read(airtable: null));
      await tester.tap(find.text('Doreen Kiptoo'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-airtable')), findsNothing);
    });
  });

  test('Excel: the listed students, hidden columns left empty', () {
    final data = StudentsData.fromJson(_read());
    final bytes = studentsToExcel(
      data.students,
      data,
      title: 'Student tracker · All students',
      today: _today,
    );
    final sheet = Excel.decodeBytes(bytes).tables['Students']!;
    String cell(int r, int c) => '${sheet.rows[r][c]?.value ?? ''}';
    expect(cell(0, 0), 'Student tracker · All students');
    final header = [for (var c = 0; c < 11; c++) cell(3, c)];
    expect(header.take(8), [
      'Student name',
      'Status',
      'Stage',
      'Department',
      'Contact person',
      'Visa stage',
      'Latest note date',
      'No note in 30 days',
    ]);
    expect(header, containsAll(['Whatsapp', 'Application date', 'Notes']));
    final notes = header.indexOf('Notes');
    final whatsapp = header.indexOf('Whatsapp');
    // Doreen: everything.
    expect(cell(4, 0), 'Doreen Kiptoo');
    expect(cell(4, whatsapp), 'Yes');
    expect(cell(4, notes), contains('documents sent'));
    // Ivy: flagged.
    expect(cell(5, 7), 'Yes');
    // Brian is Jem's: the basics only.
    expect(cell(7, 0), 'Brian Otieno');
    expect(cell(7, 4), 'Jem');
    expect(cell(7, notes), '');
    expect(cell(7, 7), '');
  });

  testWidgets('Excel button downloads what the filters list', (tester) async {
    await pump(tester, _read());
    expect(find.byKey(const ValueKey('students-excel')), findsOneWidget);
  });

  testWidgets('Quick view: who needs a call, the latest updates, who looks '
      'after whom', (tester) async {
    await pump(tester, _read(seesAll: true));
    // Its own tab, beside My students and All students.
    await tester.tap(find.byKey(const ValueKey('tab-Quick view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-search')), findsNothing);
    expect(find.byKey(const ValueKey('students-quick')), findsOneWidget);
    // The charts: the stages as one bar, each status, the steps by month
    // and the notes by week.
    for (final key in [
      'students-quick-where',
      'students-quick-months',
      'students-quick-weeks',
      'students-quick-stage-active',
      'students-quick-status-Ongoing',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.text('Application date'), findsWidgets);
    // No note for over a month and still being worked on: Ivy and Brian
    // (on hold), longest first; not Peter (granted).
    final ivy = find.byKey(const ValueKey('students-quick-quiet-recBBB222'));
    final brian = find.byKey(const ValueKey('students-quick-quiet-recDDD444'));
    expect(ivy, findsOneWidget);
    expect(brian, findsOneWidget);
    expect(tester.getTopLeft(brian).dy, lessThan(tester.getTopLeft(ivy).dy));
    expect(
      find.byKey(const ValueKey('students-quick-quiet-recCCC333')),
      findsNothing,
    );
    // Updates, newest first: Kevin's note (2 days) above Doreen's (3), in
    // their words without the date; notes over 30 days old aren't there.
    final kevin = find.byKey(
      const ValueKey('students-quick-update-recEEE555-note'),
    );
    final doreen = find.byKey(
      const ValueKey('students-quick-update-recAAA111-note'),
    );
    expect(tester.getTopLeft(kevin).dy, lessThan(tester.getTopLeft(doreen).dy));
    expect(
      find.descendant(of: kevin, matching: find.text('Admin - called.')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('students-quick-update-recBBB222-note')),
      findsNothing,
    );
    // Who looks after them: a contact opens their students in the list.
    final jem = find.byKey(const ValueKey('students-quick-contact-jem'));
    await tester.ensureVisible(jem);
    await tester.pumpAndSettle();
    await tester.tap(jem);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-quick')), findsNothing);
    expect(find.byKey(const ValueKey('student-recEEE555')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-recAAA111')), findsNothing);
  });

  testWidgets('Quick view: Updates shows 6; View all opens the rest in a '
      'dialog, searchable', (tester) async {
    await pump(
      tester,
      _read(
        seesAll: true,
        students: [
          for (var i = 0; i < 9; i++)
            _one('rec$i', 'Student $i', note: _noteOn(i, 'update $i.')),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('tab-Quick view')));
    await tester.pumpAndSettle();
    final updates = find.byKey(const ValueKey('students-quick-updates'));
    expect(
      find.descendant(
        of: updates,
        matching: find.byWidgetPredicate(
          (w) => '${w.key}'.contains('students-quick-update-rec'),
        ),
      ),
      findsNWidgets(6),
    );
    await tester.tap(find.byKey(const ValueKey('students-quick-updates-all')));
    await tester.pumpAndSettle();
    final dialog = find.byKey(const ValueKey('updates-dialog'));
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Student 8')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('updates-search')),
      'update 7',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.text('Student 7')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Student 8')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('updates-close')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });

  testWidgets('Quick view: a status bar opens those students in the list', (
    tester,
  ) async {
    await pump(tester, _read(seesAll: true));
    // Its own tab, beside My students and All students.
    await tester.tap(find.byKey(const ValueKey('tab-Quick view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-search')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('students-quick-status-On hold')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-quick')), findsNothing);
    expect(find.byKey(const ValueKey('student-recDDD444')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-recBBB222')), findsNothing);
  });

  testWidgets('Table: the same students as a grid, sortable', (tester) async {
    await pump(tester, _read(seesAll: true));
    await tester.tap(find.text('All students').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-table')), findsOneWidget);
    for (final id in ['recAAA111', 'recBBB222', 'recDDD444', 'recEEE555']) {
      expect(find.byKey(ValueKey('students-table-row-$id')), findsOneWidget);
    }
    expect(
      find.byKey(const ValueKey('students-table-quiet-recBBB222')),
      findsOne,
    );
    expect(
      find.byKey(const ValueKey('students-table-quiet-recEEE555')),
      findsNothing,
    );

    double top(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('students-table-row-$id'))).dy;
    await tester.tap(
      find.byKey(const ValueKey('students-table-sort-Student name')),
    );
    await tester.pumpAndSettle();
    expect(top('recDDD444'), lessThan(top('recAAA111'))); // Brian < Doreen
    expect(top('recAAA111'), lessThan(top('recEEE555'))); // Doreen < Kevin

    // The filters above still apply.
    await tester.enterText(
      find.byKey(const ValueKey('students-search')),
      'kevin',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('students-table-row-recEEE555')),
      findsOne,
    );
    expect(
      find.byKey(const ValueKey('students-table-row-recAAA111')),
      findsNothing,
    );

    // Remembered on this device, and a tap opens the student.
    await tester.tap(
      find.byKey(const ValueKey('students-table-row-recEEE555')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-details')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('workload', () {
    test('students per contact person, by stage, busiest first', () {
      final data = StudentsData.fromJson(_read(seesAll: true));
      final rows = studentWorkload(data.students, _today);
      expect([for (final w in rows) w.contact], ['Admin', 'Jem']);
      final admin = rows.first;
      expect(admin.byStage[StudentStage.active], 2);
      expect(admin.byStage[StudentStage.granted], 1);
      expect(admin.total, 3);
      expect(admin.quiet, 1); // Ivy
      expect(rows.last.byStage[StudentStage.hold], 1);
      expect(rows.last.quiet, 1); // Brian
    });

    testWidgets('for those who see everyone; a person lists their students', (
      tester,
    ) async {
      await pump(tester, _read(seesAll: true));
      // From My students too: it opens All students for that person.
      await tester.tap(find.byKey(const ValueKey('students-workload')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-workload-list')), findsOne);
      await tester.tap(find.byKey(const ValueKey('students-workload-jem')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recDDD444')), findsOneWidget);
      expect(find.byKey(const ValueKey('student-recEEE555')), findsOneWidget);
      expect(find.byKey(const ValueKey('student-recAAA111')), findsNothing);
      expect(find.text('All students'), findsWidgets);
    });

    testWidgets('not for someone who sees only their own', (tester) async {
      await pump(tester, _read());
      expect(find.byKey(const ValueKey('students-workload')), findsNothing);
    });
  });

  group('Updates from the notes', () {
    Student withNote(String id, String note, {Map<String, Object?>? more}) =>
        Student.fromJson({
          'id': id,
          'n': 'Student $id',
          's': 'Ongoing',
          'f': 1,
          'x': {'Notes': note, ...?more},
        });

    test('the note’s date: at the start, after a name, or 2026-11-25', () {
      expect(
        withNote('1', '25/11/2026 Yuri - visa lodged').noteDate,
        DateTime(2026, 11, 25),
      );
      expect(
        withNote('2', 'Yuri 3.12.26: medicals booked').noteDate,
        DateTime(2026, 12, 3),
      );
      expect(
        withNote('3', '2026-11-25 called the school').noteDate,
        DateTime(2026, 11, 25),
      );
      expect(withNote('4', 'Called, no answer').noteDate, isNull);
      // A step's date as a day number, read once.
      final dated = withNote(
        '7',
        '',
        more: {
          'Visa lodged': '2026-11-25',
          'COE': '2026-12-01T08:30:00.000Z',
          'Bad': 'soon',
        },
      );
      expect(dated.day('Visa lodged'), 20261125);
      expect(dated.day('COE'), 20261201);
      expect(dated.day('Bad'), isNull);
      expect(dayOf(20261125), DateTime(2026, 11, 25));
      expect(dayKey(DateTime(2026, 1, 5)), 20260105);
      expect(withNote('5', '45/13/2026 typo').noteDate, isNull);
      expect(withNote('6', '25/11/2026 - visa lodged').noteText, 'visa lodged');
    });

    test('notes and steps together, newest first, within the time', () {
      final columns = [
        StudentColumn.fromJson({'name': 'Visa lodged', 'type': 'date'}),
        StudentColumn.fromJson({'name': 'Notes', 'type': 'multilineText'}),
      ];
      final today = DateTime(2026, 12, 8);
      final list = studentUpdates(
        [
          withNote(
            'a',
            '07/12/2026 called',
            more: {'Visa lodged': '2026-12-08'},
          ),
          withNote('b', '01/12/2026 sent the offer'),
          withNote('c', '01/10/2026 too old'),
        ],
        columns,
        since: today.subtract(const Duration(days: 29)),
        today: today,
      );
      expect(
        [for (final u in list) '${u.student.id} ${u.step ?? u.text}'],
        ['a Visa lodged', 'a called', 'b sent the offer'],
      );
    });
  });

  group('Airtable data check', () {
    Student s(
      String id,
      String name, {
      String status = 'Ongoing',
      String department = 'Visa',
      String contact = 'Tori',
      int? contactId = 15,
    }) => Student.fromJson({
      'id': id,
      'n': name,
      's': status,
      'd': department,
      'c': contact,
      'u': contactId,
    });

    test('stray spaces, two spellings, repeats, unknown contacts', () {
      final issues = studentDataIssues([
        s('1', 'Grace Wanjiru', status: 'Re do test in Jan '),
        s('2', 'Paul Kiprop', status: 'Re do test in Jan'),
        s('3', 'Mercy Achieng', contact: 'Wesley', contactId: null),
        s('4', 'John Kamau', contact: 'Wesly', contactId: null),
        s('5', 'John Kamau'),
        s('6', 'kamau,  john'),
        s('7', 'Ann Offer', status: 'Offer 1'),
        s('8', 'Ben Offer', status: 'Offer 2'),
        s('9', 'Tom Dept', department: 'Application- Australia'),
        s('10', 'Sue Dept', department: 'Application - Australia'),
      ]);
      String line(StudentIssue i) => '${i.kind.name} ${i.column}: ${i.title}';
      final lines = [for (final i in issues) line(i)];
      expect(
        lines,
        contains('spaces Status: “Re do test in Jan ” has a space at the end'),
      );
      expect(
        lines,
        contains('spaces Student Name: “kamau,  john” has two spaces in a row'),
      );
      expect(lines.where((l) => l.startsWith('lookAlike POC')), hasLength(1));
      expect(
        lines.where((l) => l.contains('Wesley') && l.contains('Wesly')),
        isNotEmpty,
      );
      expect(
        lines.where((l) => l.startsWith('lookAlike Assigned department')),
        hasLength(1),
      );
      // "Offer 1" and "Offer 2" are different steps.
      expect(lines.where((l) => l.contains('Offer 1')), isEmpty);
      final repeat = issues.firstWhere(
        (i) => i.kind == StudentIssueKind.duplicate,
      );
      expect(
        repeat.students.map((s) => s.id),
        unorderedEquals(['4', '5', '6']),
      );
      expect(
        lines.where((l) => l.startsWith('noAccount')),
        hasLength(2), // Wesley and Wesly
      );
    });

    testWidgets('for the admin only', (tester) async {
      await pump(tester, _read(), admin: false);
      expect(find.byKey(const ValueKey('students-check')), findsNothing);
    });

    testWidgets('lists what to fix, with a way to open each in Airtable', (
      tester,
    ) async {
      final opened = <Uri>[];
      await pump(
        tester,
        _read(
          seesAll: true,
          students: [
            _one('recAAA111', 'Doreen Kiptoo', status: 'Ongoing '),
            _one('recBBB222', 'Doreen  Kiptoo'),
          ],
        ),
        opened: opened,
      );
      await tester.tap(find.byKey(const ValueKey('students-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-check-list')), findsOne);
      expect(find.text('Listed twice'), findsOneWidget);
      await tester.tap(find.textContaining('is listed 2 times'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('students-check-open-recBBB222')),
      );
      await tester.pumpAndSettle();
      expect(opened.single.path, endsWith('/recBBB222'));
    });
  });
}
