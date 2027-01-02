import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/card_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// A board opened by steps (Applications' Quick view): a card more in each
/// column with every picture, until all are there; none is left out.
void main() {
  testWidgets('by steps: the top cards first, then the rest', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    Widget board({required bool bySteps}) => ProviderScope(
      key: ValueKey(bySteps),
      overrides: [databaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CardBoard(
              boardKey: 'made.up',
              maxColumns: 2,
              bySteps: bySteps,
              cards: [
                for (var i = 0; i < 6; i++)
                  BoardCard(
                    '$i',
                    SizedBox(height: 60, child: Text('Card $i')),
                    column: i < 4 ? 0 : 1,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final cards = find.textContaining('Card ');
    await tester.pumpWidget(board(bySteps: true));
    expect(cards, findsNWidgets(2));
    await tester.pump();
    expect(cards, findsNWidgets(4));
    await tester.pump();
    expect(cards, findsNWidgets(5));
    await tester.pumpAndSettle();
    expect(cards, findsNWidgets(6));
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(board(bySteps: false));
    expect(cards, findsNWidgets(6));
    expect(tester.takeException(), isNull);
  });
}
