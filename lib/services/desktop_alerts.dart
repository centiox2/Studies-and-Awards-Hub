import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/application_repository.dart';
import '../screens/settings/notifications_section.dart';
import 'account_services.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import 'daily_reports_service.dart';
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'phone_alerts.dart';
import 'push_setup.dart';
import 'todo_service.dart';
import 'desktop_toast_stub.dart'
    if (dart.library.io) 'desktop_toast_io.dart'
    as toast;

/// Shows one notification on the desktop (Windows) or the phone
/// (Android).
typedef DesktopToaster = Future<void> Function(
  int id,
  String title,
  String body,
);

/// The device's notifier: Windows and Android, in the real app (main()
/// turns it on); tests put in their own.
final desktopToasterProvider = FutureProvider<DesktopToaster?>((ref) async {
  if (!DesktopAlerts.enabled) return null;
  return toast.openDesktopToaster();
});

/// Settings › Your account › Notifications: notifications on this computer
/// or phone (on unless switched off).
const desktopAlertsPref = 'notify.desktop';
bool desktopAlertsOn(UiPrefs prefs) => prefs.get(desktopAlertsPref) != 'off';

/// Which Daily reports notifications also show on the desktop or phone.
final desktopKinds = alertKinds;

/// Windows notifications for what shouldn't wait until someone looks: a
/// task given to you or returned, an @mention, and (once a day) your offer
/// letters that are overdue. To-dos whose time has come are shown by
/// TodoReminder.
final desktopAlertsProvider = NotifierProvider<DesktopAlerts, int>(
  DesktopAlerts.new,
);

class DesktopAlerts extends Notifier<int> {
  /// Set by main() for the real app on Windows.
  static bool enabled = false;

  bool _checking = false;
  bool _checkingOffers = false;

  /// Since when the window or app has been in view.
  DateTime _visibleSince = DateTime.now();

  @override
  int build() {
    ref.listen(appVisibleProvider, (before, visible) {
      if (visible && before != true) _visibleSince = DateTime.now();
    });
    // Something new in Daily reports: the badge's count went up.
    ref.listen(reportBadgeProvider, (before, now) {
      if (now != null && (before == null || now.unread > before.unread)) {
        unawaited(checkReports());
      }
    });
    ref.listen(currentUserProvider.select((u) => u?.id), (_, _) {
      unawaited(checkOffers());
    });
    unawaited(checkOffers());
    return 0;
  }

  Future<DesktopToaster?> _toaster() async {
    if (!desktopAlertsOn(ref.read(uiPrefProvider))) return null;
    try {
      return await ref.read(desktopToasterProvider.future);
    } catch (_) {
      return null;
    }
  }

  Future<void> _show(DesktopToaster show, int id, String t, String b) async {
    try {
      await show(id, t, b);
      state++;
    } catch (_) {
      // Windows refused this one: nothing else to do.
    }
  }

  /// New notifications since the last look. The first time on a device
  /// only notes where things are, so old ones don't all pop up at once.
  Future<void> checkReports() async {
    if (_checking) return;
    final user = ref.read(currentUserProvider)?.id;
    if (user == null) return;
    final show = await _toaster();
    if (show == null) return;
    _checking = true;
    try {
      final items = await ref.read(reportNotificationsProvider).load();
      // (Someone else signed in meanwhile: asked again for them.)
      if (!ref.mounted || ref.read(currentUserProvider)?.id != user) return;
      final key = 'notify.desktop.last.$user';
      final prefs = ref.read(uiPrefProvider);
      var last = int.tryParse(prefs.get(key) ?? '');
      // Android: the background check may have shown some already.
      final username = ref.read(currentUserProvider)?.username;
      if (PhoneAlerts.enabled && username != null) {
        final phone = await PhoneAlerts.lastShown(username);
        if (phone != null && (last == null || phone > last)) last = phone;
      }
      final newest = newestId(items);
      if (newest > (last ?? 0)) {
        prefs.set(key, '$newest');
        if (PhoneAlerts.enabled && username != null) {
          await PhoneAlerts.setLastShown(username, newest);
        }
      }
      // Android with instant notifications: what came while the app was
      // closed or hidden was shown by Android already.
      final unseen = PhoneAlerts.pushReady
          ? [
              for (final n in items)
                if (n.createdAt.isAfter(_visibleSince)) n,
            ]
          : items;
      for (final alert in alertsToShow(
        unseen,
        last,
        settings: await _settings(user),
      )) {
        await _show(show, alert.id, alert.title, alert.body);
      }
    } catch (_) {
      // Offline: asked again when the badge next changes.
    } finally {
      _checking = false;
    }
  }

  /// The person's notification settings: fresh from online, else as last
  /// seen on this device (null when never seen: everything pops up).
  Future<NotifySettings?> _settings(int user) async {
    final prefs = ref.read(uiPrefProvider);
    final key = 'notify.settings.$user';
    try {
      final s = await ref.read(notifyPrefsProvider).settings();
      prefs.set(key, jsonEncode(s.toJson()));
      return s;
    } catch (_) {
      final kept = prefs.get(key);
      if (kept == null) return null;
      try {
        return NotifySettings.fromJson(
          (jsonDecode(kept) as Map).cast<String, Object?>(),
        );
      } catch (_) {
        return null;
      }
    }
  }

  /// Once a day: the signed-in person's applications waiting too long for
  /// an offer letter (assignee matched by first name, as in Applications'
  /// "My overdue offers").
  Future<void> checkOffers() async {
    final me = ref
        .read(currentUserProvider)
        ?.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .first
        .toLowerCase();
    if (me == null || me.isEmpty) return;
    if (!ref.read(availableAppTabsProvider).contains(AppTab.applications)) {
      return;
    }
    final now = DateTime.now();
    final stamp = '${now.year}-${now.month}-${now.day}';
    final key = 'notify.desktop.offers.${ref.read(currentUserProvider)!.id}';
    final prefs = ref.read(uiPrefProvider);
    // One check at a time (start-up and a sign-in can ask together).
    if (prefs.get(key) == stamp || _checkingOffers) return;
    _checkingOffers = true;
    try {
      await _offers(me, now, key, stamp);
    } finally {
      _checkingOffers = false;
    }
  }

  Future<void> _offers(
    String me,
    DateTime now,
    String key,
    String stamp,
  ) async {
    final prefs = ref.read(uiPrefProvider);
    final show = await _toaster();
    if (show == null || !ref.mounted) return;
    final mine = ref
        .read(applicationRepositoryProvider)
        .all()
        .where(
          (a) =>
              a.assignee.trim().split(RegExp(r'\s+')).first.toLowerCase() ==
                  me &&
              a.offerOverdue(now),
        )
        .length;
    prefs.set(key, stamp);
    if (mine == 0) return;
    await _show(
      show,
      900000 + now.day,
      mine == 1
          ? '1 offer letter is overdue'
          : '$mine offer letters are overdue',
      'Waiting more than ${ApplicationRepository.offerReminderDays} days. '
      'Open Applications › My overdue offers.',
    );
  }
}

/// Android: the background check (new Daily reports notifications with the
/// app closed) and the to-dos Android shows when their time comes. They
/// follow who is kept signed in and the notification settings.
final phoneAlertsProvider = NotifierProvider<PhoneAlertsNotifier, int>(
  PhoneAlertsNotifier.new,
);

class PhoneAlertsNotifier extends Notifier<int> {
  @override
  int build() {
    if (!PhoneAlerts.enabled) return 0;
    ref.listen(currentUserProvider.select((u) => u?.id), (_, id) {
      if (id != null) unawaited(PhoneAlerts.askPermission());
      apply();
    });
    ref.listen(todoListProvider, (_, _) => _todos());
    if (ref.read(currentUserProvider) != null) {
      unawaited(PhoneAlerts.askPermission());
    }
    apply();
    return 0;
  }

  /// After a sign-in or out, or a setting switched.
  void apply() {
    if (!PhoneAlerts.enabled) return;
    final kept =
        ref.read(currentUserProvider) != null &&
        ref.read(authRepositoryProvider).rememberedUser != null;
    unawaited(_push(on: desktopAlertsOn(ref.read(uiPrefProvider)) && kept));
    _todos();
  }

  /// The to-dos Android shows when their time comes.
  void _todos() {
    final prefs = ref.read(uiPrefProvider);
    unawaited(
      PhoneAlerts.scheduleTodos(
        ref.read(todoListProvider),
        on:
            desktopAlertsOn(prefs) &&
            todoRemindersOn(prefs) &&
            ref.read(currentUserProvider) != null,
        now: DateTime.now(),
      ),
    );
  }

  /// Instant notifications when this build has Firebase's details and the
  /// online database can send them; otherwise the 15-minute check.
  Future<void> _push({required bool on}) async {
    var ready = false;
    try {
      final token = await PushSetup.token();
      if (token != null) {
        final sync = ref.read(cloudSyncProvider.notifier);
        if (on) {
          final reply = await sync.callAsUserWhenReady('push_register', {
            'p_fcm_token': token,
            'p_platform': 'android',
          });
          ready = reply is Map && reply['ready'] == true;
        } else if (ref.read(currentUserProvider) != null) {
          await sync.callAsUserWhenReady('push_unregister', {
            'p_fcm_token': token,
          });
        }
      }
    } catch (_) {
      // Offline, or an older online database: the 15-minute check covers it.
    }
    if (!ref.mounted) return;
    PhoneAlerts.pushReady = on && ready;
    await PhoneAlerts.sync(on: on && !ready);
  }
}
