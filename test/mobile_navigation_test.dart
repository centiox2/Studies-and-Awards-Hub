import 'package:client_tracker/app.dart';
import 'package:client_tracker/services/app_info.dart';
import 'package:client_tracker/state/app_state.dart';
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

  test('each role is offered its own four pages', () {
    final all = AppTab.values;
    expect(suggestedMobileBarTabs(all, UserRole.admin), [
      AppTab.start,
      AppTab.dailyReports,
      AppTab.revenue,
      AppTab.applications,
    ]);
    expect(suggestedMobileBarTabs(all, UserRole.adminTeam), [
      AppTab.start,
      AppTab.week,
      AppTab.dailyReports,
      AppTab.applications,
    ]);
    expect(suggestedMobileBarTabs(all, UserRole.team), [
      AppTab.start,
      AppTab.dailyReports,
      AppTab.todo,
      AppTab.applications,
    ]);
    // Only pages the person may open, filled up from the others.
    expect(
      suggestedMobileBarTabs([
        AppTab.start,
        AppTab.home,
        AppTab.reports,
        AppTab.history,
        AppTab.staff,
        AppTab.settings,
      ], UserRole.director),
      [AppTab.start, AppTab.reports, AppTab.home, AppTab.history],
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
    expect(container.read(mobileBarTabsProvider), [
      AppTab.start,
      AppTab.dailyReports,
      AppTab.revenue,
      AppTab.applications,
    ]);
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
    final before = container.read(mobileBarTabsProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-cancel')));
    await tester.pumpAndSettle();
    expect(container.read(mobileBarTabsProvider), before);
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

  test('a bar saved before Home opens Home where it had the Overview', () {
    final prefs = container.read(uiPrefProvider);
    const key = 'navigation.bottom.user.1';
    prefs.set(key, '["home","todo","history"]');
    container.invalidate(mobileNavigationProvider);
    const now = [AppTab.start, AppTab.todo, AppTab.history];
    expect(container.read(mobileBarTabsProvider), now);
    // Saved since: the Overview is the Overview.
    const chosen = [AppTab.home, AppTab.start];
    container.read(mobileNavigationProvider.notifier).save(chosen);
    container.invalidate(mobileNavigationProvider);
    expect(container.read(mobileBarTabsProvider), chosen);
    // Not something this app wrote: the usual bar.
    prefs.set(key, '{"tabs":3}');
    container.invalidate(mobileNavigationProvider);
    expect(container.read(mobileNavigationProvider), isNull);
  });

  test('restoring the default order forgets the saved choice', () {
    final notifier = container.read(mobileNavigationProvider.notifier);
    notifier.save([AppTab.revenue, AppTab.staff]);
    expect(container.read(mobileNavigationProvider), [
      AppTab.revenue,
      AppTab.staff,
    ]);
    notifier.reset();
    expect(container.read(mobileNavigationProvider), isNull);
    expect(
      container.read(uiPrefProvider).get('navigation.bottom.user.1'),
      isNull,
    );
  });

  test('custom order persists and switching people keeps separate choices', () {
    const chosen = [AppTab.todo, AppTab.dailyReports, AppTab.applications];
    container.read(mobileNavigationProvider.notifier).save(chosen);
    expect(container.read(mobileBarTabsProvider), chosen);
    container.invalidate(mobileNavigationProvider);
    expect(container.read(mobileBarTabsProvider), chosen);
    container.read(currentUserProvider.notifier).signedIn(_other);
    expect(container.read(mobileNavigationProvider), isNull);
    container.read(mobileNavigationProvider.notifier).save([AppTab.history]);
    container.read(currentUserProvider.notifier).signedIn(_admin);
    expect(container.read(mobileBarTabsProvider), chosen);
  });

  test(
    'revoked access removes a saved destination and provides a safe fallback',
    () {
      container.read(mobileNavigationProvider.notifier).save([AppTab.revenue]);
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
      expect(
        container.read(mobileBarTabsProvider),
        isNot(contains(AppTab.revenue)),
      );
      expect(container.read(mobileBarTabsProvider), isNotEmpty);
    },
  );

  test('empty or excessive choices are refused, duplicates are removed', () {
    final settings = container.read(mobileNavigationProvider.notifier);
    expect(() => settings.save([]), throwsArgumentError);
    expect(
      () => settings.save(AppTab.values.take(5).toList()),
      throwsArgumentError,
    );
    settings.save([AppTab.todo, AppTab.todo, AppTab.history]);
    expect(container.read(mobileBarTabsProvider), [
      AppTab.todo,
      AppTab.history,
    ]);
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
    // Home and Settings are everyone's, and the File converter: it works on
    // the device itself.
    const own = [AppTab.start, AppTab.converter, AppTab.settings];
    expect(container.read(availableAppTabsProvider), own);
    expect(container.read(mobileBarTabsProvider), own);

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
      expect(find.textContaining('The bar is full'), findsOneWidget);
      ButtonStyleButton add() => tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('nav-add-todo')),
      );
      expect(add().onPressed, isNull);
      await tapKey('nav-remove-reports');
      expect(find.textContaining('3 of 4'), findsOneWidget);
      expect(
        find.textContaining('Add a page to put it in the bar'),
        findsOneWidget,
      );
      expect(add().onPressed, isNotNull);
      await tapKey('nav-add-todo');
      await tapKey('nav-up-todo');
      await tapKey('nav-save');
      expect(container.read(mobileBarTabsProvider), [
        AppTab.start,
        AppTab.applications,
        AppTab.todo,
        AppTab.week,
      ]);
      final bar = find.byType(NavigationBar);
      expect(
        find.descendant(of: bar, matching: find.text('To-do')),
        findsOneWidget,
      );
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      expect(find.text('Revenue'), findsOneWidget);
      await tester.tap(find.text('Revenue'));
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.revenue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
