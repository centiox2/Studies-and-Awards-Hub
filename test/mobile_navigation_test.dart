import 'package:client_tracker/app.dart';
import 'package:client_tracker/services/app_info.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

const _admin = AppUser(
  id: 1,
  username: 'amina',
  fullName: 'Amina',
  role: UserRole.admin,
);
const _other = AppUser(
  id: 2,
  username: 'ellis',
  fullName: 'Ellis',
  role: UserRole.admin,
);

const _adminBar = [
  MenuPage.home,
  MenuPage.tasks,
  MenuPage.inbox,
  MenuPage.revenue,
];

void main() {
  late ProviderContainer container;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        currentUserProvider.overrideWith(() => _Person(_admin)),
      ],
    );
    addTearDown(container.dispose);
  });

  List<MenuPage> bar() => [
    for (final e in container.read(mobileBarProvider)) e.page,
  ];

  test('each role is offered its own four pages', () {
    final all = menuEntriesFor(AppTab.values);
    List<MenuPage> suggested(List<MenuEntry> menu, UserRole role) => [
      for (final e in suggestedMobileBar(menu, role)) e.page,
    ];
    expect(suggested(all, UserRole.admin), _adminBar);
    expect(suggested(all, UserRole.adminTeam), [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.tracker,
    ]);
    expect(suggested(all, UserRole.team), [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.students,
    ]);
    expect(suggested(all, UserRole.director), [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.reports,
    ]);
    // Only pages the person may open, filled up from the others.
    expect(
      suggested(
        menuEntriesFor([
          AppTab.start,
          AppTab.home,
          AppTab.reports,
          AppTab.history,
          AppTab.converter,
          AppTab.staff,
          AppTab.settings,
        ]),
        UserRole.director,
      ),
      [MenuPage.home, MenuPage.reports, MenuPage.tools, MenuPage.settings],
    );
  });

  testWidgets('first sign-in on a phone: choose the bottom bar, once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppInfo.showWhatsNew = true;
    addTearDown(() => AppInfo.showWhatsNew = false);
    // "What's new" was seen already: only the bottom bar is asked.
    container.read(uiPrefProvider).set('seen_version', AppInfo.version);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-first-time')), findsOneWidget);
    expect(find.text('Choose your bottom bar'), findsOneWidget);
    // The admin's suggestion, saved as it is.
    await tester.tap(find.byKey(const ValueKey('nav-save')));
    await tester.pumpAndSettle();
    expect(bar(), _adminBar);
    expect(container.read(mobileNavigationAskedProvider), isTrue);

    // Opening the app again asks nothing.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-first-time')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('"Not now" keeps the usual bar and does not ask again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppInfo.showWhatsNew = true;
    addTearDown(() => AppInfo.showWhatsNew = false);
    container.read(uiPrefProvider).set('seen_version', AppInfo.version);
    final before = bar();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-cancel')));
    await tester.pumpAndSettle();
    expect(bar(), before);
    expect(container.read(mobileNavigationAskedProvider), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('desktop never asks about the bottom bar', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppInfo.showWhatsNew = true;
    addTearDown(() => AppInfo.showWhatsNew = false);
    container.read(uiPrefProvider).set('seen_version', AppInfo.version);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-first-time')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('phones: pull down on a page for the latest', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(navTabProvider.notifier).set(AppTab.history);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pull-refresh-history')), findsOneWidget);
    final version = container.read(dataVersionProvider);
    await tester.fling(
      find.byKey(const ValueKey('pull-refresh-history')),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    // Downloaded (nothing online in tests) and the page read again.
    expect(container.read(dataVersionProvider), greaterThan(version));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  group('a bar saved by an older version', () {
    const key = 'navigation.bottom.user.1';
    List<MenuPage> saved(String json) {
      container.read(uiPrefProvider).set(key, json);
      container.invalidate(mobileNavigationProvider);
      return bar();
    }

    test('before Home: its Overview button opens Home', () {
      expect(saved('["home","week","revenue"]'), [
        MenuPage.home,
        MenuPage.tracker,
        MenuPage.revenue,
      ]);
    });

    test('pages that are one page now are one button', () {
      expect(saved('{"tabs":["todo","dailyReports","history","week"]}'), [
        MenuPage.tasks,
        MenuPage.tracker,
      ]);
      expect(saved('{"tabs":["home","reports","staff","start"]}'), [
        MenuPage.reports,
        MenuPage.settings,
        MenuPage.home,
      ]);
    });

    test('not something this app wrote: the usual bar', () {
      expect(saved('{"tabs":3}'), _adminBar);
      expect(saved('{"tabs":["gone"]}'), _adminBar);
      expect(container.read(mobileNavigationProvider), isNull);
    });
  });

  test('restoring the default order forgets the saved choice', () {
    final notifier = container.read(mobileNavigationProvider.notifier);
    notifier.save([MenuPage.revenue, MenuPage.settings]);
    expect(container.read(mobileNavigationProvider), [
      MenuPage.revenue,
      MenuPage.settings,
    ]);
    notifier.reset();
    expect(container.read(mobileNavigationProvider), isNull);
    expect(
      container.read(uiPrefProvider).get('navigation.bottom.user.1'),
      isNull,
    );
  });

  test('custom order persists and switching people keeps separate choices', () {
    const chosen = [MenuPage.reports, MenuPage.tasks, MenuPage.applications];
    container.read(mobileNavigationProvider.notifier).save(chosen);
    expect(bar(), chosen);
    container.invalidate(mobileNavigationProvider);
    expect(bar(), chosen);
    container.read(currentUserProvider.notifier).signedIn(_other);
    expect(container.read(mobileNavigationProvider), isNull);
    container.read(mobileNavigationProvider.notifier).save([MenuPage.tracker]);
    container.read(currentUserProvider.notifier).signedIn(_admin);
    expect(bar(), chosen);
  });

  test(
    'revoked access removes a saved destination and provides a safe fallback',
    () {
      container.read(mobileNavigationProvider.notifier).save([
        MenuPage.revenue,
      ]);
      container
          .read(currentUserProvider.notifier)
          .update(
            const AppUser(
              id: 1,
              username: 'amina',
              fullName: 'Amina',
              role: UserRole.admin,
              pages: {'applications'},
            ),
          );
      expect(
        container.read(availableAppTabsProvider),
        isNot(contains(AppTab.revenue)),
      );
      expect(bar(), isNot(contains(MenuPage.revenue)));
      expect(bar(), isNotEmpty);
    },
  );

  test('empty or excessive choices are refused, duplicates are removed', () {
    final settings = container.read(mobileNavigationProvider.notifier);
    expect(() => settings.save([]), throwsArgumentError);
    expect(
      () => settings.save(const [
        MenuPage.home,
        MenuPage.tasks,
        MenuPage.tracker,
        MenuPage.applications,
        MenuPage.reports,
      ]),
      throwsArgumentError,
    );
    settings.save([MenuPage.tasks, MenuPage.tasks, MenuPage.tracker]);
    expect(bar(), [MenuPage.tasks, MenuPage.tracker]);
    settings.reset();
    expect(container.read(mobileNavigationProvider), isNull);
    container.invalidate(mobileNavigationProvider);
    expect(container.read(mobileNavigationProvider), isNull);
  });

  testWidgets('an empty page assignment stays restricted even via shortcuts', (
    tester,
  ) async {
    container
        .read(currentUserProvider.notifier)
        .update(
          const AppUser(
            id: 1,
            username: 'amina',
            fullName: 'Amina',
            role: UserRole.admin,
            pages: {},
          ),
        );
    // Home, the Inbox, Settings and Tools are everyone's, App insights every
    // admin's.
    const own = [
      AppTab.start,
      AppTab.inbox,
      AppTab.converter,
      AppTab.appInsights,
      AppTab.settings,
    ];
    expect(container.read(availableAppTabsProvider), own);
    expect(bar(), [
      MenuPage.home,
      MenuPage.inbox,
      MenuPage.tools,
      MenuPage.settings,
    ]);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    container.read(navTabProvider.notifier).set(AppTab.week);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('home-page')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('New week…'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'phone settings save a reordered bar and More still opens other pages',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      container.read(navTabProvider.notifier).set(AppTab.settings);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tapKey(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      // The phone menu first, then Appearance.
      await tapKey('settings-cat-appearance');
      await tapKey('customize-navigation');
      // A preview of the bar; a full bar can't take another page.
      expect(find.byKey(const ValueKey('nav-preview')), findsOneWidget);
      expect(find.textContaining('4 of 4'), findsOneWidget);
      ButtonStyleButton add() => tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('nav-add-week')),
      );
      expect(add().onPressed, isNull);
      await tapKey('nav-remove-inbox');
      expect(find.textContaining('3 of 4'), findsOneWidget);
      expect(find.text('Drag a page here'), findsOneWidget);
      expect(add().onPressed, isNotNull);
      await tapKey('nav-add-week');
      // Dragged one place up, before Revenue.
      await tester.drag(
        find.byKey(const ValueKey('nav-move-week')),
        const Offset(0, -52),
      );
      await tester.pumpAndSettle();
      await tapKey('nav-save');
      expect(bar(), [
        MenuPage.home,
        MenuPage.tasks,
        MenuPage.tracker,
        MenuPage.revenue,
      ]);
      final buttons = find.byKey(const ValueKey('phone-bar'));
      expect(
        find.descendant(of: buttons, matching: find.text('Tracker')),
        findsOneWidget,
      );
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('more-applications')));
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.applications);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
