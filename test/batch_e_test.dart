import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart'
    show viewedAgo;
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/state/app_state.dart';

import 'test_helpers.dart';

/// Batch E: sahub:// links, Recently viewed and search.
void main() {
  group('links', () {
    test('read and written back the same', () {
      for (final url in [
        'sahub://task/42',
        'sahub://student/recAbC123',
        'sahub://client/siobhan%20o\'brien',
        'sahub://staff/3',
        'sahub://page/students',
        'sahub://new/task',
        'sahub://new/todo',
      ]) {
        final link = AppLink.parse(url);
        expect(link, isNotNull, reason: url);
        expect(AppLink.parse(link!.url), link, reason: url);
      }
      expect(AppLink.parse('sahub://task/42')!.id, '42');
      expect(
        AppLink.parse('sahub://client/siobhan%20o\'brien')!.id,
        "siobhan o'brien",
      );
      expect(AppLink.parse('sahub://page/students')!.tab, AppTab.students);
    });

    test('anything else is turned away', () {
      for (final url in [
        null,
        '',
        'https://example.com/task/1',
        'sahub://task/abc',
        'sahub://task/-3',
        'sahub://student/../../etc',
        'sahub://page/nowhere',
        'sahub://new/payment',
        'sahub://delete/everything',
        'sahub://client/',
        'sahub://task/${'9' * 300}',
      ]) {
        expect(AppLink.parse(url), isNull, reason: url);
      }
    });

    test('what page a link belongs to', () {
      expect(linkTab(AppLink.task(1)), AppTab.dailyReports);
      expect(linkTab(const AppLink(LinkKind.newTodo)), AppTab.todo);
      expect(linkTab(const AppLink(LinkKind.client, 'x')), AppTab.applications);
      expect(linkTab(AppLink.page(AppTab.revenue)), AppTab.revenue);
    });

    test('how long ago', () {
      final now = DateTime(2026, 12, 9, 15);
      expect(viewedAgo(now, now), 'just now');
      expect(
        viewedAgo(now.subtract(const Duration(minutes: 5)), now),
        '5 min ago',
      );
      expect(viewedAgo(DateTime(2026, 12, 9, 9), now), '6 h ago');
      expect(viewedAgo(DateTime(2026, 12, 8, 22), now), 'yesterday');
      expect(viewedAgo(DateTime(2026, 12, 4, 10), now), '4 Dec');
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

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> openSearch(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> closeDialog(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  testWidgets('what you opened comes back under Recently viewed, newest '
      'first, and opens again', (tester) async {
    ApplicationRepository(db).importCsv(csv);
    final container = await pumpApp(tester);
    for (final name in ['obrien', 'otieno']) {
      await openSearch(tester);
      await tester.enterText(find.byType(TextField).last, name);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await closeDialog(tester);
    }
    final recent = container.read(recentlyViewedProvider);
    expect(recent.map((r) => r.title), ['Ben Otieno', "Siobhan O'Brien"]);
    expect(recent.first.link.url, 'sahub://client/ben%20otieno');

    await openSearch(tester);
    expect(find.text('RECENTLY VIEWED'), findsOneWidget);
    final rows = find.textContaining('just now');
    expect(rows, findsNWidgets(2));
    await tester.tap(find.text("Siobhan O'Brien"));
    await tester.pumpAndSettle();
    expect(find.text('ECU'), findsWidgets);
    // Opened again: first now.
    expect(
      container.read(recentlyViewedProvider).first.title,
      "Siobhan O'Brien",
    );
    // Kept on this device for this person.
    expect(
      db.raw
          .select("SELECT v FROM sync_state WHERE k LIKE 'ui.recent.%'")
          .single['v'],
      contains('siobhan'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a link opens the client’s card, and their card copies a link '
      'to them', (tester) async {
    ApplicationRepository(db).importCsv(csv);
    final container = await pumpApp(tester);
    container
        .read(pendingLinkProvider.notifier)
        .open(AppLink.parse('sahub://client/ben%20otieno')!);
    await tester.pumpAndSettle();
    expect(container.read(pendingLinkProvider), isNull);
    expect(find.text('AIBT'), findsWidgets);
    expect(container.read(navTabProvider), AppTab.applications);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('copy-link')));
    await tester.pumpAndSettle();
    expect(copied, 'sahub://client/ben%20otieno');
    expect(find.textContaining('Link copied'), findsOneWidget);
  });

  testWidgets('a link to something gone says so', (tester) async {
    final container = await pumpApp(tester);
    container
        .read(pendingLinkProvider.notifier)
        .open(const AppLink(LinkKind.client, 'nobody here'));
    await tester.pumpAndSettle();
    expect(
      find.text('That application isn’t in Applications any more.'),
      findsOneWidget,
    );
    container
        .read(pendingLinkProvider.notifier)
        .open(AppLink.page(AppTab.revenue));
    await tester.pumpAndSettle();
    expect(container.read(navTabProvider), AppTab.revenue);
  });

  testWidgets('on a phone, search fills the screen with a way back', (
    tester,
  ) async {
    ApplicationRepository(db).importCsv(csv);
    await pumpApp(tester, size: const Size(390, 844));
    await tester.tap(find.byTooltip('Search').first);
    await tester.pumpAndSettle();
    final dialog = tester.getSize(find.byKey(const ValueKey('quick-search')));
    expect(dialog.width, 390);
    await tester.enterText(
      find.byKey(const ValueKey('quick-search-field')),
      'otieno',
    );
    await tester.pumpAndSettle();
    expect(find.text('Ben Otieno'), findsOneWidget);
    // A row is big enough for a finger.
    expect(
      tester
          .getSize(
            find
                .ancestor(
                  of: find.text('Ben Otieno'),
                  matching: find.byType(InkWell),
                )
                .first,
          )
          .height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.byKey(const ValueKey('quick-search-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-search')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
