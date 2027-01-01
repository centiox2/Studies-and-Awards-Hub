import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/screens/ai_summary/ai_summary_screen.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// What the bug sweep (item 85) found, kept fixed.
void main() {
  group('Staff › Rename', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    for (final button in ['Cancel', 'Save']) {
      testWidgets('$button closes it without an error', (tester) async {
        tester.view.physicalSize = const Size(1600, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final id = StaffRepository(db).add('Quinn Test');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              adminSessionProvider.overrideWith(SignedInSession.new),
            ],
            child: const ClientTrackerApp(),
          ),
        );
        await tester.pumpAndSettle();
        ProviderScope.containerOf(tester.element(find.byType(ClientTrackerApp)))
            .read(navTabProvider.notifier)
            .set(AppTab.staff);
        await tester.pumpAndSettle();
        // The last of the names: further down the list.
        await tester.ensureVisible(find.byTooltip('Actions for Quinn Test'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Actions for Quinn Test'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Quinn Renamed');
        // The controller was disposed as the dialog started closing, while
        // it still showed the field.
        await tester.tap(find.text(button).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsNothing);
        final name = StaffRepository(db)
            .getAll()
            .firstWhere((s) => s.id == id)
            .name;
        expect(name, button == 'Save' ? 'Quinn Renamed' : 'Quinn Test');
      });
    }
  });

  testWidgets('offline: AI summary says it could not load at once, not after '
      'half a minute of loading', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith(
            (ref) async => throw Exception('offline'),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Unable to load AI summaries'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    // It keeps trying meanwhile; then the plain message.
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load AI summaries.'), findsOneWidget);
  });
}
