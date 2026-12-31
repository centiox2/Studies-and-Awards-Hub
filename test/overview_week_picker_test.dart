import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/week_label.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'test_helpers.dart';

/// Picking a week in the Overview's header moves every dated card to it,
/// not only the week's own card.
void main() {
  late AppDatabase db;

  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
  }

  int staffId() =>
      db.raw.select('SELECT id FROM staff WHERE name = ?;', [
            'Ellis',
          ]).first['id']!
          as int;

  void saveOn(int weekId, int index, {required int newClients}) {
    final day = WeekRepository(db).getDays(weekId)[index];
    ClientCountRepository(db).saveCount(
      dayId: day.id,
      staffId: staffId(),
      newClients: newClients,
      existingClients: 0,
    );
  }

  Finder textIn(String key, String text) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.textContaining(text),
  );

  testWidgets('an earlier week moves the summary, money and trend cards', (
    tester,
  ) async {
    final weeks = WeekRepository(db);
    final now = DateTime.now();
    final past = weeks.createWeekFor(now.subtract(const Duration(days: 21)));
    final current = weeks.createWeekFor(now);
    // Friday of the past week: 3 clients and 43.21 in. Today: 12.34 in.
    saveOn(past.id, 4, newClients: 3);
    saveOn(current.id, 0, newClients: 7);
    final revenue = RevenueRepository(db);
    revenue.add(past.endDate, 4321);
    revenue.add(DateTime(now.year, now.month, now.day), 1234);

    await pumpApp(tester);
    await openOverview(tester);
    expect(textIn('quick-week', 'This week'), findsOneWidget);
    expect(textIn('overview-revenue-today', '12.34'), findsOneWidget);
    expect(textIn('overview-client-trend', 'through today'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('week-picker')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(shortRangeLabel(past.startDate, past.endDate)).last,
    );
    await tester.pumpAndSettle();

    final friday = DateFormat('EEE d MMM').format(past.endDate);
    final monday = DateFormat('d MMM').format(past.startDate);
    // The day, week and month cards are the past week's.
    expect(textIn('quick-today', friday), findsOneWidget);
    expect(textIn('quick-week', 'Week of $monday'), findsOneWidget);
    final weekValue = tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('quick-week')),
        matching: find.bySubtype<Text>(),
      ),
    );
    expect(weekValue.map((t) => t.data), contains('3'));
    expect(find.text('Clients on $friday'), findsOneWidget);
    // Money in is as of that Friday.
    expect(textIn('overview-revenue-today', '43.21'), findsOneWidget);
    expect(textIn('overview-revenue-today', friday), findsOneWidget);
    // The trend runs through it.
    expect(
      textIn(
        'overview-client-trend',
        '4 weeks through ${DateFormat('d MMM').format(past.endDate)}',
      ),
      findsOneWidget,
    );
  });
}
