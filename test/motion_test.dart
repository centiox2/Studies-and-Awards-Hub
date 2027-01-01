import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/widgets/motion.dart';

/// Changing view: each is built once, the old one is gone at once, and only
/// small things are ever see-through.
void main() {
  testWidgets('the row the arrow keys reach comes into sight', (tester) async {
    Widget rows(int at) => MaterialApp(
      home: SingleChildScrollView(
        child: Column(
          children: [
            for (var i = 0; i < 40; i++)
              RevealWhen(
                i == at,
                key: ValueKey(i),
                child: SizedBox(height: 50, child: Text('row $i')),
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(rows(0));
    await tester.pumpWidget(rows(3));
    await tester.pumpAndSettle();
    // In sight already: nothing moves.
    expect(tester.getTopLeft(find.text('row 0')).dy, 0);
    await tester.pumpWidget(rows(20));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byKey(const ValueKey(20))).dy, 600);
    await tester.pumpWidget(rows(1));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const ValueKey(1))).dy, 0);
  });

  testWidgets('the page that is leaving is not built again', (tester) async {
    final starts = <String, int>{};
    Widget page(String name) =>
        KeyedSubtree(key: ValueKey(name), child: _Page(name, starts));
    Widget app(String name) =>
        MaterialApp(home: RiseSwitcher(child: page(name)));

    await tester.pumpWidget(app('tracker'));
    expect(starts, {'tracker': 1});

    await tester.pumpWidget(app('revenue'));
    await tester.pump(const Duration(milliseconds: 50));
    // One page at a time: two over each other, see-through, take far more
    // memory than either.
    expect(find.text('tracker'), findsNothing);
    expect(find.text('revenue'), findsOneWidget);
    expect(starts, {'tracker': 1, 'revenue': 1});

    await tester.pumpAndSettle();
    expect(find.text('tracker'), findsNothing);
    expect(starts, {'tracker': 1, 'revenue': 1});
  });

  testWidgets('a card fades; something big is simply there, and gone early', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    Future<RenderLightFade> at(double opacity, Size size) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: LightFade(
              opacity: opacity,
              child: SizedBox.fromSize(
                size: size,
                child: const ColoredBox(color: Color(0xFF123456)),
              ),
            ),
          ),
        ),
      );
      return tester.renderObject(find.byType(LightFade));
    }

    final colour = paints..rect(color: const Color(0xFF123456));
    const card = Size(300, 100), panel = Size(350, 280);
    expect((await at(.4, card)).fades, isTrue);
    expect((await at(1, card)).fades, isFalse);
    // Coming in: there from the start.
    await at(0, panel);
    var big = await at(.4, panel);
    expect(big.fades, isFalse);
    expect(big, colour);
    // On its way out: still there at first, then gone.
    expect(await at(.9, panel), colour);
    expect(await at(.7, panel), colour);
    big = await at(.3, panel);
    expect(big, isNot(colour));
    expect(await at(0, card), isNot(colour));
  });

  testWidgets('only the new page takes clicks', (tester) async {
    var oldTaps = 0;
    var newTaps = 0;
    Widget app(bool second) => MaterialApp(
      home: RiseSwitcher(
        child: KeyedSubtree(
          key: ValueKey(second),
          child: SizedBox.expand(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => second ? newTaps++ : oldTaps++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(100, 100));
    expect(oldTaps, 0);
    expect(newTaps, 1);
  });
}

class _Page extends StatefulWidget {
  const _Page(this.name, this.starts);
  final String name;
  final Map<String, int> starts;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    widget.starts.update(widget.name, (n) => n + 1, ifAbsent: () => 1);
  }

  @override
  Widget build(BuildContext context) => Text(widget.name);
}
