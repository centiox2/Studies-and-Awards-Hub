import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/cloud_config.dart';
import '../screens/settings/notifications_section.dart' show todoRemindersOn;
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'alert_sound.dart';
import 'app_diagnostic_log.dart';
import 'cloud/cloud_api.dart' show CloudException;
import 'desktop_alerts.dart';
import 'desktop_shell.dart';

/// Settings › Notifications (Windows): notifications also with S&A Hub
/// closed (on unless switched off), from the small program beside it
/// (windows/notifier, docs/windows-agent.md).
const backgroundNotifyPref = 'notify.background';

/// Whether the person wants them on this computer.
bool backgroundNotifyOn(UiPrefs prefs) =>
    desktopAlertsOn(prefs) && prefs.get(backgroundNotifyPref) != 'off';

/// Set while the program has its key: then closing the window can really
/// close S&A Hub ([keepInTrayOn]).
const backgroundReadyPref = 'notify.background.ready';
bool backgroundNotifyReady(UiPrefs prefs) =>
    backgroundNotifyOn(prefs) && prefs.get(backgroundReadyPref) != null;

/// How the program is, for Settings.
enum NotifierHealth {
  /// Switched off, or nobody is kept signed in here.
  off,

  /// S&A Hub is open and says what is new itself.
  standingBy,

  /// It has its key but isn't running.
  stopped,
}

class NotifierState {
  const NotifierState({
    this.here = false,
    this.kept = false,
    this.running = false,
    this.status = '',
    this.last,
    this.lastOk,
  });

  factory NotifierState.fromMap(Map<Object?, Object?> m) {
    final ok = m['lastOk'];
    return NotifierState(
      here: m['here'] == true,
      kept: m['kept'] == true,
      running: m['running'] == true,
      status: '${m['status'] ?? ''}',
      last: m['last'] as int?,
      lastOk: ok is int && ok > 0
          ? DateTime.fromMillisecondsSinceEpoch(ok * 1000)
          : null,
    );
  }

  /// The program is beside this copy of the app.
  final bool here;

  /// It has its key.
  final bool kept;
  final bool running;

  /// What it last wrote: app, live, waiting, offline, off, signed_out,
  /// stopped.
  final String status;

  /// The newest notification it knows of.
  final int? last;

  /// When the online database last answered it.
  final DateTime? lastOk;

  NotifierHealth get health => !kept
      ? NotifierHealth.off
      : running
      ? NotifierHealth.standingBy
      : NotifierHealth.stopped;
}

/// The program's other end (windows/runner/notifier_link.cpp).
abstract final class WindowsNotifier {
  static const channel = MethodChannel('sahub/notifier');

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!DesktopShell.enabled) return null;
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null; // An older window.
    } on PlatformException {
      return null; // Windows refused.
    }
  }

  static Future<NotifierState> state() async {
    final m = await _call<Map<Object?, Object?>>('state');
    return m == null ? const NotifierState() : NotifierState.fromMap(m);
  }

  /// Gives it its account, and starts it. False: Windows wouldn't keep it.
  static Future<bool> keep(Map<String, Object?> account) async =>
      await _call<bool>('keep', jsonEncode(account)) ?? false;

  static Future<bool> start() async => await _call<bool>('start') ?? false;
  static Future<bool> restart() async => await _call<bool>('restart') ?? false;
  static Future<void> forget() => _call<void>('forget');

  /// The newest notification said (or passed over) in the app itself.
  static Future<void> said(int newest) => _call<void>('said', newest);
}

/// The online database the program asks (null: this build has none). Tests
/// put in their own.
final notifierAddressProvider = Provider<({String url, String key})?>(
  (ref) => CloudConfig.configured
      ? (url: CloudConfig.url, key: CloudConfig.publishableKey)
      : null,
);

/// Keeps the program in step with who is signed in and the settings; the
/// state counts up when something changed, for Settings to ask again.
final windowsNotifierProvider = NotifierProvider<WindowsNotifierKeeper, int>(
  WindowsNotifierKeeper.new,
);

class WindowsNotifierKeeper extends Notifier<int> {
  /// The newest [apply]: a slower, older one doesn't undo what it set.
  int _turn = 0;

  @override
  int build() {
    if (!DesktopShell.enabled) return 0;
    ref.listen(currentUserProvider.select((u) => u?.id), (_, _) => apply());
    Future.microtask(apply);
    return 0;
  }

  /// Who the key on this computer was made for, with which sound and whether
  /// to-dos remind: made again only when that changed.
  static const _forPref = 'notify.background.for';

  static String _mark(String token) =>
      '${sha256.convert(utf8.encode(token))}'.substring(0, 12);

  /// After a sign-in or out, or a setting changed. [again]: a new key, and
  /// it starts afresh.
  Future<void> apply({bool again = false}) async {
    if (!DesktopShell.enabled) return;
    final turn = ++_turn;
    bool current() => ref.mounted && turn == _turn;
    final prefs = ref.read(uiPrefProvider);
    final me = ref.read(currentUserProvider);
    // Only for who stays signed in: for anyone else closing the app is
    // signing out.
    final kept = ref.read(authRepositoryProvider).rememberedUser;
    final online = ref.read(notifierAddressProvider);
    final on =
        me != null &&
        kept?.user.id == me.id &&
        backgroundNotifyOn(prefs) &&
        online != null;
    try {
      if (!on) {
        // (Starting up, before it's known who it is, changes nothing.)
        if (me == null && kept != null) return;
        final had = prefs.get(_forPref) != null;
        prefs
          ..remove(_forPref)
          ..remove(backgroundReadyPref);
        await WindowsNotifier.forget();
        if (!current()) return;
        if (had && me != null) {
          unawaited(
            ref
                .read(cloudSyncProvider.notifier)
                .callAsUserWhenReady('agent_remove')
                // Offline: the key it had is gone from this computer.
                .catchError((Object _) => null),
          );
        }
        return;
      }
      final now = await WindowsNotifier.state();
      if (!current()) return;
      // A copy without the program (a developer's, an older window).
      if (!now.here) {
        prefs.remove(backgroundReadyPref);
        return;
      }
      final sound = alertSoundOf(prefs).name;
      // The sign-in counts too: a key ends with the one it was made in.
      final todos = todoRemindersOn(prefs);
      final stamp =
          '${me.id}:${_mark(kept!.token)}:$sound${todos ? '' : ':no to-dos'}';
      if (!again && now.kept && prefs.get(_forPref) == stamp) {
        prefs.set(backgroundReadyPref, '1');
        if (!now.running) await WindowsNotifier.start();
        return;
      }
      final reply = await ref
          .read(cloudSyncProvider.notifier)
          .callAsUserWhenReady('agent_enroll');
      if (!current()) return;
      final key = reply is Map ? reply['key'] : null;
      if (key is! String || key.isEmpty) return;
      if (await WindowsNotifier.keep({
        'url': online.url,
        'apikey': online.key,
        'key': key,
        'sound': sound,
        'todos': todos,
      })) {
        if (!current()) return;
        prefs
          ..set(_forPref, stamp)
          ..set(backgroundReadyPref, '1');
      }
    } on CloudException {
      // Offline, or an online database from before this: as it was, and
      // asked again at the next start.
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Background notifications', e, s);
    } finally {
      if (current()) {
        state++;
        unawaited(DesktopShell.configure(prefs));
      }
    }
  }
}
