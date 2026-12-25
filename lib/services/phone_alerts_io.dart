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
import 'phone_alerts.dart';
import 'session_secrets.dart';
import 'todo_model.dart';

const _checkName = 'sahub-report-check';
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

/// The one channel S&A Hub's notifications go in (Android's settings list
/// it by this name).
const phoneDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    'sahub_alerts',
    'Tasks and reminders',
    channelDescription:
        'Tasks given to you or returned, @mentions and to-do reminders.',
    importance: Importance.high,
    priority: Priority.high,
    onlyAlertOnce: true,
  ),
);

/// Android 13 and later ask before an app may show notifications.
Future<bool> askPhonePermission() async {
  final plugin = await phoneNotifications();
  final android = plugin
      ?.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (android == null) return false;
  return await android.requestNotificationsPermission() ?? false;
}

Future<void> showOnPhone(int id, String title, String body) async {
  final plugin = await phoneNotifications();
  await plugin?.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: phoneDetails,
  );
}

bool _workmanagerReady = false;

Future<void> scheduleCheck(bool on) async {
  if (!Platform.isAndroid) return;
  if (!_workmanagerReady) {
    await Workmanager().initialize(phoneBackgroundCheck);
    _workmanagerReady = true;
  }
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

Future<void> scheduleTodos(List<TodoItem> todos) {
  final run = _scheduling.then((_) => _scheduleTodos(todos));
  _scheduling = run.catchError((Object _) {});
  return run;
}

Future<void> _scheduleTodos(List<TodoItem> todos) async {
  final plugin = await phoneNotifications();
  if (plugin == null) return;
  final prefs = SharedPreferencesAsync();
  for (final id in await prefs.getStringList(_todoIdsKey) ?? const []) {
    await plugin.cancel(id: int.parse(id));
  }
  final ids = <String>[];
  for (final t in todos) {
    final id = todoAlertId(t);
    await plugin.zonedSchedule(
      id: id,
      // The moment itself (in UTC): no time zone data needed.
      scheduledDate: tz.TZDateTime.from(t.due!.toUtc(), tz.UTC),
      notificationDetails: phoneDetails,
      // Within a few minutes; exact alarms need a permission of their own.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: 'To-do: it’s time',
      body: t.title,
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

Future<Object?> _rpc(String name, String token) async {
  final reply = await http
      .post(
        Uri.parse('${CloudConfig.url}/rest/v1/rpc/$name'),
        headers: {
          'apikey': CloudConfig.publishableKey,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'p_token': token}),
      )
      .timeout(const Duration(seconds: 30));
  if (reply.statusCode != 200) return null;
  return jsonDecode(reply.body);
}

/// As Firebase tags them (push-sender), so the same notification from the
/// server and from the app is one.
String alertTag(int id) => 'report-$id';

/// Takes notifications [ids] (null: all of them) out of the phone's list.
Future<void> clearShown(List<int>? ids) async {
  final plugin = await phoneNotifications();
  final android = plugin
      ?.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (android == null) return;
  if (ids != null) {
    for (final id in ids) {
      await android.cancel(id: 0, tag: alertTag(id));
    }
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
  final plugin = await phoneNotifications();
  final android = plugin
      ?.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  return await android?.areNotificationsEnabled() ?? false;
}
