import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'error_reporter.dart';
import 'student_documents.dart' show StudentDocumentsService;
import 'students_service.dart' show describeStudentsError;
import '../models/dates.dart';

/// The day someone means to call a client again. Each person has one of
/// their own for a client; whoever may see the client sees them all.
class FollowUp {
  const FollowUp({
    required this.rec,
    required this.userId,
    required this.day,
    this.userName = '',
    this.note = '',
  });

  /// The client's Student tracker record.
  final String rec;
  final int userId;
  final String userName;
  final DateTime day;
  final String note;

  static FollowUp? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = DateTime.tryParse('${j['day'] ?? ''}');
    final user = j['user_id'];
    if (day == null || user is! num) return null;
    return FollowUp(
      rec: '${j['rec'] ?? ''}',
      userId: user.toInt(),
      userName: '${j['user_name'] ?? ''}',
      day: day,
      note: '${j['note'] ?? ''}',
    );
  }

  static List<FollowUp> listOf(Object? j) => [
    for (final f in j is List ? j : const []) ?fromJson(f),
  ];
}

/// The longest note a follow-up keeps.
const followUpNoteMost = 200;

class FollowUpsService {
  FollowUpsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Everyone's for one client, soonest first.
  Future<List<FollowUp>> forClient(String rec) async =>
      FollowUp.listOf(await _call('client_follow_ups', {'p_rec': rec}));

  /// Sets one's own day for a client ([day] null: called, or not needed);
  /// the client's list back.
  Future<List<FollowUp>> set(
    String rec,
    DateTime? day, {
    String note = '',
  }) async => FollowUp.listOf(
    await _call('client_follow_up_set', {
      'p_rec': rec,
      'p_day': day == null ? null : dateKey(day),
      'p_note': note.trim(),
    }),
  );

  /// One's own, for every client.
  Future<List<FollowUp>> mine() async =>
      FollowUp.listOf(await _call('my_follow_ups'));
}

final followUpsProvider = Provider<FollowUpsService>(
  (ref) => FollowUpsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// One's own follow-ups, for Home. Null until read (or when the online
/// database doesn't have them yet).
final myFollowUpsProvider = NotifierProvider<MyFollowUps, List<FollowUp>?>(
  MyFollowUps.new,
);

class MyFollowUps extends Notifier<List<FollowUp>?> {
  /// Goes up with each change here, so a read begun before it isn't kept.
  int _turn = 0;

  @override
  List<FollowUp>? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    _turn++;
    return null;
  }

  /// Reads them again; keeps what it had when that fails.
  Future<void> refresh() async {
    final turn = ++_turn;
    try {
      final all = await ref.read(followUpsProvider).mine();
      if (ref.mounted && turn == _turn) state = all;
    } catch (e) {
      ErrorReporter.shown('follow_ups', e);
    }
  }

  /// Saves one's own day for [rec] and gives the client's list back.
  Future<List<FollowUp>> set(
    String rec,
    DateTime? day, {
    String note = '',
  }) async {
    final me = ref.read(currentUserProvider)?.id;
    final all = await ref.read(followUpsProvider).set(rec, day, note: note);
    if (ref.mounted && ref.read(currentUserProvider)?.id == me) {
      _turn++;
      state = [
        for (final f in state ?? const <FollowUp>[])
          if (f.rec != rec) f,
        for (final f in all)
          if (f.userId == me)
            FollowUp(rec: rec, userId: f.userId, day: f.day, note: f.note),
      ];
    }
    return all;
  }
}

String describeFollowUpError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'bad_date' => 'Choose a day from today on, within two years.',
    'note_too_long' => 'Keep the note under $followUpNoteMost characters.',
    'no_access' =>
      'Only their contact person and those who see every client can set '
          'this.',
    'needs_update' || 'PGRST202' =>
      'Follow-up dates need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}
