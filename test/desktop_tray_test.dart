import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/desktop_shell.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';
import 'test_helpers.dart';

/// Windows: the tray (keep running with the window closed, start with
/// Windows). The window's side is windows/runner/flutter_window.cpp.
void main() {
  late AppDatabase db;
  late List<MethodCall> calls;
  setUpAll(loadReviewFonts);

  setUp(() {
    db = openWorkspaceTestDatabase();
    calls = [];
    DesktopShell.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopShell.channel, (call) async {
          calls.add(call);
          return null;
        });
  });
  tearDown(() {
    DesktopShell.enabled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopShell.channel, null);
    db.close();
  });

  test('the title bar is told the app’s colours, once for each look', () async {
    final light = buildAppTheme(Brightness.light).extension<Clarity>()!;
    final dark = buildAppTheme(Brightness.dark).extension<Clarity>()!;
    DesktopShell.titleBar(light, Brightness.light);
    DesktopShell.titleBar(light, Brightness.light);
    expect(calls.single.method, 'titleBar');
    final said = calls.single.arguments as Map;
    expect(said['bar'], light.chrome.toARGB32() & 0xFFFFFF);
    expect(said['dark'], isFalse);
    DesktopShell.titleBar(dark, Brightness.dark);
    expect((calls.last.arguments as Map)['dark'], isTrue);
    expect(calls, hasLength(2));
  });

  test('on by default; "Start with Windows" only with the tray, and left '
      'alone in a developer\'s copy', () async {
    final prefs = UiPrefs(db);
    await DesktopShell.configure(prefs, release: true);
    expect(calls.single.method, 'configure');
    expect(calls.single.arguments, {
      'keepInTray': true,
      'startWithWindows': true,
      'startNotifier': false,
    });

    prefs.set(keepInTrayPref, 'off');
    await DesktopShell.configure(prefs, release: true);
    expect(calls.last.arguments, {
      'keepInTray': false,
      'startWithWindows': false,
      'startNotifier': true,
    });

    await DesktopShell.configure(prefs, release: false);
    expect(calls.last.arguments, {'keepInTray': false});

    // With notifications switched off there's nothing to stay for.
    prefs
      ..clearPrefix(keepInTrayPref)
      ..set(desktopAlertsPref, 'off');
    expect(keepInTrayOn(prefs), isFalse);
    prefs.set(keepInTrayPref, 'on');
    expect(keepInTrayOn(prefs), isTrue);

    // Not on Windows: nothing is asked.
    DesktopShell.enabled = false;
    await DesktopShell.configure(prefs, release: true);
    await DesktopShell.show();
    await DesktopShell.quit();
    expect(await DesktopShell.isInstalledCopy(), isFalse);
    expect(calls, hasLength(3));
  });

  test('the first time the window goes to the tray, a notification says '
      'where it is (once)', () async {
    final shown = <String>[];
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        desktopToasterProvider.overrideWith(
          (ref) async =>
              (id, title, body, {link, sound = true}) async => shown.add(title),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(desktopShellProvider);
    await Future<void>.delayed(Duration.zero);
    // (The taskbar icon's number too.)
    expect(calls.map((c) => c.method), ['configure', 'badge']);

    Future<void> hidden() async {
      final message = DesktopShell.channel.codec.encodeMethodCall(
        const MethodCall('hiddenToTray'),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(DesktopShell.channel.name, message, (_) {});
    }

    await hidden();
    expect(shown, ['S&A Hub is still running']);
    await hidden();
    expect(shown, hasLength(1));
  });

  testWidgets('Settings › Notifications: the tray and starting with Windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          availableAppTabsProvider.overrideWithValue(const [AppTab.todo]),
          desktopToasterProvider.overrideWith(
            (ref) async => (id, title, body, {link, sound = true}) async {},
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(child: NotificationsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    SwitchListTile tile(String key) => tester.widget(find.byKey(ValueKey(key)));
    expect(tile('desktop-tray').value, isTrue);
    expect(tile('desktop-startup').value, isTrue);
    if (reviewCapture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/desktop-settings-tray.png'),
      );
      // 3000×2000 at 200%.
      tester.view.physicalSize = const Size(3000, 2000);
      tester.view.devicePixelRatio = 2;
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/hi-res-settings-tray.png'),
      );
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const ValueKey('desktop-tray')));
    await tester.pumpAndSettle();
    expect(keepInTrayOn(UiPrefs(db)), isFalse);
    expect(calls.last.arguments['keepInTray'], isFalse);
    // Without the tray, it can't wait there when Windows starts.
    expect(tile('desktop-startup').value, isFalse);
    expect(tile('desktop-startup').onChanged, isNull);

    await tester.tap(find.byKey(const ValueKey('desktop-tray')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('desktop-startup')));
    await tester.pumpAndSettle();
    expect(startWithWindowsOn(UiPrefs(db)), isFalse);
    expect(keepInTrayOn(UiPrefs(db)), isTrue);
    expect(tester.takeException(), isNull);
  });
}
