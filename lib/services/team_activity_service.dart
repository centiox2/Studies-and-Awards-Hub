import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/fast_dates.dart' show midnightOf;
import '../repositories/revenue_repository.dart' show formatMoney;
import '../state/app_state.dart';
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart' show CloudException;

/// What kind of change a [TeamEvent] is.
enum TeamEventKind {
  taskGiven('task_given', TeamEventGroup.tasks),
  taskAdded('task_added', TeamEventGroup.tasks),
  taskDone('task_done', TeamEventGroup.tasks),
  taskBlocked('task_blocked', TeamEventGroup.tasks),
  taskSubmitted('task_submitted', TeamEventGroup.tasks),
  taskApproved('task_approved', TeamEventGroup.tasks),
  taskReturned('task_returned', TeamEventGroup.tasks),
  taskComment('task_comment', TeamEventGroup.tasks),
  clients('clients', TeamEventGroup.clients),
  payment('payment', TeamEventGroup.money),
  appStatus('app_status', TeamEventGroup.applications),
  appOffer('app_offer', TeamEventGroup.applications),
  appCoe('app_coe', TeamEventGroup.applications),
  appAdded('app_added', TeamEventGroup.applications),
  studentNote('student_note', TeamEventGroup.students),
  studentContact('student_contact', TeamEventGroup.students),
  studentUpdate('student_update', TeamEventGroup.students);

  const TeamEventKind(this.code, this.group);
  final String code;
  final TeamEventGroup group;

  static TeamEventKind? of(String? code) {
    for (final k in values) {
      if (k.code == code) return k;
    }
    return null;
  }
}

/// The filters on the activity feed.
enum TeamEventGroup {
  tasks('Tasks'),
  clients('Clients'),
  applications('Applications'),
  students('Students'),
  money('Payments');

  const TeamEventGroup(this.label);
  final String label;
}

/// One thing that changed across the team: who did what, and when.
class TeamEvent {
  const TeamEvent({
    required this.at,
    required this.who,
    required this.kind,
    this.title,
    this.detail,
    this.taskId,
    this.studentId,
    this.amountCents,
  });

  final DateTime at;
  final String who;
  final TeamEventKind kind;

  /// The task, the student, the application's student or what a payment
  /// was for.
  final String? title;

  /// A comment, a new status, who a task was given to, or how many
  /// people's client numbers were entered.
  final String? detail;
  final int? taskId;
  final String? studentId;
  final int? amountCents;

  static TeamEvent? fromJson(Map<String, dynamic> j) {
    final kind = TeamEventKind.of(j['kind'] as String?);
    final at = DateTime.tryParse(j['at'] as String? ?? '');
    if (kind == null || at == null) return null;
    String? text(String k) {
      final v = (j[k] as String?)?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    return TeamEvent(
      at: at.toLocal(),
      who: text('who') ?? 'Someone',
      kind: kind,
      title: text('title'),
      detail: text('detail'),
      taskId: (j['task_id'] as num?)?.toInt(),
      studentId: text('student_id'),
      amountCents: (j['amount_cents'] as num?)?.toInt(),
    );
  }

  String _quoted(String? s) => s == null ? '' : ' “$s”';

  /// "Mary finished “Call the embassy”", in plain words.
  String sentence({String currency = 'KSh'}) => switch (kind) {
    TeamEventKind.taskGiven =>
      '$who gave ${detail ?? 'someone'} a task${_quoted(title)}',
    TeamEventKind.taskAdded => '$who added a task${_quoted(title)}',
    TeamEventKind.taskDone => '$who finished${_quoted(title)}',
    TeamEventKind.taskBlocked => '$who is blocked on${_quoted(title)}',
    TeamEventKind.taskSubmitted => '$who sent${_quoted(title)} for review',
    TeamEventKind.taskApproved => '$who approved${_quoted(title)}',
    TeamEventKind.taskReturned => '$who returned${_quoted(title)}',
    TeamEventKind.taskComment => '$who commented on${_quoted(title)}',
    TeamEventKind.clients => switch (int.tryParse(detail ?? '')) {
      1 => '$who entered client numbers for 1 person',
      final n? when n > 1 => '$who entered client numbers for $n people',
      _ => '$who entered client numbers',
    },
    TeamEventKind.payment =>
      '$who recorded a payment'
          '${amountCents == null ? '' : ' of ${formatMoney(amountCents!, currency)}'}'
          '${title == null ? '' : ' for $title'}',
    TeamEventKind.appStatus =>
      detail == null
          ? '${title ?? 'An application'}’s status changed'
          : '${title ?? 'An application'} is now “$detail”',
    TeamEventKind.appOffer => '${title ?? 'An application'} got an offer',
    TeamEventKind.appCoe => '${title ?? 'An application'} got a COE',
    TeamEventKind.appAdded => '${title ?? 'An application'} was added',
    TeamEventKind.studentNote =>
      '$who added a note for ${title ?? 'a student'}',
    TeamEventKind.studentContact =>
      '$who changed ${title ?? 'a student'}’s contact person',
    TeamEventKind.studentUpdate => '$who updated ${title ?? 'a student'}',
  };

  /// A comment or a return reason, shown under the line.
  String? get quote =>
      kind == TeamEventKind.taskComment || kind == TeamEventKind.taskReturned
      ? detail
      : null;
}

/// One day's changes across the team.
class TeamDay {
  const TeamDay(this.day, this.events);
  final DateTime day;
  final List<TeamEvent> events;

  static TeamDay fromJson(Map<String, dynamic> j, DateTime asked) =>
      TeamDay(DateTime.tryParse(j['day'] as String? ?? '') ?? asked, [
        for (final e in (j['events'] as List? ?? const []).whereType<Map>())
          ?TeamEvent.fromJson(Map<String, dynamic>.from(e)),
      ]);
}

final teamActivityServiceProvider = Provider(
  (ref) => TeamActivityService(
    ref.read(cloudSyncProvider.notifier).callAsUserWhenReady,
  ),
);

class TeamActivityService {
  TeamActivityService(this.call);
  final Future<Object?> Function(String, [Map<String, Object?>?]) call;

  Future<TeamDay> day(DateTime day) async {
    final d = midnightOf(day);
    final ymd =
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    final raw = await call('team_activity', {'p_day': ymd});
    return TeamDay.fromJson(Map<String, dynamic>.from(raw as Map), d);
  }
}

/// How many days back the feed goes (the server allows a week).
const teamActivityDaysBack = 7;

/// A day's activity (0 = today, 1 = yesterday…). Today's is read again
/// every two minutes while the app is in front.
final teamActivityProvider = FutureProvider.autoDispose.family<TeamDay, int>(
  (ref, back) async {
    ref.watch(currentUserProvider.select((u) => u?.id));
    if (!ref.watch(accountsEnabledProvider)) {
      throw StateError('Sign in to see the team’s activity.');
    }
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day - back);
    final result = await ref.watch(teamActivityServiceProvider).day(day);
    if (back == 0 && ref.mounted) {
      final timer = Timer(const Duration(minutes: 2), () {
        if (!ref.mounted) return;
        if (ref.read(appVisibleProvider)) {
          ref.invalidateSelf();
          return;
        }
        ref.listen(appVisibleProvider, (_, visible) {
          if (visible) ref.invalidateSelf();
        });
      });
      ref.onDispose(timer.cancel);
    }
    return result;
  },
  // A server answer (signed out, not allowed) isn't tried again; a lost
  // connection is, twice.
  retry: (count, error) =>
      error is CloudException || error is StateError || count >= 2
      ? null
      : Duration(seconds: 5 << count),
);
