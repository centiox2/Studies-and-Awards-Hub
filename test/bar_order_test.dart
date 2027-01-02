import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/bar_order.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final menu = menuEntriesFor(AppTab.values);

/// Home, Tasks, Inbox, Revenue.
const four = [MenuPage.home, MenuPage.tasks, MenuPage.inbox, MenuPage.revenue];

class Page extends StatefulWidget {
  const Page(this.start, {super.key});

  final List<MenuPage> start;

  @override
  State<Page> createState() => PageState();
}

class PageState extends State<Page> {
  late List<MenuEntry> bar = [
    for (final p in widget.start) menu.firstWhere((e) => e.page == p),
  ];
  MenuPage? held;
  List<MenuPage> get pages => [for (final e in bar) e.page];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: BarOrder(
        menu: menu,
        bar: bar,
        onChanged: (b) => setState(() => bar = b),
        onHeld: (p) => setState(() => held = p),
      ),
    ),
  );
}

void main() {
  Future<PageState> pump(
    WidgetTester tester, {
    List<MenuPage> start = four,
    double text = 1,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light, touch: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: Page(start),
      ),
    );
    return tester.state<PageState>(find.byType(Page));
  }

  String id(MenuPage p) => menu.firstWhere((e) => e.page == p).lead.name;
  Finder row(MenuPage p) => find.byKey(ValueKey('bar-page-${id(p)}'));
  Finder grip(MenuPage p) => find.byKey(ValueKey('nav-move-${id(p)}'));

  testWidgets('the others make way while it is still held', (tester) async {
    final page = await pump(tester);
    final high = tester.getSize(row(MenuPage.home)).height;
    final first = tester.getTopLeft(row(MenuPage.home));
    final g = await tester.startGesture(tester.getCenter(grip(MenuPage.home)));
    await g.moveBy(Offset(0, high));
    await tester.pumpAndSettle();
    expect(page.held, MenuPage.home);
    expect(page.pages.take(2), [MenuPage.tasks, MenuPage.home]);
    expect(tester.getTopLeft(row(MenuPage.tasks)), first);
    // Under the finger, also between two places.
    await g.moveBy(Offset(0, high * 1.3));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(row(MenuPage.home)).dy,
      closeTo(first.dy + high * 2.3, .5),
    );
    expect(page.pages, [
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.home,
      MenuPage.revenue,
    ]);
    await g.up();
    await tester.pumpAndSettle();
    expect(page.held, isNull);
    expect(tester.getTopLeft(row(MenuPage.home)).dy, first.dy + high * 2);
  });

  testWidgets('into a full bar: the last goes under More, and comes back when '
      'it is dragged out again', (tester) async {
    final page = await pump(tester);
    final g = await tester.startGesture(
      tester.getCenter(grip(MenuPage.tracker)),
    );
    await g.moveTo(tester.getCenter(row(MenuPage.tasks)));
    await tester.pumpAndSettle();
    expect(page.pages, [
      MenuPage.home,
      MenuPage.tracker,
      MenuPage.tasks,
      MenuPage.inbox,
    ]);
    expect(
      tester.getTopLeft(row(MenuPage.revenue)).dy,
      greaterThan(tester.getBottomLeft(row(MenuPage.inbox)).dy),
    );
    await g.moveTo(tester.getCenter(row(MenuPage.students)));
    await tester.pumpAndSettle();
    expect(page.pages, four);
    await g.up();
    await tester.pumpAndSettle();
    expect(page.pages, four);
  });

  testWidgets('dragged out, its place is free; the only page stays', (
    tester,
  ) async {
    final page = await pump(tester, start: [MenuPage.home, MenuPage.tasks]);
    expect(find.text('Drag a page here'), findsNWidgets(2));
    final out = tester.getCenter(row(MenuPage.students));
    for (final p in [MenuPage.home, MenuPage.tasks]) {
      final g = await tester.startGesture(tester.getCenter(grip(p)));
      await g.moveTo(out);
      await g.up();
      await tester.pumpAndSettle();
    }
    expect(page.pages, [MenuPage.tasks]);
    expect(find.text('Drag a page here'), findsNWidgets(3));
  });

  testWidgets('with a finger the row is held first; the mouse drags it at '
      'once', (tester) async {
    final page = await pump(tester);
    final name = tester.getCenter(find.text('Home'));
    final to = Offset(0, tester.getSize(row(MenuPage.home)).height);
    var g = await tester.startGesture(name);
    await g.moveBy(to);
    await g.up();
    await tester.pumpAndSettle();
    expect(page.pages, four);

    g = await tester.startGesture(tester.getCenter(find.text('Home')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(page.held, MenuPage.home);
    await g.moveBy(to);
    await g.up();
    await tester.pumpAndSettle();
    expect(page.pages.take(2), [MenuPage.tasks, MenuPage.home]);

    g = await tester.startGesture(
      tester.getCenter(find.text('Home')),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(-to);
    await g.up();
    await tester.pumpAndSettle();
    expect(page.pages, four);
  });

  testWidgets('held at the edge, the list scrolls on', (tester) async {
    final page = await pump(tester, text: 1.5, size: const Size(360, 420));
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final g = await tester.startGesture(tester.getCenter(grip(MenuPage.home)));
    await g.moveTo(const Offset(40, 415));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(list.position.pixels, greaterThan(100));
    expect(page.pages, isNot(contains(MenuPage.home)));
    await g.up();
    await tester.pumpAndSettle();
    expect(page.held, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a call comes in while one is held: it is let go', (
    tester,
  ) async {
    final page = await pump(tester);
    final g = await tester.startGesture(tester.getCenter(grip(MenuPage.home)));
    await g.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(page.held, MenuPage.home);
    await g.cancel();
    await tester.pumpAndSettle();
    expect(page.held, isNull);
  });

  testWidgets('the arrow keys and a screen reader move one too', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final page = await pump(tester);
    Focus.of(
      tester.element(
        find.descendant(
          of: grip(MenuPage.inbox),
          matching: find.byIcon(Icons.drag_indicator),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(page.pages[1], MenuPage.inbox);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(page.pages, [MenuPage.home, MenuPage.tasks, MenuPage.revenue]);
    // (The focus went with it.)
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(page.pages.last, MenuPage.inbox);

    final labels = [
      for (final action
          in tester
              .getSemantics(row(MenuPage.home))
              .getSemanticsData()
              .customSemanticsActionIds!)
        CustomSemanticsAction.getAction(action)!.label,
    ];
    expect(labels, ['Move Home later']);
    handle.dispose();
  });
}
