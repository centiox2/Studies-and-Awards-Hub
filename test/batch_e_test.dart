import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart'
    show viewedAgo;
import 'package:client_tracker/screens/settings/navigation_section.dart'
    show NavigationEditor;
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/detail_pane.dart';

import 'test_helpers.dart';

/// Batch E: sahub:// links, Recently viewed and search.
void main() {
  // Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) async {
    if (!capture) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/review/$name.png'),
    );
  }

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable)
            .parent
            .parent
            .parent
            .parent
            .parent
            .path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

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
        'sahub://client/%FF',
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
      'Ben Otieno,AIBT,Australia,,,,,Awaiting offer letter,Devon,\n'
      'Cara Mwangi,Kaplan,Australia,,,,,Awaiting offer letter,Devon,\n';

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
    expect(find.text('Recently viewed'), findsOneWidget);
    // (Home, behind, has them too.)
    Finder found(Finder f) =>
        find.descendant(of: find.byType(Dialog), matching: f);
    final rows = found(find.textContaining('just now'));
    expect(rows, findsNWidgets(2));
    await tester.tap(found(find.text("Siobhan O'Brien")));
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
    // A link to a client with a % in the name.
    await tester.enterText(
      find.byKey(const ValueKey('quick-search-field')),
      'sahub://client/half%2050%25%20ltd',
    );
    await tester.pumpAndSettle();
    expect(find.text('Open half 50% ltd'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-search-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-search')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding a bottom-bar button: that page’s quick actions, what '
      'was opened there lately, and changing the bar', (tester) async {
    ApplicationRepository(db).importCsv(csv);
    final container = await pumpApp(tester, size: const Size(390, 844));
    container.read(mobileNavigationProvider.notifier).save(const [
      MenuPage.reports,
      MenuPage.applications,
      MenuPage.tasks,
      MenuPage.tracker,
    ]);
    await tester.pumpAndSettle();
    final bar = container.read(mobileBarProvider);
    expect(bar.map((e) => e.page), contains(MenuPage.applications));
    // Something opened in Applications lately.
    container
        .read(recentlyViewedProvider.notifier)
        .note(const AppLink(LinkKind.client, 'ben otieno'), 'Ben Otieno');

    await tester.longPress(find.text(AppTab.applications.shortLabel).last);
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('bar-actions'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Applications')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('bar-recent-sahub://client/ben%20otieno')),
    );
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('AIBT'), findsWidgets);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();

    // A quick tap still just opens the page.
    await tester.tap(find.text(bar.first.shortLabel).last);
    await tester.pumpAndSettle();
    expect(bar.first.has(container.read(navTabProvider)), isTrue);
    expect(sheet, findsNothing);

    // More: change the bar.
    await tester.longPress(find.text('More').last);
    await tester.pumpAndSettle();
    expect(find.text('Bottom bar'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bar-action-edit')));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationEditor), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('tablet', () {
    setUp(() => TouchScreen.enabled = true);
    tearDown(() => TouchScreen.enabled = false);

    testWidgets('held sideways, a client opens beside the list, which stays '
        'in use; everything is big enough for a finger', (tester) async {
      ApplicationRepository(db).importCsv(csv);
      final container = await pumpApp(tester, size: const Size(1400, 900));
      container.read(navTabProvider.notifier).set(AppTab.applications);
      await tester.pumpAndSettle();
      await shot('tablet-applications');
      await tester.tap(find.text('All applications').hitTestable().first);
      await tester.pumpAndSettle();
      await shot('tablet-applications-list');
      // The list is lazy, and the filters with their labels come first.
      await tester.scrollUntilVisible(
        find.text('Ben Otieno'),
        200,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('applications-filters')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ben Otieno').first);
      await tester.pumpAndSettle();
      final pane = find.byKey(const ValueKey('detail-pane'));
      expect(pane, findsOneWidget);
      expect(tester.getTopRight(pane).dx, 1400);
      expect(container.read(detailPaneWidthProvider), greaterThan(400));
      expect(
        find.descendant(of: pane, matching: find.text('AIBT')),
        findsWidgets,
      );

      await shot('tablet-pane');
      // The list is still there to tap: the other client replaces it.
      await tester.scrollUntilVisible(
        find.text('Cara Mwangi'),
        300,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('applications-filters')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('Cara Mwangi').first);
      await tester.pumpAndSettle();
      expect(pane, findsOneWidget);
      expect(
        find.descendant(of: pane, matching: find.text('Kaplan')),
        findsWidgets,
      );
      expect(
        find.descendant(of: pane, matching: find.text('AIBT')),
        findsNothing,
      );

      // Buttons are at least 44 points tall.
      for (final b in tester.widgetList<ButtonStyleButton>(
        find.descendant(
          of: pane,
          matching: find.byWidgetPredicate(
            (w) => w is FilledButton || w is OutlinedButton || w is TextButton,
          ),
        ),
      )) {
        final size = tester.getSize(find.byWidget(b));
        expect(size.height, greaterThanOrEqualTo(44), reason: '$b');
      }

      await tester.tap(
        find.descendant(of: pane, matching: find.byTooltip('Close')),
      );
      await tester.pumpAndSettle();
      expect(pane, findsNothing);
      expect(container.read(detailPaneWidthProvider), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('upright, or on a phone, it is still a dialog', (tester) async {
      ApplicationRepository(db).importCsv(csv);
      final container = await pumpApp(tester, size: const Size(900, 1400));
      container.read(navTabProvider.notifier).set(AppTab.applications);
      await tester.pumpAndSettle();
      await tester.tap(find.text('All applications').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ben Otieno').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-pane')), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });
}
