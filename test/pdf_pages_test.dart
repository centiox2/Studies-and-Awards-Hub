import 'dart:typed_data';

import 'package:client_tracker/widgets/pdf_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';

/// Looking at a PDF takes little memory: only the pages on the screen are
/// drawn, and none bigger than it needs to be.
void main() {
  /// Each page's size in points.
  late List<(double, double)> sizes;

  /// The pages drawn to be looked at, and how big.
  late List<(int, int, int)> drawn;
  late int going, most;

  Stream<PdfRaster> draw(
    Uint8List document, {
    List<int>? pages,
    double dpi = 72,
  }) async* {
    if (pages != null) {
      going++;
      if (going > most) most = going;
    }
    for (final (i, (w, h)) in sizes.indexed) {
      if (pages != null && !pages.contains(i)) continue;
      final x = (w * dpi / 72).round(), y = (h * dpi / 72).round();
      if (pages != null) drawn.add((i, x, y));
      // (As many pixels as said, or it can't be made a picture.)
      yield PdfRaster(x, y, Uint8List(x * y * 4));
    }
    if (pages != null) going--;
  }

  setUp(() {
    drawn = [];
    going = most = 0;
    final before = PdfPages.draw;
    PdfPages.draw = draw;
    addTearDown(() => PdfPages.draw = before);
  });

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  (int, bool)? told;
  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PdfPages(
            bytes: Uint8List(1),
            empty: const Text('Nothing'),
            onPages: (n, all) => told = (n, all),
          ),
        ),
      ),
    );
    await wait(tester);
  }

  testWidgets('a long file: only what is on the screen, one at a time', (
    tester,
  ) async {
    sizes = List.filled(100, (595, 842));
    await show(tester);
    expect(told, (100, true));
    expect(drawn.map((p) => p.$1), contains(0));
    expect(drawn.length, lessThan(5));
    expect(most, 1);
    expect(drawn.first.$2, closeTo(909, 2));

    final list = find.byType(Scrollable);
    await tester.drag(list, const Offset(0, -12000));
    await wait(tester);
    // Drawn where it stopped, and the first ones are let go.
    expect(drawn.last.$1, greaterThan(6));
    expect(drawn.length, lessThan(12));
    expect(find.byKey(const ValueKey('pdf-page-0')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page as big as a poster is drawn smaller', (tester) async {
    sizes = [(3000, 4000)];
    await show(tester);
    final (_, w, h) = drawn.single;
    expect(h, closeTo(PdfPages.longest, 20));
    expect(w / h, closeTo(.75, .01));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no pages: said', (tester) async {
    sizes = [];
    await show(tester);
    expect(find.text('Nothing'), findsOneWidget);
    expect(told, (0, true));
  });
}
