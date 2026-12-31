import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/app_state.dart' show currentUserProvider;
import 'app_diagnostic_log.dart';

/// Unfinished text, kept on this device until it's sent or saved: the
/// new-task form, a task's comment box, the to-do editor. Each is kept
/// under a key ('task-new', 'comment-12', 'todo-new', 'todo-p4'), for the
/// person signed in. Never sent online: this device's own small settings
/// (not the database, whose settings travel with sync and backups). Drafts
/// older than [maxAge] are dropped.
class DraftStore {
  DraftStore({this.user, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Whose drafts (null: no personal account).
  final int? user;
  final DateTime Function() _clock;

  /// Drafts left this long are dropped.
  static const maxAge = Duration(days: 30);

  /// The most drafts kept for one person (the oldest go first).
  static const maxDrafts = 100;

  String get _prefsKey => 'drafts_${user ?? 'local'}';

  /// One change at a time to each person's drafts (every change reads
  /// them all and writes them back), in the order they were asked for.
  static final _queues = <String, Future<void>>{};

  Future<T> _serial<T>(Future<T> Function() job) {
    final key = _prefsKey;
    final run = (_queues[key] ?? Future<void>.value()).then((_) => job());
    final tail = run.then<void>((_) {}, onError: (_) {});
    _queues[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_queues[key], tail)) _queues.remove(key);
      }),
    );
    return run;
  }

  Future<Map<String, Object?>> _all(SharedPreferences prefs) async {
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  /// The draft kept under [key], if any and not too old.
  Future<Draft?> read(String key) => _serial(() => _read(key));

  /// Goes up when a draft was kept or forgotten (whose doesn't matter: who
  /// listens reads their own again).
  static final changes = ValueNotifier<int>(0);

  /// The words of every draft whose key begins with one of [kinds], by key.
  Future<Map<String, String>> bodies(List<String> kinds) => _serial(() async {
    try {
      final all = await _all(await SharedPreferences.getInstance());
      final now = _clock();
      return {
        for (final MapEntry(:key, :value) in all.entries)
          if (kinds.any(key.startsWith))
            if (Draft._from(value) case final d?
                when !d.isOlderThan(now, maxAge) && d['body'].trim().isNotEmpty)
              key: d['body'].trim(),
      };
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Drafts not read', e, s);
      return const {};
    }
  });

  Future<Draft?> _read(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = await _all(prefs);
      final now = _clock();
      // Old ones go whenever drafts are read.
      final old = [
        for (final e in all.entries)
          if (Draft._from(e.value)?.isOlderThan(now, maxAge) ?? true) e.key,
      ];
      if (old.isNotEmpty) {
        for (final k in old) {
          all.remove(k);
        }
        await _write(prefs, all);
      }
      return Draft._from(all[key]);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Draft not read', e, s);
      return null;
    }
  }

  /// Keeps [fields] under [key]; all blank: forgets it.
  Future<void> save(String key, Map<String, String> fields) =>
      _serial(() => _save(key, fields));

  Future<void> _save(String key, Map<String, String> fields) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = await _all(prefs);
      if (fields.values.every((v) => v.trim().isEmpty)) {
        if (all.remove(key) == null) return;
      } else {
        all[key] = {'at': _clock().toIso8601String(), 'fields': fields};
        while (all.length > maxDrafts) {
          final oldest = all.entries.reduce(
            (a, b) =>
                (Draft._from(a.value)?.at ?? DateTime(0)).isBefore(
                  Draft._from(b.value)?.at ?? DateTime(0),
                )
                ? a
                : b,
          );
          all.remove(oldest.key);
        }
      }
      await _write(prefs, all);
      changes.value++;
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Draft not kept', e, s);
    }
  }

  /// Forgets the draft under [key] (sent, saved or discarded).
  Future<void> clear(String key) => save(key, const {});

  Future<void> _write(SharedPreferences prefs, Map<String, Object?> all) =>
      all.isEmpty
      ? prefs.remove(_prefsKey)
      : prefs.setString(_prefsKey, jsonEncode(all));
}

/// Text kept for later, and when.
class Draft {
  const Draft(this.fields, this.at);

  final Map<String, String> fields;
  final DateTime at;

  String operator [](String field) => fields[field] ?? '';

  bool isOlderThan(DateTime now, Duration age) => now.difference(at) > age;

  static Draft? _from(Object? v) {
    if (v is! Map) return null;
    final at = DateTime.tryParse('${v['at'] ?? ''}');
    final f = v['fields'];
    if (at == null || f is! Map) return null;
    return Draft({
      for (final e in f.entries)
        if (e.value is String) '${e.key}': e.value as String,
    }, at);
  }
}

/// The signed-in person's drafts on this device.
final draftsProvider = Provider<DraftStore>(
  (ref) =>
      DraftStore(user: ref.watch(currentUserProvider.select((u) => u?.id))),
);

/// Keeps one form's text as a draft while it's typed: [changed] after
/// each edit saves it [delay] later; [done] when it's sent forgets it;
/// [dispose] saves what's still waiting (closing a form keeps the draft).
class DraftKeeper {
  DraftKeeper({
    required this.store,
    required this.key,
    required this.read,
    this.delay = const Duration(milliseconds: 500),
  }) : _last = jsonEncode(read());

  final DraftStore store;
  final String key;

  /// What the form holds now, by field.
  final Map<String, String> Function() read;
  final Duration delay;

  Timer? _timer;
  bool _off = false;

  /// What was there when last kept (moving the cursor isn't a change).
  String _last;

  /// The draft brought back when the form opened (shown with Discard).
  final restored = ValueNotifier<bool>(false);

  /// The kept draft, if any (to fill the form with).
  Future<Draft?> load() => store.read(key);

  /// The form was just filled from the draft: that's what is kept, so
  /// nothing is saved again until something changes.
  void filled() {
    _timer?.cancel();
    _timer = null;
    restored.value = true;
    _last = jsonEncode(read());
  }

  /// Something was typed: kept [delay] from now.
  void changed() {
    if (_off) return;
    final now = jsonEncode(read());
    if (now == _last) return;
    _last = now;
    _timer?.cancel();
    _timer = Timer(delay, _flush);
  }

  void _flush() {
    _timer = null;
    if (_off) return;
    unawaited(store.save(key, read()));
  }

  /// Sent or saved: forgotten (typing again keeps a new one).
  Future<void> done() {
    _timer?.cancel();
    _timer = null;
    if (!_disposed) {
      _last = jsonEncode(read());
      restored.value = false;
    }
    return store.clear(key);
  }

  /// Discard: forgotten (the form clears itself).
  Future<void> discard() => done();

  /// The form is gone for good after being sent: nothing more is kept.
  void stop() {
    _off = true;
    _timer?.cancel();
  }

  bool _disposed = false;

  /// Keeps what's waiting to be kept. [done] may still be called after
  /// (a send that finishes once the form has closed clears the draft).
  void dispose() {
    final waiting = _timer != null && !_off;
    _timer?.cancel();
    _timer = null;
    if (waiting) _flush();
    _off = true;
    _disposed = true;
    restored.dispose();
  }
}
