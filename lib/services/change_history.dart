import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';

/// The part of the app a change was made in (for the icon and the filter
/// in Recent changes).
enum ChangeArea {
  money('Money'),
  clients('Clients'),
  todos('To-dos');

  const ChangeArea(this.label);
  final String label;

  static ChangeArea? fromName(String? name) {
    for (final a in values) {
      if (a.name == name) return a;
    }
    return null;
  }
}

/// How taking a change back went.
enum UndoOutcome {
  /// Put back as it was before.
  done,

  /// Someone (or another device) changed it after this change: putting the
  /// old version back would throw their work away, so it's left alone.
  changedSince,

  /// It isn't there any more (deleted since), or is back already.
  gone,

  /// The person may no longer make this kind of change.
  notAllowed,

  /// The server or the database refused, or the connection is down.
  failed,
}

/// Takes one kind of change back. [data] is what the change noted (plain
/// JSON, so it survives a restart). Throws to report [UndoOutcome.failed].
typedef UndoHandler = Future<UndoOutcome> Function(
  Ref ref,
  Map<String, Object?> data,
);

/// One change made on this device by the person signed in.
class RecentChange {
  const RecentChange({
    required this.id,
    required this.area,
    required this.kind,
    required this.title,
    required this.at,
    this.detail = '',
    this.data = const {},
    this.undone = false,
  });

  final int id;
  final ChangeArea area;

  /// Which [UndoHandler] takes it back ("money.edit"…).
  final String kind;

  /// "Edited a payment", "Deleted Jane Doe's application"…
  final String title;

  /// A short line under it ("KES 5,000 → KES 4,500").
  final String detail;
  final DateTime at;
  final Map<String, Object?> data;
  final bool undone;

  RecentChange copyWith({bool? undone}) => RecentChange(
    id: id,
    area: area,
    kind: kind,
    title: title,
    at: at,
    detail: detail,
    data: data,
    undone: undone ?? this.undone,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'area': area.name,
    'kind': kind,
    'title': title,
    'detail': detail,
    'at': at.toIso8601String(),
    'data': data,
    if (undone) 'undone': true,
  };

  static RecentChange? fromJson(Object? json) {
    if (json is! Map) return null;
    final area = ChangeArea.fromName(json['area'] as String?);
    final at = DateTime.tryParse(json['at'] as String? ?? '');
    final id = json['id'];
    final kind = json['kind'];
    final title = json['title'];
    if (area == null || at == null || id is! int) return null;
    if (kind is! String || title is! String) return null;
    final data = json['data'];
    return RecentChange(
      id: id,
      area: area,
      kind: kind,
      title: title,
      at: at,
      detail: json['detail'] as String? ?? '',
      data: data is Map ? Map<String, Object?>.from(data) : const {},
      undone: json['undone'] == true,
    );
  }
}

/// The last [ChangeHistory.keep] changes the person signed in made on this
/// device, newest first, each with a way to take it back. Kept in the local
/// sync_state table (never uploaded), one list per account, so it survives
/// a restart and the next person on a shared PC doesn't see it.
final changeHistoryProvider =
    NotifierProvider<ChangeHistory, List<RecentChange>>(ChangeHistory.new);

class ChangeHistory extends Notifier<List<RecentChange>> {
  static const keep = 50;

  /// Changes older than this can't be taken back (and are dropped).
  static const maxAge = Duration(days: 14);

  /// Ctrl+Z only takes back a change this new: an older one is undone
  /// from the list, where the person sees what it was first.
  static const shortcutAge = Duration(minutes: 10);

  static final _handlers = <String, UndoHandler>{};

  /// Teaches the history how to take back changes of [kind]. Each area
  /// registers its own (once, at start-up; again replaces).
  static void register(String kind, UndoHandler handler) =>
      _handlers[kind] = handler;

  /// For tests.
  static void clearHandlers() => _handlers.clear();

  int? _owner;

  String get _key => 'recent_changes:${_owner ?? 0}';

  @override
  List<RecentChange> build() {
    // A different person signed in: their own list.
    _owner = ref.watch(currentUserProvider.select((u) => u?.id));
    return _read();
  }

  List<RecentChange> _read() {
    try {
      final rows = ref.read(databaseProvider).raw.select(
        'SELECT v FROM sync_state WHERE k = ?;',
        [_key],
      );
      if (rows.isEmpty) return const [];
      final list = jsonDecode(rows.first['v'] as String? ?? '[]');
      if (list is! List) return const [];
      final oldest = DateTime.now().subtract(maxAge);
      return [
        for (final j in list)
          if (RecentChange.fromJson(j) case final c? when c.at.isAfter(oldest))
            c,
      ];
    } catch (_) {
      // Unreadable (or no database in a test): start afresh.
      return const [];
    }
  }

  void _write() {
    try {
      ref.read(databaseProvider).raw.execute(
        'INSERT INTO sync_state (k, v) VALUES (?, ?) '
        'ON CONFLICT(k) DO UPDATE SET v = excluded.v;',
        [
          _key,
          jsonEncode([for (final c in state) c.toJson()]),
        ],
      );
    } catch (_) {
      // Kept for this session only.
    }
  }

  /// Notes a change just made. Nothing is noted for nobody signed in on an
  /// app with accounts (there's no one to undo it for).
  void record({
    required ChangeArea area,
    required String kind,
    required String title,
    String detail = '',
    Map<String, Object?> data = const {},
  }) {
    final now = DateTime.now();
    final last = state.isEmpty ? 0 : state.first.id;
    final next = now.microsecondsSinceEpoch > last
        ? now.microsecondsSinceEpoch
        : last + 1;
    state = [
      RecentChange(
        id: next,
        area: area,
        kind: kind,
        title: title,
        detail: detail,
        at: now,
        data: data,
      ),
      ...state,
    ].take(keep).toList();
    _write();
  }

  /// The newest change that can still be taken back.
  /// The newest change still to undo, when it was made in the last
  /// [shortcutAge] (for Ctrl+Z). Null otherwise: Ctrl+Z never reaches back
  /// past it to something older.
  RecentChange? get latest {
    for (final c in state) {
      if (c.undone || !_handlers.containsKey(c.kind)) continue;
      return canUndo(c) && DateTime.now().difference(c.at) < shortcutAge
          ? c
          : null;
    }
    return null;
  }

  bool canUndo(RecentChange c) =>
      !c.undone &&
      _handlers.containsKey(c.kind) &&
      DateTime.now().difference(c.at) < maxAge;

  /// Takes [change] back. Marked undone when it was (or is already as it
  /// was before); left as it is otherwise, so it can be tried again.
  Future<UndoOutcome> undo(RecentChange change) async {
    final handler = _handlers[change.kind];
    if (handler == null || !canUndo(change)) return UndoOutcome.failed;
    UndoOutcome outcome;
    try {
      outcome = await handler(ref, change.data);
    } catch (_) {
      outcome = UndoOutcome.failed;
    }
    if (outcome == UndoOutcome.done || outcome == UndoOutcome.gone) {
      state = [
        for (final c in state)
          if (c.id == change.id) c.copyWith(undone: true) else c,
      ];
      _write();
    }
    return outcome;
  }

  /// Forgets everything listed (the person's own list only).
  void clear() {
    state = const [];
    _write();
  }
}

/// What to tell the person after an undo.
String undoMessage(RecentChange change, UndoOutcome outcome) =>
    switch (outcome) {
      UndoOutcome.done => 'Undone: ${_lower(change.title)}',
      UndoOutcome.changedSince =>
        'Not undone: it was changed again after this, so putting the old '
            'version back would lose that change.',
      UndoOutcome.gone =>
        'Nothing to undo: it was already changed back or '
            'deleted.',
      UndoOutcome.notAllowed =>
        'Not undone: you can’t make this kind of change any more.',
      UndoOutcome.failed =>
        'Couldn’t undo that just now. Check your connection and try again.',
    };

String _lower(String s) => s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);
