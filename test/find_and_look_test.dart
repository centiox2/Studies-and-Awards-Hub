import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart';
import 'package:client_tracker/screens/settings/settings_index.dart';
import 'package:client_tracker/screens/settings/tour_dialog.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/services/profile_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/widgets/motion.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:client_tracker/widgets/sliding_mark.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

/// The search for everything (settings, tools and colleagues in it), the
/// theme's pictures, and the mark that slides between tabs.
void main() {
  setUpAll(loadShotFonts);

  Finder key(String k) => find.byKey(ValueKey(k));
  Finder inSearch(String text) => find.descendant(
    of: key('quick-search'),
    matching: find.text(text, findRichText: true),
  );

  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  const csv =
      'Student name,RTO name,Country,Doc submit date,App submitted date,'
      'Offer letter received date,COE issue date,Status,Assignee,To do list\n'
      'Theo Sample,ECU,Australia,,,,,Statement building,Ellis,\n'
      'Ben Sample,AIBT,Australia,,,,,Awaiting offer letter,Devon,\n';

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
    List<StaffPerson> people = const [],
  }) async {
    ApplicationRepository(db).importCsv(csv);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          sessionProvider.overrideWith(SignedInSession.new),
          staffDirectoryProvider.overrideWith((ref) async => people),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    container
        .read(themeModeProvider.notifier)
        .set(brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light);
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> search(
    WidgetTester tester,
    ProviderContainer container,
    String text,
  ) async {
    showQuickSearch(container.read(shellContextProvider)!).ignore();
    await tester.pumpAndSettle();
    await tester.enterText(key('quick-search-field'), text);
    await tester.pumpAndSettle();
  }

  group('the search for everything', () {
    testWidgets('finds a setting by another word and opens it', (tester) async {
      final container = await pump(tester);
      await search(tester, container, 'swahili');
      expect(inSearch('Language'), findsOne);
      expect(inSearch('In Appearance'), findsOne);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.settings);
      expect(find.byKey(const ValueKey('language-sw')), findsOne);
      expect(container.read(settingsCategoryRequestProvider), isNull);
    });

    testWidgets('finds a tool', (tester) async {
      final container = await pump(tester);
      await search(tester, container, 'exchange rate');
      await tester.tap(inSearch('Currency converter'));
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.converter);
      expect(key('tools-currencies'), findsOne);
    });

    testWidgets('the arrows and the mouse choose without searching again', (
      tester,
    ) async {
      final container = await pump(tester);
      await search(tester, container, 'sample');
      expect(inSearch('Theo Sample'), findsOne);
      Finder open() => find.descendant(
        of: key('quick-search'),
        matching: find.byIcon(Icons.keyboard_return),
      );
      double at() => tester.getCenter(open()).dy;
      final first = at();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(at(), greaterThan(first));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(inSearch('Ben Sample')));
      await tester.pumpAndSettle();
      expect(at(), first);
    });

    testWidgets('says so when nothing is found, and starts again', (
      tester,
    ) async {
      final container = await pump(tester);
      await search(tester, container, 'zzzz');
      expect(inSearch('No matches for “zzzz”'), findsOne);
      await tester.tap(key('quick-search-clear'));
      await tester.pumpAndSettle();
      expect(inSearch('Commands'), findsOne);
    });
  });

  testWidgets('every setting found is one that Settings has', (tester) async {
    final container = await pump(tester);
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await tester.pumpAndSettle();
    for (final MapEntry(key: id, value: place) in settingPlaces.entries) {
      if (place.who == SettingFor.adminOnline ||
          place.who == SettingFor.account) {
        continue; // (With accounts.)
      }
      await tester.enterText(key('settings-search'), place.title);
      await tester.pumpAndSettle();
      expect(key('settings-result-$id'), findsOne, reason: id);
    }
  });

  testWidgets('the theme is chosen by its picture', (tester) async {
    final container = await pump(tester);
    container.read(navTabProvider.notifier).set(AppTab.settings);
    container.read(settingsCategoryRequestProvider.notifier).open('appearance');
    await tester.pumpAndSettle();
    await tester.tap(key('theme-dark'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(
      Theme.of(tester.element(key('theme-dark'))).brightness,
      Brightness.dark,
    );
  });

  testWidgets('lighter on this device: remembered, nothing moves, and only '
      'the page before is kept', (tester) async {
    addTearDown(() => Lighter.set(false));
    final container = await pump(tester);
    final nav = container.read(navTabProvider.notifier);
    for (final tab in [AppTab.students, AppTab.applications]) {
      nav.set(tab);
      await tester.pumpAndSettle();
    }
    nav.set(AppTab.settings);
    container.read(settingsCategoryRequestProvider.notifier).open('appearance');
    await tester.pumpAndSettle();
    int kept() =>
        find.byType(PageActivity, skipOffstage: false).evaluate().length;
    final before = kept();
    expect(before, greaterThan(2));

    await tester.ensureVisible(key('lighter-switch'));
    final context = tester.element(key('lighter-switch'));
    await tester.tap(key('lighter-switch'));
    await tester.pumpAndSettle();
    expect(context.mounted, isTrue, reason: 'the page didn’t start over');
    expect(Motion.of(context, Motion.slow), Duration.zero);
    expect(Lighter.on, isTrue);
    expect(container.read(uiPrefProvider).get('lighter'), '1');
    expect(kept(), 2);

    await tester.tap(key('lighter-switch'));
    await tester.pumpAndSettle();
    expect(context.mounted, isTrue, reason: 'the page didn’t start over');
    expect(Motion.of(context, Motion.slow), Motion.slow);
    expect(Lighter.on, isFalse);
  });

  testWidgets('the tour turns its pages with less motion asked for', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTour(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(key('tour-next'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(key('tour-page-1').hitTestable(), findsOne);
  });

  group('the mark', () {
    Future<List<Rect>> slide(WidgetTester tester, {bool less = false}) async {
      final drawn = <Rect>[];
      final keys = [GlobalKey(), GlobalKey()];
      Widget at(int i) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: less),
          child: Align(
            alignment: Alignment.topLeft,
            child: SlidingMark(
              keys: keys,
              selected: i,
              paint: (_, rect) => drawn.add(rect),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final k in keys)
                    SizedBox(key: k, width: 100, height: 20),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(at(0));
      expect(drawn.last, const Rect.fromLTWH(0, 0, 100, 20));
      drawn.clear();
      await tester.pumpWidget(at(1));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpAndSettle();
      return drawn;
    }

    testWidgets('slides to the one chosen', (tester) async {
      final drawn = await slide(tester);
      expect(drawn.first.left, 0);
      expect(drawn.any((r) => r.left > 0 && r.left < 100), isTrue);
      expect(drawn.last, const Rect.fromLTWH(100, 0, 100, 20));
    });

    testWidgets('is there at once with less motion asked for', (tester) async {
      final drawn = await slide(tester, less: true);
      expect(drawn.toSet(), {const Rect.fromLTWH(100, 0, 100, 20)});
    });

    testWidgets('a switch keeps working as its choices change', (tester) async {
      var chosen = 'a';
      Widget app(List<String> all) => MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => AppSegments<String>(
              options: [for (final o in all) (o, o, ValueKey('o-$o'))],
              selected: chosen,
              onChanged: (v) => set(() => chosen = v),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(['a', 'b', 'c']));
      await tester.tap(key('o-c'));
      await tester.pumpAndSettle();
      expect(chosen, 'c');
      await tester.pumpWidget(app(['a', 'b']));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the front door', () {
    Future<void> open(
      WidgetTester tester, {
      required bool accounts,
      Size size = const Size(1440, 900),
      double ratio = 1,
      double text = 1,
      Brightness brightness = Brightness.light,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      SharedPreferences.setMockInitialValues({
        'themeMode':
            (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
                .index,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            accountsEnabledProvider.overrideWithValue(accounts),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    testWidgets('asks for who it is without a name or password', (
      tester,
    ) async {
      await open(tester, accounts: true);
      await tester.tap(key('login-submit'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your username and password.'), findsOne);
      await tester.enterText(key('login-password'), 'made up');
      bool hidden() => tester
          .widget<EditableText>(
            find.descendant(
              of: key('login-password'),
              matching: find.byType(EditableText),
            ),
          )
          .obscureText;
      expect(hidden(), isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pumpAndSettle();
      expect(hidden(), isFalse);
    });

    testWidgets('fits the largest text on the smallest phone', (tester) async {
      await open(tester, accounts: true, size: const Size(320, 568), text: 2);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(key('login-submit'));
      expect(tester.takeException(), isNull);
    });

    for (final (name, size, text, ratio, brightness) in shotModes) {
      for (final accounts in [true, false]) {
        testWidgets('pictures ${accounts ? 'login' : 'profiles'} $name', (
          tester,
        ) async {
          await open(
            tester,
            accounts: accounts,
            size: size,
            ratio: ratio,
            text: text,
            brightness: brightness,
          );
          expect(tester.takeException(), isNull);
          if (!captureShots) return;
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              '../tool/shots/review/find-$name-'
              '${accounts ? 'login' : 'profiles'}.png',
            ),
          );
        });
      }
    }
  });

  for (final (name, size, text, ratio, brightness) in shotModes) {
    testWidgets('fits and pictures $name', (tester) async {
      Future<void> shot(String what) async {
        expect(tester.takeException(), isNull);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/find-$name-$what.png'),
        );
      }

      final container = await pump(
        tester,
        size: size,
        ratio: ratio,
        text: text,
        brightness: brightness,
      );
      showQuickSearch(container.read(shellContextProvider)!).ignore();
      await tester.pumpAndSettle();
      await shot('start');
      await tester.enterText(key('quick-search-field'), 'sa');
      await tester.pumpAndSettle();
      await shot('found');
      await tester.enterText(key('quick-search-field'), 'zzzz');
      await tester.pumpAndSettle();
      await shot('nothing');
      Navigator.of(tester.element(key('quick-search-field'))).pop();
      container.read(navTabProvider.notifier).set(AppTab.settings);
      container
          .read(settingsCategoryRequestProvider.notifier)
          .open('appearance');
      await tester.pumpAndSettle();
      await shot('appearance');
    });
  }
}
