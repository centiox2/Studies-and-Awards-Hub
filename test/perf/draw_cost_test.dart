import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/clarity.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/widgets/numeric_field.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the speed check found slow to draw, kept from coming back: an
/// Opacity layer on every dimmed tracker field, a fade over the whole page
/// on every page change, and a real text editor in every tracker cell.
void main() {
  Widget app(Widget child) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(body: child),
  );

  testWidgets('a dimmed (future day) field is drawn faded, without a layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Row(
          children: [
            NumericField(
              key: const ValueKey('dim'),
              value: 4,
              onChanged: (_) {},
              confirmEdit: () async => true,
            ),
            NumericField(
              key: const ValueKey('plain'),
              value: 4,
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('dim')),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    // The number, drawn at rest (Text) or in the editor (EditableText).
    Color textOf(String key) {
      final w = tester.widget(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.text('4'),
        ),
      );
      return switch (w) {
        Text(:final style) => style!.color!,
        EditableText(:final style) => style.color!,
        _ => throw StateError('no number in $key'),
      };
    }

    // Still looks dimmed: its number about half as strong as a normal one.
    expect(textOf('dim').a, closeTo(textOf('plain').a * 0.45, 0.01));
  });

  testWidgets('changing page slides the new one in, with no fade layer', (
    tester,
  ) async {
    var page = 'a';
    late StateSetter set;
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return KeptPages<String>(
              current: page,
              builder: (p) => Text('page $p'),
            );
          },
        ),
      ),
    );
    set(() => page = 'b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Mid-change: the new page is moving, but nothing is see-through.
    expect(find.text('page b'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(KeptPages<String>),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    final move = tester.widgetList<Transform>(
      find.ancestor(of: find.text('page b'), matching: find.byType(Transform)),
    );
    expect(move.any((t) => t.transform.getTranslation().y > 0), isTrue);
    await tester.pumpAndSettle();
  });

  group('a big grid of cells', () {
    const n = 40;
    late List<FocusNode> nodes;
    late List<int> values;
    late int asked;

    Future<void> pumpGrid(WidgetTester tester, {bool guarded = false}) async {
      nodes = [for (var i = 0; i < n; i++) FocusNode()];
      addTearDown(() {
        for (final f in nodes) {
          f.dispose();
        }
      });
      values = List.filled(n, 0);
      asked = 0;
      await tester.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, setState) => Wrap(
              children: [
                for (var i = 0; i < n; i++)
                  NumericField(
                    key: ValueKey('cell-$i'),
                    value: values[i],
                    focusNode: nodes[i],
                    nextFocusNode: i + 1 < n ? nodes[i + 1] : null,
                    plusOne: PlusOne.onHover,
                    confirmEdit: guarded
                        ? () async {
                            asked++;
                            return false;
                          }
                        : null,
                    onChanged: (v) => setState(() => values[i] = v),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder editorIn(int i) => find.descendant(
      of: find.byKey(ValueKey('cell-$i')),
      matching: find.byType(EditableText),
    );

    testWidgets('only the first few are real editors at rest', (tester) async {
      await pumpGrid(tester);
      expect(find.byType(NumericField), findsNWidgets(n));
      expect(
        find.byType(EditableText).evaluate().length,
        lessThanOrEqualTo(12),
      );
      expect(editorIn(n - 1), findsNothing);
    });

    testWidgets('pointing at a cell makes it an editor', (tester) async {
      await pumpGrid(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byKey(const ValueKey('cell-30'))),
      );
      await tester.pumpAndSettle();
      expect(editorIn(30), findsOneWidget);
      // And the "+1" shows, as on any hovered cell.
      expect(find.byTooltip('Add one'), findsOneWidget);
    });

    testWidgets('a tap opens a drawn cell ready to type', (tester) async {
      await pumpGrid(tester);
      await tester.tap(find.byKey(const ValueKey('cell-30')));
      await tester.pumpAndSettle();
      expect(nodes[30].hasPrimaryFocus, isTrue);
      expect(tester.widget<EditableText>(editorIn(30)).focusNode, nodes[30]);
      await tester.enterText(editorIn(30), '4');
      await tester.pumpAndSettle();
      expect(values[30], 4);
    });

    testWidgets('Enter moves on to a drawn cell, with its number selected', (
      tester,
    ) async {
      await pumpGrid(tester);
      values[20] = 7;
      await tester.tap(find.byKey(const ValueKey('cell-19')));
      await tester.pumpAndSettle();
      // Rebuild so cell 20 shows its 7.
      await tester.enterText(editorIn(19), '1');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(nodes[20].hasPrimaryFocus, isTrue);
      final editor = tester.widget<EditableText>(editorIn(20));
      expect(editor.controller.text, '7');
      expect(
        editor.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      // Typing replaces it.
      await tester.enterText(editorIn(20), '9');
      await tester.pumpAndSettle();
      expect(values[20], 9);
    });

    testWidgets('Tab reaches drawn cells in order', (tester) async {
      await pumpGrid(tester);
      nodes[25].requestFocus();
      await tester.pumpAndSettle();
      expect(editorIn(25), findsOneWidget);
      expect(nodes[25].hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(nodes[26].hasPrimaryFocus, isTrue);
      expect(editorIn(26), findsOneWidget);
    });

    testWidgets('a guarded drawn cell asks before opening', (tester) async {
      await pumpGrid(tester, guarded: true);
      await tester.tap(find.byKey(const ValueKey('cell-30')));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(nodes[30].hasFocus, isFalse);
    });
  });

  group('split bars are one shape, not clipped boxes', () {
    const a = Color(0xFF00AA00), b = Color(0xFF0000AA);
    test('parts in order, sized by count, hard edges', () {
      final g = splitFill(
        [(3, a), (1, b)],
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ) as LinearGradient;
      expect(g.colors, [a, a, b, b]);
      expect(g.stops, [0, 0.75, 0.75, 1]);
    });

    test('an empty part is left out; nothing at all draws nothing', () {
      final one = splitFill(
        [(0, a), (5, b)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ) as LinearGradient;
      expect(one.colors, [b, b]);
      final none = splitFill(
        [(0, a)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ) as LinearGradient;
      expect(none.colors.every((c) => c.a == 0), isTrue);
    });

    testWidgets('meters draw without a clip', (tester) async {
      await tester.pumpWidget(
        app(
          const Column(
            children: [
              Meter(label: 'Done', value: 3, max: 10),
              SplitMeter(label: 'Ann', newCount: 2, existingCount: 3, max: 9),
            ],
          ),
        ),
      );
      expect(find.byType(ClipRRect), findsNothing);
      expect(find.text('Ann'), findsOneWidget);
    });
  });
}
