import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/app_select.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Choices open the app's own menu (as on every other menu), not Flutter's
/// older dropdown list.
void main() {
  testWidgets('a filter opens the app menu, ticks the choice, picks All', (
    tester,
  ) async {
    final picked = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: AppSelect<String?>(
                key: const ValueKey('status'),
                value: 'Ongoing',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status'),
                items: const [
                  DropdownMenuItem(value: null, child: Text('All')),
                  DropdownMenuItem(value: 'Ongoing', child: Text('Ongoing')),
                  DropdownMenuItem(value: 'On hold', child: Text('On hold')),
                ],
                onChanged: picked.add,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Ongoing'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('status')));
    await tester.pumpAndSettle();
    // The app's menu, under the field, with a tick by the choice.
    final menu = find.byWidgetPredicate((w) => w is PopupMenuItem);
    expect(menu, findsNWidgets(3));
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(
      tester.getTopLeft(menu.first).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const ValueKey('status'))).dy,
      ),
    );
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();
    expect(picked, [null]);
    expect(menu, findsNothing);
    expect(find.text('All'), findsOneWidget);
    // Closing without a choice changes nothing.
    await tester.tap(find.byKey(const ValueKey('status')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(picked, [null]);
  });

  test('no page uses the older dropdown any more', () {
    final old = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            RegExp(r'\bDropdownButton(FormField)?<')
                .hasMatch(f.readAsStringSync()))
          f.path,
    ];
    expect(old, isEmpty);
  });
}
