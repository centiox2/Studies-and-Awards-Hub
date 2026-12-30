import 'dart:ui' show PointerDeviceKind;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/screens/tables/grid_board.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart';
import 'test_helpers.dart';

/// A table as a board (docs/tables.md): cards in a column for each choice,
/// moved by dragging or from a menu.
void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  const board = '{"board":12}';
  String card(int i) => 'grid-board-card-${fakeRec(i)}';
  String countOf(WidgetTester tester, String key) =>
      tester.widget<Text>(byKey('grid-board-count-$key')).data!;

  test('the columns: empty first, the options in order, one taken away only '
      'while records have it', () {
    final f = GridField(
      id: 1,
      name: 'Status',
      type: GridType.choice,
      options: {
        'choices': [
          fakeChoice('a', 'A', ''),
          {...fakeChoice('b', 'B', ''), 'gone': true},
          fakeChoice('c', 'C', ''),
        ],
      },
    );
    GridRow row(String rec, Object? v) =>
        GridRow(rec: rec, position: 0, cells: {'1': ?v});
    List<String> said(List<GridBoardColumn> columns) => [
      for (final c in columns) '${c.name} ${c.rows.length} ${c.open}',
    ];
    final rows = [row('1', 'c'), row('2', null), row('3', 'zz')];
    expect(said(gridBoardColumns(f, rows)), [
      'Empty 2 true',
      'A 0 true',
      'C 1 true',
    ]);
    expect(said(gridBoardColumns(f, [row('1', 'b')], hideEmpty: true)), [
      'B 1 false',
    ]);
    // A tag that is still being made has its column at once.
    final fresh = GridChoice.fresh('Germany', 'blueLight2').id;
    expect(said(gridBoardColumns(f, [row('1', fresh), row('2', fresh)])), [
      'Empty 0 true',
      'A 0 true',
      'C 0 true',
      'Germany 2 true',
    ]);
  });

  test('a view keeps its board, and one without reads as before', () {
    const c = GridViewConfig(
      board: 12,
      boardCards: [],
      boardHideEmpty: true,
      group: 13,
    );
    final back = GridViewConfig.fromJson(c.toJson());
    expect(back, c);
    expect((back.board, back.boardHideEmpty), (12, true));
    expect(back.boardCards, isEmpty);
    expect(c.copyWith(board: () => null).toJson().containsKey('board'), false);
    expect(GridViewConfig.standard.toJson(), isEmpty);
    expect(GridViewConfig.fromJson(const {'board': 'x'}).board, isNull);
  });

  testWidgets('from the view menu, with a mouse: dragged to another column, '
      'saved, and undone', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 12);
    await pumpGrid(tester, db, cloud);
    await tapKey(tester, 'grid-view-menu');
    await tapKey(tester, 'grid-view-board');
    expect(byKey('grid-board'), findsOneWidget);
    // Nothing is grouped or hidden on a board; filters and sorting stay.
    expect(byKey('grid-group'), findsNothing);
    expect(byKey('grid-filter'), findsOneWidget);
    expect(countOf(tester, 's1'), '3');
    expect(countOf(tester, 's2'), '2');

    final to = tester.getCenter(byKey('grid-board-list-s2'));
    var g = await liftMouse(tester, tester.getCenter(byKey(card(0))), to);
    await drop(tester, g);
    expect(cloud.cells(fakeRec(0))['12'], 's2');
    expect(countOf(tester, 's1'), '2');
    expect(countOf(tester, 's2'), '3');

    // To none.
    g = await liftMouse(
      tester,
      tester.getCenter(byKey(card(1))),
      tester.getCenter(byKey('grid-board-list-')),
    );
    await drop(tester, g);
    expect(cloud.cells(fakeRec(1)).containsKey('12'), isFalse);

    await tapKey(tester, 'grid-undo');
    expect(cloud.cells(fakeRec(1))['12'], 's1');

    // Let go outside the board, or on its own column: nothing.
    final saves = cloud.sent('grid_save').length;
    g = await liftMouse(
      tester,
      tester.getCenter(byKey(card(1))),
      const Offset(700, 5),
    );
    await drop(tester, g);
    g = await liftMouse(
      tester,
      tester.getCenter(byKey(card(1))),
      tester.getCenter(byKey('grid-board-list-s1')) + const Offset(0, 200),
    );
    await drop(tester, g);
    expect(cloud.sent('grid_save').length, saves);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('held at the edge, the board moves on to the columns out of '
      'sight', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 12);
    await pumpGrid(
      tester,
      db,
      cloud,
      size: const Size(800, 700),
      config: board,
    );
    final from = tester.getCenter(byKey(card(0)));
    final g = await liftMouse(tester, from, Offset(795, from.dy));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drop(tester, g);
    // The last one there is.
    expect(cloud.cells(fakeRec(0))['12'], 's6');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the keyboard and the menu: M asks where to, Enter opens', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 12);
    await pumpGrid(tester, db, cloud, config: board);
    await tester.tapAt(
      tester.getCenter(byKey(card(2))),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-hold-move');
    await tapKey(tester, 'grid-pick-s4');
    expect(cloud.cells(fakeRec(2))['12'], 's4');

    final focus = Focus.of(
      tester.element(
        find.descendant(
          of: byKey(card(0)),
          matching: find.byType(IntrinsicHeight),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-pick-s3');
    expect(cloud.cells(fakeRec(0))['12'], 's3');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a record added in a column has its choice; empty columns are '
      'hidden; the cards say what is picked', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 12);
    await pumpGrid(tester, db, cloud, config: board);
    await tapKey(tester, 'grid-board-add-s2');
    expect(cloud.tables[1]!.rows.last['cells'], {'12': 's2'});
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();

    await tapKey(tester, 'grid-board-fields');
    await tapKey(tester, 'grid-board-field-15');
    await tapKey(tester, 'grid-board-field-13');
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: byKey(card(0)),
        matching: find.textContaining('KSh 150'),
      ),
      findsNothing,
    );

    // One that is searched for: its column only.
    await tapKey(tester, 'grid-board-hide');
    await tapKey(tester, 'grid-search-open');
    await tester.enterText(byKey('grid-search'), 'ellis');
    await tester.pumpAndSettle();
    expect(byKey('grid-board-s2'), findsNothing);
    expect(byKey('grid-board-s1'), findsOneWidget);
    await tester.enterText(byKey('grid-search'), 'nothing like it');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('who may only look can’t move or add', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final cloud = FakeGrid(records: 12, level: 1);
    await pumpGrid(tester, db, cloud, config: board, role: UserRole.team);
    expect(byKey('grid-board-add-s1'), findsNothing);
    final g = await liftMouse(
      tester,
      tester.getCenter(byKey(card(0))),
      tester.getCenter(byKey('grid-board-list-s2')),
    );
    await drop(tester, g);
    expect(cloud.sent('grid_save'), isEmpty);
    await tester.tapAt(
      tester.getCenter(byKey(card(2))),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(byKey('grid-hold-open'), findsOneWidget);
    expect(byKey('grid-hold-move'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a tablet: held, then dragged', (tester) async {
    final cloud = FakeGrid(records: 12);
    await pumpGrid(
      tester,
      db,
      cloud,
      size: const Size(1152, 720),
      config: board,
    );
    final g = await tester.startGesture(tester.getCenter(byKey(card(0))));
    await tester.pump(const Duration(milliseconds: 700));
    final to = tester.getCenter(byKey('grid-board-list-s2'));
    await g.moveTo(to - const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 20));
    await g.moveTo(to);
    await tester.pump(const Duration(milliseconds: 20));
    await g.up();
    await tester.pumpAndSettle();
    expect(cloud.cells(fakeRec(0))['12'], 's2');
  });

  testWidgets('a phone: a column at a time, moved from the card’s menu', (
    tester,
  ) async {
    final cloud = FakeGrid(records: 12);
    await pumpGrid(
      tester,
      db,
      cloud,
      size: const Size(375, 812),
      config: board,
    );
    // The first with records is shown.
    expect(byKey(card(6)), findsOneWidget);
    await tapKey(tester, 'grid-board-chip-s1');
    expect(byKey(card(6)), findsNothing);
    await tester.ensureVisible(byKey('grid-board-more-${fakeRec(0)}'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'grid-board-more-${fakeRec(0)}');
    await tapKey(tester, 'grid-hold-move');
    await tapKey(tester, 'grid-pick-s2');
    expect(cloud.cells(fakeRec(0))['12'], 's2');
    expect(byKey(card(0)), findsNothing);
    await tester.ensureVisible(byKey('grid-board-chip-s2'));
    await tapKey(tester, 'grid-board-chip-s2');
    expect(byKey(card(0)), findsOneWidget);
  });

  testWidgets('a big column only makes the cards in sight', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpGrid(tester, db, FakeGrid(records: 3000), config: board);
    expect(countOf(tester, 's1').length, 3);
    expect(
      find
          .byWidgetPredicate(
            (w) => switch (w.key) {
              ValueKey(:final String value) => value.startsWith(
                'grid-board-card-',
              ),
              _ => false,
            },
          )
          .evaluate()
          .length,
      lessThan(120),
    );
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures of a board at $mode', skip: !captureShots, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-board-$name.png'),
      );
      await pumpGrid(
        tester,
        db,
        FakeGrid(records: 40),
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        config: '{"board":12,"color":13}',
      );
      await shot('cards');
      if (size.width > 1000) {
        final g = await liftMouse(
          tester,
          tester.getCenter(byKey(card(0))),
          tester.getCenter(byKey('grid-board-list-s2')),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await shot('dragging');
        await drop(tester, g);
      }
      await tapKey(tester, 'grid-board-fields');
      await shot('fields');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
