import 'dart:async';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart';
import 'test_helpers.dart';

/// The strip of tables over a table (docs/tables.md): scrolling it, tables
/// left out of it, their order, what each is for, and the menus.
void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  /// [n] tables; the names in the order of the tabs.
  FakeGrid many(int n, {bool airtable = false}) {
    final cloud = FakeGrid(airtable: airtable);
    for (var i = 2; i <= n; i++) {
      cloud.tables[i] = FakeTable(
        i,
        'Office list number $i',
        cloud.tables[1]!.fields,
        airtable: airtable,
      );
    }
    return cloud;
  }

  Future<void> windows(Future<void> Function() run) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await run();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// The mouse over a row of the list of all tables: only then it has tools.
  Future<TestGesture> over(WidgetTester tester, String key) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(byKey(key)));
    await tester.pumpAndSettle();
    return mouse;
  }

  /// Clicks one of those tools.
  Future<void> click(WidgetTester tester, String key) async {
    final mouse = await over(tester, key);
    await mouse.down(tester.getCenter(byKey(key)));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();
  }

  test('a table keeps what it’s for and whether it’s hidden', () {
    final t = GridTable.fromJson({
      'id': 4,
      'name': 'Errands',
      'description': ' Who goes where ',
      'hidden': true,
    });
    expect((t.description, t.hidden), ('Who goes where', true));
    final kept = GridTable.fromJson(t.toJson());
    expect((kept.description, kept.hidden), ('Who goes where', true));
    expect(t.withHidden(false).toJson(), {...t.toJson(), 'hidden': false});
    // A server from before.
    final old = GridTable.fromJson({'id': 4, 'name': 'Errands'});
    expect((old.description, old.hidden), ('', false));
  });

  testWidgets(
    'round arrows go through the tabs, each while there are more '
    'that way',
    (tester) => windows(() async {
      await pumpGrid(tester, db, many(16));
      expect(byKey('tables-left'), findsNothing);
      final first = tester.getTopLeft(byKey('tables-item-1')).dx;
      await tapKey(tester, 'tables-right');
      expect(tester.getTopLeft(byKey('tables-item-1')).dx, lessThan(first));
      expect(byKey('tables-left'), findsOneWidget);
      for (
        var i = 0;
        i < 6 && byKey('tables-right').evaluate().isNotEmpty;
        i++
      ) {
        await tapKey(tester, 'tables-right');
      }
      expect(byKey('tables-right'), findsNothing);
      await tapKey(tester, 'tables-item-16');
      expect(byKey('table-16'), findsOneWidget);
      for (
        var i = 0;
        i < 6 && byKey('tables-left').evaluate().isNotEmpty;
        i++
      ) {
        await tapKey(tester, 'tables-left');
      }
      expect(tester.getTopLeft(byKey('tables-item-1')).dx, first);
    }),
  );

  testWidgets(
    'a few tables: no arrows, and the buttons follow the tabs',
    (tester) => windows(() async {
      await pumpGrid(tester, db, many(3));
      expect(byKey('tables-left'), findsNothing);
      expect(byKey('tables-right'), findsNothing);
      expect(
        tester.getTopLeft(byKey('tables-all')).dx,
        closeTo(tester.getTopRight(byKey('tables-item-3')).dx, 4),
      );
      expect(find.text('Tools'), findsOneWidget);
    }),
  );

  testWidgets(
    'hidden from the list of them all: out of the tabs and counted, '
    'still found and opened, and put back',
    (tester) => windows(() async {
      final cloud = many(12);
      await pumpGrid(tester, db, cloud);
      await tapKey(tester, 'tables-all');
      await click(tester, 'tables-hide-2');
      await click(tester, 'tables-hide-3');
      expect(cloud.sent('grid_table_save').last['p'], {
        'id': 3,
        'hidden': true,
      });
      expect(find.text('Hidden from the tabs'), findsNWidgets(2));
      expect(find.text('2 hidden tables'), findsOneWidget);
      expect(byKey('tables-item-2'), findsNothing);
      // Open, it has a tab until another is.
      await tester.enterText(byKey('tables-find'), 'number 3');
      await tester.pumpAndSettle();
      expect(byKey('tables-drag-3'), findsNothing);
      await tapKey(tester, 'tables-all-3');
      expect(byKey('table-3'), findsOneWidget);
      expect(byKey('tables-item-3'), findsOneWidget);
      await tapKey(tester, 'tables-item-1');
      expect(byKey('tables-item-3'), findsNothing);
      await tapKey(tester, 'tables-all');
      await click(tester, 'tables-hide-3');
      expect(find.text('1 hidden table'), findsOneWidget);
      expect(byKey('tables-item-3'), findsOneWidget);
    }),
  );

  testWidgets(
    'it didn’t work: said, and put back as it was',
    (tester) => windows(() async {
      final cloud = many(12);
      await pumpGrid(tester, db, cloud);
      await tapKey(tester, 'tables-all');
      cloud.next['grid_table_save'] = [CloudException('not_allowed')];
      await click(tester, 'tables-hide-2');
      expect(find.text('You can’t do that in this table.'), findsOneWidget);
      expect(byKey('tables-item-2'), findsOneWidget);
      expect(find.text('Hidden from the tabs'), findsNothing);
    }),
  );

  testWidgets(
    'dragged into another order, which the tabs follow',
    (tester) => windows(() async {
      final cloud = many(5);
      await pumpGrid(tester, db, cloud);
      await tapKey(tester, 'tables-all');
      final row = tester.getSize(byKey('tables-all-2')).height;
      final from = tester.getCenter(byKey('tables-drag-4'));
      final g = await over(tester, 'tables-drag-4');
      await g.down(from);
      for (var i = 1; i <= 8; i++) {
        await g.moveTo(from - Offset(0, (row * 3 - 4) * i / 8));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await drop(tester, g);
      expect(cloud.sent('grid_tables_order').single['p_ids'], [4, 1, 2, 3, 5]);
      expect(
        tester.getTopLeft(byKey('tables-item-4')).dx,
        lessThan(tester.getTopLeft(byKey('tables-item-1')).dx),
      );
    }),
  );

  testWidgets(
    'a finger on a computer’s touch screen presses no tools it can’t see; '
    'the keyboard’s stay when the mouse leaves',
    (tester) => windows(() async {
      final cloud = many(5);
      await pumpGrid(tester, db, cloud);
      await tapKey(tester, 'tables-all');
      final hide = byKey('tables-hide-2');
      bool shown() => !tester
          .widget<IgnorePointer>(
            find.ancestor(of: hide, matching: find.byType(IgnorePointer)).first,
          )
          .ignoring;
      expect(shown(), isFalse);
      final mouse = await over(tester, 'tables-hide-2');
      expect(shown(), isTrue);
      final button = Focus.of(
        tester.element(find.descendant(of: hide, matching: find.byType(Icon))),
      );
      button.requestFocus();
      await tester.pumpAndSettle();
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(shown(), isTrue);
      button.unfocus();
      await tester.pumpAndSettle();
      expect(shown(), isFalse);
      await mouse.removePointer();
      // The row is what's pressed.
      await tester.tapAt(tester.getCenter(hide));
      await tester.pumpAndSettle();
      expect(cloud.sent('grid_table_save'), isEmpty);
      expect(byKey('table-2'), findsOneWidget);
    }),
  );

  testWidgets(
    'hidden and shown again at once: sent one after the other',
    (tester) => windows(() async {
      final cloud = many(3);
      final container = await pumpGrid(tester, db, cloud);
      final list = container.read(gridTablesProvider.notifier);
      final slow = cloud.hold = Completer<void>();
      final hide = list.setHidden(2, true);
      final show = list.setHidden(2, false);
      await tester.pump();
      expect(cloud.sent('grid_table_save'), hasLength(1));
      cloud.hold = null;
      slow.complete();
      await Future.wait([hide, show]);
      await tester.pumpAndSettle();
      expect(cloud.sent('grid_table_save'), hasLength(2));
      expect(cloud.tables[2]!.hidden, isFalse);
      expect(byKey('tables-item-2'), findsOneWidget);
    }),
  );

  testWidgets(
    'an order that wasn’t saved leaves the one dragged after it, and goes '
    'back to the saved one when neither was',
    (tester) => windows(() async {
      final cloud = many(4);
      final container = await pumpGrid(tester, db, cloud);
      final list = container.read(gridTablesProvider.notifier);
      List<int> shown() => [
        for (final t in container.read(gridTablesProvider).value!) t.id,
      ];
      cloud.next['grid_tables_order'] = [
        CloudException('slow'),
        CloudException('slow'),
      ];
      final first = cloud.hold = Completer<void>();
      final one = expectLater(
        list.order([4, 1, 2, 3]),
        throwsA(isA<CloudException>()),
      );
      final two = expectLater(
        list.order([4, 3, 1, 2]),
        throwsA(isA<CloudException>()),
      );
      await tester.pump();
      expect(shown(), [4, 3, 1, 2]);
      final second = cloud.hold = Completer<void>();
      first.complete();
      await one;
      await tester.pump();
      expect(shown(), [4, 3, 1, 2]);
      // The list can't be read either: what's put back is what stays.
      cloud.next['grid_list'] = [CloudException('slow')];
      cloud.hold = null;
      second.complete();
      await two;
      await tester.pumpAndSettle();
      expect(shown(), [1, 2, 3, 4]);
    }),
  );

  testWidgets(
    'staff open hidden tables, and can’t hide or order them',
    (tester) => windows(() async {
      final cloud = many(5);
      cloud.tables[4]!.hidden = true;
      await pumpGrid(tester, db, cloud, role: UserRole.team);
      await tapKey(tester, 'tables-all');
      expect(byKey('tables-hide-4'), findsNothing);
      expect(byKey('tables-drag-4'), findsNothing);
      await tapKey(tester, 'tables-all-4');
      expect(byKey('table-4'), findsOneWidget);
      await tapKey(tester, 'tables-menu');
      expect(byKey('tables-do-hide'), findsNothing);
      expect(byKey('tables-do-link'), findsOneWidget);
    }),
  );

  testWidgets(
    'Add table offers what to start from',
    (tester) => windows(() async {
      await pumpGrid(tester, db, many(3));
      await tapKey(tester, 'tables-all');
      await tapKey(tester, 'tables-all-new');
      await tapKey(tester, 'tables-add-rows');
      expect(byKey('tables-all-list'), findsNothing);
      expect(byKey('grid-make-paste'), findsOneWidget);
      await tapKey(tester, 'grid-make-cancel');
      await tapKey(tester, 'tables-all');
      await tapKey(tester, 'tables-all-new');
      await tapKey(tester, 'tables-add-copy');
      expect(byKey('grid-make-copy-of'), findsOneWidget);
    }),
  );

  testWidgets(
    'the open table’s menu: what it’s for, its link, hiding it; '
    'a right click has the same for any',
    (tester) => windows(() async {
      final cloud = many(3);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = '${(call.arguments as Map)['text']}';
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpGrid(tester, db, cloud);
      expect(byKey('tables-about-1'), findsNothing);
      await tapKey(tester, 'tables-menu');
      await tapKey(tester, 'tables-do-describe');
      await tester.enterText(byKey('grid-table-name'), 'Who goes where');
      await tapKey(tester, 'grid-table-save');
      expect(cloud.sent('grid_table_save').last['p'], {
        'id': 1,
        'description': 'Who goes where',
      });
      expect(
        tester.widget<Tooltip>(byKey('tables-about-1')).message,
        'Who goes where',
      );
      await tapKey(tester, 'tables-menu');
      await tapKey(tester, 'tables-do-link');
      expect(copied, 'sahub://table/1');
      await tester.tap(byKey('tables-item-2'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(byKey('table-1'), findsOneWidget);
      await tapKey(tester, 'tables-do-hide');
      expect(cloud.tables[2]!.hidden, isTrue);
      expect(byKey('tables-item-2'), findsNothing);
      await tapKey(tester, 'tables-menu');
      await tapKey(tester, 'tables-do-delete');
      await tapKey(tester, 'grid-table-delete-yes');
      expect(byKey('table-3'), findsOneWidget);
    }),
  );

  testWidgets(
    'Fields of one whose tab isn’t open: read first, and said '
    'when it can’t be',
    (tester) => windows(() async {
      final cloud = many(3);
      await pumpGrid(tester, db, cloud);
      cloud.next['grid_read'] = [CloudException('slow')];
      await tester.tap(byKey('tables-item-2'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapKey(tester, 'tables-do-fields');
      expect(find.text('Couldn’t open this table'), findsOneWidget);
      expect(find.textContaining('isn’t open to you'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(byKey('tables-item-3'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapKey(tester, 'tables-do-fields');
      expect(byKey('grid-fields-list'), findsOneWidget);
    }),
  );

  testWidgets(
    'a list asked for before a table was hidden doesn’t bring it '
    'back',
    (tester) => windows(() async {
      final cloud = many(3);
      final container = await pumpGrid(tester, db, cloud);
      final list = container.read(gridTablesProvider.notifier);
      final slow = cloud.hold = Completer<void>();
      final before = list.refresh();
      cloud.hold = null;
      await list.setHidden(2, true);
      await tester.pumpAndSettle();
      // What the slow one answers: from before.
      cloud.next['grid_list'] = [
        [
          for (var i = 1; i <= 3; i++)
            {'id': i, 'name': 'Old $i', 'level': 3, 'source': 'app'},
        ],
      ];
      slow.complete();
      await before;
      await tester.pumpAndSettle();
      expect(byKey('tables-item-2'), findsNothing);
      expect(find.text('Old 1'), findsNothing);
    }),
  );

  testWidgets(
    'one in Airtable: described and named there',
    (tester) => windows(() async {
      await pumpGrid(tester, db, many(3, airtable: true));
      await tapKey(tester, 'tables-menu');
      expect(byKey('tables-do-describe'), findsNothing);
      expect(byKey('tables-do-rename'), findsNothing);
      expect(byKey('tables-do-hide'), findsOneWidget);
    }),
  );

  testWidgets(
    'Share and sync, and Tools',
    (tester) => windows(() async {
      final cloud = many(3, airtable: true);
      await pumpGrid(tester, db, cloud);
      final reads = cloud.sent('grid_read').length;
      await tapKey(tester, 'grid-share');
      for (final k in ['link', 'access', 'excel', 'print', 'airtable']) {
        expect(byKey('grid-share-$k'), findsOneWidget, reason: k);
      }
      await tapKey(tester, 'grid-share-refresh');
      expect(cloud.sent('grid_read').length, reads + 1);
      await tapKey(tester, 'tables-tools');
      expect(byKey('tables-tools-shortcuts'), findsOneWidget);
      await tapKey(tester, 'tables-tools-search');
      expect(find.text('Search every table'), findsWidgets);
    }),
  );

  testWidgets('a phone: hidden ones fold away at the end, and finding looks '
      'through them too', (tester) async {
    final cloud = many(12);
    cloud.tables[2]!.hidden = true;
    cloud.tables[3]!.description = 'Kept by the front desk';
    await pumpGrid(tester, db, cloud, size: const Size(390, 1400));
    expect(byKey('tables-item-2'), findsNothing);
    expect(find.text('Kept by the front desk'), findsOneWidget);
    await tapKey(tester, 'tables-hidden');
    expect(byKey('tables-item-2'), findsOneWidget);
    await tapKey(tester, 'tables-hidden');
    await tester.enterText(byKey('tables-find'), 'number 2');
    await tester.pumpAndSettle();
    await tapKey(tester, 'tables-item-2');
    expect(byKey('table-2'), findsOneWidget);
    await tapKey(tester, 'grid-more');
    await tapKey(tester, 'tables-do-hide');
    expect(cloud.tables[2]!.hidden, isFalse);
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures of the tabs at $mode', skip: !captureShots, (
      tester,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-tabs-$name.png'),
      );
      final cloud = many(18, airtable: true);
      for (final i in [6, 9, 17]) {
        cloud.tables[i]!.hidden = true;
      }
      cloud.tables[3]!.description =
          'Keep an eye on who has which visit, and how much each has to do';
      cloud.tables[1]!.description = 'Who goes where, and what it cost';
      await pumpGrid(
        tester,
        db,
        cloud,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
        config: '{"group":12,"sorts":[{"field":14},{"field":11}],"color":12}',
      );
      await shot('strip');
      if (size.width < 600) {
        await tester.scrollUntilVisible(
          byKey('tables-hidden'),
          300,
          scrollable: find
              .descendant(
                of: byKey('tables-list'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tapKey(tester, 'tables-hidden');
        await shot('hidden');
      } else {
        await tapKey(tester, 'tables-right');
        await shot('further');
        await tapKey(tester, 'tables-left');
        await tapKey(tester, 'tables-all');
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(byKey('tables-all-6')));
        await tester.pumpAndSettle();
        await shot('list');
        await mouse.removePointer();
        await tapKey(tester, 'tables-all-new');
        await shot('add');
        await tapKey(tester, 'tables-add-blank');
        await tapKey(tester, 'grid-make-cancel');
        await tapKey(tester, 'tables-menu');
        await shot('menu');
        await tapKey(tester, 'tables-do-hide');
        // Narrow: all in the ⋯ menu.
        final share = byKey('grid-share').evaluate().isNotEmpty;
        await tapKey(tester, share ? 'grid-share' : 'grid-more');
        await shot('share');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
