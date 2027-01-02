import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import '../config/cloud_config.dart';
import 'alert_sound.dart';
import 'app_links.dart';
import 'cloud/supabase_cloud_api.dart' show SupabaseCloudApi;
import 'phone_alerts.dart';
import 'session_secrets.dart';
import 'todo_model.dart';
import '../state/app_state.dart' show AppTab;

const _checkName = 'sahub-report-check';
const _signOutName = 'sahub-sign-out';
const _todoIdsKey = 'phone_alerts.todo_ids';

/// Android's notifications, set up once (in the app or the background
/// check).
FlutterLocalNotificationsPlugin? _plugin;
Future<FlutterLocalNotificationsPlugin?> phoneNotifications() async {
  if (!Platform.isAndroid) return null;
  if (_plugin != null) return _plugin;
  final plugin = FlutterLocalNotificationsPlugin();
  final ok = await plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_notify'),
    ),
  );
  if (ok != true) return null;
  return _plugin = plugin;
}

const _name = 'Tasks and reminders';
const _quietName = '$_name, without a sound';
const _quietAbout = 'More of the same moment, and in quiet hours.';
const _about = 'Tasks given to you or returned, @mentions and to-do reminders.';

/// The company's navy, behind the small logo (values/brand_colors.xml has
/// it for those Android shows itself).
const _brand = Color(0xFF001A45);

/// How a notification is shown: in the channel of [sound], or without a
/// sound in the quiet one.
NotificationDetails phoneDetails(
  AlertSound sound, {
  bool quiet = false,
  String? tag,
  String body = '',
}) => NotificationDetails(
  android: quiet
      ? AndroidNotificationDetails(
          quietChannel,
          _quietName,
          channelDescription: _quietAbout,
          importance: Importance.low,
          priority: Priority.low,
          color: _brand,
          styleInformation: body.isEmpty ? null : BigTextStyleInformation(body),
          tag: tag,
        )
      : AndroidNotificationDetails(
          sound.channel,
          _name,
          channelDescription: _about,
          importance: Importance.high,
          priority: Priority.high,
          onlyAlertOnce: true,
          playSound: sound != AlertSound.off,
          sound: _soundOf(sound),
          color: _brand,
          // Pulled down, all of its words show.
          styleInformation: body.isEmpty ? null : BigTextStyleInformation(body),
          tag: tag,
        ),
);

/// Null: the phone's own.
AndroidNotificationSound? _soundOf(AlertSound sound) => switch (sound) {
  AlertSound.off || AlertSound.system => null,
  _ => RawResourceAndroidNotificationSound('sahub_${sound.name}'),
};

Future<AlertSound> _chosenSound() async => AlertSound.of(
  await SharedPreferencesAsync().getString(PhoneAlerts.soundKey),
);

Future<AndroidFlutterLocalNotificationsPlugin?> _android() async =>
    (await phoneNotifications())
        ?.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

bool _withSound(String channel) => channel.startsWith('sahub_alerts');

/// Makes [sound]'s channel, and the one without a sound (the server sends
/// to both, and Android would use its own for one that isn't there).
/// Android keeps what the person set for a
/// channel (switched off, or less loud): the new one starts the same.
Future<void> useChannel(AlertSound sound) async {
  final android = await _android();
  if (android == null) return;
  final there = await android.getNotificationChannels() ?? const [];
  final before = there.where((c) => _withSound(c.id)).firstOrNull;
  if (!there.any((c) => c.id == quietChannel)) {
    await android.createNotificationChannel(
      AndroidNotificationChannel(
        quietChannel,
        _quietName,
        description: _quietAbout,
        // (Notifications switched off stay off.)
        importance: before?.importance == Importance.none
            ? Importance.none
            : Importance.low,
        playSound: false,
      ),
    );
  }
  if (there.any((c) => c.id == sound.channel)) return;
  await android.createNotificationChannel(
    AndroidNotificationChannel(
      sound.channel,
      _name,
      description: _about,
      importance: before?.importance ?? Importance.high,
      playSound: sound != AlertSound.off,
      sound: _soundOf(sound),
    ),
  );
}

Future<void> dropOtherChannels(String keep) async {
  final android = await _android();
  if (android == null) return;
  for (final c in await android.getNotificationChannels() ?? const []) {
    if (_withSound(c.id) && c.id != keep) {
      await android.deleteNotificationChannel(channelId: c.id);
    }
  }
}

Future<bool> channelOff(AlertSound sound) async {
  final there = await (await _android())?.getNotificationChannels();
  return there?.any(
        (c) => c.id == sound.channel && c.importance == Importance.none,
      ) ??
      false;
}

Future<void> openSettings() async =>
    (await _android())?.openAppNotificationSettings();

/// Android 13 and later ask before an app may show notifications.
Future<bool> askPhonePermission() async {
  final android = await _android();
  if (android == null) return false;
  return await android.requestNotificationsPermission() ?? false;
}

/// Shows one on the phone. A Tasks and reports one ([link] to it) goes in
/// the same place as the server's own of it, so there is never a second.
Future<void> showOnPhone(
  int id,
  String title,
  String body, {
  String? link,
  bool sound = true,
}) async {
  final plugin = await phoneNotifications();
  final report = link == AppLink.notification(id).url;
  // Several said in one go: out of the list as soon as any is read.
  final several = link == const AppLink(LinkKind.notification).url;
  await plugin?.show(
    id: report || several ? 0 : id,
    title: title,
    body: body,
    notificationDetails: phoneDetails(
      await _chosenSound(),
      quiet: !sound,
      body: body,
      tag: report
          ? alertTag(id)
          : several
          ? _several
          : null,
    ),
    payload: link,
  );
}

bool _workmanagerReady = false;
Future<void> _startWorkmanager() async {
  if (_workmanagerReady) return;
  await Workmanager().initialize(phoneBackgroundCheck);
  _workmanagerReady = true;
}

Future<void> endSignInLater() async {
  if (!Platform.isAndroid) return;
  await _startWorkmanager();
  await Workmanager().registerOneOffTask(
    _signOutName,
    _signOutName,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
}

Future<void> scheduleCheck(bool on) async {
  if (!Platform.isAndroid) return;
  await _startWorkmanager();
  if (!on) {
    await Workmanager().cancelByUniqueName(_checkName);
    return;
  }
  await Workmanager().registerPeriodicTask(
    _checkName,
    _checkName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}

/// The last schedule asked for: one runs at a time, so two quick changes
/// can't interleave their cancels and schedules (leaving stale reminders
/// or a saved id list that misses some).
Future<void> _scheduling = Future.value();

Future<void> scheduleTodos(List<({TodoItem todo, bool quiet})> todos) {
  final run = _scheduling.then((_) => _scheduleTodos(todos));
  _scheduling = run.catchError((Object _) {});
  return run;
}

Future<void> _scheduleTodos(List<({TodoItem todo, bool quiet})> todos) async {
  final plugin = await phoneNotifications();
  if (plugin == null) return;
  final prefs = SharedPreferencesAsync();
  for (final id in await prefs.getStringList(_todoIdsKey) ?? const []) {
    await plugin.cancel(id: int.parse(id));
  }
  final sound = await _chosenSound();
  final ids = <String>[];
  for (final (:todo, :quiet) in todos) {
    final t = todo;
    final id = todoAlertId(t);
    await plugin.zonedSchedule(
      id: id,
      // The moment itself (in UTC): no time zone data needed.
      scheduledDate: tz.TZDateTime.from(t.due!.toUtc(), tz.UTC),
      notificationDetails: phoneDetails(sound, quiet: quiet, body: t.title),
      // Within a few minutes; exact alarms need a permission of their own.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: 'To-do: it’s time',
      body: t.title,
      payload: AppLink.page(AppTab.todo).url,
    );
    ids.add('$id');
  }
  await prefs.setStringList(_todoIdsKey, ids);
}

Future<void> cancelTodo(int id) async {
  final plugin = await phoneNotifications();
  await plugin?.cancel(id: id);
}

/// Android runs this every 15 minutes or so, with the app closed.
@pragma('vm:entry-point')
void phoneBackgroundCheck() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    if (!CloudConfig.configured) return true;
    if (task == _signOutName) return _endSignIns();
    try {
      await backgroundCheck(
        isOn: () async =>
            await SharedPreferencesAsync().getBool(PhoneAlerts.onKey) ?? false,
        account: () => const FlutterSecureStorage().read(
          key: SessionSecrets.storageKey('account'),
        ),
        fetch: (token) => _rpc('report_notifications', token),
        fetchSettings: (token) => _rpc('user_notify_prefs', token),
        show: showOnPhone,
      );
    } catch (_) {
      // Offline or signed out: the next check tries again.
    }
    return true;
  });
}

/// Ends the sign-ins left behind without internet (cloud_sync.dart keeps
/// them). False: Android tries again later.
Future<bool> _endSignIns() async {
  const storage = FlutterSecureStorage();
  final key = SessionSecrets.storageKey(SessionSecrets.endedKey);
  try {
    final left = await storage.read(key: key);
    for (final token in (left ?? '').split('\n')) {
      if (token.isEmpty) continue;
      if ((await _post('user_logout', token)).statusCode >= 500) return false;
    }
    await storage.delete(key: key);
    return true;
  } catch (_) {
    return false;
  }
}

Future<http.Response> _post(String name, String token) async {
  // A sign-in works only on its own device: this one's key goes with it.
  final device = await const FlutterSecureStorage().read(
    key: SessionSecrets.storageKey(SessionSecrets.deviceKeyName),
  );
  return http
      .post(
        Uri.parse('${CloudConfig.url}/rest/v1/rpc/$name'),
        headers: {
          'apikey': CloudConfig.publishableKey,
          'Content-Type': 'application/json',
          if (device != null) ...SupabaseCloudApi.deviceHeaders(device),
        },
        body: jsonEncode({'p_token': token}),
      )
      .timeout(const Duration(seconds: 30));
}

Future<Object?> _rpc(String name, String token) async {
  final reply = await _post(name, token);
  if (reply.statusCode != 200) return null;
  return jsonDecode(reply.body);
}

/// As Firebase tags them (push-sender), so the same notification from the
/// server and from the app is one.
String alertTag(int id) => 'report-$id';

const _several = 'report-several';

/// Signed out: everything of this app in the phone's list goes, whoever it
/// was for.
Future<void> clearEverythingShown() async {
  final android = await _android();
  if (android == null) return;
  for (final n in await android.getActiveNotifications()) {
    if (n.id case final id?) await android.cancel(id: id, tag: n.tag);
  }
}

/// The notifications of ours in the phone's list, one by one ("3 new
/// notifications" isn't one).
Future<List<int>> shownIds() async {
  final android = await _android();
  return [
    for (final n in await android?.getActiveNotifications() ?? const [])
      ?int.tryParse('${n.tag}'.replaceFirst('report-', '')),
  ];
}

/// Takes notifications [ids] (null: all of them) out of the phone's list.
Future<void> clearShown(List<int>? ids) async {
  final android = await _android();
  if (android == null) return;
  if (ids != null) {
    for (final id in ids) {
      await android.cancel(id: 0, tag: alertTag(id));
    }
    await android.cancel(id: 0, tag: _several);
    return;
  }
  for (final n in await android.getActiveNotifications()) {
    final tag = n.tag;
    if (n.id != null && tag != null && tag.startsWith('report-')) {
      await android.cancel(id: n.id!, tag: tag);
    }
  }
}

Future<bool> askPermission() => askPhonePermission();

/// Android shows this app's notifications (allowed, and not switched off).
Future<bool> notificationsAllowed() async {
  return await (await _android())?.areNotificationsEnabled() ?? false;
}
