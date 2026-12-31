import 'package:shared_preferences/shared_preferences.dart';

import '../models/daily_report.dart';
import '../models/notify_settings.dart';
import 'phone_alerts_stub.dart'
    if (dart.library.io) 'phone_alerts_io.dart'
    as impl;
import 'alert_sound.dart';
import 'app_links.dart';
import 'todo_service.dart';
import 'app_diagnostic_log.dart';
import 'toaster.dart';

/// The notifications to show from [items], the newest list from online,
/// given the newest one shown before ([last]; null the first time on a
/// device, when nothing is shown so old ones don't all pop up at once).
/// More than three come as one. With the person's [settings]: only the
/// kinds they let pop up, and nothing in their quiet hours (those wait
/// under the bell).
List<({int id, String title, String body, String link})> alertsToShow(
  List<ReportNotification> items,
  int? last, {
  NotifySettings? settings,
  DateTime? now,
}) {
  if (last == null) return const [];
  if (settings != null && settings.quietAt(now ?? DateTime.now())) {
    return const [];
  }
  final fresh = [
    for (final n in items)
      if (n.id > last &&
          !n.read &&
          n.popsUp &&
          (settings?.wants(n.code) ?? true))
        n,
  ];
  if (fresh.length > 3) {
    return [
      (
        id: fresh.first.id,
        title: '${fresh.length} new notifications',
        body: fresh.map((n) => n.placedTitle).take(3).join('\n'),
        link: const AppLink(LinkKind.notification).url,
      ),
    ];
  }
  return [
    for (final n in fresh)
      (
        id: n.id,
        title: n.placedTitle,
        body: n.detail,
        link: AppLink.notification(n.id).url,
      ),
  ];
}

/// Those of [shown] that aren't unread any more in [items], the newest
/// notifications, asked for after: read, or gone. (Of one older than all of
/// them that isn't known.)
List<int> readIds(List<int> shown, List<ReportNotification> items) {
  final unread = {
    for (final n in items)
      if (!n.read) n.id,
  };
  final oldest = items.fold<int?>(
    null,
    (m, n) => m == null || n.id < m ? n.id : m,
  );
  return [
    for (final id in shown)
      if (!unread.contains(id) && (oldest == null || id >= oldest)) id,
  ];
}

int newestId(List<ReportNotification> items) =>
    items.fold<int>(0, (m, n) => n.id > m ? n.id : m);

/// Android: notifications with the app closed. Every 15 minutes or so
/// (Android decides exactly when), a background check asks for new Daily
/// reports notifications with the account kept signed in on the phone, and
/// to-dos with a time are handed to Android to show when it comes.
class PhoneAlerts {
  /// Set by main() for the real app on Android.
  static bool enabled = false;

  /// What the background check reads (it can't open the app's database).
  static const onKey = 'phone_alerts.on';

  /// The sound chosen in Settings, for the background check too.
  static const soundKey = 'phone_alerts.sound';

  /// Instant notifications (Firebase) reach this phone, so the background
  /// check isn't needed (and the app doesn't repeat what came while it was
  /// closed).
  static bool pushReady = false;
  static String lastKey(String username) => 'phone_alerts.last.$username';

  /// Turns the background check on (notifications on, someone kept signed
  /// in) or off.
  static Future<void> sync({required bool on}) async {
    if (!enabled) return;
    try {
      await SharedPreferencesAsync().setBool(onKey, on);
      await impl.scheduleCheck(on);
    } catch (_) {
      // Android refused: notifications still come while the app is open.
    }
  }

  /// The newest notification shown on this phone for [username] (by the
  /// app or the background check, so neither repeats the other).
  static Future<int?> lastShown(String username) async {
    try {
      return await SharedPreferencesAsync().getInt(lastKey(username));
    } catch (_) {
      return null;
    }
  }

  static Future<void> setLastShown(String username, int id) async {
    try {
      await SharedPreferencesAsync().setInt(lastKey(username), id);
    } catch (_) {
      // Shown again at worst.
    }
  }

  /// To-dos with a time in the next two weeks: shown by Android when the
  /// time comes, even with the app closed. Replaces what was set before.
  static Future<void> scheduleTodos(
    Iterable<TodoItem> items, {
    required bool on,
    required DateTime now,
    NotifySettings? settings,
  }) async {
    if (!enabled) return;
    try {
      await impl.scheduleTodos([
        if (on)
          for (final t in upcomingTodos(items, now: now))
            // In quiet hours it still comes (they chose the time), silently.
            (todo: t, quiet: settings?.quietAt(t.due!) ?? false),
      ]);
    } catch (_) {
      // Android refused: the app still reminds while it's open.
    }
  }

  /// Asks to show notifications (Android 13 and later ask once).
  static Future<void> askPermission() async {
    if (!enabled) return;
    try {
      await impl.askPermission();
    } catch (_) {
      // Asked again at the next sign-in.
    }
  }

  /// Android shows the to-do reminders it was given (notifications are
  /// allowed for the app).
  static Future<bool> showsReminders() async {
    if (!enabled) return false;
    try {
      return await impl.notificationsAllowed();
    } catch (_) {
      return false;
    }
  }

  /// Notifications come with [sound] from now on. Returns its channel, or
  /// null when Android wouldn't.
  static Future<String?> useSound(AlertSound sound) async {
    if (!enabled) return null;
    try {
      await SharedPreferencesAsync().setString(soundKey, sound.name);
      await impl.useChannel(sound);
      return sound.channel;
    } catch (_) {
      return null;
    }
  }

  /// Takes the channels of other sounds out of Android's settings, once
  /// nothing is sent to them any more.
  static Future<void> dropOtherChannels(String keep) async {
    if (!enabled) return;
    try {
      await impl.dropOtherChannels(keep);
    } catch (_) {
      // Listed in Android's settings until the next time.
    }
  }

  /// This app's notifications are switched off in Android for its channel.
  static Future<bool> channelOff(AlertSound sound) async {
    if (!enabled) return false;
    try {
      return await impl.channelOff(sound);
    } catch (_) {
      return false;
    }
  }

  /// The app's notifications in Android's settings.
  static Future<void> openSettings() async {
    if (!enabled) return;
    try {
      await impl.openSettings();
    } catch (_) {
      // Android has no such page.
    }
  }

  /// Signed out without internet: Android ends the sign-in online as soon
  /// as there is some, also with the app closed (else the phone would go
  /// on getting that person's notifications).
  static Future<void> endSignInLater() async {
    if (!enabled) return;
    try {
      await impl.endSignInLater();
    } catch (_) {
      // The app does it when it next connects.
    }
  }

  /// Read here: gone from the phone's list of notifications too ([ids];
  /// null: all of ours).
  static Future<void> clearShown(List<int>? ids) async {
    if (!enabled) return;
    try {
      await impl.clearShown(ids);
    } catch (_) {
      // They stay until swiped away.
    }
  }

  /// What was read or taken back elsewhere goes from the phone's list too
  /// (each message has a notification of its own, and the dot on the app's
  /// icon stays as long as one is there). [latest]: the newest ones as they
  /// are online; asked for only when the phone shows any of ours.
  static Future<void> clearRead(
    Future<List<ReportNotification>> Function() latest,
  ) async {
    if (!enabled) return;
    try {
      final shown = await impl.shownIds();
      if (shown.isEmpty) return;
      final gone = readIds(shown, await latest());
      if (gone.isNotEmpty) await impl.clearShown(gone);
    } catch (_) {
      // They stay until swiped away.
    }
  }

  /// Signed out: whatever of ours is still in the phone's list goes, so
  /// the next person on this phone doesn't see it.
  static Future<void> clearEverythingShown() async {
    if (!enabled) return;
    try {
      await impl.clearEverythingShown();
    } catch (_) {
      // They stay until swiped away.
    }
  }

  /// One already said in the app: not again from Android.
  static Future<void> cancelTodo(TodoItem t) async {
    if (!enabled) return;
    try {
      await impl.cancelTodo(todoAlertId(t));
    } catch (_) {
      // Shown twice at worst.
    }
  }
}

/// The to-dos Android shows when their time comes: timed, open, your own,
/// in the next two weeks; the soonest 20.
List<TodoItem> upcomingTodos(
  Iterable<TodoItem> items, {
  required DateTime now,
}) {
  final list = [
    for (final t in items)
      if (!t.team &&
          !t.done &&
          !t.archived &&
          t.dueTime &&
          t.due != null &&
          t.due!.isAfter(now) &&
          t.due!.difference(now) < const Duration(days: 14))
        t,
  ]..sort((a, b) => a.due!.compareTo(b.due!));
  return list.length > 20 ? list.sublist(0, 20) : list;
}

/// A to-do's notification number: the same each time (a to-do at a new
/// time gets a new one), away from the Daily reports ones.
int todoAlertId(TodoItem t) {
  var hash = 0x811c9dc5;
  for (final unit in dueReminderId(t).codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
  }
  return 1000000000 + hash % 1000000000;
}

/// The background check (Android, every 15 minutes or so, with the app
/// closed): new Daily reports notifications for the account kept signed in
/// on the phone. [account] is "username\ntoken" as kept in secure storage.
Future<void> backgroundCheck({
  required Future<bool> Function() isOn,
  required Future<String?> Function() account,
  required Future<Object?> Function(String token) fetch,
  required DesktopToaster show,
  Future<Object?> Function(String token)? fetchSettings,
  DateTime? now,
  Future<int?> Function(String username) lastShown = PhoneAlerts.lastShown,
  Future<void> Function(String username, int id) setLastShown =
      PhoneAlerts.setLastShown,
}) async {
  if (!await isOn()) return;
  final kept = await account();
  final split = kept?.indexOf('\n') ?? -1;
  if (kept == null || split <= 0) return;
  final username = kept.substring(0, split);
  final token = kept.substring(split + 1);
  final rows = await fetch(token);
  if (rows is! List) return;
  // Which kinds may pop up, and quiet hours (an older online database:
  // everything as before).
  NotifySettings? settings;
  try {
    final json = await fetchSettings?.call(token);
    if (json is Map) {
      settings = NotifySettings.fromJson(json.cast<String, Object?>());
    }
  } catch (e, s) {
    AppDiagnosticLog.noteHandled('phone_alert_settings', e, s);
  }
  final items = [
    for (final row in rows)
      if (row is Map) ReportNotification.fromJson(row.cast<String, Object?>()),
  ];
  final last = await lastShown(username);
  final newest = newestId(items);
  // (Noted even with none yet, so the very first one is shown.)
  if (last == null || newest > last) await setLastShown(username, newest);
  var sound = true;
  for (final alert in alertsToShow(items, last, settings: settings, now: now)) {
    await show(
      alert.id,
      alert.title,
      alert.body,
      link: alert.link,
      sound: sound,
    );
    sound = false;
  }
}
