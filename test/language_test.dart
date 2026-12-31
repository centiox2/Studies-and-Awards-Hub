import 'package:client_tracker/app.dart';
import 'package:client_tracker/l10n/language.dart';
import 'package:client_tracker/l10n/swahili.dart';
import 'package:client_tracker/l10n/words.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

/// The app in Swahili (docs/languages.md).
void main() {
  setUpAll(loadShotFonts);
  tearDown(() => useLanguage(AppLanguage.english));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    AppTab tab = AppTab.start,
    Size size = const Size(1366, 900),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
  }) async {
    SharedPreferences.setMockInitialValues({
      'themeMode':
          (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
              .index,
    });
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(tab)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(sampleReportCalls),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  test('every phrase says something, and keeps its marks', () {
    for (final MapEntry(key: en, value: sw) in swahili.entries) {
      expect(sw.trim(), isNotEmpty, reason: en);
      expect(sw, sw.trim(), reason: en);
      expect(sw.endsWith('…'), en.endsWith('…'), reason: en);
      expect(sw.endsWith('?'), en.endsWith('?'), reason: en);
    }
  });

  test('a phrase that isn’t there stays in English', () {
    expect(tr('Save'), 'Save');
    useLanguage(AppLanguage.swahili);
    expect(tr('Save'), 'Hifadhi');
    expect(tr('Ellis Ndegwa'), 'Ellis Ndegwa');
    expect(const TrText('Save').data, 'Hifadhi');
  });

  testWidgets('the pages change where they are, and back', (tester) async {
    final c = await pump(tester);
    expect(find.text('Tasks'), findsWidgets);
    expect(find.text('Kazi'), findsNothing);
    c.read(languageProvider.notifier).set(AppLanguage.swahili);
    await tester.pumpAndSettle();
    expect(find.text('Kazi'), findsWidgets);
    expect(find.text('Tasks'), findsNothing);
    expect(find.textContaining('Habari za'), findsWidgets);
    // Kept on this device.
    expect(c.read(uiPrefProvider).get('language'), 'sw');
    c.read(languageProvider.notifier).set(AppLanguage.english);
    await tester.pumpAndSettle();
    expect(find.text('Kazi'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chosen in Settings', (tester) async {
    final c = await pump(
      tester,
      tab: AppTab.settings,
      size: const Size(1400, 4000),
    );
    final choice = find.byKey(const ValueKey('language-sw'));
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(c.read(languageProvider), AppLanguage.swahili);
    expect(find.text('Lugha'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // UI_REVIEW_CAPTURE=1: pages in Swahili on each screen.
  for (final (mode, size, scale, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      for (final tab in [AppTab.start, AppTab.dailyReports, AppTab.settings]) {
        final c = await pump(
          tester,
          tab: tab,
          size: size,
          ratio: ratio,
          text: scale,
          brightness: brightness,
        );
        c.read(languageProvider.notifier).set(AppLanguage.swahili);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../tool/shots/review/$mode-swahili-${tab.name}.png',
          ),
        );
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
