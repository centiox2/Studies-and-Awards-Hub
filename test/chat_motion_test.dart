// How the Inbox and conversations move: once, only when something happens,
// and not at all for those who ask for less motion.
import 'package:client_tracker/screens/daily_reports/chat/chat_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child, {bool still = false}) =>
      tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Center(child: child),
          ),
        ),
      );

  double light(WidgetTester tester) =>
      (tester
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: find.byType(Glow),
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .decoration
              as BoxDecoration)
          .color!
          .a;
  Widget glow(int count) => Glow(
    count: count,
    color: const Color(0xFF00FF00),
    child: const SizedBox(width: 40, height: 40),
  );

  testWidgets('a row lights up when more comes, not when it’s read', (
    tester,
  ) async {
    await pump(tester, glow(1));
    expect(light(tester), 0);
    expect(tester.hasRunningAnimations, isFalse);
    await pump(tester, glow(2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(light(tester), greaterThan(.5));
    await tester.pumpAndSettle();
    expect(light(tester), 0);
    await pump(tester, glow(0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(light(tester), 0);
    await pump(tester, glow(1), still: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(light(tester), 0);
  });

  testWidgets('what’s pressed gives, and still gets its press', (tester) async {
    var taps = 0;
    await pump(
      tester,
      Pressed(
        to: .9,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: const SizedBox(width: 80, height: 40),
        ),
      ),
    );
    double size() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(Pressed)),
    );
    await tester.pump();
    expect(size(), .9);
    await finger.up();
    await tester.pumpAndSettle();
    expect(size(), 1);
    expect(taps, 1);
  });

  testWidgets('a chat comes in from the side, once', (tester) async {
    double left() => tester.getTopLeft(find.text('Chat')).dx;
    await pump(tester, const SideIn(child: Text('Chat')));
    final from = left();
    await tester.pumpAndSettle();
    expect(from - left(), 18);
    await pump(
      tester,
      const SideIn(key: ValueKey('still'), child: Text('Chat')),
      still: true,
    );
    expect(tester.hasRunningAnimations, isFalse);
  });
}
