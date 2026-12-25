import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/daily_report.dart' show MentionPerson;
import '../state/app_state.dart'
    show accountsEnabledProvider, currentUserProvider;
import 'cloud/cloud_api.dart' show CloudException;
import 'grid_tables.dart';

/// What people do together in a table: comments on a record, following one,
/// and which records others changed since you last looked
/// (supabase/migrations/20270115090000_grid_social.sql). None of it is
/// written to Airtable.

/// The longest a comment can be.
const gridCommentMax = 2000;

/// A comment on a record.
class GridComment {
  const GridComment({
    required this.id,
    required this.who,
    required this.body,
    required this.at,
    this.edited = false,
    this.mine = false,
    this.mayDelete = false,
  });

  final int id;
  final String who;
  final String body;
  final DateTime at;
  final bool edited;
  final bool mine;

  /// One's own, or anyone's for whoever manages the table.
  final bool mayDelete;

  factory GridComment.fromJson(Map<String, Object?> j) => GridComment(
    id: (j['id'] as num).toInt(),
    who: '${j['who'] ?? ''}',
    body: '${j['body'] ?? ''}',
    at: DateTime.parse('${j['at']}').toLocal(),
    edited: j['edited'] == true,
    mine: j['mine'] == true,
    mayDelete: j['may_delete'] == true,
  );
}

/// The comments on a record, oldest first, who can be mentioned in one, and
/// whether you follow the record.
class GridTalk {
  const GridTalk({
    required this.comments,
    required this.people,
    required this.following,
  });

  final List<GridComment> comments;
  final List<MentionPerson> people;
  final bool following;

  factory GridTalk.fromJson(Object? raw) {
    final j = (raw! as Map).cast<String, Object?>();
    List<Map<String, Object?>> list(String k) => [
      for (final x in (j[k] as List? ?? const []))
        (x as Map).cast<String, Object?>(),
    ];
    return GridTalk(
      comments: [for (final c in list('comments')) GridComment.fromJson(c)],
      people: [for (final p in list('people')) MentionPerson.fromJson(p)],
      following: j['following'] == true,
    );
  }
}

/// What is marked in a table: the records others changed since you looked
/// at them, how many comments each has, and the ones you follow.
@immutable
class GridMarks {
  const GridMarks({
    this.changed = const {},
    this.comments = const {},
    this.follows = const {},
    this.upto = 0,
  });

  final Set<String> changed;
  final Map<String, int> comments;
  final Set<String> follows;

  /// How far these know the table's history.
  final int upto;

  GridMarks copyWith({
    Set<String>? changed,
    Map<String, int>? comments,
    Set<String>? follows,
  }) => GridMarks(
    changed: changed ?? this.changed,
    comments: comments ?? this.comments,
    follows: follows ?? this.follows,
    upto: upto,
  );

  factory GridMarks.fromJson(Object? raw) {
    final j = (raw! as Map).cast<String, Object?>();
    return GridMarks(
      changed: {for (final r in (j['changed'] as List? ?? const [])) '$r'},
      comments: {
        for (final e in (j['comments'] as Map? ?? const {}).entries)
          '${e.key}': (e.value as num).toInt(),
      },
      follows: {for (final r in (j['follows'] as List? ?? const [])) '$r'},
      upto: (j['upto'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The marks of a table. Read again when a read of the table brings
/// something new, never on a timer of their own: a comment moves the
/// table's version on too.
final gridMarksProvider =
    NotifierProvider.family<GridMarksNotifier, GridMarks, int>(
      GridMarksNotifier.new,
    );

class GridMarksNotifier extends Notifier<GridMarks> {
  GridMarksNotifier(this.table);
  final int table;

  /// One call at a time, in the order they were asked for: a read never
  /// brings back a dot that was cleared before it.
  Future<void> _line = Future.value();
  bool _waiting = false;

  /// Dots cleared here that the server isn't told of yet (null: all of
  /// them), and whether a read since then may have brought something newer.
  final _clearing = <(String?, int)>[];
  bool _again = false;

  /// How many show the table itself (not only a record of it).
  int _open = 0;

  @override
  GridMarks build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    ref.listen(
      gridDataProvider(table).select((v) => gridDataShown(v)?.version),
      (_, version) {
        if (version != null) unawaited(load());
      },
      fireImmediately: true,
    );
    return const GridMarks();
  }

  Future<Object?> _call(
    String name, [
    Map<String, Object?> params = const {},
  ]) => ref.read(gridServiceProvider).call(name, {'p_table': table, ...params});

  Future<T> _next<T>(Future<T> Function() run) {
    final turn = _line.then((_) => run());
    _line = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  /// Reads them. Nothing changes when it can't (offline, or a server that
  /// doesn't have them yet).
  Future<void> load() {
    if (_waiting) return _line;
    _waiting = true;
    return _next(() async {
      _waiting = false;
      if (!ref.mounted) return;
      final me = ref.read(currentUserProvider)?.id;
      if (me == null) return;
      final open = _open > 0;
      try {
        final marks = GridMarks.fromJson(
          await _call('grid_marks', {'p_open': open}),
        );
        if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
        state = _cleared(marks);
        if (open) ref.read(gridNewsProvider.notifier).opened(table);
      } catch (_) {
        // As they were.
      }
    });
  }

  GridMarks _cleared(GridMarks marks) {
    final left = {
      for (final rec in marks.changed)
        if (!_clearing.any((c) => c.$1 == null || c.$1 == rec)) rec,
    };
    if (left.length == marks.changed.length) return marks;
    if (_clearing.any((c) => c.$2 < marks.upto)) _again = true;
    return marks.copyWith(changed: left);
  }

  /// The table came on the screen ([on]), or left it.
  void shown(bool on) {
    _open += on ? 1 : -1;
    if (on) unawaited(load());
  }

  /// The person looks at [rec]: its dot goes.
  void seen(String rec) {
    if (!state.changed.contains(rec)) return;
    final upto = state.upto;
    state = state.copyWith(changed: {...state.changed}..remove(rec));
    unawaited(_seen(rec, upto));
  }

  Future<void> _seen(String? rec, int upto) {
    final mark = (rec, upto);
    _clearing.add(mark);
    return _next(() async {
      try {
        if (ref.mounted) {
          await _call('grid_seen_set', {'p_rec': ?rec, 'p_upto': upto});
        }
      } catch (_) {
        // It shows again after the next read.
      } finally {
        _clearing.remove(mark);
      }
      if (_again && _clearing.isEmpty && ref.mounted) {
        _again = false;
        unawaited(load());
      }
    });
  }

  /// "Mark all as seen".
  Future<void> seenAll() {
    final upto = state.upto;
    state = state.copyWith(changed: const {});
    return _seen(null, upto);
  }

  /// Follows [rec], or stops. Shown at once; throws when it didn't work,
  /// and then it's as it was.
  Future<void> follow(String rec, bool on) async {
    _follows(rec, on);
    try {
      await _next(() => _call('grid_follow_set', {'p_rec': rec, 'p_on': on}));
      // A read that was on its way may have put it back.
      if (ref.mounted) _follows(rec, on);
    } catch (_) {
      if (ref.mounted) _follows(rec, !on);
      rethrow;
    }
  }

  void _follows(String rec, bool on) {
    if (state.follows.contains(rec) == on) return;
    final next = {...state.follows};
    on ? next.add(rec) : next.remove(rec);
    state = state.copyWith(follows: next);
  }

  // ---- Comments ----------------------------------------------------------------

  Future<GridTalk> _talk(
    String rec,
    String name,
    Map<String, Object?> params,
  ) async {
    final talk = GridTalk.fromJson(
      await ref.read(gridServiceProvider).call(name, params),
    );
    if (ref.mounted) {
      final n = talk.comments.length;
      if ((state.comments[rec] ?? 0) != n) {
        final counts = {...state.comments};
        n == 0 ? counts.remove(rec) : counts[rec] = n;
        state = state.copyWith(comments: counts);
      }
      _follows(rec, talk.following);
    }
    return talk;
  }

  Future<GridTalk> comments(String rec) =>
      _talk(rec, 'grid_comments', {'p_table': table, 'p_rec': rec});

  /// [key]: this comment's own, so one sent again after a lost answer is
  /// there once.
  Future<GridTalk> comment(String rec, String body, {required String key}) =>
      _talk(rec, 'grid_comment_add', {
        'p_table': table,
        'p_rec': rec,
        'p_body': body,
        'p_key': key,
      });

  Future<GridTalk> editComment(String rec, int id, String body) =>
      _talk(rec, 'grid_comment_edit', {'p_id': id, 'p_body': body});

  Future<GridTalk> deleteComment(String rec, int id) =>
      _talk(rec, 'grid_comment_delete', {'p_id': id});
}

/// Watched by the page that shows a table, for as long as it does.
final gridOnScreenProvider = Provider.autoDispose.family<void, int>((
  ref,
  table,
) {
  final marks = ref.watch(gridMarksProvider(table).notifier);
  marks.shown(true);
  ref.onDispose(() => marks.shown(false));
});

/// The tables others changed since you last had them open: a dot on their
/// tab. Read when the Tables page is opened.
final gridNewsProvider = NotifierProvider<GridNewsNotifier, Set<int>>(
  GridNewsNotifier.new,
);

class GridNewsNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return const {};
  }

  Future<void> refresh() async {
    final me = ref.read(currentUserProvider)?.id;
    if (me == null || !ref.read(accountsEnabledProvider)) return;
    try {
      final list = await ref.read(gridServiceProvider).call('grid_news', {});
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      final next = {for (final t in list! as List) (t as num).toInt()};
      if (!setEquals(next, state)) state = next;
    } catch (_) {
      // Offline, or a server without it yet.
    }
  }

  void opened(int table) {
    if (state.contains(table)) state = {...state}..remove(table);
  }
}

/// What went wrong with a comment or with following, in words.
String describeGridSocialError(Object e) =>
    switch (e is CloudException ? e.code : '') {
      'comment_empty' => 'Write something first.',
      'comment_too_long' =>
        'That is too long for one comment. Up to $gridCommentMax letters fit.',
      'unknown_comment' => 'That comment was deleted.',
      'not_allowed' =>
        'You can only change your own comments. Whoever manages the table can '
            'delete others’.',
      'unknown_record' => 'That record was deleted.',
      _ => describeGridError(e),
    };
