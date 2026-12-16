import 'todo_model.dart';

/// Browsers: no background check or scheduled notifications.
Future<void> scheduleCheck(bool on) async {}

Future<void> scheduleTodos(List<TodoItem> todos) async {}

Future<void> cancelTodo(int id) async {}

Future<bool> askPermission() async => false;

Future<bool> notificationsAllowed() async => false;
