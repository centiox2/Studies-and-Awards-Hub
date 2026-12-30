import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/device_unlock.dart';
import 'app_state.dart';
import 'app_visibility.dart';

/// Whether this device asks who it is, and whether the app is covered now.
@immutable
class AppLockState {
  const AppLockState({this.on = false, this.locked = false});

  final bool on;
  final bool locked;

  @override
  bool operator ==(Object other) =>
      other is AppLockState && other.on == on && other.locked == locked;

  @override
  int get hashCode => Object.hash(on, locked);
}

/// Settings › Your account › Ask who it is: for someone who stays signed in
/// on this device. The app asks when it opens, and again after it was away
/// (minimised, in the tray, or behind other apps on a phone) for
/// [AppLock.after]. It keeps others from opening the app; the data on the
/// device is encrypted either way.
final appLockProvider = NotifierProvider<AppLock, AppLockState>(AppLock.new);

class AppLock extends Notifier<AppLockState> {
  static const after = Duration(minutes: 5);

  static String _key(int user) => 'app_lock.$user';

  int? _user;
  DateTime? _away;
  bool _started = false;

  /// The clock, for tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  @override
  AppLockState build() {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    // Someone kept signed in from the last time is asked; someone who has
    // just typed their password isn't.
    final kept = !_started;
    _started = true;
    _user = me;
    _away = null;
    ref.listen(appVisibleProvider, (_, visible) => _seen(visible));
    if (me == null || !ref.read(deviceUnlockProvider).here) {
      return const AppLockState();
    }
    final on = ref.read(uiPrefProvider).get(_key(me)) == '1';
    return AppLockState(on: on, locked: on && kept);
  }

  void _seen(bool visible) {
    if (!visible) {
      _away ??= now();
      return;
    }
    final since = _away;
    _away = null;
    if (since == null || !state.on || state.locked) return;
    final gone = now().difference(since);
    // (A clock turned back is no way in.)
    if (gone >= after || gone.isNegative) {
      state = const AppLockState(on: true, locked: true);
    }
  }

  /// Switches it on or off, once the device says it's them. What it
  /// answered comes back.
  Future<UnlockAnswer> set({required bool on}) async {
    final me = _user;
    if (me == null) return UnlockAnswer.cannot;
    final said = await ref
        .read(deviceUnlockProvider)
        .ask(on ? 'Turn on for S&A Hub' : 'Turn off for S&A Hub');
    if (said != UnlockAnswer.yes || !ref.mounted || _user != me) return said;
    ref.read(uiPrefProvider).set(_key(me), on ? '1' : '0');
    _away = null;
    state = AppLockState(on: on);
    return said;
  }

  Future<UnlockAnswer> unlock() async {
    final me = _user;
    final said = await ref.read(deviceUnlockProvider).ask('Open S&A Hub');
    if (said == UnlockAnswer.yes && ref.mounted && _user == me) {
      _away = null;
      state = AppLockState(on: state.on);
    }
    return said;
  }

  /// Signed out from the covered app: the password comes next, and this is
  /// switched off (it may be why they couldn't get in).
  void giveUp() {
    if (_user case final me?) ref.read(uiPrefProvider).set(_key(me), '0');
    ref.read(sessionProvider.notifier).signOut();
  }
}
