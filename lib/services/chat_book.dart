import 'dart:math';

import '../models/daily_report.dart';

/// The conversations read so far, by their id: a task's, or a chat of the
/// Inbox. Answers can come back in another order than they were asked for;
/// it keeps the newest.
class ChatBook {
  final _chats = <int, TaskChat>{};

  /// Counts what's asked: an answer that comes after a later question's
  /// is old news.
  int _asked = 0;
  final _answered = <int, int>{};

  /// Changes made so far (sent, edited…). A check that was on its way
  /// while one was made may not have it: it's dropped, whichever of the two
  /// was asked or answered first.
  final _changes = <int, int>{};

  TaskChat? operator [](int id) => _chats[id];

  /// Asks for conversation [id] with [call]. [change]: it's a message sent,
  /// edited…; [again] reads it afresh, all of it.
  Future<TaskChat> ask(
    int id,
    Future<Map<String, Object?>> Function() call, {
    required bool change,
    required Future<TaskChat> Function() again,
  }) async {
    final turn = ++_asked;
    final changes = _changes[id] ?? 0;
    final known = _chats[id]?.stamp;
    final reply = await call();
    final now = _chats[id];
    if (change) {
      _changes[id] = (_changes[id] ?? 0) + 1;
    } else if (now != null &&
        (turn < (_answered[id] ?? 0) || changes != (_changes[id] ?? 0))) {
      return now;
    }
    // "The same as you have", but it isn't had any more.
    if (reply['messages'] == null && now?.stamp != known) return again();
    _answered[id] = max(turn, _answered[id] ?? 0);
    return _chats[id] = TaskChat.fromJson(reply, now);
  }

  void forget(int id) {
    _chats.remove(id);
    _answered.remove(id);
  }

  void clear() {
    _chats.clear();
    _answered.clear();
  }
}
