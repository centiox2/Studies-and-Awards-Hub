import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/grid_view_config.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'perf/perf_data.dart';
import 'test_helpers.dart';

/// Work the app no longer does: drawing again what didn't change, and
/// making what isn't in sight.

class _Somebody extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'somebody',
    fullName: 'Somebody',
    role: UserRole.admin,
  );
}

void main() {
  /// What the tables' functions answer next, if not the big table.
  Future<Object?> Function(String, Map<String, Object?>?)? answer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    answer = null;
  });

  ProviderContainer make() {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(SignedInSession.new),
        currentUserProvider.overrideWith(_Somebody.new),
        gridServiceProvider.overrideWithValue(
          GridService((name, [p]) => (answer ?? bigTableCalls)(name, p)),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Map<String, Object?> small({
    int version = 5,
    String field = 'Name',
    bool full = true,
    List<Object?> rows = const [],
    List<String> gone = const [],
  }) => {
    'version': version,
    'stamp': '1:3',
    'level': 3,
    'full': full,
    'source': 'app',
    'fields': [
      {'id': 11, 'name': field, 'type': 'text', 'options': <String, Object?>{}},
    ],
    'views': <Object?>[],
    'rows': rows,
    'gone': gone,
  };
  const row = {
    'rec': 'recA',
    'v': 5,
    'pos': 1,
    'cells': {'11': 'One'},
  };

  test('a table that didn’t change is the same table', () {
    final was = GridData.fromJson(small(rows: [row]));
    GridData next(Map<String, Object?> j) => GridData.fromJson(j, was);
    expect(next(small(full: false)), same(was));
    // Anything new isn't.
    final later = next(small(full: false, version: 6));
    expect(later, isNot(same(was)));
    expect(later.version, 6);
    expect(later.rows, was.rows);
    expect(
      next(small(full: false, field: 'Called')).fields.single.name,
      'Called',
    );
    expect(next(small(full: false, gone: ['recA'])).rows, isEmpty);
    expect(next(small(rows: [row, row])).rows, hasLength(2));
  });

  test('looking for changes when there are none tells nobody', () async {
    final c = make();
    await c.read(gridTablesProvider.future);
    await c.read(gridDataProvider(1).future);
    var told = 0;
    c.listen(gridDataProvider(1), (_, _) => told++);
    c.listen(gridTablesProvider, (_, _) => told++);
    await c.read(gridDataProvider(1).notifier).refresh();
    await c.read(gridTablesProvider.notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(told, 0);

    // A record changed: that shows.
    answer = (name, p) async => {
      ...await bigTableCalls(name, p) as Map<String, Object?>,
      'version': 6,
      'rows': [
        {
          'rec': 'rec00000000000003',
          'v': 6,
          'pos': 3,
          'cells': {'11': 'Changed'},
        },
      ],
    };
    await c.read(gridDataProvider(1).notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
    final data = c.read(gridDataProvider(1)).value!;
    expect(data.rows, hasLength(800));
    expect(data.rows[3].cells, {'11': 'Changed'});
  });

  test('numbers keep the decimals of their own column', () {
    GridField number(int? digits) => GridField.fromJson({
      'id': 1,
      'name': 'Fees',
      'type': 'number',
      'options': {'precision': ?digits},
    });
    const words = GridWords();
    for (var i = 0; i < 2; i++) {
      expect(words.text(number(null), 1250.5), '1,250.5');
      expect(words.text(number(0), 1250.4), '1,250');
      expect(words.text(number(2), 1250.5), '1,250.50');
    }
  });

  test('searching again finds by what the cells say now', () {
    GridData data(String name) => GridData.fromJson(
      small(
        rows: [
          {
            ...row,
            'cells': {'11': name},
          },
        ],
      ),
    );
    final was = data('Amber Lane'), now = data('Birch Road');
    int found(GridData d, String search) =>
        gridShown(d, GridViewConfig.standard, search: search).rows.length;
    expect(found(was, 'amb'), 1);
    expect(found(was, 'amber LANE'), 1);
    expect(found(was, 'amber road'), 0);
    expect(found(now, 'amber'), 0);
    expect(found(now, 'road'), 1);
    expect(found(was, ''), 1);
    expect(found(was, 'lane'), 1);
  });

  test('the same counts are the same badge', () {
    ReportBadge badge(int unread) =>
        ReportBadge(unread: unread, toReview: 1, needsReport: true);
    expect(badge(2), badge(2));
    expect(badge(2).hashCode, badge(2).hashCode);
    expect(badge(2), isNot(badge(3)));
  });

  testWidgets('a wide table only makes the columns in sight, and all of them '
      'on the way across', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: make(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: TablesScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder cell(int field) =>
        find.byKey(ValueKey('grid-cell-rec${'0' * 14}-$field'));
    expect(cell(12), findsOneWidget);
    expect(cell(42), findsNothing);
    Finder heading(int field) => find.byKey(ValueKey('grid-heading-$field'));
    expect(heading(12), findsOneWidget);
    expect(heading(42), findsNothing);

    // Typing in one, then scrolling across: it's still being typed in.
    await tester.tap(cell(15));
    await tester.pumpAndSettle();
    await tester.tap(cell(15));
    await tester.pumpAndSettle();
    final typing = find.byKey(const ValueKey('grid-cell-text'));
    expect(typing, findsOneWidget);
    await tester.enterText(typing, 'Half a w');

    final across = tester
        .widget<SingleChildScrollView>(
          find.byKey(const ValueKey('grid-across')),
        )
        .controller!;
    final seen = <int>{};
    for (var x = 0.0; ; x += 300) {
      across.jumpTo(x.clamp(0, across.position.maxScrollExtent));
      await tester.pump();
      for (var f = 12; f <= 42; f++) {
        // Under its own heading.
        if (cell(f).evaluate().isEmpty) continue;
        seen.add(f);
        // The one being typed in stays, its heading needn't.
        if (f == 15 && heading(f).evaluate().isEmpty) continue;
        expect(
          tester.getTopLeft(cell(f)).dx,
          closeTo(tester.getTopLeft(heading(f)).dx, .1),
        );
      }
      // Nothing in sight is missing.
      final pinned = tester.getRect(heading(11)).right;
      var to = pinned;
      for (var f = 12; f <= 42; f++) {
        if (heading(f).evaluate().isEmpty) continue;
        final at = tester.getRect(heading(f));
        if (at.right <= pinned || at.left >= 1440) continue;
        expect(at.left, lessThanOrEqualTo(to + .1), reason: 'before $f');
        to = at.right;
        expect(cell(f), findsOneWidget);
        expect(find.byKey(ValueKey('grid-sum-$f')), findsOneWidget);
      }
      if (x < across.position.maxScrollExtent) {
        expect(to, greaterThanOrEqualTo(1440));
      } else {
        expect(heading(42), findsOneWidget);
      }
      if (x >= across.position.maxScrollExtent) break;
    }
    expect(seen, {for (var f = 12; f <= 42; f++) f});
    expect(cell(13), findsNothing);
    expect(typing, findsOneWidget);
    expect(find.text('Half a w'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a table opens a few records at a time, and misses none', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: make(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: TablesScreen()),
        ),
      ),
    );
    Finder row(int r) =>
        find.byKey(ValueKey('grid-row-rec${'$r'.padLeft(14, '0')}'));
    int made() => [
      for (var r = 0; r < 60; r++)
        if (row(r).evaluate().isNotEmpty) r,
    ].length;
    final steps = <int>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = made();
      if (now > 0 && (steps.isEmpty || steps.last != now)) steps.add(now);
    }
    expect(steps.first, 10);
    for (var i = 1; i < steps.length; i++) {
      expect(steps[i] - steps[i - 1], inInclusiveRange(1, 10));
    }
    await tester.pumpAndSettle();
    expect(made(), steps.last);
    // The page is full of them, from the first.
    final page = tester.getRect(find.byKey(const ValueKey('grid-rows')));
    for (var r = 0; r < steps.last; r++) {
      expect(row(r), findsOneWidget);
    }
    expect(
      tester.getRect(row(steps.last - 1)).bottom,
      greaterThanOrEqualTo(page.bottom),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('picking a cell redraws the records it touches, not the page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: make(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: TablesScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String rec(int r) => 'rec${'$r'.padLeft(14, '0')}';
    Finder cell(int r, int f) => find.byKey(ValueKey('grid-cell-${rec(r)}-$f'));
    Widget row(int r) =>
        tester.widget(find.byKey(ValueKey('grid-row-${rec(r)}')));
    Widget heading() =>
        tester.widget(find.byKey(const ValueKey('grid-heading-13')));
    List<Widget> rows() => [for (var r = 0; r < 12; r++) row(r)];
    Set<int> redrawn(List<Widget> was) => {
      for (final (r, w) in rows().indexed)
        if (!identical(w, was[r])) r,
    };
    Future<void> tap(int r, int f) async {
      await tester.tap(cell(r, f));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tap(2, 12);
    var was = rows();
    final top = heading();
    await tap(5, 12);
    expect(redrawn(was), {2, 5});
    expect(heading(), same(top));

    // Several: every record between, and again when they're let go.
    was = rows();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tap(8, 14);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(redrawn(was), {5, 6, 7, 8});
    was = rows();
    await tap(1, 12);
    expect(redrawn(was), {1, 5, 6, 7, 8});

    // A record ticked by its number.
    was = rows();
    await tester.tap(find.byKey(ValueKey('grid-number-${rec(4)}')));
    await tester.pump();
    expect(redrawn(was), {1, 4});

    // Scrolled across, and back: still only those.
    final across = tester
        .widget<SingleChildScrollView>(
          find.byKey(const ValueKey('grid-across')),
        )
        .controller!;
    across.jumpTo(1500);
    await tester.pump();
    expect(cell(6, 12), findsNothing);
    was = rows();
    await tap(6, 22);
    expect(redrawn(was), {6});
    across.jumpTo(0);
    await tester.pump();
    expect(cell(6, 12), findsOneWidget);
    was = rows();
    await tap(7, 12);
    expect(redrawn(was), {6, 7});
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
