import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/clarity.dart';
import '../design/tone.dart';
import '../state/app_state.dart';
import 'app_diagnostic_log.dart';
import 'daily_reports_service.dart' show reportBadgeProvider;
import 'desktop_alerts.dart';
import 'run_watch.dart';

/// Settings › Notifications (Windows): closing the window leaves S&A Hub
/// running in the tray, so notifications keep coming (on unless switched
/// off).
const keepInTrayPref = 'desktop.tray';
bool keepInTrayOn(UiPrefs prefs) => prefs.get(keepInTrayPref) != 'off';

/// …and it starts with Windows, in the tray (on unless switched off; only
/// with the tray).
const startWithWindowsPref = 'desktop.startup';
bool startWithWindowsOn(UiPrefs prefs) =>
    keepInTrayOn(prefs) && prefs.get(startWithWindowsPref) != 'off';

/// Said once, the first time the window goes to the tray.
const trayToldPref = 'desktop.tray.told';

/// Windows: the tray icon, closing to the tray and starting with Windows.
/// The work is done by the app's window (windows/runner/flutter_window.cpp)
/// over this channel.
class DesktopShell {
  /// Set by main() for the real app on Windows.
  static bool enabled = false;

  static const channel = MethodChannel('sahub/desktop');

  /// Applies this computer's settings. "Start with Windows" is left alone
  /// in debug builds, so a developer's copy isn't put in Windows' start-up
  /// list.
  static Future<void> configure(UiPrefs prefs, {bool? release}) async {
    if (!enabled) return;
    try {
      await channel.invokeMethod<void>('configure', {
        'keepInTray': keepInTrayOn(prefs),
        if (release ?? kReleaseMode)
          'startWithWindows': startWithWindowsOn(prefs),
      });
    } on MissingPluginException {
      // An older window without the tray: nothing to set.
    } on PlatformException {
      // Windows refused (the registry, say): the window carries on.
    }
  }

  static Clarity? _bar;

  /// The window's title bar (windows/runner/title_bar.cpp), in the colours
  /// of the menu under it. Asked with every build of the app; only said when
  /// they change.
  static void titleBar(Clarity c, Brightness brightness) {
    if (!enabled || identical(_bar, c)) return;
    _bar = c;
    int rgb(Color color) => color.toARGB32() & 0xFFFFFF;
    unawaited(
      channel
          .invokeMethod<void>('titleBar', {
            'bar': rgb(c.chrome),
            'text': rgb(c.text),
            'quiet': rgb(c.textMuted),
            'hover': rgb(c.selectedBg),
            'press': rgb(Color.alphaBlend(c.press, c.selectedBg)),
            'dark': brightness == Brightness.dark,
          })
          // An older window, or Windows refused: it keeps the colours it has.
          .catchError((Object _) {}),
    );
  }

  /// How much is new, on the app's button in the taskbar (0: no mark).
  static void badge(int count) {
    if (!enabled) return;
    final color = (_bar ?? Clarity.light).tone(Tone.red).solid;
    unawaited(
      channel
          .invokeMethod<void>('badge', {
            'count': count,
            'color': color.toARGB32() & 0xFFFFFF,
          })
          // An older window: no mark.
          .catchError((Object _) {}),
    );
  }

  /// In the tray: lets Windows take back memory the app isn't using.
  static Future<void> trimMemory() async {
    if (!enabled) return;
    try {
      await channel.invokeMethod<void>('trimMemory');
    } on MissingPluginException {
      // An older window: nothing to trim.
    } on PlatformException {
      // Windows refused: the memory stays where it is.
    }
  }

  /// Whether this copy is the one S&A Hub's installer put here for this
  /// person (so it can update itself in place).
  static Future<bool> isInstalledCopy() async {
    if (!enabled) return false;
    try {
      return await channel.invokeMethod<bool>('isInstalledCopy') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Really closes the app, as Quit in the tray's menu does.
  static Future<void> quit() async {
    if (!enabled) return;
    RunWatch.active?.closed();
    await AppDiagnosticLog.flush();
    await channel.invokeMethod<void>('quit');
  }

  /// Brings the window up (from the tray, or a notification).
  static Future<void> show() async {
    if (!enabled) return;
    try {
      await channel.invokeMethod<void>('show');
    } on MissingPluginException {
      // Nothing to bring up.
    } on PlatformException {
      // Nothing to bring up.
    }
  }
}

/// Starts the tray (main() turns it on, on Windows) and answers the window:
/// the first time it goes to the tray, a notification says where it is.
final desktopShellProvider = Provider<void>((ref) {
  if (!DesktopShell.enabled) return;
  final prefs = ref.read(uiPrefProvider);
  unawaited(DesktopShell.configure(prefs));
  // Chats and notifications not read yet.
  ref.listen(
    reportBadgeProvider.select((b) => (b?.unread ?? 0) + (b?.inbox ?? 0)),
    (_, count) => DesktopShell.badge(count),
    fireImmediately: true,
  );
  DesktopShell.channel.setMethodCallHandler((call) async {
    if (call.method != 'hiddenToTray') return null;
    if (prefs.get(trayToldPref) != null || !desktopAlertsOn(prefs)) {
      return null;
    }
    prefs.set(trayToldPref, '1');
    try {
      final show = await ref.read(desktopToasterProvider.future);
      await show?.call(
        700001,
        'S&A Hub is still running',
        'It’s in the tray, by the clock, so notifications keep coming. '
            'Right-click its icon to quit.',
        sound: false,
      );
    } catch (_) {
      // Windows refused the notification: the tray icon is still there.
    }
    return null;
  });
  ref.onDispose(() => DesktopShell.channel.setMethodCallHandler(null));
});
