import 'alert_sound.dart';
import 'todo_model.dart';

/// Browsers: no background check or scheduled notifications.
Future<void> scheduleCheck(bool on) async {}

Future<void> scheduleTodos(List<({TodoItem todo, bool quiet})> todos) async {}

Future<void> cancelTodo(int id) async {}

Future<void> clearShown(List<int>? ids) async {}
Future<List<int>> shownIds() async => const [];
Future<void> clearEverythingShown() async {}

Future<bool> askPermission() async => false;

Future<bool> notificationsAllowed() async => false;

Future<void> useChannel(AlertSound sound) async {}

Future<void> dropOtherChannels(String keep) async {}

Future<bool> channelOff(AlertSound sound) async => false;

Future<void> openSettings() async {}

Future<void> endSignInLater() async {}
