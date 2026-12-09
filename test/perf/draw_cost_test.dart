import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/clarity.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/widgets/numeric_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the speed check found slow to draw, kept from coming back: an
/// Opacity layer on every dimmed tracker field, a fade over the whole page
/// on every page change, and a clip on every chart bar and meter.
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
