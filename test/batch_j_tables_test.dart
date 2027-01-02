import 'dart:async';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/applications/applications_screen.dart';
import 'package:client_tracker/screens/applications/applications_table.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/screens/students/students_table.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/edit_queue.dart' show EditWaiting;
import 'package:client_tracker/services/favourites_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/table_copy.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/bulk_progress.dart';
import 'package:client_tracker/widgets/table_columns.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

/// Batch J: the tables' Columns, changing many students at once, Copy as
/// a table, and stars (favourites) on clients and applications.

class _Me extends CurrentUserNotifier {
  _Me(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;

  void become(AppUser u) => state = u;
}

AppUser _tori({Set<String> blocked = const {}}) => AppUser(
  id: 15,
  username: 'tori',
  fullName: 'Tori Wambui',
  role: UserRole.team,
  blocked: blocked,
);

/// The online favourites: kept here; [fail] refuses every change.
class _FavCloud {
  final saved = <Favourite>{};
  final sets = <(String, String, bool)>[];
  Object? fail;
  Completer<void>? hold;

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    switch (name) {
      case 'favourites_list':
        return [
          for (final f in saved) {'kind': f.kind.code, 'ref': f.ref},
        ];
      case 'favourite_set':
        await hold?.future;
        if (fail != null) throw fail!;
        final kind = FavouriteKind.fromCode(p!['p_kind'])!;
        final f = (kind: kind, ref: '${p['p_ref']}');
        sets.add((kind.code, f.ref, p['p_on'] == true));
        p['p_on'] == true ? saved.add(f) : saved.remove(f);
        return {'on': p['p_on'], 'count': saved.length};
    }
    throw StateError('unexpected $name');
  }
}

/// What students_read sends Tori: her two in full, Jem's one by name.
Map<String, Object?> _read() => {
  'version': 'v1',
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
    {'name': 'Visa lodge date', 'type': 'date'},
  ],
  'shared': <String>[],
  'me': 15,
  'sees_all': false,
  'manages': false,
  'finished': 0,
  'finished_mine': 0,
  'students': [
    {
      'id': 'r1',
      'n': 'Doreen Kiptoo',
      's': 'Ongoing',
      'd': 'Visa',
      'c': 'Tori',
      'u': 15,
      'f': 1,
      'x': {
        'Notes': 'Tori-01/12/2026-started IELTS\nclasses.',
        'Whatsapp': true,
        'Visa lodge date': '2026-11-03',
      },
    },
    {
      'id': 'r2',
      'n': 'Ivy Bungei',
      's': 'Ongoing',
      'd': 'Visa',
      'c': 'Tori',
      'u': 15,
      'f': 1,
      'x': {'Notes': 'Visa granted.'},
    },
    {
      'id': 'r3',
      'n': 'Brian Otieno',
      's': 'On hold',
      'd': 'Refund',
      'c': 'Jem',
      'u': 11,
    },
  ],
};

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

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  group('columns', () {
    const table = ['Student name', 'Status', 'Department', 'Note', 'Visa'];

    test('arranged order, hidden ones, new columns, the name pinned', () {
      expect(
        ColumnLayout.standard.visible(table, pinned: 'Student name'),
        table,
      );
      const l = ColumnLayout(
        order: ['Note', 'Student name', 'Gone', 'Status', 'Department'],
        hidden: {'Department', 'Student name'},
      );
      // The name first and shown whatever was saved; a column the table
      // no longer has is left out; one it gained (Visa) follows the one
      // before it in the table's order.
      expect(l.arrange(table, pinned: 'Student name'), [
        'Student name',
        'Note',
        'Visa',
        'Status',
        'Department',
      ]);
      expect(l.visible(table, pinned: 'Student name'), [
        'Student name',
        'Note',
        'Visa',
        'Status',
      ]);
      // Everything hidden still leaves the name.
      final none = ColumnLayout(hidden: table.toSet());
      expect(none.visible(table, pinned: 'Student name'), ['Student name']);
      // Saved and read back; nonsense reads as the standard layout.
      final back = ColumnLayout.decode(l.encode());
      expect(back.order, l.order);
      expect(back.hidden, l.hidden);
      expect(ColumnLayout.decode('{not json').isStandard, isTrue);
    });

    test('kept per person on this device, and reset', () {
      ProviderContainer as(AppUser? user) {
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            if (user != null) currentUserProvider.overrideWith(() => _Me(user)),
          ],
        );
        addTearDown(c.dispose);
        return c;
      }

      final tori = as(_tori());
      tori
          .read(columnLayoutProvider('students').notifier)
          .set(const ColumnLayout(order: ['Status'], hidden: {'Department'}));
      // Opened again (another day): as she left it.
      final again = as(_tori());
      expect(again.read(columnLayoutProvider('students')).hidden, {
        'Department',
      });
      // Someone else on the same computer, and the other table: their own.
      final jem = as(
        const AppUser(
          id: 11,
          username: 'jem',
          fullName: 'Jem',
          role: UserRole.team,
        ),
      );
      expect(jem.read(columnLayoutProvider('students')).isStandard, isTrue);
      expect(
        again.read(columnLayoutProvider('applications')).isStandard,
        isTrue,
      );
      // Reset: the table's own again, and nothing kept.
      again.read(columnLayoutProvider('students').notifier).reset();
      expect(
        as(_tori()).read(columnLayoutProvider('students')).isStandard,
        isTrue,
      );
    });
  });

  group('copy as a table', () {
    test(
      'tab-separated with a heading row; tabs, breaks and formulas made safe',
      () {
        expect(
          tableToTsv(
            ['Name', 'Note'],
            [
              ['Ana', 'line one\r\nline two'],
              ['=SUM(A1)', 'tab\there'],
              ['"Quoted" start', '5" screen'],
              ['- called', ''],
            ],
          ),
          'Name\tNote\n'
          'Ana\t"line one\nline two"\n'
          "'=SUM(A1)\ttab here\n"
          '"""Quoted"" start"\t5" screen\n'
          "'- called\t",
        );
        expect(copiedRows(1), 'Copied 1 row');
        expect(copiedRows(12), 'Copied 12 rows');
      },
    );

    test('students: the columns shown, in their order, dates as dates', () {
      final data = StudentsData.fromJson(_read());
      final r1 = data.students.first;
      final standard = studentsTableCopy(
        data,
        shown: data.students,
        chosen: [r1],
        showContact: true,
      );
      expect(standard.headers, [
        'Student name',
        'Status',
        'Department',
        'Contact person',
        'Latest note',
        'Whatsapp',
        'Visa lodge date',
      ]);
      expect(standard.rows.single, [
        'Doreen Kiptoo',
        'Ongoing',
        'Visa',
        'Tori',
        'Tori-01/12/2026-started IELTS\nclasses.',
        'Yes',
        '2026-11-03',
      ]);
      final arranged = studentsTableCopy(
        data,
        shown: data.students,
        chosen: [r1, data.students.last],
        showContact: false,
        layout: const ColumnLayout(
          order: ['Visa lodge date', 'Status'],
          hidden: {'Latest note', 'Whatsapp', 'Department'},
        ),
      );
      expect(arranged.headers, ['Student name', 'Visa lodge date', 'Status']);
      // Jem's student: only what Tori may see of them.
      expect(arranged.rows.last, ['Brian Otieno', '', 'On hold']);
    });

    test('applications: the columns shown, in their order', () {
      const a = Application(
        id: 1,
        key: 'amina test',
        student: 'Amina Test',
        rto: 'WAIFS',
        country: 'Australia',
        status: 'Statement building',
        todo: 'Call\nback',
      );
      final t = applicationsTableCopy(
        [a],
        layout: const ColumnLayout(
          order: ['Status'],
          hidden: {
            'RTO name',
            'Doc submit date',
            'App submitted date',
            'Offer letter received date',
            'COE / CAS issue date',
            'Assignee',
            'Follow up update',
          },
        ),
      );
      // Columns the saved order doesn't name stay beside their neighbour
      // in the table's own order (Country after RTO name, before Status).
      expect(t.headers, ['Student name', 'Country', 'Status', 'To do list']);
      expect(
        tableToTsv(t.headers, t.rows).split('\n').skip(1).join('\n'),
        'Amina Test\tAustralia\tStatement building\t"Call\nback"',
      );
    });
  });

  test(
    'many at once: done, waiting offline and refused, counted apart',
    () async {
      final seen = <int>[];
      final o = await runBulk<int>(
        [1, 2, 3, 4],
        apply: (i) async {
          if (i == 2) throw const EditWaiting();
          if (i == 3) throw CloudException('not_allowed');
        },
        describe: (e) => 'why: $e',
        onProgress: (n, total) {
          expect(total, 4);
          seen.add(n);
        },
      );
      expect(seen, [1, 2, 3, 4]);
      expect(o.done, 2);
      expect(o.waiting, 1);
      expect(o.failed, [(3, 'why: not_allowed')]);
      expect(o.total, 4);
      expect(o.allDone, isFalse);
    },
  );

  group('favourites', () {
    late _FavCloud cloud;
    ProviderContainer make() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          currentUserProvider.overrideWith(() => _Me(_tori())),
          favouritesAvailableProvider.overrideWithValue(true),
          favouritesServiceProvider.overrideWithValue(
            FavouritesService(cloud.call),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    setUp(() => cloud = _FavCloud());

    test(
      'a star shows at once, goes online, and goes back if refused',
      () async {
        cloud.saved.add((kind: FavouriteKind.client, ref: 'r1'));
        final c = make();
        expect(await c.read(favouritesProvider.future), {
          (kind: FavouriteKind.client, ref: 'r1'),
        });
        final favs = c.read(favouritesProvider.notifier);

        cloud.hold = Completer();
        final going = favs.toggle(FavouriteKind.application, 'amina test');
        // Shown before the online database answers.
        expect(c.read(favouriteRefsProvider(FavouriteKind.application)), {
          'amina test',
        });
        cloud.hold!.complete();
        expect(await going, isTrue);
        expect(cloud.sets, [('application', 'amina test', true)]);

        // Refused: put back, and the reason comes out.
        cloud.hold = null;
        cloud.fail = CloudException('too_many');
        await expectLater(
          favs.toggle(FavouriteKind.client, 'r2'),
          throwsA(isA<CloudException>()),
        );
        expect(c.read(favouriteRefsProvider(FavouriteKind.client)), {'r1'});
        cloud.fail = const SocketException('offline');
        await expectLater(
          favs.set(FavouriteKind.client, 'r1', false),
          throwsA(isA<SocketException>()),
        );
        expect(c.read(favouriteRefsProvider(FavouriteKind.client)), {'r1'});
        expect(
          describeFavouriteError(CloudException('too_many')),
          contains('500'),
        );

        // Refused after someone else signed in: their stars stay as they are.
        cloud.fail = null;
        cloud.hold = Completer();
        final late = favs.set(FavouriteKind.client, 'r1', false);
        final failed = expectLater(late, throwsA(isA<CloudException>()));
        (c.read(currentUserProvider.notifier) as _Me).become(
          const AppUser(
            id: 16,
            username: 'jem',
            fullName: 'Jem Achieng',
            role: UserRole.team,
          ),
        );
        cloud.saved.clear();
        expect(await c.read(favouritesProvider.future), isEmpty);
        cloud.fail = CloudException('too_many');
        cloud.hold!.complete();
        await failed;
        expect(c.read(favouriteRefsProvider(FavouriteKind.client)), isEmpty);
        cloud.hold = null;

        // Pages and reports star the same way (the menu uses them).
        cloud.fail = null;
        await favs.toggle(FavouriteKind.page, 'students');
        expect(favs.isStarred(FavouriteKind.page, 'students'), isTrue);
        expect(favs.isStarred(FavouriteKind.report, 'students'), isFalse);
      },
    );

    test(
      'kept on this device: shown at once next time, even offline',
      () async {
        cloud.saved.add((kind: FavouriteKind.client, ref: 'r2'));
        final first = make();
        await first.read(favouritesProvider.future);
        // Offline now (another day): the list can't be read, the copy
        // kept here shows.
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            currentUserProvider.overrideWith(() => _Me(_tori())),
            favouritesAvailableProvider.overrideWithValue(true),
            favouritesServiceProvider.overrideWithValue(
              FavouritesService(
                (name, [p]) async => throw const SocketException('x'),
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        expect(await c.read(favouritesProvider.future), {
          (kind: FavouriteKind.client, ref: 'r2'),
        });
      },
    );

    test('nobody signed in: no stars, nothing asked', () async {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          favouritesServiceProvider.overrideWithValue(
            FavouritesService((name, [p]) async => throw StateError(name)),
          ),
        ],
      );
      addTearDown(c.dispose);
      expect(await c.read(favouritesProvider.future), isEmpty);
    });

    test('starred first keeps each part in its order', () {
      expect(starredFirst(['a', 'b', 'c', 'd'], {'c', 'a'}, (s) => s), [
        'a',
        'c',
        'b',
        'd',
      ]);
      expect(starredFirst(['b', 'a'], const {}, (s) => s), ['b', 'a']);
    });
  });

  // ---- The Student tracker page -------------------------------------------

  late List<(String, Map<String, Object?>?)> calls;
  late _FavCloud favCloud;
  late Set<String> refuse;
  String? clipboard;

  Future<ProviderContainer> pumpStudents(
    WidgetTester tester, {
    Set<String> blocked = const {},
    Size size = const Size(1400, 1600),
    Brightness brightness = Brightness.light,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calls = [];
    favCloud = _FavCloud();
    refuse = {};
    clipboard = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    final service = StudentsService((name, [p]) async {
      calls.add((name, p));
      switch (name) {
        case 'students_read':
          return _read();
        case 'students_notes':
          return <String, Object?>{};
        case 'students_update':
          if (refuse.contains(p!['p_id'])) {
            throw CloudException('airtable_bad_value');
          }
          return {'notes': ''};
      }
      return <String, Object?>{};
    });
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        currentUserProvider.overrideWith(() => _Me(_tori(blocked: blocked))),
        studentsProvider.overrideWithValue(service),
        favouritesAvailableProvider.overrideWithValue(true),
        favouritesServiceProvider.overrideWithValue(
          FavouritesService(favCloud.call),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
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
    // Everyone's: Jem's student too.
    await tester.tap(find.text('All students').first);
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('status for many: asked with a count, those she can’t change '
      'left out, one refused and kept chosen', (tester) async {
    await pumpStudents(tester);
    await tap(tester, 'students-select-mode');
    for (final id in ['r1', 'r2', 'r3']) {
      await tap(tester, 'student-$id');
    }
    expect(find.text('3 chosen'), findsOneWidget);

    refuse = {'r2'};
    await tap(tester, 'bulk-status');
    expect(find.text('Status for 2 students'), findsOneWidget);
    await tap(tester, 'choice-On hold');
    expect(find.text('Change status for 2 students?'), findsOneWidget);
    expect(
      find.text('1 student you don’t look after is left out.'),
      findsOneWidget,
    );
    await tap(tester, 'bulk-confirm-go');

    // One went to Airtable, one was refused: said which and why.
    expect(find.byKey(const ValueKey('bulk-problems')), findsOneWidget);
    expect(find.text('1 of 2 not changed'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('bulk-problems')),
        matching: find.textContaining('Ivy Bungei'),
      ),
      findsOneWidget,
    );
    expect(find.text('1 changed.'), findsOneWidget);
    await tap(tester, 'bulk-problems-ok');
    final sent = [
      for (final c in calls)
        if (c.$1 == 'students_update') c.$2,
    ];
    expect(sent, [
      {'p_id': 'r1', 'p_status': 'On hold'},
      {'p_id': 'r2', 'p_status': 'On hold'},
    ]);
    // The refused one stays chosen, to try again; the list was read again.
    expect(find.text('1 chosen'), findsOneWidget);
    expect(calls.where((c) => c.$1 == 'students_read').length, 2);
  });

  testWidgets('a step date for many, and Copy as a table (Ctrl+C too)', (
    tester,
  ) async {
    await pumpStudents(tester);
    await tap(tester, 'students-select-mode');
    await tap(tester, 'student-r1');
    await tap(tester, 'student-r2');

    await tap(tester, 'bulk-step');
    await tap(tester, 'bulk-step-Visa lodge date');
    // The date picker: today.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Set Visa lodge date for 2 students?'), findsOneWidget);
    expect(find.textContaining('1 already has another date'), findsOneWidget);
    await tap(tester, 'bulk-confirm-go');
    expect(find.byKey(const ValueKey('bulk-problems')), findsNothing);
    final now = DateTime.now();
    final iso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    expect(
      [
        for (final c in calls)
          if (c.$1 == 'students_update') c.$2,
      ],
      [
        {
          'p_id': 'r1',
          'p_steps': {'Visa lodge date': iso},
        },
        {
          'p_id': 'r2',
          'p_steps': {'Visa lodge date': iso},
        },
      ],
    );
    // All went: no longer choosing.
    expect(find.byKey(const ValueKey('bulk-bar')), findsNothing);

    await tap(tester, 'students-select-mode');
    await tap(tester, 'student-r3');
    await tap(tester, 'student-r1');
    await tap(tester, 'bulk-copy');
    // In the page's order (grouped by status: Ongoing, then On hold).
    expect(
      clipboard,
      'Student name\tStatus\tDepartment\tContact person\tLatest note\t'
      'Whatsapp\tVisa lodge date\n'
      'Doreen Kiptoo\tOngoing\tVisa\tTori\t'
      '"Tori-01/12/2026-started IELTS\nclasses."\tYes\t2026-11-03\n'
      'Brian Otieno\tOn hold\tRefund\tJem\t\t\t',
    );
    expect(find.text('Copied 2 rows'), findsOneWidget);

    clipboard = null;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(clipboard, startsWith('Student name\t'));
  });

  testWidgets('rights: no changing or copying when taken away', (tester) async {
    await pumpStudents(tester, blocked: {'edit_students', 'export_students'});
    // Stars are still theirs: choosing is there for those.
    await tap(tester, 'students-select-mode');
    await tap(tester, 'student-r1');
    for (final k in ['bulk-status', 'bulk-step', 'bulk-copy', 'bulk-excel']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    expect(find.byKey(const ValueKey('bulk-star')), findsOneWidget);
    // Ctrl+C copies nothing.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(clipboard, isNull);
  });

  testWidgets('stars: on rows, starred first, the Starred filter, and a '
      'refused star goes back', (tester) async {
    final c = await pumpStudents(tester);
    // Ivy starred: first in her group.
    await tap(tester, 'star-client-r2');
    expect(favCloud.saved, {(kind: FavouriteKind.client, ref: 'r2')});
    final doreen = tester.getTopLeft(find.byKey(const ValueKey('student-r1')));
    final ivy = tester.getTopLeft(find.byKey(const ValueKey('student-r2')));
    expect(ivy.dy, lessThan(doreen.dy));
    // Starred first off: the tracker's order again.
    await tap(tester, 'students-starred-first');
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('student-r2'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('student-r1'))).dy,
      ),
    );
    // Only the starred ones.
    await tap(tester, 'students-starred');
    expect(find.byKey(const ValueKey('student-r2')), findsOneWidget);
    expect(find.byKey(const ValueKey('student-r1')), findsNothing);
    await tap(tester, 'students-starred');

    // Refused (the limit): the star goes back and it says why.
    favCloud.fail = CloudException('too_many');
    await tap(tester, 'star-client-r3');
    expect(c.read(favouriteRefsProvider(FavouriteKind.client)), {'r2'});
    expect(find.textContaining('You can star up to 500'), findsOneWidget);
  });

  testWidgets('Columns keeps what was arranged for columns not here now', (
    tester,
  ) async {
    const saved = ColumnLayout(
      order: ['Status', 'Contact person', 'Department'],
      hidden: {'Contact person', 'Department'},
    );
    ColumnLayout? got;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => got = await showColumnChooser(
              context,
              title: 'Columns',
              columns: const ['Name', 'Department', 'Status'],
              pinned: 'Name',
              layout: saved,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('columns-apply')));
    await tester.pumpAndSettle();
    expect(got?.order, saved.order);
    expect(got?.hidden, saved.hidden);
    // Reset clears those too.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('columns-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('columns-apply')));
    await tester.pumpAndSettle();
    expect(got?.isStandard, isTrue);
  });

  testWidgets('the table: Columns hides and moves, the name stays; choosing '
      'in the table', (tester) async {
    await pumpStudents(tester);
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('students-table-sort-Department')),
      findsOneWidget,
    );
    await tap(tester, 'students-columns');
    expect(find.byKey(const ValueKey('columns-dialog')), findsOneWidget);
    // The name can't be unticked.
    expect(
      tester
          .widget<Checkbox>(
            find.byKey(const ValueKey('columns-check-Student name')),
          )
          .onChanged,
      isNull,
    );
    await tap(tester, 'columns-check-Department');
    await tap(tester, 'columns-check-Latest note');
    expect(find.textContaining('5 of 7 shown'), findsOneWidget);
    await tap(tester, 'columns-apply');
    expect(
      find.byKey(const ValueKey('students-table-sort-Department')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('students-table-sort-Student name')),
      findsOneWidget,
    );

    // Choosing in the table; Copy has the columns shown.
    await tap(tester, 'students-select-mode');
    expect(find.byKey(const ValueKey('students-table')), findsOneWidget);
    await tap(tester, 'students-table-row-r2');
    await tap(tester, 'bulk-copy');
    expect(
      clipboard,
      'Student name\tStatus\tContact person\tWhatsapp\tVisa lodge date\n'
      'Ivy Bungei\tOngoing\tTori\t\t',
    );
    await tap(tester, 'bulk-done');

    // Reset to default: every column again.
    await tap(tester, 'students-columns');
    await tap(tester, 'columns-reset');
    expect(find.textContaining('7 of 7 shown'), findsOneWidget);
    await tap(tester, 'columns-apply');
    expect(
      find.byKey(const ValueKey('students-table-sort-Department')),
      findsOneWidget,
    );
  });

  // ---- Applications -------------------------------------------------------

  final sample = File('test/fixtures/applications_sample.csv')
      .readAsStringSync();

  Future<ProviderContainer> pumpApps(
    WidgetTester tester, {
    Size size = const Size(1500, 1100),
    Brightness brightness = Brightness.light,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    favCloud = _FavCloud();
    clipboard = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    ApplicationRepository(db).importCsv(sample);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        currentUserProvider.overrideWith(() => _Me(_tori())),
        favouritesAvailableProvider.overrideWithValue(true),
        favouritesServiceProvider.overrideWithValue(
          FavouritesService(favCloud.call),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(uiPrefProvider).set('applications.view', 'table');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(body: ApplicationsScreen(canUpload: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('applications table: Columns, choosing, Copy, stars and the '
      'Starred filter', (tester) async {
    final c = await pumpApps(tester);
    final apps = ApplicationRepository(db).all();
    final carol = apps.firstWhere((a) => a.student == 'Carol Example');
    final amina = apps.firstWhere((a) => a.student == 'Amina Test');

    await tap(tester, 'applications-columns');
    await tap(tester, 'columns-check-Country');
    await tap(tester, 'columns-apply');
    expect(find.byKey(const ValueKey('table-sort-Country')), findsNothing);

    // Star Carol: first in the table.
    await tap(tester, 'star-application-${carol.key}');
    expect(c.read(favouriteRefsProvider(FavouriteKind.application)), {
      carol.key,
    });
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'applications-table-row-',
          ),
    );
    expect(
      tester.widget(rows.first).key,
      ValueKey('applications-table-row-${carol.key}'),
    );

    // Only the starred.
    await tap(tester, 'applications-starred');
    expect(find.text('1 of 8 rows'), findsOneWidget);
    await tap(tester, 'applications-starred');

    // Choose two, copy them (in the table's order), star both.
    await tap(tester, 'applications-select-mode');
    await tap(tester, 'applications-table-row-${amina.key}');
    await tap(tester, 'applications-table-row-${carol.key}');
    expect(find.text('2 chosen'), findsOneWidget);
    await tap(tester, 'bulk-copy');
    final lines = clipboard!.split('\n');
    expect(lines.first.split('\t').take(3), [
      'Student name',
      'RTO name',
      'Doc submit date',
    ]);
    expect(
      lines[1],
      startsWith('Carol Example\tSchiller University\t2026-05-29'),
    );
    expect(lines.where((l) => l.startsWith('Amina Test\t')), hasLength(1));
    expect(find.text('Copied 2 rows'), findsOneWidget);
    // Applications come from Airtable: starred or copied here, not changed.
    expect(find.byKey(const ValueKey('bulk-status')), findsNothing);
    await tap(tester, 'bulk-star');
    expect(c.read(favouriteRefsProvider(FavouriteKind.application)), {
      carol.key,
      amina.key,
    });
    expect(find.text('Starred 1 application'), findsOneWidget);
  });

  // UI_REVIEW_CAPTURE=1: Columns, the bulk bar and its question, and
  // starred rows with the Starred filter, on both tables.
  for (final (mode, size, scale, brightness) in [
    ('desktop', const Size(1440, 1000), 1.0, Brightness.light),
    ('tablet-portrait-dark', const Size(720, 1152), 1.15, Brightness.dark),
    ('phone', const Size(390, 844), 1.0, Brightness.light),
    ('hi-res', const Size(3000, 2000), 1.0, Brightness.light),
  ]) {
    final wide = size.width >= 600;
    testWidgets('pictures of the student tables at $mode', skip: !capture, (
      tester,
    ) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../tool/shots/review/$mode-tables-students-$name.png',
        ),
      );
      await pumpStudents(
        tester,
        size: size,
        brightness: brightness,
        text: scale,
      );
      // A phone has the star in the student's details, and the narrow page
      // only the list.
      final star = find.byKey(const ValueKey('star-client-r2'));
      if (star.evaluate().isNotEmpty) await tap(tester, 'star-client-r2');
      final wide = find.text('Table').evaluate().isNotEmpty;
      if (wide) {
        await tester.tap(find.text('Table'));
        await tester.pumpAndSettle();
      }
      await shot('starred');
      if (wide) {
        await tap(tester, 'students-columns');
        await tap(tester, 'columns-check-Department');
        await shot('columns');
        await tap(tester, 'columns-apply');
      }
      if (!wide) {
        await tap(tester, 'students-more');
      }
      await tap(tester, 'students-select-mode');
      final page = find
          .descendant(
            of: find.byKey(const ValueKey('students-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final id in ['r1', 'r3']) {
        final row = find.byKey(
          ValueKey(wide ? 'students-table-row-$id' : 'student-$id'),
        );
        if (!wide) {
          await tester.scrollUntilVisible(row, 200, scrollable: page);
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
        }
        await tester.tap(row);
        await tester.pumpAndSettle();
      }
      if (!wide) {
        // The bar at the top of the page.
        tester.state<ScrollableState>(page).position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      await shot('bulk');
      await tap(tester, 'bulk-status');
      await tap(tester, 'choice-On hold');
      await shot('bulk-confirm');
      await tap(tester, 'bulk-confirm-go');
      final only = find.byKey(const ValueKey('students-starred'));
      if (only.evaluate().isEmpty) return;
      await tap(tester, 'students-starred');
      await shot('starred-filter');
    });

    if (wide) {
      testWidgets(
        'pictures of the applications table at $mode',
        skip: !capture,
        (tester) async {
          Future<void> shot(String name) => expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              '../tool/shots/review/$mode-tables-applications-$name.png',
            ),
          );
          await pumpApps(
            tester,
            size: size,
            brightness: brightness,
            text: scale,
          );
          final carol = ApplicationRepository(db)
              .all()
              .firstWhere((a) => a.student == 'Carol Example');
          await tap(tester, 'star-application-${carol.key}');
          await shot('starred');
          await tap(tester, 'applications-columns');
          await tap(tester, 'columns-check-Country');
          await shot('columns');
          await tap(tester, 'columns-apply');
          await tap(tester, 'applications-select-mode');
          await tap(tester, 'applications-table-row-${carol.key}');
          await shot('bulk');
          await tap(tester, 'bulk-done');
          await tap(tester, 'applications-starred');
          await shot('starred-filter');
        },
      );
    }
  }
}
