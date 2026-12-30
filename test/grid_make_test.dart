import 'dart:convert';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/grid_edits.dart';
import 'package:client_tracker/services/grid_make.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart';
import 'test_helpers.dart';

/// Making a table in the app (docs/tables.md): blank, from rows or like
/// another; what Airtable answers; renaming, deleting and sharing it.
void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  Map<String, Object?> asked(FakeGrid c, [int i = 0]) =>
      (c.sent('grid_table_make').elementAt(i)['p']! as Map).cast();

  group('reading rows', () {
    test('commas, semicolons or tabs; quotes; the mark at the start', () {
      expect(gridFromCsv('\uFEFFa,b\r\n"x, ""y""\nz",2'), [
        ['a', 'b'],
        ['x, "y"\nz', '2'],
      ]);
      expect(gridFromCsv('a;b\n1,5;2'), [
        ['a', 'b'],
        ['1,5', '2'],
      ]);
      // Empty lines and columns are left out, and rows made as long.
      expect(gridRowsOf('a\t\tb\n\n1\n'), [
        ['a', 'b'],
        ['1', ''],
      ]);
      expect(gridRowsOf('  \n '), isEmpty);
    });

    test('one column copied keeps its commas, unless they divide it', () {
      const names = 'Name\nDoe, Ellis\nTori';
      expect(gridCommas(names), isFalse);
      expect(gridRowsOf(names), [
        ['Name'],
        ['Doe, Ellis'],
        ['Tori'],
      ]);
      const both = 'Doe, Ellis\nDoe, Tori';
      expect(gridCommas(both), isTrue);
      expect(gridRowsOf(both).first, hasLength(2));
      expect(gridRowsOf(both, commas: false), [
        ['Doe, Ellis'],
        ['Doe, Tori'],
      ]);
      // A file's lines may be of any length.
      expect(gridRowsOfFile('a,b\n1').last, ['1', '']);
    });

    test('money with a dot after its currency', () {
      final f = GridField(
        id: 1,
        name: 'Paid',
        type: GridType.money,
        options: {'currency': 'KSh'},
      );
      for (final v in ['Ksh. 5,000', 'KSh.5000', 'ksh 5000', '5,000.00']) {
        expect(gridParse(f, v), 5000, reason: v);
      }
      expect(gridParse(f, 'KSh 0.50'), .5);
    });

    test('Excel: days, numbers and formulas; sheets with nothing left out', () {
      final book = Excel.createExcel();
      final s = book['People'];
      s.appendRow([TextCellValue('Name'), TextCellValue('Day')]);
      s.appendRow([
        TextCellValue('Ellis'),
        const DateCellValue(year: 2027, month: 1, day: 5),
        const DoubleCellValue(3),
        const DoubleCellValue(2.5),
        const BoolCellValue(true),
        const FormulaCellValue('A1+1'),
      ]);
      final read = gridFromExcel(book.encode()!);
      expect(read.sheets.keys, ['People']);
      final row = read.sheets['People']![1];
      expect(row.take(4), ['Ellis', '2027-01-05', '3', '2.5']);
      expect(read.formulas, 1);
    });

    test('what a column holds', () {
      for (final (values, type) in [
        (['1', '2,500', '-3.5'], GridType.number),
        (['KSh 1,200', 'KSh 50'], GridType.money),
        (['007', '012'], GridType.text),
        (['0712 345 678', '+254 700 000000'], GridType.phone),
        (['1234567890123456'], GridType.text),
        (['ellis@example.com', ''], GridType.email),
        (['5/1/2027', '22 Dec 2026'], GridType.date),
        (['2027-01-05T09:30:00', '2027-01-06'], GridType.datetime),
        (['Yes', 'no', ''], GridType.checkbox),
        (['Open', 'Done', 'open', 'Done'], GridType.choice),
        (['Ellis', 'Devon', 'Tori', 'Jem'], GridType.text),
        (['one\ntwo'], GridType.longText),
        (['', ''], GridType.text),
      ]) {
        expect(gridGuess(values), type, reason: '$values');
      }
    });

    test('names from the first row, told apart; without one they get their '
        'own; what doesn’t fit is counted and left empty', () {
      final rows = gridRowsOf('Name\tDay\tday\nEllis\t5/1/2027\tx\nTori\t\ty');
      expect(gridHeaded(gridRowsOf('Name\tDay\nEllis\t5/1/2027')), isTrue);
      // The same twice could be a record: it's for the person to say.
      expect(gridHeaded(rows), isFalse);
      final d = gridDraft(rows, headed: true);
      expect(d.map((x) => x.name), ['Name', 'Day', 'day 2']);
      expect(d[1].type, GridType.date);
      expect(gridHeaded(gridRowsOf('Ellis\t5\nTori\t6')), isFalse);
      expect(
        gridDraft(
          gridRowsOf('Ellis\t5\nTori\t6'),
          headed: false,
        ).map((x) => x.name),
        ['Name', 'Field 2'],
      );
      d[2].type = GridType.number;
      expect(d[2].misfits, 2);
      final made = [
        for (final (i, x) in d.indexed)
          GridField(id: i + 1, name: x.name, type: x.type),
      ];
      final records = gridNewRows(d, made, most: 10);
      expect(records.map((r) => r.cells), [
        {'1': 'Ellis', '2': '2027-01-05'},
        {'1': 'Tori'},
      ]);
      expect(records.first.rec, matches(RegExp(r'^rec\w{14}$')));
      expect(gridNewRows(d, made, most: 1).length, 1);
      expect(gridMakeRef(), matches(RegExp(r'^[A-Za-z0-9]{16}$')));
    });
  });

  testWidgets('blank, from the end of the tabs: made in Airtable too, which '
      'is said first, and opened', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid();
    await pumpGrid(tester, db, cloud, role: UserRole.team);
    await tapKey(tester, 'tables-new');
    expect(byKey('grid-make-airtable'), findsOneWidget);
    await tapKey(tester, 'grid-make-go');
    expect(find.text('Give the table a name.'), findsOneWidget);
    expect(cloud.sent('grid_table_make'), isEmpty);
    await tester.enterText(byKey('grid-make-name'), 'Site visits');
    await tapKey(tester, 'grid-make-remove-3');
    await tapKey(tester, 'grid-make-go');
    final p = asked(cloud);
    expect((p['name'], p['where']), ('Site visits', 'airtable'));
    expect(
      [for (final f in p['fields']! as List) (f as Map)['type']],
      ['text', 'choice', 'date'],
    );
    expect(byKey('grid-make-dialog'), findsNothing);
    expect(byKey('tables-item-51'), findsOneWidget);
    expect(cloud.sent('grid_read').last['p_table'], 51);
    expect(find.textContaining('“Site visits” is ready.'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Airtable won’t allow it: said plainly, and made only in the '
      'app', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid()
      ..next['grid_table_make'] = [CloudException('airtable_table_denied')];
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'tables-new');
    await tester.enterText(byKey('grid-make-name'), 'Site visits');
    expect(byKey('grid-make-app'), findsNothing);
    await tapKey(tester, 'grid-make-go');
    expect(find.textContaining('schema.bases:write'), findsOneWidget);
    await tapKey(tester, 'grid-make-app');
    expect(asked(cloud, 1)['where'], 'app');
    expect(cloud.tables[51]!.airtable, isFalse);
    expect(byKey('grid-make-dialog'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('no answer: asked again with the same reference, and other '
      'refusals start afresh', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid()
      ..next['grid_table_make'] = [
        CloudException('table_name_taken'),
        {'unsure': true},
        CloudException('airtable_unsure'),
      ];
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'tables-new');
    await tester.enterText(byKey('grid-make-name'), 'Errands');
    await tapKey(tester, 'grid-make-go');
    expect(
      find.text('There is already a table with that name.'),
      findsOneWidget,
    );
    // Not a thing to get round.
    expect(byKey('grid-make-app'), findsNothing);
    await tester.enterText(byKey('grid-make-name'), 'Site visits');
    await tapKey(tester, 'grid-make-go');
    expect(byKey('grid-make-unsure'), findsOneWidget);
    await tapKey(tester, 'grid-make-go');
    expect(byKey('grid-make-unsure'), findsOneWidget);
    await tapKey(tester, 'grid-make-go');
    expect(byKey('grid-make-dialog'), findsNothing);
    final refs = [for (var i = 0; i < 4; i++) asked(cloud, i)['ref']];
    expect(refs[0], isNot(refs[1]));
    expect(refs.skip(1).toSet().length, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('from pasted rows: the fields are guessed, and the records '
      'added ten at a time; some may have arrived', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid()
      ..next['grid_rows_add'] = [10, CloudException('airtable_unsure')];
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'tables-new');
    await tapKey(tester, 'grid-make-rows');
    await tester.enterText(byKey('grid-make-name'), 'People');
    await tester.enterText(
      byKey('grid-make-paste'),
      [
        'No\tName\tState\tPaid',
        for (var i = 0; i < 25; i++)
          '${i + 1}\tEllis $i\t${i.isEven ? 'Open' : 'Done'}\tKSh ${i * 10}',
      ].join('\n'),
    );
    await tester.pumpAndSettle();
    expect(find.text('25 records'), findsOneWidget);
    await tapKey(tester, 'grid-make-name-by');
    await tester.tap(find.text('Name').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(byKey('grid-make-use-1'));
    await tapKey(tester, 'grid-make-use-1');
    await tapKey(tester, 'grid-make-go');
    final fields = (asked(cloud)['fields']! as List).cast<Map>();
    expect(fields.map((f) => (f['name'], f['type'])), [
      ('Name', 'text'),
      ('State', 'choice'),
      ('Paid', 'money'),
    ]);
    expect(byKey('grid-make-maybe'), findsOneWidget);
    expect(find.text('10 of 25 added'), findsOneWidget);
    await tapKey(tester, 'grid-make-skip');
    final sent = cloud.sent('grid_rows_add').toList();
    expect([for (final s in sent) (s['p_rows']! as List).length], [10, 10, 5]);
    final cells = ((sent.last['p_rows']! as List).last as Map)['cells']! as Map;
    expect(cells['5100'], 'Ellis 24');
    expect(cells['5101'], startsWith('o1-'));
    expect(cells['5102'], 240);
    expect(find.textContaining('10 to check'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a field’s name is typed without losing the box, commas can be '
      'kept, and closing asks first', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpGrid(tester, db, FakeGrid());
    await tapKey(tester, 'tables-new');
    await tapKey(tester, 'grid-make-rows');
    await tester.enterText(
      byKey('grid-make-paste'),
      'Doe, Ellis\nDoe, Tori\nDoe, Jem',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(byKey('grid-make-commas'));
    await tapKey(tester, 'grid-make-commas');
    expect(byKey('grid-make-use-1'), findsNothing);

    final box = find.widgetWithText(TextFormField, 'Name of the field').last;
    await tester.ensureVisible(box);
    await tester.tap(box);
    await tester.pumpAndSettle();
    for (final text in ['B', 'Bu', 'Bud']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isTrue);
    }
    await tester.pumpAndSettle();
    expect(find.text('Bud'), findsOneWidget);

    await tapKey(tester, 'grid-make-cancel');
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(byKey('grid-make-dialog'), findsOneWidget);
    await tapKey(tester, 'grid-make-cancel');
    await tapKey(tester, 'grid-make-leave');
    expect(byKey('grid-make-dialog'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('like another table: what wasn’t copied is said', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid();
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'tables-new');
    await tapKey(tester, 'grid-make-copy');
    await tester.enterText(byKey('grid-make-name'), 'Errands 2');
    await tapKey(tester, 'grid-make-go');
    expect(find.text('Choose the table to copy.'), findsOneWidget);
    await tapKey(tester, 'grid-make-copy-of');
    await tester.tap(find.text('Errands').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-make-go');
    expect(asked(cloud)['copy_of'], 1);
    expect(asked(cloud).containsKey('fields'), isFalse);
    expect(find.textContaining('Not copied: Peer.'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('who may not make one, or an older online database: no button', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpGrid(tester, db, FakeGrid()..make = false);
    expect(byKey('tables-new'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpGrid(tester, db, FakeGrid()..knows = false);
    expect(byKey('tables-new'), findsNothing);
    await tapKey(tester, 'grid-more');
    expect(byKey('grid-table-rename'), findsNothing);
    expect(byKey('grid-access'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renamed and deleted by who manages it, put back by an admin '
      'under another name', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid();
    cloud.tables[2] = FakeTable(2, 'Visits', cloud.tables[1]!.fields);
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'tables-item-2');
    await tapKey(tester, 'grid-more');
    await tapKey(tester, 'grid-table-rename');
    await tester.enterText(byKey('grid-table-name'), 'Site visits');
    await tapKey(tester, 'grid-table-save');
    expect(cloud.tables[2]!.name, 'Site visits');
    expect(find.text('Site visits'), findsWidgets);

    await tapKey(tester, 'grid-more');
    await tapKey(tester, 'grid-table-delete');
    await tapKey(tester, 'grid-table-delete-yes');
    expect(cloud.tables[2]!.archived, isTrue);
    expect(byKey('tables-item-2'), findsNothing);

    // Another took its name.
    cloud.tables[3] = FakeTable(3, 'Site visits', cloud.tables[1]!.fields);
    await tapKey(tester, 'tables-new');
    await tapKey(tester, 'grid-make-cancel');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    await container.read(gridTablesProvider.notifier).refresh();
    await tester.pumpAndSettle();
    await tapKey(tester, 'tables-all');
    await tapKey(tester, 'tables-all-deleted');
    await tapKey(tester, 'grid-table-back-2');
    await tester.enterText(byKey('grid-table-name'), 'Old visits');
    await tapKey(tester, 'grid-table-save');
    expect(cloud.tables[2]!.archived, isFalse);
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    expect(byKey('tables-item-2'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('one in Airtable isn’t renamed or deleted here; its maker '
      'shares it to view and edit', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(airtable: true);
    cloud.tables[1]!.share = true;
    await pumpGrid(tester, db, cloud, role: UserRole.team);
    await tapKey(tester, 'grid-more');
    expect(byKey('grid-table-rename'), findsNothing);
    expect(byKey('grid-table-delete'), findsNothing);
    await tapKey(tester, 'grid-access');
    // Their own line stays.
    final mine = tester.widget<IconButton>(
      byKey('grid-access-remove-person-1'),
    );
    expect(mine.onPressed, isNull);
    await tapKey(tester, 'grid-access-add');
    await tapKey(tester, 'grid-who-person-2');
    await tapKey(tester, 'grid-who-done');
    await tapKey(tester, 'grid-access-level-person-2');
    expect(find.text('Can view'), findsWidgets);
    expect(find.text('Can manage'), findsOneWidget);
    await tester.tap(find.text('Can view').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-access-save');
    expect(
      jsonEncode(cloud.sent('grid_access_set').single['p_rules']),
      '[{"user":1,"level":3},{"user":2,"level":1}]',
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone: from the list of tables', (tester) async {
    final cloud = FakeGrid();
    cloud.tables[2] = FakeTable(2, 'Visits', cloud.tables[1]!.fields);
    await pumpGrid(tester, db, cloud, size: const Size(375, 812));
    await tapKey(tester, 'tables-new');
    await tester.enterText(byKey('grid-make-name'), 'Site visits');
    await tapKey(tester, 'grid-make-go');
    expect(byKey('grid-title'), findsOneWidget);
    expect(cloud.tables.length, 3);
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures of making at $mode', skip: !captureShots, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-make-$name.png'),
      );
      final cloud = FakeGrid()
        ..next['grid_table_make'] = [CloudException('airtable_table_denied')]
        ..next['grid_rows_add'] = [CloudException('airtable_unsure')];
      cloud.tables[2] = FakeTable(2, 'Visits', cloud.tables[1]!.fields);
      await pumpGrid(
        tester,
        db,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      await shot('tabs');
      await tapKey(tester, 'tables-new');
      await shot('blank');
      await tester.enterText(byKey('grid-make-name'), 'Site visits');
      await tapKey(tester, 'grid-make-go');
      await shot('refused');
      await tapKey(tester, 'grid-make-copy');
      await shot('copy');
      await tapKey(tester, 'grid-make-rows');
      await tester.enterText(
        byKey('grid-make-paste'),
        [
          'Name\tState\tPaid\tDay',
          for (var i = 0; i < 25; i++)
            'Ellis $i\t${i.isEven ? 'Open' : 'Done'}\tKSh ${i * 10}\t5/1/2027',
        ].join('\n'),
      );
      await tester.pumpAndSettle();
      await shot('rows');
      await tapKey(tester, 'grid-make-go');
      await shot('adding');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
