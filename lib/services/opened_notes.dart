import 'dart:typed_data';

/// Tells the server who opened a client's file or a table, or saved a list
/// as a file (Insights and security › Security). Only for people with an
/// account; the server finds the names itself, and everyone can read in
/// Settings › About that it's kept.
abstract final class OpenedNotes {
  /// The real app only.
  static bool enabled = false;

  /// Set while someone is signed in.
  static Future<void> Function(String kind, String what, int lines)? send;

  /// Without a connection they wait, the newest fifty.
  static final _waiting = <(String, String, int)>[];
  static const _most = 50;
  static bool _sending = false;

  static void client(String rec) => _note('client', rec);
  static void table(int id) => _note('table', '$id');
  static void export(String fileName, {int lines = 0}) =>
      _note('export', fileName, lines);

  static void _note(String kind, String what, [int lines = 0]) {
    if (!enabled || send == null || what.isEmpty) return;
    final one = (kind, what, lines);
    // (Reading it again right away isn't opening it again.)
    if (_waiting.contains(one)) return;
    _waiting.add(one);
    if (_waiting.length > _most) _waiting.removeAt(0);
    sendWaiting();
  }

  /// What waited, now there is a connection.
  static Future<void> sendWaiting() async {
    if (_sending) return;
    _sending = true;
    try {
      while (_waiting.isNotEmpty) {
        final to = send;
        if (to == null) return;
        final one = _waiting.first;
        await to(one.$1, one.$2, one.$3);
        _waiting.remove(one);
      }
    } catch (_) {
      // It waits.
    } finally {
      _sending = false;
    }
  }

  /// Signed out: nothing of theirs is sent as someone else.
  static void stop() {
    send = null;
    _waiting.clear();
  }

  /// How many lines are in a workbook, by its bytes, so that saving it can
  /// say.
  static final linesIn = Expando<int>('lines');
  static int lines(Uint8List bytes) => linesIn[bytes] ?? 0;
}
