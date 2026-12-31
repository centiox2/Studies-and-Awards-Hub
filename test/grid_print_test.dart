import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/screens/tables/grid_print_dialog.dart';
import 'package:client_tracker/services/grid_print.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart';
import 'print_fonts_files.dart';
import 'test_helpers.dart';

/// Printing a table's view or one record (docs/tables.md).

/// A white dot, for a page.
final _dot = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/'
  'PchI7wAAAABJRU5ErkJggg==',
);

class _Output extends GridPrintOutput {
  final made = <(GridPrintJob, GridPrintLayout)>[];
  final did = <String>[];
  Object? fail;
  bool shows = true;
  int pages = 3;

  @override
  Future<GridPrinted> make(GridPrintJob job, GridPrintLayout layout) async {
    if (fail case final e?) throw e;
    made.add((job, layout));
    return (bytes: utf8.encode('%PDF'), pages: pages);
  }

  @override
  Stream<Uint8List> preview(Uint8List pdf, int pages) => shows
      ? Stream.fromIterable([for (var i = 0; i < pages; i++) _dot])
      : Stream.error(StateError('no pictures here'));

  @override
  Future<({bool print, bool share})> abilities() async =>
      (print: true, share: true);

  @override
  Future<void> print(Uint8List pdf, String name, GridPrintLayout l) async =>
      did.add('print $name ${l.paper.label}');
  @override
  Future<void> share(Uint8List pdf, String fileName) async =>
      did.add('share $fileName');
  @override
  Future<void> save(BuildContext c, Uint8List pdf, String fileName) async =>
      did.add('save $fileName');
}

GridData _data(FakeGrid cloud) => GridData.fromJson({
  'version': 1,
  'stamp': '1',
  'level': 3,
  'full': true,
  'source': 'app',
  'fields': cloud.tables[1]!.fields,
  'views': <Object>[],
  'rows': cloud.tables[1]!.rows,
});

void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  final at = DateTime(2027, 1, 14, 9, 5);
  GridPrintJob job(
    FakeGrid cloud, {
    List<({String label, GridChoice? choice, List<GridRow> rows})>? groups,
  }) {
    final data = _data(cloud);
    return gridPrintView(
      table: 'Errands',
      view: 'All records',
      about: const ['Status is any of To do'],
      by: 'Ellis Moss',
      at: at,
      columns: data.fields,
      widths: {for (final f in data.fields) f.id: 200},
      rows: data.rows,
      groups: groups,
      words: const GridWords(),
    );
  }

  test('what is printed: words, pale options, groups, and not without end', () {
    final cloud = FakeGrid(records: 6);
    final j = job(cloud);
    expect(j.rows.length, 6);
    expect(j.rows.first.cells!.first.text, 'Bank slip for Ellis');
    // A bright option is printed in its pale shade.
    final bright = gridPrintTag(const GridChoice('x', 'Done ', 'greenBright'));
    final pale = gridPrintTag(const GridChoice('x', 'Done', 'greenLight2'));
    expect(bright, pale);
    expect(j.rows[3].cells![1].tags.single, pale);
    expect(j.unprintable, isFalse);
    expect(j.fileName, 'Errands_All_records_2027-01-14.pdf');

    final data = _data(FakeGrid(records: 3100));
    final many = gridPrintView(
      table: 'T',
      view: 'V',
      about: const [],
      by: '',
      at: at,
      columns: data.fields,
      widths: const {},
      rows: data.rows,
      groups: [
        (label: 'One', choice: null, rows: data.rows.take(2990).toList()),
        (label: 'Two', choice: null, rows: data.rows.skip(2990).toList()),
      ],
      words: const GridWords(),
    );
    expect(many.records, 3100);
    expect(many.rows.where((r) => r.cells != null).length, gridPrintMost);
    expect(many.rows.where((r) => r.cells == null).map((r) => r.count), [
      2990,
      110,
    ]);
  });

  test('long text says when it goes on in the app', () {
    expect(gridPrintWhole('short', 3, 20), 'short');
    expect(gridPrintWhole('a\nb\nc', 3, 20), 'a\nb\nc');
    final cut = gridPrintWhole('word ' * 100, 3, 40);
    expect(cut, endsWith('… (more in the app)'));
    expect(cut.length, lessThanOrEqualTo(120));
    expect(gridPrintWhole('a\nb\nc\nd', 3, 40), contains('more in the app'));
  });

  test('columns: all on the page, or on to the next with the name again', () {
    final columns = [
      for (var i = 0; i < 9; i++) (name: 'C$i', width: 250.0, right: false),
    ];
    final fit = gridPrintColumns(columns, 780, fit: true);
    expect(fit.pages.single.length, 9);
    expect(
      fit.pages.single.fold<double>(0, (a, c) => a + c.$2),
      closeTo(780, .1),
    );
    expect(fit.size, lessThan(8));
    final on = gridPrintColumns(columns, 780, fit: false);
    expect(on.size, 8);
    expect(on.pages.length, 2);
    expect(on.pages.every((p) => p.first.$1 == 0), isTrue);
    expect(
      [for (final p in on.pages) ...p.skip(1).map((c) => c.$1)],
      [1, 2, 3, 4, 5, 6, 7, 8],
    );
    for (final p in on.pages) {
      expect(p.fold<double>(0, (a, c) => a + c.$2), lessThanOrEqualTo(780.1));
    }
    // A single one far too wide.
    final wide = gridPrintColumns(
      const [(name: 'A', width: 5000, right: false)],
      500,
      fit: false,
    );
    expect(wide.pages.single.single.$2, lessThanOrEqualTo(500));
  });

  test(
    'the pages are made on every paper, both ways up, long text too',
    () async {
      final cloud = FakeGrid(records: 60);
      cloud.tables[1]!.rows.first['cells'] = {
        '11': 'A very long name ' * 40,
        '17': 'Long. ' * 3000,
      };
      final data = _data(cloud);
      final groups = [
        for (final g in gridShown(
          data,
          const GridViewConfig(group: 12),
        ).groups!)
          (label: g.label, choice: g.choice, rows: g.rows),
      ];
      for (final paper in GridPrintPaper.values) {
        for (final landscape in [true, false]) {
          final layout = GridPrintLayout(
            paper: paper,
            landscape: landscape,
            fit: landscape,
            whole: true,
          );
          final made = await gridPrintPages((
            job(cloud, groups: groups),
            layout,
            filePrintFonts(),
          ));
          expect(ascii.decode(made.bytes.take(4).toList()), '%PDF');
          expect(made.pages, greaterThan(1));
          final record = await gridPrintPages((
            gridPrintRecord(
              table: 'Errands',
              data: data,
              row: data.rows.first,
              words: const GridWords(),
              by: 'Ellis Moss',
              at: at,
              empty: true,
            ),
            layout,
            filePrintFonts(),
          ));
          expect(record.pages, greaterThan(1));
        }
      }
      expect(PdfPageFormat.a4.landscape.width, greaterThan(800));
      // Nothing to print is still a page.
      final none = await gridPrintPages((
        job(FakeGrid(records: 0)),
        const GridPrintLayout(),
        filePrintFonts(),
      ));
      expect(none.pages, 1);
    },
  );

  testWidgets('the view as it is: its columns, filter and groups; paper; '
      'printed, shared and saved', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final out = _Output();
    await pumpGrid(
      tester,
      db,
      FakeGrid(records: 24),
      overrides: [gridPrintOutputProvider.overrideWithValue(out)],
      config:
          '{"hidden":[17],"group":13,"filters":[{"field":12,"op":"anyOf",'
          '"value":["s1"]}]}',
    );
    await tapKey(tester, 'grid-more');
    await tapKey(tester, 'grid-print-view');
    final (job, layout) = out.made.single;
    expect(job.columns.map((c) => c.name), isNot(contains('Notes')));
    expect(job.about, ['Status is any of To do']);
    expect(job.by, 'Ellis Moss');
    expect(job.rows.first.heading, '(Empty)');
    expect(
      (layout.paper, layout.landscape, layout.fit),
      (GridPrintPaper.a4, true, true),
    );
    expect(byKey('grid-print-page-0'), findsOneWidget);
    expect(find.text('3 pages'), findsOneWidget);

    await tapKey(tester, 'grid-print-portrait');
    expect(out.made.last.$2.landscape, isFalse);
    await tapKey(tester, 'grid-print-fit');
    expect(out.made.last.$2.fit, isFalse);
    await tapKey(tester, 'grid-print-paper');
    await tester.tap(find.text('A3').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-print-print');
    await tapKey(tester, 'grid-print-share');
    await tapKey(tester, 'grid-print-save');
    expect(out.did.first, endsWith('.pdf A3'));
    expect(out.did.map((d) => d.split(' ').first), ['print', 'share', 'save']);
    // Back to how it starts, for the next test.
    await tapKey(tester, 'grid-print-fit');
    await tapKey(tester, 'grid-print-landscape');
    await tapKey(tester, 'grid-print-paper');
    await tester.tap(find.text('A4').last);
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a record, with its empty fields too; no pictures, and pages '
      'that can’t be made', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final out = _Output()..shows = false;
    await pumpGrid(
      tester,
      db,
      FakeGrid(records: 24),
      overrides: [gridPrintOutputProvider.overrideWithValue(out)],
    );
    await tapKey(tester, 'grid-open-${fakeRec(1)}');
    await tapKey(tester, 'grid-record-more');
    await tapKey(tester, 'grid-record-print');
    expect(out.made.single.$1.record, isTrue);
    expect(out.made.single.$2.landscape, isFalse);
    expect(out.made.single.$1.view, 'Post office for Devon');
    final filled = out.made.single.$1.columns.length;
    expect(find.textContaining('can’t be shown'), findsOneWidget);
    await tapKey(tester, 'grid-print-empty');
    expect(out.made.last.$1.columns.length, greaterThan(filled));
    out.fail = StateError('no');
    await tapKey(tester, 'grid-print-empty');
    expect(byKey('grid-print-error'), findsOneWidget);
    out.fail = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(byKey('grid-print-error'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('not for who may not copy or download', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 24);
    await pumpGrid(
      tester,
      db,
      cloud,
      role: UserRole.team,
      overrides: [
        mayDoProvider(ActionRight.exportStudents).overrideWithValue(false),
      ],
    );
    await tapKey(tester, 'grid-more');
    expect(byKey('grid-excel'), findsNothing);
    expect(byKey('grid-print-view'), findsNothing);
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-open-${fakeRec(1)}');
    await tapKey(tester, 'grid-record-more');
    expect(byKey('grid-record-copy'), findsOneWidget);
    expect(byKey('grid-record-print'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a record of the Students page’s own table leads to the '
      'student', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final container = await pumpGrid(tester, db, FakeGrid(records: 24));
    void tracker(int table) => container
        .read(studentsCacheProvider.notifier)
        .put(
          StudentsData(
            columns: const [],
            shared: const {},
            me: 1,
            seesAll: true,
            manages: true,
            students: const [],
            tableId: table,
          ),
        );
    tracker(99);
    await tapKey(tester, 'grid-open-${fakeRec(1)}');
    await tapKey(tester, 'grid-record-more');
    expect(byKey('grid-record-student'), findsNothing);
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    tracker(1);
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-record-more');
    await tapKey(tester, 'grid-record-student');
    expect(container.read(studentsFocusProvider)?.studentId, fakeRec(1));
    debugDefaultTargetPlatformOverride = null;
  });

  // The real pages, to look at (tool/shots/review/*.pdf).
  test('pictures of the pages', skip: !captureShots, () async {
    final cloud = FakeGrid(records: 90);
    final data = _data(cloud);
    Future<void> keep(String name, GridPrintJob job, GridPrintLayout l) async {
      final made = await gridPrintPages((job, l, filePrintFonts()));
      File('tool/shots/review/$name.pdf')
        ..createSync(recursive: true)
        ..writeAsBytesSync(made.bytes);
    }

    final groups = [
      for (final g in gridShown(data, const GridViewConfig(group: 12)).groups!)
        (label: g.label, choice: g.choice, rows: g.rows),
    ];
    await keep(
      'print-view',
      job(cloud, groups: groups),
      const GridPrintLayout(),
    );
    await keep(
      'print-apart',
      job(cloud),
      const GridPrintLayout(landscape: false, fit: false, whole: true),
    );
    await keep(
      'print-record',
      gridPrintRecord(
        table: 'Errands',
        data: data,
        row: data.rows[4],
        words: const GridWords(),
        by: 'Ellis Moss',
        at: at,
        empty: true,
      ),
      const GridPrintLayout(landscape: false),
    );
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures of printing at $mode', skip: !captureShots, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      final cloud = FakeGrid(records: 24);
      await pumpGrid(
        tester,
        db,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        overrides: [gridPrintOutputProvider.overrideWithValue(_Output())],
      );
      await tapKey(tester, 'grid-more');
      await tapKey(tester, 'grid-print-view');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-print.png'),
      );
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
