import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/services/search_text.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/state/app_state.dart';

import 'test_helpers.dart';

/// Search ignores punctuation, and quick search finds a client from any
/// page and opens their card.
void main() {
  group('TextSearch', () {
    test('ignores case, accents, commas and full stops', () {
      expect(searchKey("O'Brien, Mary."), 'obrien mary');
      expect(searchKey('José-Luis'), 'jose luis');
      expect(TextSearch('obrien').matches('O. Brien'), isTrue);
      expect(TextSearch("o'brien").matches('OBrien Mary'), isTrue);
      expect(TextSearch('Mary, Wanjiku').matches('Wanjiku Mary'), isTrue);
      expect(TextSearch('mary.').matches('Mary Wanjiku'), isTrue);
      expect(TextSearch('peter').matches('Mary Wanjiku'), isFalse);
    });

    test('an empty or punctuation-only search matches everything', () {
      expect(TextSearch('').isEmpty, isTrue);
      expect(TextSearch(' ,. ').isEmpty, isTrue);
      expect(TextSearch(',').matches('anything'), isTrue);
    });

    test('every word must be found, across fields', () {
      final s = TextSearch('ecu ellis');
      expect(s.matchesAny(['Alice', 'ECU', 'Ellis']), isTrue);
      expect(s.matchesAny(['Alice', 'ECU', 'Devon']), isFalse);
    });
  });

  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  const csv =
      'Student name,RTO name,Country,Doc submit date,App submitted date,'
      'Offer letter received date,COE issue date,Status,Assignee,To do list\n'
      "Siobhan O'Brien,ECU,Australia,,,,,Statement building,Ellis,\n"
      'Ben Otieno,AIBT,Australia,,,,,Awaiting offer letter,Devon,\n';

  Future<void> pumpAs(WidgetTester tester, UserRole role) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          sessionProvider.overrideWith(() => _As(role)),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openSearch(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('quick search finds a client without the apostrophe and opens '
      'their card', (tester) async {
    ApplicationRepository(db).importCsv(csv);
    await pumpAs(tester, UserRole.admin);
    await openSearch(tester);
    await tester.enterText(find.byType(TextField).last, 'obrien');
    await tester.pumpAndSettle();
    // (The menu has a heading of that name too.)
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('quick-search')),
        matching: find.text('Clients'),
      ),
      findsOneWidget,
    );
    expect(find.text("Siobhan O'Brien"), findsOneWidget);
    expect(find.text('Ben Otieno'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // The client's card is open, over the page the search started on.
    expect(find.text("Siobhan O'Brien"), findsWidgets);
    expect(find.text('ECU'), findsWidgets);
    expect(find.textContaining('Search clients, students'), findsNothing);
  });

  testWidgets('quick search finds a student in Student tracker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        sessionProvider.overrideWith(() => _As(UserRole.admin)),
        availableAppTabsProvider.overrideWithValue(const [
          AppTab.home,
          AppTab.students,
          AppTab.settings,
        ]),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(studentsCacheProvider.notifier)
        .put(
          StudentsData.fromJson({
            'version': 'v1',
            'columns': const [],
            'me': 7,
            'sees_all': true,
            'students': [
              {'id': 'r1', 'n': 'Wanjiru Kamau', 's': 'Ongoing', 'c': 'Tori'},
              {'id': 'r2', 'n': 'Peter Otieno', 's': 'On hold', 'c': 'Tori'},
            ],
          }),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openSearch(tester);
    await tester.enterText(find.byType(TextField).last, 'kamau');
    await tester.pumpAndSettle();
    // (The menu says "Students" too.)
    expect(find.text('Students'), findsWidgets);
    expect(find.text('Wanjiru Kamau'), findsOneWidget);
    expect(find.text('Peter Otieno'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // The student's details are open.
    expect(find.text('Wanjiru Kamau'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard search keeps the highlighted result visible', (
    tester,
  ) async {
    ApplicationRepository(db).importCsv(
      [
        csv.split('\n').first,
        for (var i = 1; i <= 8; i++)
          'Scrolling client $i,ECU,Australia,,,,,Statement building,Ellis,',
      ].join('\n'),
    );
    await pumpAs(tester, UserRole.admin);
    tester.view.physicalSize = const Size(390, 330);
    await tester.pumpAndSettle();
    await openSearch(tester);
    await tester.enterText(find.byType(TextField).last, 'scrolling client');
    await tester.pumpAndSettle();

    final first = find.text('Scrolling client 1');
    final last = find.text('Scrolling client 8');
    expect(first.hitTestable(), findsOneWidget);
    expect(last.hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(first.hitTestable(), findsOneWidget);
  });

  testWidgets('view-only accounts can search too', (tester) async {
    ApplicationRepository(db).importCsv(csv);
    await pumpAs(tester, UserRole.director);
    await openSearch(tester);
    expect(find.textContaining('Search clients, students'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'otieno');
    await tester.pumpAndSettle();
    expect(find.text('Ben Otieno'), findsOneWidget);
    // Nothing that changes data is offered.
    expect(find.text('New week…'), findsNothing);
  });
}

class _As extends SessionNotifier {
  _As(this.role);
  final UserRole role;
  @override
  UserRole? build() => role;
}
