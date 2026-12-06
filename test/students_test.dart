import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the online database sends, for [me]; [manages] adds the admin's
/// parts. Mirrors students_list: full details only for the contact's own
/// students unless [seesAll].
Map<String, Object?> _list({
  required int me,
  bool seesAll = false,
  bool manages = false,
}) {
  Map<String, Object?> student(
    String id,
    String name,
    String contact,
    int? contactId, {
    String status = 'Ongoing',
    String department = 'Visa',
    Map<String, Object?> more = const {},
  }) {
    final full = seesAll || contactId == me;
    return {
      'id': id,
      'contact_name': contact.replaceAll(RegExp(r'^Visa \((.*)\)$'), r'$1'),
      'contact_id': contactId,
      'visa': contact.startsWith('Visa ('),
      'full': full,
      'fields': {
        'Student Name': name,
        'POC': contact,
        'Assigned department': department,
        'Status': status,
        if (full) ...more,
      },
    };
  }

  return {
    'columns': [
      {'name': 'Student Name', 'type': 'singleLineText'},
      {'name': 'Notes', 'type': 'multilineText'},
      {'name': 'POC', 'type': 'singleSelect'},
      {'name': 'Assigned department', 'type': 'singleSelect'},
      {'name': 'Status', 'type': 'singleSelect'},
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
    'last_ok_at': '2026-12-06T10:00:00Z',
    'calls_this_month': manages ? 145 : null,
    'students': [
      student(
        'r1',
        'Doreen Kiptoo',
        'Tina',
        15,
        more: {
          'Notes': 'Tina-01/12/2026-started IELTS classes.',
          'Whatsapp': true,
          'Application date': '2026-08-18',
          'Visa lodge date': '2026-11-03',
          'COE Deferral': 'completed',
        },
      ),
      student(
        'r2',
        'Ivy Bungei',
        'Visa (Tina)',
        15,
        status: 'Visa granted',
        more: {'Notes': 'Visa granted.'},
      ),
      student(
        'r3',
        'Brian Otieno',
        'Joy',
        11,
        status: 'On hold',
        department: 'Refund',
        more: {'Notes': 'Joy’s private note.'},
      ),
      student(
        'r4',
        'Amina Hassan',
        'NO FURTHER TRACKING NEEDED',
        null,
        status: 'Withdrawn',
      ),
      student('r5', 'New Student', 'Unassigned', null, department: 'IELTS'),
    ],
    if (manages) ...{
      'people': [
        {
          'id': 7,
          'name': 'Joyner',
          'role': 'director',
          'access': 'manager',
          'sees_all': false,
        },
        {
          'id': 10,
          'name': 'Karen',
          'role': 'team',
          'access': 'employee',
          'sees_all': false,
        },
        {
          'id': 15,
          'name': 'Tina',
          'role': 'team',
          'access': 'employee',
          'sees_all': false,
        },
      ],
      'contacts': [
        {'name': 'Tina', 'students': 2, 'user_id': 15, 'by_hand': false},
        {'name': 'Joy', 'students': 1, 'user_id': 11, 'by_hand': false},
        {'name': 'Director', 'students': 1, 'user_id': null, 'by_hand': false},
        {
          'name': 'NO FURTHER TRACKING NEEDED',
          'students': 1,
          'user_id': null,
          'by_hand': false,
        },
      ],
    },
  };
}

void main() {
  late List<(String, Map<String, Object?>?)> calls;
  late Map<String, Object?> listed;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          studentsProvider.overrideWithValue(
            StudentsService((name, [params]) async {
              calls.add((name, params));
              return switch (name) {
                'students_list' => listed,
                'students_sync_now' => {'read': 2, 'calls': 1, 'full': false},
                _ => null,
              };
            }),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: StudentsScreen())),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => calls = []);

  testWidgets('staff see their own students in full, and the rest as a '
      'list', (tester) async {
    listed = _list(me: 15);
    await pump(tester);

    // Opens on My students: Tina's two, including the visa-stage one.
    expect(find.text('My students (2)'), findsOneWidget);
    expect(find.text('All (4)'), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r2')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r3')), findsNothing);
    expect(find.byKey(const ValueKey('students-manage')), findsNothing);
    // The furthest step reached shows in the list.
    expect(find.textContaining('Visa lodge date 3 Nov 2026'), findsOneWidget);

    // One of hers: everything.
    await tester.tap(find.byKey(const ValueKey('student-r1')));
    await tester.pumpAndSettle();
    expect(find.text('Tina-01/12/2026-started IELTS classes.'), findsOneWidget);
    expect(find.byKey(const ValueKey('check-Whatsapp')), findsOneWidget);
    expect(find.text('COE Deferral'), findsOneWidget);
    expect(find.byKey(const ValueKey('student-limited')), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // All: everyone not finished; someone else's is the list only.
    await tester.tap(find.text('All (4)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r4')), findsNothing);
    expect(find.textContaining('No contact person'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('student-r3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-limited')), findsOneWidget);
    expect(find.text('Joy’s private note.'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Status chips filter; finished ones are a tap away.
    await tester.tap(find.byKey(const ValueKey('students-status-On hold')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-r1')), findsNothing);
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('students-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('students-finished')));
    await tester.pumpAndSettle();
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
    expect(tester.takeException(), isNull);
  });

  testWidgets('managers choose who sees what and can read Airtable now', (
    tester,
  ) async {
    listed = _list(me: 7, seesAll: true, manages: true);
    await pump(tester);
    // Nobody is theirs: opens on All.
    expect(find.byKey(const ValueKey('student-r3')), findsOneWidget);
    expect(find.textContaining('145 of 1000 Airtable calls'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('students-manage')));
    await tester.pumpAndSettle();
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
    await tester.tap(find.byKey(const ValueKey('contact-Director')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Joyner').last);
    await tester.pumpAndSettle();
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
    expect(find.text('Student tracker access saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no access says so, with a way to try again', (tester) async {
    calls = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          studentsProvider.overrideWithValue(
            StudentsService((name, [params]) async => throw Exception('x')),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: StudentsScreen())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('students-retry')), findsOneWidget);
  });
}
