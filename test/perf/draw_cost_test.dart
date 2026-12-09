import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/widgets/numeric_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the speed check found slow to draw, kept from coming back: an
/// Opacity layer on every dimmed tracker field, and a fade over the whole
/// page on every page change.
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
}
