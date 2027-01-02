// The phone's keyboard sliding in: the page is laid out once, the box being
// typed in ends up over it, and the buttons go along at every step.
import 'package:client_tracker/widgets/steady_keyboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var laidOut = 0;
  late TextEditingController typed;
  setUp(() {
    laidOut = 0;
    typed = TextEditingController();
  });
  tearDown(() => typed.dispose());

  const field = ValueKey('field');
  const bar = ValueKey('bar');

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => SteadyKeyboard(child: child!),
        home: Builder(
          builder: (context) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              child: Scaffold(
                bottomNavigationBar: const RidesKeyboard(
                  child: SizedBox(key: bar, height: 60),
                ),
                body: LayoutBuilder(
                  builder: (context, box) {
                    laidOut++;
                    return SingleChildScrollView(
                      child: Column(
                        children: [
                          const SizedBox(height: 560),
                          TextField(key: field, controller: typed),
                          const SizedBox(height: 600),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> slide(WidgetTester tester, double from, double to) async {
    for (var i = 1; i <= 15; i++) {
      tester.view.viewInsets = FakeViewPadding(
        bottom: from + (to - from) * i / 15,
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('coming: one layout, then the box scrolls into view', (
    tester,
  ) async {
    await pump(tester);
    await tester.showKeyboard(find.byKey(field));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.byKey(field)).dy;
    laidOut = 0;
    await slide(tester, 0, 330);
    expect(laidOut, 0);
    // Nothing jumped, and the buttons are on the keyboard.
    expect(tester.getTopLeft(find.byKey(field)).dy, before);
    expect(tester.getBottomLeft(find.byKey(bar)).dy, closeTo(470, .1));
    await tester.pump(SteadyKeyboard.settled);
    expect(laidOut, 1);
    expect(tester.getBottomLeft(find.byKey(bar)).dy, closeTo(470, .1));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 60));
    // On its way, not there at once.
    final half = tester.getTopLeft(find.byKey(field)).dy;
    expect(half, lessThan(before));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(field)).dy, lessThan(half));
    expect(
      tester.getBottomLeft(find.byKey(field)).dy,
      lessThanOrEqualTo(800 - 330 - 60),
    );
    expect(laidOut, 1);
  });

  testWidgets('going: the page has all its room again at the start', (
    tester,
  ) async {
    await pump(tester);
    await slide(tester, 0, 330);
    await tester.pump(SteadyKeyboard.settled);
    laidOut = 0;
    await slide(tester, 330, 0);
    expect(laidOut, 1);
    expect(tester.getBottomLeft(find.byKey(bar)).dy, closeTo(800, .1));
    await tester.pump(const Duration(seconds: 1));
    expect(laidOut, 1);
  });

  testWidgets('a little lower without its suggestions: still there', (
    tester,
  ) async {
    await pump(tester);
    await slide(tester, 0, 330);
    await tester.pump(SteadyKeyboard.settled);
    laidOut = 0;
    await slide(tester, 330, 290);
    await tester.pump(SteadyKeyboard.settled);
    expect(laidOut, 1);
    expect(tester.getBottomLeft(find.byKey(bar)).dy, closeTo(510, .1));
  });

  testWidgets('a small sheet grows with it', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => SteadyKeyboard(child: child!),
        home: const Align(
          alignment: Alignment.bottomCenter,
          child: KeyboardRoom(child: SizedBox(key: bar, height: 60)),
        ),
      ),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 100);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getBottomLeft(find.byKey(bar)).dy, 700);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(SteadyKeyboard.settled);
    expect(tester.getBottomLeft(find.byKey(bar)).dy, 500);
  });
}
