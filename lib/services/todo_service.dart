import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'todo_model.dart';
import 'app_diagnostic_log.dart';
import 'change_history.dart';
import 'daily_reports_service.dart';

export 'todo_model.dart';

/// Whether the list is kept with the account online, and how that's going.
enum TodoSync {
  /// This device only (not signed in to an account).
  device,

  /// Saved online; the same on every device.
  saved,

  /// Changes are waiting to be saved online.
  pending,

  /// Couldn't reach the server; changes are kept and sent later.
  offline,
}

/// Someone a to-do can be given to.
class TodoPerson {
  const TodoPerson(this.id, this.name, this.department);
  final int id;
  final String name;
  final String? department;
}

/// The to-do list: yours plus your department's shared list. Signed in,
/// it's kept with the account so every device shows the same (a copy stays
/// on the device for offline use); otherwise it stays on this device.
final todoListProvider = NotifierProvider<TodoListNotifier, List<TodoItem>>(
  TodoListNotifier.new,
);

class TodoListNotifier extends Notifier<List<TodoItem>> {
  int? _owner;
  bool _loaded = false;
  bool _online = false;
  TodoSync _sync = TodoSync.device;
  String? _teamName;
  int? _teamId;

  /// Sent items whose task is being changed to match a tick right now
  /// (their task's state isn't followed until that's done).
  final _ticking = <String>{};

  /// A tick is coming from the task (so it isn't sent back to it).
  bool _fromTasks = false;

  /// Changes not saved online yet, by key (deleted ones included).
  final _dirty = <String, TodoItem>{};
  Timer? _pushTimer;
  Future<void>? _syncing;

  static String _key(int? user) => 'todo_list_${user ?? 'device'}';

  @override
  List<TodoItem> build() {
    // Only what matters here: their record read again mustn't start the
    // list over.
    final (id, may) = ref.watch(
      currentUserProvider.select(
        (u) => (u?.id, u != null && u.mayOpen('todo')),
      ),
    );
    _owner = id;
    // Without the To-do page the online database refuses the list (and
    // would every two minutes): it stays on this device.
    _online = may && ref.watch(accountsEnabledProvider);
    // One still running is the last person's.
    _syncing = null;
    _sync = _online ? TodoSync.saved : TodoSync.device;
    _loaded = false;
    _teamName = null;
    _teamId = null;
    _dirty.clear();
    _pushTimer?.cancel();
    ref.onDispose(() => _pushTimer?.cancel());
    ref.listen(reportSentAsProvider, (_, sent) => _sentAs(sent));
    unawaited(_load(_owner));
    return const [];
  }

  /// Whether the saved list has been read.
  bool get loaded => _loaded;

  TodoSync get sync => _sync;

  /// The department's shared list, when this person has one.
  String? get teamName => _teamName;

  /// [list] as text: the same text is the same list.
  static String _written(List<TodoItem> list) =>
      jsonEncode([for (final t in list) t.toJson()]);

  void _setSync(TodoSync s) {
    if (s == _sync) return;
    _sync = s;
    ref.notifyListeners();
  }

  String get _myName => ref.read(currentUserProvider)?.fullName ?? 'Me';

  // ------------------------------------------------------ On the device ---

  Future<void> _load(int? owner) async {
    String? raw;
    try {
      raw = (await SharedPreferences.getInstance()).getString(_key(owner));
      if (owner != _owner) return;
      if (raw != null) {
        final data = jsonDecode(raw);
        // Plain list: an older copy. Else {items, dirty, team}.
        final items = data is List ? data : (data as Map)['items'] as List;
        final dirty = data is Map ? (data['dirty'] as List? ?? []) : [];
        if (data is Map) {
          final team = data['team'];
          _teamName = team is String ? team : null;
          final id = data['team_id'];
          _teamId = id is num ? id.toInt() : null;
        }
        for (final t in _decodeAll(dirty)) {
          _dirty[t.key] = t;
        }
        state = _sorted(_decodeAll(items));
      }
    } catch (_) {
      // Unreadable: keep the original aside before anything overwrites it.
      await keepUnreadable(_key(owner), raw);
    }
    // Clearing goes by what this person chose, so that is read first.
    await ref.read(todoPrefsProvider.notifier).ready;
    if (!ref.mounted || owner != _owner) return;
    _loaded = true;
    _sentAs(ref.read(reportSentAsProvider));
    _tidy();
    ref.notifyListeners();
    if (_online) unawaited(refresh());
  }

  Future<void> _store() async {
    final owner = _owner;
    // As it is now: someone else may sign in before it's written.
    final list = jsonEncode({
      'items': [for (final t in state) t.toJson()],
      'dirty': [for (final t in _dirty.values) t.toJson()],
      'team': _teamName,
      'team_id': _teamId,
    });
    final prefs = await SharedPreferences.getInstance();
    // Saving writes all of the settings file: only when there's news.
    if (prefs.getString(_key(owner)) == list) return;
    await prefs.setString(_key(owner), list);
  }

  /// Reads each item on its own: one that can't be read is skipped, the
  /// rest of the list still loads.
  static List<TodoItem> _decodeAll(
    Iterable<Object?> raw, {
    bool team = false,
  }) => [
    for (final j in raw)
      if (j is Map)
        ?_tryDecode({
          for (final e in j.entries) '${e.key}': e.value,
          if (team) 'team': true,
        }),
  ];

  static TodoItem? _tryDecode(Map<String, Object?> j) {
    try {
      return TodoItem.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  static List<TodoItem> _sorted(List<TodoItem> items) =>
      items..sort((a, b) => a.order.compareTo(b.order));

  /// Applies changes on this device, then saves them (online soon after).
  void _change(List<TodoItem> items, Iterable<TodoItem> changed) {
    state = _sorted(items);
    if (_online) {
      for (final t in changed) {
        // A new shared item belongs to the team it was added for.
        _dirty[t.key] = t.team && t.dept == null && _teamId != null
            ? t.copyWith(dept: _teamId)
            : t;
      }
      _setSync(TodoSync.pending);
      _schedulePush();
    }
    unawaited(_store());
  }

  void _schedulePush() {
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(milliseconds: 700), () {
      unawaited(refresh());
    });
  }

  /// Clears done items as the person chose (Settings on the page).
  void _tidy() {
    final days = ref.read(todoPrefsProvider).clearAfterDays;
    if (days == null) return;
    final cutoff = todoToday().subtract(Duration(days: days - 1));
    final now = todoClock();
    final changed = <TodoItem>[];
    final items = <TodoItem>[];
    for (final t in state) {
      if (t.done &&
          !t.archived &&
          !t.team &&
          t.doneAt != null &&
          dateOnly(t.doneAt!).isBefore(cutoff)) {
        final n = t.copyWith(archived: true, changedAt: now);
        changed.add(n);
        items.add(n);
      } else {
        items.add(t);
      }
    }
    if (changed.isNotEmpty) _change(items, changed);
  }

  // ------------------------------------------------------------- Online ---

  /// Sends what changed here and takes in changes from other devices.
  Future<void> refresh() {
    if (!_online) return Future.value();
    if (_syncing case final running?) return running;
    late final Future<void> run;
    run = _refresh().whenComplete(() {
      if (identical(_syncing, run)) _syncing = null;
    });
    return _syncing = run;
  }

  Future<void> _refresh() async {
    final owner = _owner;
    final sync = ref.read(cloudSyncProvider.notifier);
    if (!sync.enabled) return;
    final sending = Map.of(_dirty);
    try {
      // Shared items go with the team they were changed for; the server
      // drops any for a team this person is no longer on. Ones queued by an
      // older version (no team on them) take the last team known here.
      final result = await sync.callAsUser('todo_sync', {
        'p_items': [
          for (final t in sending.values)
            if (t.team && t.dept == null)
              {...t.toJson(), 'dept': ?_teamId}
            else
              t.toJson(),
        ],
      }) as Map;
      if (owner != _owner) return;
      sending.forEach((k, t) {
        if (identical(_dirty[k], t)) _dirty.remove(k);
      });
      final had = (_teamName, _teamId, _written(state));
      final team = (result['team'] as Map?)?.cast<String, Object?>();
      _teamName = team?['name'] as String?;
      final teamId = team?['id'];
      _teamId = teamId is num ? teamId.toInt() : null;
      final teamItems = team?['items'];
      final server = [
        ..._decodeAll(result['items'] as List),
        if (teamItems is List) ..._decodeAll(teamItems, team: true),
      ];
      // Shared changes for a team this person has left are dropped.
      _dirty.removeWhere(
        (_, t) => t.team && t.dept != null && t.dept != _teamId,
      );
      // What's online, with changes made here since laid on top.
      final byKey = {for (final t in server) t.key: t};
      for (final t in _dirty.values) {
        if (t.deleted) {
          byKey.remove(t.key);
        } else {
          byKey[t.key] = t;
        }
      }
      final now = _sorted(byKey.values.toList());
      _setSync(_dirty.isEmpty ? TodoSync.saved : TodoSync.pending);
      // The same list, as most times: what shows it stays as it is.
      if (had != (_teamName, _teamId, _written(now))) {
        state = now;
        ref.notifyListeners();
      }
      unawaited(_store());
      _followTasks();
      _tidy();
      if (_dirty.isNotEmpty) _schedulePush();
    } catch (_) {
      if (owner == _owner) _setSync(TodoSync.offline);
    }
  }

  /// Everyone a to-do can be given to.
  Future<List<TodoPerson>> people() async {
    final rows =
        await ref.read(cloudSyncProvider.notifier).callAsUser('todo_people')
            as List;
    return [
      for (final r in rows.cast<Map>())
        TodoPerson(
          (r['id'] as num).toInt(),
          r['name'] as String? ?? '',
          r['department'] as String?,
        ),
    ];
  }

  /// Puts a copy of [t] on [person]'s list.
  Future<void> give(TodoItem t, TodoPerson person) =>
      ref.read(cloudSyncProvider.notifier).callAsUser('todo_give', {
        'p_user': person.id,
        'p_item': {
          'title': t.title,
          for (final e in t.extra.entries)
            if (e.key == 'day'
                ? !(t.planned ?? todoToday()).isBefore(todoToday())
                : const {
                    'notes',
                    'due',
                    'starred',
                    'steps',
                    'client',
                  }.contains(e.key))
              e.key: e.value,
        },
      });

  // ------------------------------------------------------------ Changes ---

  int _nextId([int extra = 0]) {
    var id = todoClock().microsecondsSinceEpoch + extra;
    while (state.any((t) => t.id == id) ||
        _dirty.values.any((t) => t.id == id)) {
      id++;
    }
    return id;
  }

  /// Adds a line each (typed words understood: see [parseTodoLine]).
  /// [shape] adds what was chosen beside the box (typed words win).
  List<TodoItem> addLines(
    List<String> lines, {
    bool team = false,
    TodoItem Function(TodoItem item, TodoDraft typed)? shape,
  }) {
    final added = <TodoItem>[];
    final now = todoClock();
    for (final raw in lines) {
      final line = raw
          .replaceFirst(RegExp(r'^\s*([-*•]|\d+[.)]|\[ ?\])\s+'), '')
          .trim();
      if (line.isEmpty) continue;
      final d = parseTodoLine(line, allowTeam: _teamName != null);
      var title = d.title;
      title = cutText(title, 300);
      final item = TodoItem(
        id: _nextId(added.length),
        title: title,
        changedAt: now,
        team: team || d.team,
        day: d.later ? null : (d.day ?? todoToday()),
        later: d.later,
        due: d.due,
        dueTime: d.dueTime,
        starred: d.starred,
        repeat: d.repeat,
      );
      added.add(shape == null ? item : shape(item, d));
    }
    if (added.isNotEmpty) _change([...state, ...added], added);
    return added;
  }

  /// Adds one item made elsewhere (quick add, a client's card).
  TodoItem add(TodoItem t) {
    final item = TodoItem.fromJson({
      ...t.toJson(),
      'id': _nextId(),
      'changed_at': todoClock().toUtc().toIso8601String(),
    });
    _change([...state, item], [item]);
    return item;
  }

  TodoItem? byKey(String key) => state.where((t) => t.key == key).firstOrNull;

  /// Changes the items with these keys.
  void edit(Iterable<String> keys, TodoItem Function(TodoItem) f) {
    final now = todoClock();
    final changed = <TodoItem>[];
    final items = <TodoItem>[];
    for (final t in state) {
      if (keys.contains(t.key)) {
        final n = f(t).copyWith(changedAt: now);
        changed.add(n);
        items.add(n);
      } else {
        items.add(t);
      }
    }
    if (changed.isNotEmpty) _change(items, changed);
  }

  /// Items sent as tasks follow them: ticked once the task is done (sent
  /// for review or approved), unticked when it's returned to do again.
  void _followTasks() {
    final tick = <String>[];
    final untick = <String>[];
    for (final t in state) {
      final id = t.sentId;
      if (t.team || id == null || id <= 0 || _ticking.contains(t.key)) {
        continue;
      }
      final finished =
          t.reportReview == 'submitted' ||
          t.reportReview == 'approved' ||
          t.reportStatus == 'done';
      if (finished && !t.done) {
        tick.add(t.key);
      } else if (t.done &&
          t.reportReview == 'returned' &&
          t.reportStatus != null &&
          t.reportStatus != 'done') {
        untick.add(t.key);
      }
    }
    if (tick.isEmpty && untick.isEmpty) return;
    _fromTasks = true;
    try {
      if (tick.isNotEmpty) setDone(tick, true);
      if (untick.isNotEmpty) setDone(untick, false);
    } finally {
      _fromTasks = false;
    }
  }

  /// A tick on an item sent as a task, made on its task too: ticked, the
  /// task is sent for review; unticked while it waits for review, it's
  /// taken back (while that's still allowed).
  Future<void> _tickTasks(List<TodoItem> items, bool done) async {
    final service = ref.read(dailyReportsProvider);
    final me = _owner;
    final notice = ref.read(todoNoticeProvider.notifier);
    final keys = {for (final t in items) t.key};
    _ticking.addAll(keys);
    for (final t in items) {
      final id = t.sentId!;
      try {
        final task = (await service.list(
          ReportFilter(search: '#$id', limit: 1),
        )).where((x) => x.id == id).firstOrNull;
        if (task == null || task.userId != me || task.pending) continue;
        final waiting = task.review == ReviewState.submitted;
        final finished =
            waiting ||
            task.review == ReviewState.approved ||
            task.status == ReportStatus.done;
        if (done && !finished) {
          await service.submit(task);
          notice.say('“${t.title}” was sent for review in Tasks.');
        } else if (!done && waiting) {
          await service.withdraw(id);
          notice.say('“${t.title}” was taken back. It’s in Doing again.');
        }
      } catch (e, s) {
        AppDiagnosticLog.noteHandled('To-do tick not made on its task', e, s);
        notice.say(describeReportError(e));
      }
    }
    // Their tasks are followed again only after a sync that started after
    // the change: one already running carries the tasks as they were, and
    // would put the tick back.
    try {
      final running = _syncing;
      if (running != null) await running;
      await refresh();
    } catch (_) {
      // Followed at the next sync.
    } finally {
      _ticking.removeAll(keys);
    }
  }

  /// Ticks or unticks; a repeating item makes its next one when ticked.
  void toggle(String key) {
    final t = byKey(key);
    if (t == null) return;
    setDone([key], !t.done);
  }

  void setDone(Iterable<String> keys, bool done) {
    final now = todoClock();
    final spawn = <TodoItem>[];
    final changed = <TodoItem>[];
    final items = <TodoItem>[];
    for (final t in state) {
      if (!keys.contains(t.key) || t.done == done) {
        items.add(t);
        continue;
      }
      var next = t.copyWith(
        done: done,
        doneAt: done ? now : null,
        doneBy: done && t.team ? _myName : null,
        archived: false,
        changedAt: now,
      );
      if (done && t.repeat != TodoRepeat.none && t.spawned == null) {
        final base = t.planned ?? todoToday();
        // Done late: the next one still to come, on its own day of the week
        // or month ("every Friday" ticked on Monday is Friday again).
        final onDay = TodoRepeat.monthDay(base, t.monthDay);
        var day = t.repeat.next(base, dayOfMonth: onDay);
        while (!day.isAfter(todoToday())) {
          day = t.repeat.next(day, dayOfMonth: onDay);
        }
        final shift = day.difference(dateOnly(base));
        final copy = TodoItem(
          id: _nextId(spawn.length + 1),
          title: t.title,
          changedAt: now,
          team: t.team,
          notes: t.notes,
          day: day,
          due: t.due?.add(shift),
          dueTime: t.dueTime,
          starred: t.starred,
          repeat: t.repeat,
          monthDay: t.repeat == TodoRepeat.monthly ? onDay : null,
          steps: [for (final s in t.steps) s.copyWith(done: false)],
          clientKey: t.clientKey,
          clientName: t.clientName,
        );
        spawn.add(copy);
        next = next.copyWith(spawned: copy.id);
      }
      items.add(next);
      changed.add(next);
    }
    if (changed.isEmpty) return;
    _change([...items, ...spawn], [...changed, ...spawn]);
    // Sent as tasks: the tick goes to the task too.
    if (!_fromTasks && _online) {
      final sent = [
        for (final t in changed)
          if (!t.team && (t.sentId ?? 0) > 0) t,
      ];
      if (sent.isNotEmpty) unawaited(_tickTasks(sent, done));
    }
  }

  void rename(String key, String title) {
    final clean = title.trim();
    if (clean.isEmpty) return;
    edit([key], (t) => t.copyWith(title: cutText(clean, 300)));
  }

  void star(String key) => edit([key], (t) => t.copyWith(starred: !t.starred));

  void moveToToday(Iterable<String> keys) =>
      edit(keys, (t) => t.copyWith(day: todoToday(), later: false));

  void moveToLater(Iterable<String> keys) =>
      edit(keys, (t) => t.copyWith(day: null, later: true));

  void markSent(String key, int reportId) =>
      edit([key], (t) => t.copyWith(sentId: reportId));

  /// Items sent while offline, now that their tasks are online: they go on
  /// with their task, like those sent at once. One whose task was discarded
  /// is an ordinary item again.
  void _sentAs(Map<String, int> sent) {
    if (!_loaded || sent.isEmpty) return;
    for (final MapEntry(key: op, value: id) in sent.entries) {
      final waiting = waitingSentId(op);
      final keys = [
        for (final t in state)
          if (t.sentId == waiting) t.key,
      ];
      if (keys.isNotEmpty) {
        edit(
          keys,
          (t) => t.copyWith(sentId: id == ReportSentAs.never ? null : id),
        );
      }
    }
  }

  /// Given items, now seen.
  void markSeen() {
    final keys = [
      for (final t in state)
        if (t.isNew) t.key,
    ];
    if (keys.isNotEmpty) edit(keys, (t) => t.copyWith(isNew: false));
  }

  /// Moves [key] to sit between [before] and [after] (keys or null).
  void place(String key, {String? before, String? after}) {
    final a = before == null ? null : byKey(before)?.order;
    final b = after == null ? null : byKey(after)?.order;
    final double pos;
    if (a != null && b != null) {
      pos = (a + b) / 2;
    } else if (a != null) {
      pos = a + 1;
    } else if (b != null) {
      pos = b - 1;
    } else {
      return;
    }
    edit([key], (t) => t.copyWith(pos: pos));
  }

  /// Done items off the list (kept in History).
  List<(int, TodoItem)> archive(Iterable<String> keys) {
    final gone = [
      for (final (i, t) in state.indexed)
        if (keys.contains(t.key)) (i, t),
    ];
    edit(keys, (t) => t.copyWith(archived: true));
    _remember(
      'todo.archive',
      'Cleared',
      gone,
      cleared: {for (final (_, t) in gone) t.key: byKey(t.key)?.changedAt},
    );
    return gone;
  }

  /// Notes a removal in Recent changes (so it can be undone there too).
  /// [cleared]: when each was cleared, so an undo can tell whether it was
  /// changed after.
  void _remember(
    String kind,
    String verb,
    List<(int, TodoItem)> gone, {
    Map<String, DateTime?> cleared = const {},
  }) {
    if (gone.isEmpty) return;
    final n = gone.length;
    try {
      ref
          .read(changeHistoryProvider.notifier)
          .record(
            area: ChangeArea.todos,
            kind: kind,
            title: n == 1 ? '$verb a to-do' : '$verb $n to-dos',
            detail: [for (final (_, t) in gone.take(3)) t.title].join(' · '),
            data: {
              'items': [
                for (final (i, t) in gone)
                  {
                    'at': i,
                    'item': t.toJson(),
                    if (cleared[t.key] case final c?)
                      'cleared': c.toUtc().toIso8601String(),
                  },
              ],
            },
          );
    } catch (_) {
      // The history is a convenience: the change itself is saved.
    }
  }

  /// Takes back a removal or clearing noted in Recent changes: put back
  /// as they were, unless one of them is back already or changed since.
  UndoOutcome undoRemoval(String kind, Map<String, Object?> data) {
    final raw = data['items'];
    if (raw is! List) return UndoOutcome.failed;
    final gone = <(int, TodoItem)>[];
    final cleared = <String, DateTime>{};
    for (final e in raw) {
      if (e is! Map || e['item'] is! Map) return UndoOutcome.failed;
      final item = TodoItem.fromJson(
        Map<String, Object?>.from(e['item'] as Map),
      );
      if (DateTime.tryParse('${e['cleared']}') case final c?) {
        cleared[item.key] = c;
      }
      gone.add(((e['at'] as num?)?.toInt() ?? 0, item));
    }
    if (gone.isEmpty) return UndoOutcome.failed;
    if (kind == 'todo.remove') {
      // All back already: nothing to do; some back: leave them be.
      final back = [
        for (final (_, t) in gone)
          if (byKey(t.key) != null) t,
      ];
      if (back.length == gone.length) return UndoOutcome.gone;
      if (back.isNotEmpty) return UndoOutcome.changedSince;
    } else {
      for (final (_, t) in gone) {
        final now = byKey(t.key);
        if (now == null) return UndoOutcome.gone;
        if (!now.archived) return UndoOutcome.gone;
        // Brought back, changed and cleared again since: keep that.
        final at = cleared[t.key];
        if (at != null &&
            now.changedAt != null &&
            !now.changedAt!.isAtSameMomentAs(at)) {
          return UndoOutcome.changedSince;
        }
      }
    }
    restore(gone);
    return UndoOutcome.done;
  }

  /// Removes [keys]; returns what was removed (for Undo with [restore]).
  List<(int, TodoItem)> remove(Iterable<String> keys) {
    final gone = <(int, TodoItem)>[];
    for (final (i, t) in state.indexed) {
      if (keys.contains(t.key)) gone.add((i, t));
    }
    if (gone.isNotEmpty) {
      final now = todoClock();
      _change(
        [
          for (final t in state)
            if (!keys.contains(t.key)) t,
        ],
        [for (final (_, t) in gone) t.copyWith(deleted: true, changedAt: now)],
      );
    }
    _remember('todo.remove', 'Deleted', gone);
    return gone;
  }

  /// Puts back what [remove] or [archive] took, as it was.
  void restore(List<(int, TodoItem)> gone) {
    final now = todoClock();
    final back = [
      for (final (_, t) in gone) t.copyWith(deleted: false, changedAt: now),
    ];
    final keys = {for (final t in back) t.key};
    _change([
      for (final t in state)
        if (!keys.contains(t.key)) t,
      ...back,
    ], back);
  }
}

// ---------------------------------------------------------- Preferences ---

/// The person's to-do choices (on this device).
class TodoPrefs {
  const TodoPrefs({
    this.reminderMinutes = 16 * 60 + 30,
    this.clearAfterDays = 1,
  });

  /// When to offer sending the day's done items (minutes after midnight;
  /// null: never).
  final int? reminderMinutes;

  /// Done items leave the list this many days after (null: never).
  final int? clearAfterDays;

  Map<String, Object?> toJson() => {
    'reminder': reminderMinutes,
    'clear': clearAfterDays,
  };
}

final todoPrefsProvider = NotifierProvider<TodoPrefsNotifier, TodoPrefs>(
  TodoPrefsNotifier.new,
);

class TodoPrefsNotifier extends Notifier<TodoPrefs> {
  int? _owner;
  static String _key(int? user) => 'todo_prefs_${user ?? 'device'}';

  @override
  TodoPrefs build() {
    _owner = ref.watch(currentUserProvider.select((u) => u?.id));
    ready = _load(_owner);
    return const TodoPrefs();
  }

  /// What was saved has been read (until then: the usual choices).
  late Future<void> ready;

  Future<void> _load(int? owner) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        _key(owner),
      );
      if (raw == null || owner != _owner) return;
      try {
        final j = (jsonDecode(raw) as Map).cast<String, Object?>();
        state = TodoPrefs(
          reminderMinutes: (j['reminder'] as num?)?.toInt(),
          clearAfterDays: (j['clear'] as num?)?.toInt(),
        );
      } catch (_) {
        await keepUnreadable(_key(owner), raw);
      }
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('To-do list not read', e, s);
    }
  }

  Future<void> set(TodoPrefs p) async {
    state = p;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(_owner), jsonEncode(p.toJson()));
  }
}

/// Something the To-do page says once (a tick that went to a task).
final todoNoticeProvider = NotifierProvider<TodoNotice, String?>(
  TodoNotice.new,
);

class TodoNotice extends Notifier<String?> {
  @override
  String? build() => null;

  void say(String text) => state = text;
  void clear() => state = null;
}

/// Asks the To-do page to open "Send to Daily reports" (from the end of
/// day reminder).
final todoSendRequestProvider = NotifierProvider<TodoSendRequest, bool>(
  TodoSendRequest.new,
);

class TodoSendRequest extends Notifier<bool> {
  @override
  bool build() => false;

  void request() => state = true;

  /// True once, when asked.
  bool take() {
    final asked = state;
    if (asked) state = false;
    return asked;
  }
}

/// Asks the To-do page to open one item (from its time's reminder).
final todoOpenRequestProvider = NotifierProvider<TodoOpenRequest, String?>(
  TodoOpenRequest.new,
);

class TodoOpenRequest extends Notifier<String?> {
  @override
  String? build() => null;

  void request(String key) => state = key;

  /// The item's key once, when asked.
  String? take() {
    final key = state;
    if (key != null) state = null;
    return key;
  }
}

/// Personal to-dos whose time has come, not done, and not reminded of yet
/// ([reminded] holds `key@time` of those already shown). Times more than
/// [window] ago are left alone: the app was closed then.
List<TodoItem> dueReminders(
  Iterable<TodoItem> items,
  Set<String> reminded, {
  required DateTime now,
  Duration window = const Duration(hours: 6),
}) => [
  for (final t in items)
    if (!t.team &&
        !t.done &&
        !t.archived &&
        t.dueTime &&
        t.due != null &&
        !t.due!.isAfter(now) &&
        now.difference(t.due!) < window &&
        !reminded.contains(dueReminderId(t)))
      t,
]..sort((a, b) => a.due!.compareTo(b.due!));

String dueReminderId(TodoItem t) => '${t.key}@${t.due!.toIso8601String()}';

/// What stands for the task of an item sent while offline until it has its
/// number: a negative one of its own, from the name it's made with ([op]).
int waitingSentId(String op) =>
    -2 - op.codeUnits.fold(7, (h, c) => (h * 31 + c) % 1000000007);

/// Keeps a stored value that couldn’t be read under `KEY.unreadable`, so
/// the next save can't silently replace the only copy.
Future<void> keepUnreadable(String key, String? raw) async {
  if (raw == null) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('$key.unreadable') == null) {
      await prefs.setString('$key.unreadable', raw);
    }
  } catch (e, s) {
    AppDiagnosticLog.noteHandled('Unreadable to-do list not kept', e, s);
  }
}
