import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/clarity.dart';
import '../design/tone.dart';
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'app_diagnostic_log.dart';
import 'daily_reports_service.dart' show reportBadgeProvider;
import 'desktop_alerts.dart';
import 'run_watch.dart';
import 'uploads.dart';
import 'windows_notifier.dart';

/// Settings › Notifications (Windows): closing the window leaves S&A Hub
/// running in the tray. Until it's chosen, only while notifications need it:
/// not with them switched off, nor once the small program beside it brings
/// them with the app closed (windows_notifier.dart), which takes far less
/// memory.
const keepInTrayPref = 'desktop.tray';
bool keepInTrayOn(UiPrefs prefs) => switch (prefs.get(keepInTrayPref)) {
  'off' => false,
  'on' => true,
  _ => desktopAlertsOn(prefs) && !backgroundNotifyReady(prefs),
};

/// …and it starts with Windows: S&A Hub in the tray, or only the small
/// program (on unless switched off; only with one of the two).
const startWithWindowsPref = 'desktop.startup';
bool canStartWithWindows(UiPrefs prefs) =>
    keepInTrayOn(prefs) || backgroundNotifyReady(prefs);
bool startWithWindowsOn(UiPrefs prefs) =>
    canStartWithWindows(prefs) && prefs.get(startWithWindowsPref) != 'off';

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
        if (release ?? kReleaseMode) ...{
          'startWithWindows': startWithWindowsOn(prefs),
          'startNotifier': !keepInTrayOn(prefs),
        },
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

  /// What is still on its way online (the shell sets it): closing waits for
  /// that, out of sight.
  static bool Function()? sending;

  /// The window is being closed: true once it may. With the tray nobody had
  /// to wait for a file to go up; now closing hides the window at once and
  /// ends when it's sent, or after [longest] (changes are kept on the device
  /// and go up next time). False: it was opened again meanwhile.
  static Future<bool> finishSending({
    Duration longest = const Duration(seconds: 45),
  }) async {
    if (!enabled || !(sending?.call() ?? false)) return true;
    try {
      await channel.invokeMethod<void>('hide');
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
    final clock = Stopwatch()..start();
    while ((sending?.call() ?? false) && clock.elapsed < longest) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    try {
      return await channel.invokeMethod<bool>('isHidden') ?? true;
    } on PlatformException {
      return true;
    }
  }

  /// Out of sight at once, while the app ends.
  static Future<void> hide() async {
    if (!enabled) return;
    try {
      await channel.invokeMethod<void>('hide');
    } on MissingPluginException {
      // An older window: it goes when the app has ended.
    } on PlatformException {
      // The same.
    }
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
  // Notifications with the app closed.
  ref.listen(windowsNotifierProvider, (_, _) {});
  DesktopShell.sending = () {
    final sync = ref.read(cloudSyncProvider);
    return Uploads.busy || sync.phase == SyncPhase.live && sync.pending > 0;
  };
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
  ref.onDispose(() {
    DesktopShell.sending = null;
    DesktopShell.channel.setMethodCallHandler(null);
  });
});
