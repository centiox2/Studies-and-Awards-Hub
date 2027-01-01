import 'dart:async';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/empty_state.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The search box every page shares (a cross and Escape empty it), and "Try
/// again" showing that it's trying.
void main() {
  Widget app(Widget child) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(body: child),
  );

  testWidgets('a search is emptied by its cross and by Escape', (tester) async {
    final words = TextEditingController();
    addTearDown(words.dispose);
    final told = <String>[];
    await tester.pumpWidget(
      app(SearchField(controller: words, hint: 'Find', onChanged: told.add)),
    );
    expect(find.byTooltip('Clear'), findsNothing);
    await tester.enterText(find.byType(SearchField), 'visa');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(words.text, isEmpty);
    expect(find.byTooltip('Clear'), findsNothing);

    await tester.enterText(find.byType(SearchField), 'visa');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(words.text, isEmpty);
    expect(told, ['visa', '', 'visa', '']);
  });

  testWidgets('in a window, Escape empties it first and then closes', (
    tester,
  ) async {
    final words = TextEditingController();
    addTearDown(words.dispose);
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppWindow<void>(
              context: context,
              builder: (_) => AppWindow(
                title: 'Choose someone',
                child: SearchField(
                  controller: words,
                  hint: 'Find',
                  autofocus: true,
                  onChanged: (_) {},
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchField), 'amina');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(words.text, isEmpty);
    expect(find.text('Choose someone'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Choose someone'), findsNothing);
  });

  testWidgets('Try again shows it’s trying and can’t be pressed twice', (
    tester,
  ) async {
    var tries = 0;
    var answer = Completer<void>();
    await tester.pumpWidget(
      app(
        EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Couldn’t read it',
          onRetry: () {
            tries++;
            return answer.future;
          },
        ),
      ),
    );
    await tester.tap(find.byType(TryAgainButton));
    await tester.pump();
    expect(tester.widget<AppButton>(find.byType(AppButton)).working, isTrue);
    await tester.tap(find.byType(TryAgainButton));
    await tester.pump();
    expect(tries, 1);
    // It fails again: the words stay, and so does the way to try.
    answer.completeError('offline');
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t read it'), findsOneWidget);
    answer = Completer<void>()..complete();
    await tester.tap(find.byType(TryAgainButton));
    await tester.pumpAndSettle();
    expect(tries, 2);
    expect(tester.widget<AppButton>(find.byType(AppButton)).working, isFalse);
  });
}
