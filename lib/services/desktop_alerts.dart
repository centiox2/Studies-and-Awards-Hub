import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/application_repository.dart';
import '../screens/settings/notifications_section.dart';
import 'account_services.dart';
import 'alert_sound.dart';
import 'app_links.dart';
import 'kept_notify_settings.dart';
import 'toaster.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import 'daily_reports_service.dart';
import 'desktop_shell.dart';
import 'inbox_service.dart' show openChatProvider, openTaskTalkProvider;
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'phone_alerts.dart';
import 'push_setup.dart';
import 'todo_service.dart';
import 'windows_notifier.dart';
import 'desktop_toast_stub.dart'
    if (dart.library.io) 'desktop_toast_io.dart'
    as toast;

/// The device's notifier: Windows and Android, in the real app (main()
/// turns it on); tests put in their own.
final desktopToasterProvider = FutureProvider<DesktopToaster?>((ref) async {
  if (!DesktopAlerts.enabled) return null;
  return toast.openDesktopToaster(
    onTap: (link) {
      final to = AppLink.parse(link);
      if (to != null) ref.read(pendingLinkProvider.notifier).open(to);
    },
  );
});

/// Settings › Your account › Notifications: notifications on this computer
/// or phone (on unless switched off).
const desktopAlertsPref = 'notify.desktop';
bool desktopAlertsOn(UiPrefs prefs) => prefs.get(desktopAlertsPref) != 'off';

/// Something new to say in the app itself (app.dart shows it for a few
/// seconds): one notification, or how many.
class AppAlert {
  const AppAlert(this.items);

  /// The newest first; never empty.
  final List<ReportNotification> items;

  ReportNotification? get single => items.length == 1 ? items.single : null;
}

final appAlertProvider = NotifierProvider<AppAlerts, AppAlert?>(AppAlerts.new);

class AppAlerts extends Notifier<AppAlert?> {
  @override
  AppAlert? build() => null;
  void say(AppAlert alert) => state = alert;
}

/// What is new, said once in one place: in the app while it's in front,
/// otherwise by Windows or Android, for the kinds that shouldn't wait until
/// someone looks (a task given to you or returned, an @mention…). Also
/// (once a day) your offer letters that are overdue. To-dos whose time has
/// come are shown by TodoReminder.
final desktopAlertsProvider = NotifierProvider<DesktopAlerts, int>(
  DesktopAlerts.new,
);

class DesktopAlerts extends Notifier<int> {
  /// Set by main() for the real app on Windows and Android.
  static bool enabled = false;

  /// Tests set the time.
  static DateTime Function() clock = DateTime.now;

  bool _checking = false;

  /// Something changed while a check was running: it looks once more.
  bool _again = false;

  /// The last look failed (no internet): the shell's next minute looks again.
  bool _missed = false;
  bool _checkingOffers = false;

  /// Since when the window or app has been in view.
  DateTime _visibleSince = DateTime.now();

  @override
  int build() {
    ref.listen(appVisibleProvider, (before, visible) {
      if (visible && before != true) {
        _visibleSince = DateTime.now();
        _clearRead();
      }
    });
    // (Kept up to date from now on, not only when first asked.)
    ref.listen(appInFrontProvider, (_, _) {});
    // Something new: the badge says so.
    ref.listen(reportBadgeProvider, (before, now) {
      if (now != null && (before == null || now.newSince(before))) {
        unawaited(checkReports());
      }
      if (now != null &&
          (before == null ||
              now.unread + now.messages < before.unread + before.messages)) {
        _clearRead();
      }
    });
    ref.listen(currentUserProvider.select((u) => u?.id), (before, _) {
      // Someone else's turn on this device: not what the last person got.
      if (before != null) {
        unawaited(PhoneAlerts.clearEverythingShown());
        unawaited(_clearToasts());
      }
      unawaited(checkOffers());
    });
    unawaited(checkOffers());
    return 0;
  }

  /// Read here or on another device: gone from the phone's list as well.
  void _clearRead() {
    if (ref.read(currentUserProvider) == null) return;
    unawaited(
      PhoneAlerts.clearRead(() => ref.read(reportNotificationsProvider).load()),
    );
  }

  /// Also those shown before the app was last restarted: it has to be ready
  /// to reach them.
  Future<void> _clearToasts() async {
    try {
      await ref.read(desktopToasterProvider.future);
    } catch (_) {
      return;
    }
    await toast.clearDesktopToasts();
  }

  Future<DesktopToaster?> _toaster() async {
    if (!desktopAlertsOn(ref.read(uiPrefProvider))) return null;
    try {
      return await ref.read(desktopToasterProvider.future);
    } catch (_) {
      return null;
    }
  }

  /// [sound]: the first of a burst. Android plays its channel's; elsewhere
  /// the app plays it.
  Future<void> _show(
    DesktopToaster show,
    int id,
    String title,
    String body, {
    String? link,
    bool sound = true,
  }) async {
    try {
      await show(id, title, body, link: link, sound: sound);
      state++;
    } catch (_) {
      // Windows refused this one: nothing else to do.
      return;
    }
    if (sound && !PhoneAlerts.enabled && ref.mounted) {
      unawaited(
        ref
            .read(alertSoundsProvider)
            .alert(front: ref.read(appInFrontProvider)),
      );
    }
  }

  /// New notifications since the last look. The first time on a device
  /// only notes where things are, so old ones don't all pop up at once.
  Future<void> checkReports() async {
    if (_checking) {
      _again = true;
      return;
    }
    _checking = true;
    _missed = false;
    try {
      do {
        _again = false;
        await _reports();
      } while (_again && ref.mounted);
    } catch (_) {
      _missed = true;
    } finally {
      _checking = false;
    }
  }

  Future<void> _reports() async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    final user = me.id;
    final key = 'notify.desktop.last.$user';
    final prefs = ref.read(uiPrefProvider);
    var last = int.tryParse(prefs.get(key) ?? '');
    // Android: the background check may have shown some already.
    if (PhoneAlerts.enabled) {
      final phone = await PhoneAlerts.lastShown(me.username);
      if (!ref.mounted) return;
      if (phone != null && (last == null || phone > last)) last = phone;
    }
    // Windows: some were shown while the app was closed.
    if (DesktopShell.enabled && backgroundNotifyReady(prefs)) {
      final closed = (await WindowsNotifier.state()).last;
      if (!ref.mounted || ref.read(currentUserProvider)?.id != user) return;
      if (closed != null && last != null && closed > last) {
        last = closed;
        prefs.set(key, '$closed');
      }
    }
    Future<void> note(int newest) async {
      prefs.set(key, '$newest');
      if (DesktopShell.enabled && backgroundNotifyReady(prefs)) {
        await WindowsNotifier.said(newest);
      }
      if (PhoneAlerts.enabled) {
        await PhoneAlerts.setLastShown(me.username, newest);
      }
    }

    // The badge says which is the newest: nothing to ask for when that one
    // was seen, or when this is the first look here.
    final latest = ref.read(reportBadgeProvider)?.latest;
    if (latest != null) {
      if (last == null) return note(latest);
      if (latest <= last) return;
    }
    final items = await ref.read(reportNotificationsProvider).load();
    // (Someone else signed in meanwhile: asked again for them.)
    if (!ref.mounted || ref.read(currentUserProvider)?.id != user) return;
    final newest = newestId(items);
    // (Noted even with none yet, so the very first one is shown.)
    if (last == null || newest > last) await note(newest);
    if (last == null || !ref.mounted) return;
    // Android with instant notifications: what came while the app was
    // closed or hidden was shown by Android already.
    final unseen = [
      for (final n in items)
        if (n.id > last &&
            !n.read &&
            (!PhoneAlerts.pushReady || n.createdAt.isAfter(_visibleSince)))
          n,
    ];
    if (unseen.isEmpty) return;
    final settings = await _settings(user);
    // (Or signed out while waiting: not shown to the next person.)
    bool theirs() => ref.mounted && ref.read(currentUserProvider)?.id == user;
    if (!theirs() || (settings?.quietAt(clock()) ?? false)) return;
    final front = ref.read(appInFrontProvider);
    // The chat being read: its messages are on screen already.
    final open = front ? ref.read(openChatProvider) : null;
    final talk = front ? ref.read(openTaskTalkProvider) : null;
    bool onScreen(ReportNotification n) =>
        open != null && n.link.startsWith('sahub://chat/$open/') ||
        talk != null &&
            n.reportId == talk &&
            (n.kind == NotificationKind.comment ||
                n.kind == NotificationKind.mention);
    final said = [
      for (final n in unseen)
        if ((settings?.wants(n.code) ?? true) && !onScreen(n)) n,
    ];
    if (said.isEmpty) return;
    final show = front ? null : await _toaster();
    if (!theirs()) return;
    if (show == null) {
      ref.read(appAlertProvider.notifier).say(AppAlert(said));
      state++;
      if (said.any((n) => n.popsUp) && (front || desktopAlertsOn(prefs))) {
        unawaited(ref.read(alertSoundsProvider).alert(front: front));
      }
      return;
    }
    var sound = true;
    for (final alert in alertsToShow(
      said,
      last,
      settings: settings,
      now: clock(),
    )) {
      await _show(
        show,
        alert.id,
        alert.title,
        alert.body,
        link: alert.link,
        sound: sound,
      );
      sound = false;
    }
  }

  /// The person's notification settings: fresh from online, else as last
  /// seen on this device (null when never seen: everything pops up).
  Future<NotifySettings?> _settings(int user) async {
    final prefs = ref.read(uiPrefProvider);
    try {
      final s = await ref.read(notifyPrefsProvider).settings();
      if (ref.mounted && ref.read(currentUserProvider)?.id == user) {
        keepNotifySettings(prefs, user, s);
      }
      return s;
    } catch (_) {
      return keptNotifySettings(prefs, user);
    }
  }

  /// Every minute, from the shell: what a failed look missed, and the
  /// day's overdue offers once it's time.
  void tick() {
    if (_missed) unawaited(checkReports());
    unawaited(checkOffers());
  }

  /// Overdue offers wait until the working day has begun.
  static const offersFromHour = 8;

  /// Once a day, from 8 in the morning and not in quiet hours: the
  /// signed-in person's applications waiting too long for an offer letter
  /// (assignee matched by first name, as in Applications' "My overdue
  /// offers"). Asked every minute by the shell.
  Future<void> checkOffers() async {
    final user = ref.read(currentUserProvider);
    final me = user?.fullName.trim().split(RegExp(r'\s+')).first.toLowerCase();
    if (user == null || me == null || me.isEmpty) return;
    final now = clock();
    if (now.hour < offersFromHour) return;
    if (!ref.read(availableAppTabsProvider).contains(AppTab.applications)) {
      return;
    }
    final stamp = '${now.year}-${now.month}-${now.day}';
    final key = 'notify.desktop.offers.${user.id}';
    final prefs = ref.read(uiPrefProvider);
    // One check at a time (start-up and a sign-in can ask together).
    if (prefs.get(key) == stamp || _checkingOffers) return;
    if (keptNotifySettings(prefs, user.id)?.quietAt(now) ?? false) return;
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
      placed(
        AppTab.applications.label,
        mine == 1
            ? '1 offer letter is overdue'
            : '$mine offer letters are overdue',
      ),
      'Waiting more than ${ApplicationRepository.offerReminderDays} days. '
      'Open Applications › My overdue offers.',
      link: AppLink.page(AppTab.applications).url,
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
  /// The newest [_push]: a slower, older one doesn't undo what it set.
  int _turn = 0;

  @override
  int build() {
    if (!PhoneAlerts.enabled) return 0;
    // One came with the app open: Android leaves it to the app. Or Firebase
    // gave this phone a new token.
    PushSetup.channel.setMethodCallHandler((call) async {
      if (!ref.mounted) return;
      if (call.method == 'message') {
        await ref.read(reportBadgeProvider.notifier).refresh();
      } else if (call.method == 'newToken') {
        apply();
      }
    });
    ref.onDispose(() => PushSetup.channel.setMethodCallHandler(null));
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
        settings: keptNotifySettings(prefs, ref.read(currentUserProvider)?.id),
      ),
    );
  }

  /// Instant notifications when this build has Firebase's details and the
  /// online database can send them; otherwise the 15-minute check.
  Future<void> _push({required bool on}) async {
    final turn = ++_turn;
    var ready = false;
    // The server sends to the channel this phone last told it.
    var told = true;
    final channel = await PhoneAlerts.useSound(
      alertSoundOf(ref.read(uiPrefProvider)),
    );
    if (!ref.mounted || turn != _turn) return;
    try {
      final token = await PushSetup.token();
      if (!ref.mounted || turn != _turn) return;
      if (token != null) {
        final sync = ref.read(cloudSyncProvider.notifier);
        if (on) {
          told = false;
          final reply = await _register(sync, token, channel);
          ready = reply is Map && reply['ready'] == true;
          told = reply is Map && reply['channel'] == channel;
        } else if (ref.read(currentUserProvider) != null) {
          await sync.callAsUserWhenReady('push_unregister', {
            'p_fcm_token': token,
          });
        }
      }
    } catch (_) {
      // Offline, or an older online database: the 15-minute check covers it.
    }
    if (!ref.mounted || turn != _turn) return;
    PhoneAlerts.pushReady = on && ready;
    await PhoneAlerts.sync(on: on && !ready);
    if (told && channel != null) await PhoneAlerts.dropOtherChannels(channel);
  }

  static Future<Object?> _register(
    CloudSyncController sync,
    String token,
    String? channel,
  ) async {
    final phone = {'p_fcm_token': token, 'p_platform': 'android'};
    try {
      return await sync.callAsUserWhenReady('push_register', {
        ...phone,
        'p_channel': ?channel,
      });
    } catch (_) {
      if (channel == null) rethrow;
      // An online database from before sounds could be chosen.
      return sync.callAsUserWhenReady('push_register', phone);
    }
  }
}
