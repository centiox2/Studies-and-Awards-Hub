import 'dart:async';

import 'dart:io';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The caches and shortcuts added to make pages quicker must never show
/// out-of-date or different data.
void main() {
  group('applications list', () {
    test('is read again after any change, and callers get their own copy', () {
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      final repo = ApplicationRepository(db);
      repo.importCsv(
        File('test/fixtures/applications_sample.csv').readAsStringSync(),
      );
      final first = repo.all();
      expect(first, isNotEmpty);
      // A caller sorting or trimming its list doesn't change the next one.
      first.clear();
      expect(repo.all(), isNotEmpty);

      final before = repo.all().first;
      db.raw.execute(
        "UPDATE applications SET status = 'Visa lodged' "
        'WHERE id = ?;',
        [before.id],
      );
      expect(repo.all().first.status, 'Visa lodged');

      db.raw.execute('DELETE FROM applications;');
      expect(repo.all(), isEmpty);
    });

    test(
      'a list read inside a transaction that is rolled back isn\'t kept',
      () {
        final db = openInMemoryDatabase();
        addTearDown(db.close);
        final repo = ApplicationRepository(db);
        expect(repo.all(), isEmpty);
        db.raw.execute('BEGIN;');
        db.raw.execute(
          'INSERT INTO applications (app_key, student, updated_at) '
          "VALUES ('k', 'Rolled Back', 'now');",
        );
        expect(repo.all(), hasLength(1));
        db.raw.execute('ROLLBACK;');
        expect(repo.all(), isEmpty);
      },
    );

    test('dates read the same as before', () {
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      for (final (i, v) in [
        '2026-11-03',
        '2026-02-30', // not a real day: as DateTime.tryParse reads it
        '2026-11-03T10:15:00',
        'nonsense',
      ].indexed) {
        db.raw.execute(
          'INSERT INTO applications (app_key, student, doc_date, position, '
          "updated_at) VALUES (?, 's', ?, ?, 'now');",
          ['k$i', v, i],
        );
      }
      final dates = ApplicationRepository(db).all().map((a) => a.docDate);
      expect(dates, [
        DateTime.tryParse('2026-11-03'),
        DateTime.tryParse('2026-02-30'),
        DateTime.tryParse('2026-11-03T10:15:00'),
        null,
      ]);
    });
  });

  test('the newest activity is the same one, with its words', () {
    final today = DateTime(2026, 12, 3);
    final a = Application(
      id: 1,
      key: 'k',
      student: 'S',
      appDate: DateTime(2026, 11, 20),
      todo: '25/11/2026- Called the school\n01/11/2026- Docs in',
      followUp: 'Visa appointment 10/12/2026',
      updatedAt: DateTime(2026, 10, 1),
    );
    final last = ApplicationActivity.of(a, today)!;
    expect(last.day, DateTime(2026, 11, 25));
    expect(last.what, 'To do: 25/11/2026- Called the school');
    // The same day twice: the first one listed wins.
    final tie = ApplicationActivity.of(
      Application(
        id: 2,
        key: 'k2',
        student: 'S',
        offerDate: DateTime(2026, 11, 2),
        coeDate: DateTime(2026, 11, 2),
      ),
      today,
    )!;
    expect(tie.what, 'COE / CAS issued');
    expect(
      ApplicationActivity.of(
        const Application(id: 3, key: 'k3', student: 'S'),
        today,
      ),
      isNull,
    );
  });

  testWidgets('hidden pages are paused unless kept running', (tester) async {
    Widget app(String current) => MaterialApp(
      home: KeptPages<String>(
        current: current,
        keepRunning: const {'grid'},
        builder: (page) => Builder(
          key: ValueKey('page-$page'),
          builder: (context) => Text(
            '$page ${TickerMode.valuesOf(context).enabled ? 'on' : 'off'}',
          ),
        ),
      ),
    );
    await tester.pumpWidget(app('grid'));
    await tester.pumpWidget(app('list'));
    await tester.pumpWidget(app('other'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('grid on', skipOffstage: false), findsOneWidget);
    expect(find.text('list off', skipOffstage: false), findsOneWidget);
    expect(find.text('other on'), findsOneWidget);
  });

  testWidgets(
    'files dropped go only to the page showing, with no dialog over',
    (tester) async {
      late BuildContext top;
      Widget app(String current) => MaterialApp(
        home: KeptPages<String>(
          current: current,
          builder: (page) => Builder(
            builder: (context) {
              top = context;
              return Text(
                '$page ${PageActivity.takesDrops(context) ? 'on' : 'off'}',
              );
            },
          ),
        ),
      );
      await tester.pumpWidget(app('revenue'));
      expect(find.text('revenue on'), findsOne);
      await tester.pumpWidget(app('tasks'));
      await tester.pumpAndSettle();
      expect(find.text('revenue off', skipOffstage: false), findsOne);
      expect(find.text('tasks on'), findsOne);
      unawaited(
        showDialog<void>(context: top, builder: (_) => const AlertDialog()),
      );
      await tester.pumpAndSettle();
      expect(find.text('tasks off'), findsOne);
    },
  );

  testWidgets('past the limit, the page shown longest ago is dropped', (
    tester,
  ) async {
    Widget app(String current) => MaterialApp(
      home: KeptPages<String>(current: current, keep: 2, builder: Text.new),
    );
    for (final page in ['a', 'b', 'a', 'c']) {
      await tester.pumpWidget(app(page));
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('a', skipOffstage: false), findsOne);
    expect(find.text('b', skipOffstage: false), findsNothing);
    expect(find.text('c'), findsOne);
  });
}
