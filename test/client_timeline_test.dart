import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/drive/drive_files.dart';
import 'package:client_tracker/screens/students/client_timeline.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/student_documents.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'test_helpers.dart';

/// Batch H: a client's timeline, their documents' expiry dates (with the
/// "Expiring soon" filter) and files dropped on their Drive folder.

final _today = DateUtils.dateOnly(DateTime.now());
String _dmy(int daysAgo) =>
    DateFormat('dd/MM/yyyy').format(_today.subtract(Duration(days: daysAgo)));
String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String _in(int days) => _iso(_today.add(Duration(days: days)));

Map<String, Object?> _student(
  String id,
  String name, {
  String note = '',
  Map<String, Object?> more = const {},
  bool full = true,
}) => {
  'id': id,
  'n': name,
  's': 'Ongoing',
  'd': 'Australia',
  'c': 'Admin',
  'u': 1,
  'f': ?(full ? 1 : null),
  'nd': ?(note.isEmpty ? null : _iso(_today.subtract(const Duration(days: 2)))),
  'x': {'Notes': note, ...more},
};

const _columns = [
  {'name': 'Student Name', 'type': 'singleLineText'},
  {'name': 'Notes', 'type': 'multilineText'},
  {'name': 'POC', 'type': 'singleSelect'},
  {'name': 'Assigned department', 'type': 'singleSelect'},
  {'name': 'Status', 'type': 'singleSelect'},
  {'name': 'Application date', 'type': 'date'},
  {'name': 'Offer letter received', 'type': 'date'},
  {'name': 'COE date', 'type': 'date'},
];

final _notes =
    '${_dmy(2)} Admin - called the parents, fees on the way.\n'
    'They pay on Friday.\n'
    '${_dmy(40)} Admin - offer letter in.';

/// The online database, as these features use it.
class _Cloud {
  final calls = <(String, Map<String, Object?>)>[];
  final docs = <Map<String, Object?>>[
    {
      'id': 1,
      'rec': 'recAAA',
      'kind': 'passport',
      'label': '',
      'expires_on': _in(12),
      'note': 'Renewal booked',
      'updated_by_name': 'Admin',
    },
    {
      'id': 2,
      'rec': 'recAAA',
      'kind': 'visa',
      'label': '',
      'expires_on': _in(200),
      'note': '',
    },
  ];
  int _next = 10;
  bool expiringMissing = false;

  /// Students sent with only the basics (not the whole record).
  final basicOnly = <String>{};
  bool tasksFail = false;

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    final params = p ?? const {};
    calls.add((name, params));
    List<Map<String, Object?>> of(String rec) => [
      for (final d in docs)
        if (d['rec'] == rec) d,
    ]..sort((a, b) => '${a['expires_on']}'.compareTo('${b['expires_on']}'));
    switch (name) {
      case 'students_read':
        return {
          'version': 'v1',
          'columns': _columns,
          'shared': <String>[],
          'me': 1,
          'sees_all': true,
          'manages': true,
          'students': [
            _student(
              'recAAA',
              'Doreen Kiptoo',
              note: _notes,
              more: {
                'Application date': _iso(
                  _today.subtract(const Duration(days: 70)),
                ),
                'Offer letter received': _iso(
                  _today.subtract(const Duration(days: 40)),
                ),
              },
            ),
            _student(
              'recBBB',
              'Ivy Bungei',
              note: '${_dmy(3)} Admin - ok.',
              full: !basicOnly.contains('recBBB'),
            ),
            _student('recCCC', 'Kevin Mutai', note: '${_dmy(5)} Admin - ok.'),
          ],
        };
      case 'students_notes':
        return {'Notes': _notes};
      case 'student_links':
        return <String, Object?>{};
      case 'student_documents':
        return of(params['p_rec']! as String);
      case 'student_document_save':
        final id = params['p_id'] as int?;
        final row = {
          'id': id ?? _next++,
          'rec': params['p_rec'],
          'kind': params['p_kind'],
          'label': params['p_label'],
          'expires_on': params['p_expires'],
          'note': params['p_note'],
          'updated_by_name': 'Admin',
        };
        docs.removeWhere((d) => d['id'] == id);
        docs.add(row);
        return of(params['p_rec']! as String);
      case 'student_document_delete':
        final d = docs.firstWhere((d) => d['id'] == params['p_id']);
        docs.remove(d);
        return of(d['rec']! as String);
      case 'students_expiring':
        if (expiringMissing) throw CloudException('needs_update');
        return [
          for (final d in docs)
            if ('${d['expires_on']}'.compareTo(_in(30)) <= 0 &&
                '${d['expires_on']}'.compareTo(_in(-30)) >= 0)
              d,
        ];
      case 'student_tasks':
        if (tasksFail) throw CloudException('network');
        return [
          {
            'id': 41,
            'description': 'Send Doreen’s COE request to the school',
            'status': 'in_progress',
            'created_at': DateTime.now()
                .subtract(const Duration(days: 1))
                .toUtc()
                .toIso8601String(),
            'user_name': 'Mary Wanjiru',
            'visa': false,
          },
        ];
    }
    return <String, Object?>{};
  }

  Map<String, Object?>? last(String name) =>
      calls.where((c) => c.$1 == name).lastOrNull?.$2;
}

/// The google-drive function: one client folder with a subfolder.
class _Drive {
  final calls = <Map<String, Object?>>[];
  final files = <String, List<Map<String, Object?>>>{
    'folderDoreen': [
      {'id': 'sub1', 'name': 'Visa docs', 'mime': _folder, 'folder': true},
      {
        'id': 'f1',
        'name': 'passport.pdf',
        'mime': 'application/pdf',
        'size': 482000,
        'modified': DateTime.now()
            .subtract(const Duration(days: 4))
            .toUtc()
            .toIso8601String(),
      },
    ],
    'sub1': [],
  };
  int _next = 0;

  /// Uploads wait for this, when set (to see them in progress).
  Future<void>? hold;

  /// Drive's status waits for this, when set (not read yet).
  Future<void>? statusHold;

  static const _folder = 'application/vnd.google-apps.folder';

  Future<Object?> call(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(body);
    switch (body['action']) {
      case 'status':
        await statusHold;
        return {
          'configured': true,
          'connected': true,
          'root': {'id': 'root1', 'name': 'Clients'},
          'admin': true,
        };
      case 'student':
        return {
          'student': {'rec': body['rec'], 'name': 'Doreen Kiptoo'},
          'folder': body['rec'] == 'recAAA'
              ? {
                  'id': 'folderDoreen',
                  'name': 'DOREEN KIPTOO',
                  'destination': 'Australia',
                }
              : null,
          'matches': [],
          'destinations': [],
          'files': body['rec'] == 'recAAA' ? files['folderDoreen'] : [],
        };
      case 'list':
        return {'files': files[body['folder']]};
      case 'upload':
        await hold;
        final f = {
          'id': 'up${_next++}',
          'name': body['name'],
          'mime': 'application/pdf',
          'size': base64Decode(body['data']! as String).length,
          'modified': DateTime.now().toUtc().toIso8601String(),
        };
        files[body['folder']]!.add(f);
        return {'file': f};
    }
    throw CloudException('bad_request');
  }

  List<Map<String, Object?>> uploads() => [
    for (final c in calls)
      if (c['action'] == 'upload') c,
  ];
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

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

  group('the notes, by date', () {
    test('each dated line starts an entry; lines under it belong to it', () {
      final notes = datedNotes(
        'Undated first line\n'
        '08/12/2026 Mary - called.\n'
        'Fees on Friday.\n'
        '\n'
        '2026-11-03: offer letter in\n'
        'Mary 01/11/26 - application sent',
      );
      expect(notes, [
        (DateTime(2026, 12, 8), 'Mary - called.\nFees on Friday.'),
        (DateTime(2026, 11, 3), 'offer letter in'),
        (DateTime(2026, 11, 1), 'Mary - application sent'),
      ]);
      expect(datedNotes(''), isEmpty);
      expect(datedNotes('32/13/2026 not a date'), isEmpty);
      // Too far in to be the entry's date, and never read as half a year.
      expect(datedNotes('Visa interview booked 08/12/2026'), isEmpty);
    });
  });

  group('the timeline', () {
    final s = Student.fromJson(
      _student(
        'recX',
        'Ann',
        more: {'Application date': '2026-10-02', 'COE date': '2027-02-01'},
      ),
    );
    final steps = [
      for (final c in _columns)
        if (c['type'] == 'date') StudentColumn.fromJson(c),
    ];
    final today = DateTime(2026, 12, 20);

    test('what is to come, soonest first; what happened, newest first', () {
      final t = buildTimeline(
        today: today,
        notes: '18/12/2026 Admin - called',
        student: s,
        steps: steps,
        tasks: [
          ClientTask(
            id: 1,
            description: 'COE request',
            status: 'done',
            createdAt: DateTime(2026, 12, 19, 10),
            userName: 'Mary',
          ),
        ],
        payments: [
          RevenueEntry(
            id: 1,
            date: DateTime(2026, 11, 5),
            amountCents: 150000,
            note: 'M-Pesa · Ann',
            createdAt: DateTime(2026, 11, 5),
            purpose: 'Application fee',
          ),
        ],
        documents: [
          StudentDocument(
            id: 1,
            rec: 'recX',
            kind: DocKind.passport,
            expiresOn: DateTime(2027, 1, 2),
          ),
        ],
      );
      expect(t.upcoming.map((e) => e.title), ['Passport expires', 'COE date']);
      expect(t.past.map((e) => e.kind), [
        TimelineKind.task,
        TimelineKind.note,
        TimelineKind.payment,
        TimelineKind.step,
      ]);
      expect(t.past.first.detail, 'Mary · Done');
      expect(t.past[2].title, 'Application fee');
      final months = byMonth(t.past);
      expect(months.map((m) => m.$1), [
        'December 2026',
        'November 2026',
        'October 2026',
      ]);
      expect(months.first.$2.length, 2);
    });

    test('an application change reads as before → after', () {
      final a = Application(
        id: 1,
        key: 'ann',
        student: 'Ann',
        rto: 'Monash',
        country: 'Australia',
      );
      final t = buildTimeline(
        today: today,
        changes: [
          (
            a,
            ApplicationChange(
              id: 1,
              importId: 1,
              key: 'ann',
              student: 'Ann',
              field: 'status',
              oldValue: 'Applied',
              newValue: 'Offer received',
              at: DateTime(2026, 12, 1, 9),
            ),
          ),
        ],
      );
      expect(t.past.single.title, 'Status: Applied → Offer received');
      expect(t.past.single.detail, 'Monash · Australia');
    });
  });

  group('expiry', () {
    final today = DateTime(2026, 12, 20);
    StudentDocument doc(DateTime d) =>
        StudentDocument(id: 1, rec: 'r', kind: DocKind.visa, expiresOn: d);

    test('how soon, in words and levels', () {
      expect(doc(DateTime(2026, 12, 20)).when(today), 'Expires today');
      expect(doc(DateTime(2026, 12, 21)).when(today), 'Expires tomorrow');
      expect(doc(DateTime(2027, 1, 3)).when(today), 'Expires in 14 days');
      expect(doc(DateTime(2026, 12, 17)).when(today), 'Expired 3 days ago');
      expect(doc(DateTime(2027, 6, 20)).when(today), 'Expires in 6 months');
      expect(doc(DateTime(2026, 12, 19)).level(today), ExpiryLevel.expired);
      expect(doc(DateTime(2026, 12, 27)).level(today), ExpiryLevel.week);
      expect(doc(DateTime(2027, 1, 19)).level(today), ExpiryLevel.soon);
      expect(doc(DateTime(2027, 1, 20)).level(today), ExpiryLevel.later);
    });

    test('Other keeps its name; the rest their kind', () {
      expect(
        StudentDocument.fromJson({
          'id': 3,
          'rec': 'r',
          'kind': 'other',
          'label': 'Police clearance',
          'expires_on': '2027-01-01',
        }).name,
        'Police clearance',
      );
      expect(
        StudentDocument.fromJson({
          'id': 4,
          'rec': 'r',
          'kind': 'offer_letter',
          'label': 'ignored',
          'expires_on': '2027-01-01',
        }).name,
        'Offer letter',
      );
    });

    test('a plain message when the online database lacks them', () {
      expect(
        describeDocumentError(CloudException('needs_update')),
        contains('online database update'),
      );
      expect(
        describeDocumentError(CloudException('label_needed')),
        'Give the document a name.',
      );
    });
  });

  late AppDatabase db;
  late _Cloud cloud;
  late _Drive drive;
  setUp(() {
    db = openWorkspaceTestDatabase();
    cloud = _Cloud();
    drive = _Drive();
  });
  tearDown(() {
    db.close();
    StudentDriveFiles.debugDrop = null;
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1400, 1600),
    Brightness brightness = Brightness.light,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        studentsProvider.overrideWithValue(StudentsService(cloud.call)),
        studentDocumentsProvider.overrideWithValue(
          StudentDocumentsService(cloud.call),
        ),
        driveProvider.overrideWithValue(DriveService(drive.call)),
        driveStatusProvider.overrideWith(
          (ref) => ref.read(driveProvider).status(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(body: StudentsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('All students'));
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> open(WidgetTester tester, String id) async {
    final row = find.byKey(ValueKey('student-$id'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  group('documents and expiry', () {
    testWidgets('listed on the record, soonest first, with how soon', (
      tester,
    ) async {
      await pump(tester);
      await open(tester, 'recAAA');
      expect(cloud.last('student_documents'), {'p_rec': 'recAAA'});
      final section = find.byKey(const ValueKey('student-documents'));
      expect(section, findsOneWidget);
      expect(
        find.descendant(of: section, matching: find.text('Passport')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: section, matching: find.text('Expires in 12 days')),
        findsOneWidget,
      );
      expect(find.text('1 to renew'), findsOneWidget);
    });

    testWidgets('added, changed and removed by whoever may see them', (
      tester,
    ) async {
      await pump(tester);
      await open(tester, 'recBBB');
      expect(
        find.byKey(const ValueKey('student-documents-empty')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('student-document-add')));
      await tester.pumpAndSettle();
      // Other needs its name, and every document its day.
      await tester.tap(
        find.byKey(const ValueKey('student-document-kind-other')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-document-save')));
      await tester.pumpAndSettle();
      expect(find.text('Give the document a name.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('student-document-label')),
        'Police clearance',
      );
      await tester.tap(find.byKey(const ValueKey('student-document-save')));
      await tester.pumpAndSettle();
      expect(find.text('Choose the day it expires.'), findsOneWidget);
      expect(cloud.last('student_document_save'), isNull);
      await tester.tap(find.byKey(const ValueKey('student-document-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('student-document-note')),
        'At the DCI',
      );
      await tester.tap(find.byKey(const ValueKey('student-document-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('student_document_save'), {
        'p_rec': 'recBBB',
        'p_id': null,
        'p_kind': 'other',
        'p_label': 'Police clearance',
        'p_expires': _in(180),
        'p_note': 'At the DCI',
      });
      expect(
        find.byKey(const ValueKey('student-document-editor')),
        findsNothing,
      );
      expect(find.text('Police clearance'), findsOneWidget);
      // "Expiring soon" on the page is read again.
      expect(
        cloud.calls.where((c) => c.$1 == 'students_expiring').length,
        greaterThanOrEqualTo(2),
      );

      // Changed: to a passport (its name goes), then removed.
      await tester.tap(find.text('Police clearance'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('student-document-kind-passport')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-document-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('student_document_save')?['p_id'], 10);
      expect(cloud.last('student_document_save')?['p_label'], '');
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('student-documents')),
          matching: find.text('Passport'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-document-delete')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('student-document-delete-go')),
      );
      await tester.pumpAndSettle();
      expect(cloud.last('student_document_delete'), {'p_id': 10});
      expect(
        find.byKey(const ValueKey('student-documents-empty')),
        findsOneWidget,
      );
    });

    testWidgets('Expiring soon: a count that lists only those, each with '
        'its document', (tester) async {
      await pump(tester);
      final tile = find.byKey(const ValueKey('students-expiring'));
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recAAA')), findsOneWidget);
      expect(find.byKey(const ValueKey('student-recBBB')), findsNothing);
      expect(find.text('Passport: expires in 12 days'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('students-expiring-chip')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('students-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('student-recBBB')), findsOneWidget);
    });

    testWidgets('no tile until the online database has them', (tester) async {
      cloud.expiringMissing = true;
      await pump(tester);
      expect(find.byKey(const ValueKey('students-expiring')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a document reminder opens the one student, not the '
        'follow-up list', (tester) async {
      final container = await pump(tester);
      // What the bell sends for a 'doc_expiry' notification.
      container
          .read(studentsFocusProvider.notifier)
          .request(const StudentsFocus(studentId: 'recAAA'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('students-quiet-chip')), findsNothing);
      expect(find.byKey(const ValueKey('student-details')), findsOneWidget);
    });
  });

  group('the timeline', () {
    testWidgets('notes, steps, tasks, files and documents by month', (
      tester,
    ) async {
      await pump(tester);
      await open(tester, 'recAAA');
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      final t = find.byKey(const ValueKey('client-timeline'));
      expect(t, findsOneWidget);
      expect(cloud.last('student_tasks'), {'p_rec': 'recAAA'});
      Finder inT(String text) =>
          find.descendant(of: t, matching: find.text(text));
      expect(find.byKey(const ValueKey('timeline-upcoming')), findsOneWidget);
      expect(inT('Passport expires'), findsOneWidget);
      expect(inT('Visa expires'), findsOneWidget);
      expect(inT('Send Doreen’s COE request to the school'), findsOneWidget);
      expect(inT('passport.pdf'), findsOneWidget);
      expect(inT('Offer letter received'), findsOneWidget);
      expect(inT('Admin - offer letter in.'), findsOneWidget);
      // A note's lines under its date belong to it.
      expect(
        inT(
          'Admin - called the parents, fees on the way.\nThey pay on Friday.',
        ),
        findsOneWidget,
      );
      // The newest is the task, from yesterday: on the 1st, last month's.
      final newest = _today.subtract(const Duration(days: 1));
      expect(
        find.byKey(
          ValueKey('timeline-month-${DateFormat('MMMM y').format(newest)}'),
        ),
        findsOneWidget,
      );

      // Only the tasks.
      await tester.tap(find.byKey(const ValueKey('timeline-only-task')));
      await tester.pumpAndSettle();
      expect(inT('passport.pdf'), findsNothing);
      expect(inT('Send Doreen’s COE request to the school'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('timeline-only-all')));
      await tester.pumpAndSettle();

      // A document opens to be changed.
      await tester.tap(inT('Passport expires'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('student-document-editor')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('payments with their name show, and open', (tester) async {
      final container = await pump(tester);
      container
          .read(revenueRepositoryProvider)
          .add(
            _today.subtract(const Duration(days: 9)),
            2500000,
            note: 'M-Pesa · Doreen Kiptoo',
            purpose: 'Tuition deposit',
          );
      container.read(dataVersionProvider.notifier).bump();
      await tester.pumpAndSettle();
      await open(tester, 'recAAA');
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      final t = find.byKey(const ValueKey('client-timeline'));
      final pay = find.descendant(
        of: t,
        matching: find.text('Tuition deposit'),
      );
      expect(pay, findsOneWidget);
      await tester.tap(pay);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timeline-payment')), findsOneWidget);
      expect(find.text('M-Pesa · Doreen Kiptoo'), findsWidgets);
    });

    testWidgets('tasks that can’t be read are said, not hidden', (
      tester,
    ) async {
      cloud.tasksFail = true;
      await pump(tester);
      await open(tester, 'recAAA');
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(find.text('Tasks couldn’t be read.'), findsOneWidget);
      // The rest still shows.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('client-timeline')),
          matching: find.text('passport.pdf'),
        ),
        findsOneWidget,
      );
      cloud.tasksFail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Tasks couldn’t be read.'), findsNothing);
      expect(
        find.text('Send Doreen’s COE request to the school'),
        findsOneWidget,
      );
    });
  });

  group('review fixes', () {
    testWidgets('an old document opens in the date picker on its own day', (
      tester,
    ) async {
      cloud.docs.add({
        'id': 7,
        'rec': 'recCCC',
        'kind': 'passport',
        'label': '',
        'expires_on': '2001-03-04',
        'note': '',
      });
      await pump(tester);
      await open(tester, 'recCCC');
      await tester.tap(find.byKey(const ValueKey('student-document-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-document-day')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('student-document-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('student_document_save')?['p_expires'], '2001-03-04');
    });

    testWidgets('documents load once the whole record arrives', (tester) async {
      cloud.basicOnly.add('recBBB');
      final container = await pump(tester);
      await open(tester, 'recBBB');
      expect(find.byKey(const ValueKey('student-documents')), findsNothing);
      expect(cloud.last('student_documents'), isNull);
      cloud.basicOnly.clear();
      final data = await StudentsService(cloud.call).read();
      container.read(studentsCacheProvider.notifier).put(data);
      await tester.pumpAndSettle();
      expect(cloud.last('student_documents'), {'p_rec': 'recBBB'});
      expect(
        find.byKey(const ValueKey('student-documents-empty')),
        findsOneWidget,
      );
    });

    testWidgets('the timeline waits for Drive’s status, then shows the '
        'files', (tester) async {
      final gate = Completer<void>();
      drive.statusHold = gate.future;
      await pump(tester);
      await open(tester, 'recAAA');
      await tester.tap(find.text('Timeline'));
      await tester.pump();
      final t = find.byKey(const ValueKey('client-timeline'));
      expect(
        find.descendant(of: t, matching: find.text('passport.pdf')),
        findsNothing,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: t, matching: find.text('passport.pdf')),
        findsOneWidget,
      );
    });

    test('Expiring soon: a refresh asked for meanwhile follows; another '
        'person’s answer is dropped', () async {
      final asked = <Completer<Object?>>[];
      final user = _User();
      final container = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith(() => user),
          studentDocumentsProvider.overrideWithValue(
            StudentDocumentsService((name, [p]) {
              final c = Completer<Object?>();
              asked.add(c);
              return c.future;
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(expiringDocumentsProvider, (_, _) {});
      Map<String, Object?> doc(int id) => {
        'id': id,
        'rec': 'r$id',
        'kind': 'visa',
        'expires_on': '2027-01-0$id',
      };
      final notifier = container.read(expiringDocumentsProvider.notifier);
      final first = notifier.refresh();
      final second = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(asked.length, 1, reason: 'one at a time');
      asked[0].complete([doc(1)]);
      await Future<void>.delayed(Duration.zero);
      expect(asked.length, 2, reason: 'the one asked for meanwhile follows');
      asked[1].complete([doc(2)]);
      await first;
      await second;
      expect(container.read(expiringDocumentsProvider)!.single.id, 2);

      // Someone else signs in while it's read: not shown to them.
      final third = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      user.become(
        const AppUser(
          id: 99,
          username: 'other',
          fullName: 'Other Person',
          role: UserRole.team,
        ),
      );
      // Theirs is asked for before that one is back: it's read after it.
      await Future<void>.delayed(Duration.zero);
      final theirs = notifier.refresh();
      asked[2].complete([doc(3)]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(expiringDocumentsProvider), isNull);
      expect(asked.length, 4);
      asked[3].complete([doc(4)]);
      await third;
      await theirs;
      expect(container.read(expiringDocumentsProvider)!.single.id, 4);
    });
  });

  group('dropping files on a client’s Drive folder', () {
    Future<void> openDrive(WidgetTester tester) async {
      StudentDriveFiles.debugDrop = true;
      await pump(tester);
      await open(tester, 'recAAA');
      await tester.ensureVisible(find.byKey(const ValueKey('student-drive')));
      await tester.pumpAndSettle();
    }

    DropTarget target(WidgetTester tester) =>
        tester.widget<DropTarget>(find.byKey(const ValueKey('drive-drop')));

    // A dropped file's name is the end of its path (as on the computer).
    DropItemFile file(String name, int size) => DropItemFile.fromData(
      Uint8List.fromList(List.filled(size, 65)),
      path: ['drop', name].join(Platform.pathSeparator),
      length: size,
    );

    testWidgets('a clear target while dragging; each file said; programs, '
        'big files and folders refused', (tester) async {
      await openDrive(tester);
      expect(find.byKey(const ValueKey('drive-drop-hint')), findsOneWidget);
      target(tester).onDragEntered!(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('drive-drop-zone')), findsOneWidget);
      expect(find.text('Drop to upload to DOREEN KIPTOO'), findsOneWidget);
      target(tester).onDragExited!(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('drive-drop-zone')), findsNothing);

      final gate = Completer<void>();
      drive.hold = gate.future;
      target(tester).onDragDone!(
        DropDoneDetails(
          files: [
            file('offer.pdf', 10),
            file('setup.exe', 10),
            file('scan.pdf', 20 * 1024 * 1024 + 1),
            DropItemDirectory('C:/x/Visa', const [], name: 'Visa'),
          ],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('drive-sending')), findsOneWidget);
      expect(find.text('Uploading…'), findsOneWidget);
      expect(find.text('A program or script: not uploaded.'), findsOneWidget);
      expect(
        find.text('Folders were left out: only files are uploaded.'),
        findsOneWidget,
      );
      gate.complete();
      drive.hold = null;
      await tester.pumpAndSettle();
      expect(drive.uploads().map((u) => u['name']), ['offer.pdf']);
      expect(drive.uploads().single['folder'], 'folderDoreen');
      expect(find.text('Over 20 MB: too big to upload.'), findsOneWidget);
      // What went up is in the list; what didn't stays until dismissed.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('drive-files')),
          matching: find.text('offer.pdf'),
        ),
        findsOneWidget,
      );
      expect(find.text('2 files not uploaded'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('drive-sending-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drive-sending')), findsNothing);
    });

    testWidgets('into the folder open now', (tester) async {
      await openDrive(tester);
      await tester.tap(find.text('Visa docs'));
      await tester.pumpAndSettle();
      target(tester).onDragDone!(
        DropDoneDetails(
          files: [file('biometrics.pdf', 5)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(drive.uploads().single['folder'], 'sub1');
      expect(find.text('biometrics.pdf'), findsOneWidget);
    });

    testWidgets('a huge file is refused by its size, never read', (
      tester,
    ) async {
      await openDrive(tester);
      final huge = _Huge();
      target(tester).onDragDone!(
        DropDoneDetails(
          files: [huge],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(huge.read, isFalse);
      expect(find.text('Over 20 MB: too big to upload.'), findsOneWidget);
      expect(drive.uploads(), isEmpty);
    });

    testWidgets('only a folder dropped: said', (tester) async {
      await openDrive(tester);
      target(tester).onDragDone!(
        DropDoneDetails(
          files: [DropItemDirectory('C:/x/Visa', const [], name: 'Visa')],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Folders can’t be uploaded: open the folder and drop the files in '
          'it.',
        ),
        findsOneWidget,
      );
      expect(drive.uploads(), isEmpty);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the record, the timeline, the
  // Expiring soon list and a drop.
  for (final (mode, size, scale, brightness) in [
    ('desktop', const Size(1440, 1000), 1.0, Brightness.light),
    ('tablet-portrait-dark', const Size(720, 1152), 1.15, Brightness.dark),
    ('phone', const Size(390, 844), 1.0, Brightness.light),
    ('hi-res', const Size(3000, 2000), 1.0, Brightness.light),
  ]) {
    testWidgets('pictures at $mode', skip: !capture, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-batchH-$name.png'),
      );
      StudentDriveFiles.debugDrop = true;
      final container = await pump(
        tester,
        size: size,
        brightness: brightness,
        text: scale,
      );
      container
          .read(revenueRepositoryProvider)
          .add(
            _today.subtract(const Duration(days: 9)),
            2500000,
            note: 'M-Pesa · Doreen Kiptoo',
            purpose: 'Tuition deposit',
          );
      container.read(dataVersionProvider.notifier).bump();
      await tester.pumpAndSettle();
      final soon = find.byKey(const ValueKey('students-expiring'));
      await tester.ensureVisible(soon);
      await tester.pumpAndSettle();
      await tester.tap(soon);
      await tester.pumpAndSettle();
      await shot('expiring');
      await open(tester, 'recAAA');
      // (In larger letters what's further down isn't built yet.)
      final page = find
          .ancestor(
            of: find.byKey(const ValueKey('student-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final top = tester.state<ScrollableState>(page);
      Future<void> down(Finder to) async {
        for (var i = 0; i < 40 && to.evaluate().isEmpty; i++) {
          top.position.jumpTo(top.position.pixels + 200);
          await tester.pump();
        }
        await tester.ensureVisible(to);
      }

      final docs = find.byKey(const ValueKey('student-documents'));
      await down(docs);
      await tester.pumpAndSettle();
      await shot('documents');
      await tester.tap(find.byKey(const ValueKey('student-document-1')));
      await tester.pumpAndSettle();
      await shot('document-editor');
      // (On a phone it's a page, with an arrow back.)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      top.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('student-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      await shot('timeline');
      await tester.ensureVisible(find.byKey(const ValueKey('student-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      await down(find.byKey(const ValueKey('student-drive')));
      await tester.pumpAndSettle();
      tester
          .widget<DropTarget>(find.byKey(const ValueKey('drive-drop')))
          .onDragEntered!(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      await shot('drive-drop');
      final gate = Completer<void>();
      drive.hold = gate.future;
      tester
          .widget<DropTarget>(find.byKey(const ValueKey('drive-drop')))
          .onDragDone!(
        DropDoneDetails(
          files: [
            DropItemFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              path: ['drop', 'offer-letter.pdf'].join(Platform.pathSeparator),
              length: 3,
            ),
            DropItemFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              path: ['drop', 'coe.pdf'].join(Platform.pathSeparator),
              length: 3,
            ),
            DropItemFile.fromData(
              Uint8List.fromList([1]),
              path: ['drop', 'install.exe'].join(Platform.pathSeparator),
              length: 1,
            ),
          ],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('drive-sending')));
      await tester.pump();
      await shot('drive-uploading');
      gate.complete();
      drive.hold = null;
      await tester.pumpAndSettle();
    });
  }
}

/// A dropped file of 3 GB: its length is known; reading it is a failure.
class _Huge extends DropItemFile {
  _Huge()
    : super.fromData(
        Uint8List(0),
        path: ['drop', 'backup.iso.zip'].join(Platform.pathSeparator),
        length: 3 * 1024 * 1024 * 1024,
      );

  bool read = false;

  @override
  Future<Uint8List> readAsBytes() {
    read = true;
    throw StateError('read a 3 GB file');
  }
}

/// The signed-in person, changed by the test.
class _User extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'admin',
    fullName: 'Admin',
    role: UserRole.admin,
  );

  void become(AppUser u) => state = u;
}
