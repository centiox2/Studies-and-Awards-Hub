import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:client_tracker/design/app_theme.dart';

void main() {
  Widget app(Widget child, {bool dark = false, bool still = false}) =>
      MaterialApp(
        theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Scaffold(body: Center(child: child)),
        ),
      );

  LogoLoadingPainter painter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.descendant(
                  of: find.byType(LogoLoading),
                  matching: find.byType(CustomPaint),
                ),
              )
              .painter!
          as LogoLoadingPainter;

  test('a round starts with the whole logo and ends with it', () {
    expect(LogoLoadingPainter.part(0), (0, 1));
    final (gone, _) = LogoLoadingPainter.part(.549);
    expect(gone, closeTo(1, .01));
    final (_, back) = LogoLoadingPainter.part(.551);
    expect(back, closeTo(0, .01));
    final (from, to) = LogoLoadingPainter.part(1);
    expect(from, 0);
    expect(to, closeTo(1, .001));
  });

  testWidgets('navy letters in light, light ones in dark, and it moves', (
    tester,
  ) async {
    await tester.pumpWidget(app(const LogoLoading(label: 'Reading')));
    expect(painter(tester).letters, Dt.brandNavy);
    expect(painter(tester).line, Dt.brandGold);
    expect(find.bySemanticsLabel('Reading'), findsOneWidget);
    expect(tester.getSize(find.byType(LogoLoading)).height, 16);
    final before = painter(tester).turn.value;
    await tester.pump(const Duration(milliseconds: 600));
    expect(painter(tester).turn.value, isNot(before));

    await tester.pumpWidget(app(const LogoLoading(), dark: true));
    await tester.pump(const Duration(seconds: 1));
    expect(painter(tester).letters, isNot(Dt.brandNavy));
  });

  testWidgets('less motion: it only fades', (tester) async {
    await tester.pumpWidget(app(const LogoLoading(), still: true));
    expect(painter(tester).still, isTrue);
  });
}
