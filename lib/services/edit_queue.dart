import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/daily_report.dart';
import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'cloud/connection_error.dart';
import 'daily_reports_service.dart';
import 'grid_tables.dart' show describeGridError, gridServiceProvider;
import 'inbox_service.dart';
import 'student_undo.dart';
import 'students_service.dart';
import 'todo_model.dart' show cutText;
import '../models/dates.dart';

/// Where an edit goes.
enum EditArea {
  /// Daily reports: a comment, a checklist, a snooze or a pin.
  reports,

  /// Student tracker (Airtable): a note, a status, a contact person or a
  /// step's day.
  students,

  /// Tables: a record's cells, a new record, or deleting one.
  grid,

  /// The Inbox: a message.
  inbox;

  static EditArea fromCode(String? code) =>
      values.firstWhere((a) => a.name == code, orElse: () => reports);
}

/// A small change made while offline, kept on this device and sent when
/// the connection is back. Bigger things (a whole task) have their own
/// queue ([reportOutboxProvider]); these are the quick ones made on a task
/// or a student.
class QueuedEdit {
  const QueuedEdit({
    required this.id,
    required this.area,
    required this.rpc,
    required this.params,
    required this.key,
    required this.target,
    required this.label,
    required this.at,
    this.error,
  });

  /// This device's name for it.
  final String id;
  final EditArea area;

  /// What is called online, and with what.
  final String rpc;
  final Map<String, Object?> params;

  /// Edits with the same key replace each other (a newer checklist for
  /// the same task); a note or a comment has a key of its own.
  final String key;

  /// The task's id or the student's record id. Later edits to the same
  /// one wait behind it, so they arrive in the order they were made.
  final String target;

  /// What it is, in a few words ("Comment on “Call Ana”").
  final String label;
  final DateTime at;

  /// Why the online database refused it (kept until it's tried again or
  /// discarded; nothing is thrown away unasked).
  final String? error;

  /// Something to show meanwhile: the comment or the note.
  String? get text => switch (rpc) {
    'task_chat_send' ||
    'inbox_send' ||
    // Written before 3.36.
    'report_comment_add' ||
    'report_comment_reply' => params['p_body'] as String?,
    'students_update' => params['p_note'] as String?,
    _ => null,
  };

  QueuedEdit withError(String? why, {Map<String, Object?>? params}) =>
      QueuedEdit(
        id: id,
        area: area,
        rpc: rpc,
        params: params ?? this.params,
        key: key,
        target: target,
        label: label,
        at: at,
        error: why,
      );

  factory QueuedEdit.fromJson(Map<String, Object?> j) => QueuedEdit(
    id: j['id'] as String,
    area: EditArea.fromCode(j['area'] as String?),
    rpc: j['rpc'] as String,
    params: (j['params'] as Map).cast<String, Object?>(),
    key: j['key'] as String,
    target: j['target'] as String,
    label: j['label'] as String? ?? '',
    at: DateTime.parse(j['at'] as String),
    error: j['error'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'area': area.name,
    'rpc': rpc,
    'params': params,
    'key': key,
    'target': target,
    'label': label,
    'at': at.toIso8601String(),
    'error': ?error,
  };
}

String _newId() {
  final r = Random.secure();
  return [
    for (var i = 0; i < 12; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Counts edits sent from the queue, by area: what shows them reads again.
final editsSentProvider = NotifierProvider<EditsSentNotifier, int>(
  EditsSentNotifier.new,
);

class EditsSentNotifier extends Notifier<int> {
  /// The areas that had something sent the last time.
  Set<EditArea> last = const {};

  @override
  int build() => 0;

  void sent(Set<EditArea> areas) {
    last = areas;
    state++;
  }
}

/// Quick edits made while offline (per person, on this device), oldest
/// first. They're sent when the connection comes back, when the app
/// checks in (about once a minute while something waits), and before the
/// next edit, so they always arrive in order.
final editQueueProvider = NotifierProvider<EditQueueNotifier, List<QueuedEdit>>(
  EditQueueNotifier.new,
);

class EditQueueNotifier extends Notifier<List<QueuedEdit>> {
  static String _key(int user) => 'edit_queue_$user';

  /// How often it tries again while something waits.
  static const every = Duration(seconds: 60);

  int? _user;
  Future<void>? _loading;
  Future<void>? _flushing;
  Timer? _timer;

  @override
  List<QueuedEdit> build() {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    _user = me;
    // Rebuilt (another person signed in): the retry timer is made again
    // when something waits, so it mustn't look as if one still runs.
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });
    // Back online: send what waits.
    ref.listen(cloudSyncProvider.select((s) => s.phase), (before, now) {
      if (now == SyncPhase.live && before != SyncPhase.live) {
        unawaited(flush());
      }
    });
    if (me == null) return const [];
    _loading = _load(me);
    return const [];
  }

  Future<void> _load(int me) async {
    try {
      // After anything still being written down for them.
      await _storing;
      final items = await _read(me);
      if (items.isEmpty || _user != me || !ref.mounted) return;
      _set([...items, ...state], store: false);
    } catch (_) {
      // Unreadable: nothing waiting.
    }
  }

  void _set(List<QueuedEdit> next, {bool store = true}) {
    state = next;
    // Tries again now and then while something waits that can be sent.
    final waiting = next.any((q) => q.error == null);
    if (waiting && _timer == null) {
      _timer = Timer.periodic(every, (_) => unawaited(flush()));
    } else if (!waiting) {
      _timer?.cancel();
      _timer = null;
    }
    if (store) {
      // One write at a time, in order: the last one always matches. Whose
      // it is is settled now: someone else may sign in before it's written.
      _write(_user, next);
    }
  }

  /// Messages being sent now, and whose they are. They're written down with those that wait, so
  /// one isn't lost when the app is closed before an answer comes. (Each has
  /// a key: one that did arrive isn't there twice.)
  final _going = <(int?, QueuedEdit)>[];

  void _write(int? user, List<QueuedEdit> waiting) {
    final all = [...waiting];
    for (final (whose, q) in _going) {
      if (whose != user || waiting.any((w) => w.id == q.id)) continue;
      final later = all.indexWhere((w) => w.at.isAfter(q.at));
      all.insert(later < 0 ? all.length : later, q);
    }
    _storing = _storing.then((_) => _store(user, all)).catchError((_) {});
  }

  /// Changes what's written down for [user], who isn't signed in any more.
  void _setAside(
    int? user,
    List<QueuedEdit> Function(List<QueuedEdit> waiting) change,
  ) {
    if (user == null) return;
    _storing = _storing
        .then((_) async => _store(user, change(await _read(user))))
        .catchError((_) {});
  }

  static Future<List<QueuedEdit>> _read(int user) async {
    final raw = (await SharedPreferences.getInstance()).getString(_key(user));
    return [
      if (raw != null)
        for (final r in jsonDecode(raw) as List)
          QueuedEdit.fromJson((r as Map).cast<String, Object?>()),
    ];
  }

  Future<void> _storing = Future.value();

  /// Done once what's waiting is written down on this device.
  Future<void> get stored => _storing;

  Future<void> _store(int? me, List<QueuedEdit> waiting) async {
    if (me == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (waiting.isEmpty) {
      await prefs.remove(_key(me));
    } else {
      await prefs.setString(
        _key(me),
        jsonEncode([for (final q in waiting) q.toJson()]),
      );
    }
  }

  Future<Object?> _call(QueuedEdit q) => switch (q.area) {
    EditArea.reports => ref.read(dailyReportsProvider).call(q.rpc, q.params),
    EditArea.students => ref.read(studentsProvider).call(q.rpc, q.params),
    EditArea.grid => _callGrid(q),
    EditArea.inbox => ref.read(inboxServiceProvider).call(q.rpc, q.params),
  };

  /// Tables that are open, told what a change of theirs came to. (They
  /// watch this queue, so it can't read them.)
  final gridSaved =
      <
        int,
        void Function(
          String rpc,
          Map<String, Object?> params,
          Map<String, Object?> answer,
        )
      >{};

  Future<Object?> _callGrid(QueuedEdit q) async {
    final me = _user;
    final answer = await ref.read(gridServiceProvider).call(q.rpc, q.params);
    if (answer is! Map) return answer;
    gridSaved[q.params['p_table']]?.call(q.rpc, q.params, answer.cast());
    final clash = answer['conflicts'];
    if (clash is Map && clash.isNotEmpty) {
      // Someone changed the cell meanwhile. Trying again puts this one in
      // place of what is there now, not of what it was then.
      final params = {
        ...q.params,
        'p_changes': {
          for (final MapEntry(:key, :value)
              in (q.params['p_changes'] as Map).entries)
            if (clash.containsKey(key))
              '$key': {'from': clash[key], 'to': (value as Map)['to']},
        },
      };
      if (_user == me) {
        _set([
          for (final x in state)
            x.id == q.id ? x.withError(null, params: params) : x,
        ]);
      }
      throw CloudException('grid_conflict');
    }
    return answer;
  }

  /// Whether later edits of the same thing wait behind [q]. A cell someone
  /// else changed doesn't hold up the record's other cells.
  static bool _holds(QueuedEdit q) =>
      q.error == null || q.area != EditArea.grid || q.rpc != 'grid_save';

  /// Waiting for [area] and [target] (a task's id, a student's id).
  List<QueuedEdit> waitingFor(EditArea area, String target) => [
    for (final q in state)
      if (q.area == area && q.target == target) q,
  ];

  /// Makes an edit: sent now with [online] if it can be, else kept here
  /// and sent later (null comes back then). The online database's own
  /// refusals (not allowed, too long…) are thrown as usual. [fresh] works
  /// [params] out again once the older edits have gone. [keep]: written
  /// down while it's being sent.
  Future<R?> run<R>({
    required EditArea area,
    required String rpc,
    required Map<String, Object?> params,
    required String target,
    required String label,
    required Future<R> Function() online,
    String? key,
    Map<String, Object?> Function()? fresh,
    bool keep = false,
  }) async {
    // Whose edit it is, should someone else sign in while it's on its way.
    final me = _user;
    final at = DateTime.now();
    QueuedEdit made(Map<String, Object?> params) => QueuedEdit(
      id: _newId(),
      area: area,
      rpc: rpc,
      params: params,
      key: key ?? '${area.name}:$rpc:${_newId()}',
      target: target,
      label: label,
      at: at,
    );
    await _loading;
    // Written down before the older ones go, which can take a while.
    var edit = made(params);
    if (keep) {
      _going.add((me, edit));
      _write(me, state);
    }
    try {
      final resting = _resting[area]?.isAfter(DateTime.now()) ?? false;
      // Older edits go first, so they arrive in the order they were made.
      if (resting) {
        // Just asked to wait: this one does too.
      } else if (state.any((q) => q.area == area)) {
        await flush();
      } else if (state.isNotEmpty) {
        // Of something else: no need to wait for those.
        flush().ignore();
      }
      if (fresh != null && _user == me) edit = made(fresh());
      if (_user != me || resting || waitingFor(area, target).any(_holds)) {
        _add(edit, me);
        return null;
      }
      return await online();
    } on CloudException catch (e) {
      // Nothing wrong with the edit: what was typed isn't thrown away. Sent
      // twice, a change to a table comes to the same.
      if (area != EditArea.grid || !_areaLater.contains(e.code)) rethrow;
      _resting[area] = DateTime.now().add(_rest);
      _add(edit, me);
      return null;
    } catch (e) {
      // Only a lost connection waits; any other fault is shown.
      if (!isConnectionError(e)) rethrow;
      _add(edit, me);
      return null;
    } finally {
      if (keep) {
        _going.remove((me, edit));
        // (Put with theirs just now, when it waits.)
        final waits = _aside.remove(edit.id);
        if (ref.mounted && _user == me) {
          _write(me, state);
        } else if (!waits) {
          _setAside(
            me,
            (waiting) => [
              for (final q in waiting)
                if (q.id != edit.id) q,
            ],
          );
        }
      }
    }
  }

  /// Edits put with those of someone who has signed out.
  final _aside = <String>{};

  /// Keeps [edit], made by [user]: with theirs if they've signed out since.
  void _add(QueuedEdit edit, int? user) {
    if (_user == user) return _set(_with(state, edit));
    _aside.add(edit.id);
    _setAside(user, (waiting) => _with(waiting, edit));
  }

  /// A newer one of the same kind replaces what was waiting.
  static List<QueuedEdit> _with(List<QueuedEdit> waiting, QueuedEdit edit) {
    final replaced = waiting.indexWhere((q) => q.key == edit.key);
    return replaced < 0
        ? [...waiting, edit]
        : [
            for (final (i, q) in waiting.indexed)
              if (i == replaced) edit else q,
          ];
  }

  /// Refusals about the connection or the sign-in, not the edit:
  /// everything waits and is sent again later.
  static const _tryLater = {'not_signed_in', 'needs_update', ...gateCodes};

  /// Trouble of the one area: its edits wait, the others go on.
  static const _areaLater = {
    'busy',
    'slow',
    'airtable_limit',
    'airtable_unreachable',
    'airtable_unsure',
  };

  /// Areas that were too busy, and until when nothing more is tried there:
  /// a long paste would only keep it busy.
  final _resting = <EditArea, DateTime>{};
  static const _rest = Duration(seconds: 30);

  /// Sends what waits (not what was refused), oldest first, stopping when
  /// the connection isn't there. A refused edit stays with the reason,
  /// and the later edits for the same task or student wait behind it.
  Future<void> flush() {
    final running = _flushing;
    if (running != null) {
      // One that came (or was put right) since it began: once more after.
      if (state.every((q) => q.error != null || _trying.contains(q.id))) {
        return running;
      }
      return _again ??= running.catchError((_) {}).then((_) async {
        _again = null;
        if (ref.mounted) await flush();
      });
    }
    final next = _flush().whenComplete(() => _flushing = null);
    _flushing = next;
    return next;
  }

  /// What the sending under way goes through, and the one after it.
  Set<String> _trying = const {};
  Future<void>? _again;

  Future<void> _flush() async {
    final me = _user;
    await _loading;
    if (_user != me || !ref.mounted) return;
    _trying = {
      for (final q in state)
        if (q.error == null) q.id,
    };
    final sent = <EditArea>{};
    final blocked = <String>{};
    final later = <EditArea>{};
    for (final q in [...state]) {
      if (later.contains(q.area)) continue;
      final where = '${q.area.name}:${q.target}';
      if (q.error != null || blocked.contains(where)) {
        if (_holds(q)) blocked.add(where);
        continue;
      }
      if (!state.any((x) => x.id == q.id)) continue; // discarded meanwhile
      try {
        await _call(q);
      } on CloudException catch (e) {
        if (_user != me) return;
        if (_tryLater.contains(e.code)) break;
        if (_areaLater.contains(e.code)) {
          later.add(q.area);
          continue;
        }
        final why = switch (q.area) {
          EditArea.reports => describeReportError(e),
          EditArea.students => describeStudentsError(e),
          EditArea.grid => describeGridError(e),
          EditArea.inbox => describeInboxError(e),
        };
        if (_holds(q.withError(why))) blocked.add(where);
        _set([for (final x in state) x.id == q.id ? x.withError(why) : x]);
        continue;
      } catch (_) {
        break; // offline (or not reachable): try again later
      }
      if (_user != me) {
        // Someone else signed in meanwhile: it isn't sent a second time when
        // this person is back.
        _setAside(
          me,
          (waiting) => [
            for (final x in waiting)
              if (x.id != q.id) x,
          ],
        );
        return;
      }
      sent.add(q.area);
      _resting.remove(q.area);
      _set([
        for (final x in state)
          if (x.id != q.id) x,
      ]);
    }
    if (sent.isEmpty || !ref.mounted) return;
    if (sent.contains(EditArea.reports)) {
      ref.read(reportsChangedProvider.notifier).bump();
    }
    if (sent.contains(EditArea.inbox)) {
      ref.read(inboxChangedProvider.notifier).bump();
    }
    ref.read(editsSentProvider.notifier).sent(sent);
  }

  /// Sends a refused edit again (after something was put right).
  Future<void> retry(String id) async {
    _set([for (final q in state) q.id == id ? q.withError(null) : q]);
    await flush();
  }

  /// Throws away an edit that's waiting (asked for by the person).
  void discard(String id) => _set([
    for (final q in state)
      if (q.id != id) q,
  ]);

  // ---------------------------------------------------- Daily reports ---

  static String _name(ActivityReport t) {
    final d = t.description.trim().split('\n').first;
    return d.length > 40 ? '${cutText(d, 39)}…' : d;
  }

  /// A task only on this device can't take these yet.
  static void _saved(ActivityReport t) {
    if (!t.isSaved || t.pending) throw CloudException('not_sent_yet');
  }

  /// Pins [t] (or unpins it) for the signed-in person. Null: waiting.
  Future<ActivityReport?> pin(ActivityReport t, {required bool on}) {
    _saved(t);
    return run(
      area: EditArea.reports,
      rpc: 'report_pin',
      params: {'p_report': t.id, 'p_on': on},
      target: '${t.id}',
      key: 'reports:pin:${t.id}',
      label: '${on ? 'Pin' : 'Unpin'} “${_name(t)}”',
      online: () => ref.read(dailyReportsProvider).pin(t.id!, on: on),
    );
  }

  /// Snoozes [t] until [until] (null: back now). Null: waiting.
  Future<ActivityReport?> snooze(ActivityReport t, DateTime? until) {
    _saved(t);
    return run(
      area: EditArea.reports,
      rpc: 'report_snooze',
      params: {
        'p_report': t.id,
        'p_until': until == null ? null : dateKey(until),
      },
      target: '${t.id}',
      key: 'reports:snooze:${t.id}',
      label: until == null
          ? 'Back on the board: “${_name(t)}”'
          : 'Snooze “${_name(t)}”',
      online: () => ref.read(dailyReportsProvider).snooze(t.id!, until),
    );
  }

  /// Saves [t]'s steps as [items]. Null: waiting.
  Future<ActivityReport?> checklist(ActivityReport t, List<CheckItem> items) {
    _saved(t);
    return run(
      area: EditArea.reports,
      rpc: 'report_checklist',
      params: {
        'p_report': t.id,
        'p_items': [for (final i in items) i.toJson()],
      },
      target: '${t.id}',
      key: 'reports:checklist:${t.id}',
      label: 'Steps of “${_name(t)}”',
      online: () => ref.read(dailyReportsProvider).setChecklist(t.id!, items),
    );
  }

  /// Sends a message in [t]'s conversation ([reply]: the one it answers);
  /// the conversation comes back (null: waiting on this device). It has a
  /// key of its own, so one that did arrive before the connection went
  /// isn't there twice.
  Future<TaskChat?> message(
    ActivityReport t,
    String body, {
    int? reply,
    String? key,
  }) {
    _saved(t);
    key ??= _newId();
    return run(
      area: EditArea.reports,
      rpc: 'task_chat_send',
      params: DailyReportsService.messageParams(
        t.id!,
        body,
        reply: reply,
        key: key,
      ),
      target: '${t.id}',
      label: 'Message on “${_name(t)}”',
      keep: true,
      online: () => ref
          .read(dailyReportsProvider)
          .sendMessage(t.id!, body, reply: reply, key: key),
    );
  }

  /// The same for a message in chat [id] of the Inbox, called [name].
  Future<TaskChat?> chatMessage(
    int id,
    String name,
    String body, {
    int? reply,
    String? key,
  }) {
    key ??= _newId();
    return run(
      area: EditArea.inbox,
      rpc: 'inbox_send',
      params: InboxService.messageParams(id, body, reply: reply, key: key),
      target: '$id',
      label: 'Message to $name',
      keep: true,
      online: () =>
          ref.read(inboxServiceProvider).send(id, body, reply: reply, key: key),
    );
  }

  // --------------------------------------------------------- Students ---

  /// Changes a student in Airtable (see [StudentsService.update]); their
  /// notes come back, or null when it waits to be sent. [what] says what
  /// it is ("Note", "Status: Enrolled").
  Future<String?> student(
    String id, {
    required String name,
    required String what,
    String? note,
    String? status,
    String? contact,
    Map<String, DateTime?>? steps,
    bool remember = true,
  }) async {
    String? notes;
    var online = false;
    // Noted in Recent changes only once saved online (one at a time: a
    // change to many at once isn't, so it can't crowd out the rest).
    final noteChange = remember && note == null
        ? studentChangeNote(ref, id, name: name, status: status, steps: steps)
        : null;
    await run(
      area: EditArea.students,
      rpc: 'students_update',
      params: StudentsService.updateParams(
        id,
        note: note,
        status: status,
        contact: contact,
        steps: steps,
      ),
      target: id,
      // A note is its own; a newer status (or contact, or step day)
      // replaces one still waiting.
      key: note != null
          ? null
          : 'students:$id:${status != null
                ? 'status'
                : contact != null
                ? 'contact'
                : 'steps:${steps?.keys.join(',')}'}',
      label: '$what · $name',
      online: () async {
        notes = await ref
            .read(studentsProvider)
            .update(
              id,
              note: note,
              status: status,
              contact: contact,
              steps: steps,
            );
        online = true;
        noteChange?.call();
      },
    );
    if (!online) throw const EditWaiting();
    return notes;
  }
}

/// Thrown by [EditQueueNotifier.student] when the change waits on this
/// device to be sent.
class EditWaiting implements Exception {
  const EditWaiting();
}

/// [task] as it shows with the edits waiting for it applied: its steps,
/// its snooze and whether [me] pinned it.
ActivityReport withQueuedEdits(
  ActivityReport task,
  List<QueuedEdit> edits,
  int? me,
) {
  var t = task;
  for (final q in edits) {
    if (q.error != null) continue;
    final p = q.params;
    switch (q.rpc) {
      case 'report_checklist':
        t = t.copyWith(
          checklist: [
            for (final i in (p['p_items'] as List? ?? const []))
              CheckItem.fromJson((i as Map).cast<String, Object?>()),
          ],
        );
      case 'report_snooze':
        final until = p['p_until'] as String?;
        t = t.copyWith(
          snoozedUntil: until == null ? null : DateTime.parse(until),
        );
      case 'report_pin' when me != null:
        final on = p['p_on'] == true;
        t = t.copyWith(
          pinnedBy: [
            for (final u in t.pinnedBy)
              if (u != me) u,
            if (on) me,
          ],
        );
    }
  }
  return t;
}
