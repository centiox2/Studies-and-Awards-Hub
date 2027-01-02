import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, max;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/app_state.dart';
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'cloud/connection_error.dart';
import 'app_diagnostic_log.dart';
import 'chat_book.dart';
import 'edit_queue.dart';
import 'error_reporter.dart';
import 'inbox_service.dart' show inboxChangedProvider, inboxServiceProvider;
import 'phone_alerts.dart';
import 'stored_file.dart';
import 'uploads.dart';
import '../models/dates.dart';

/// What Daily reports opens with (see [DailyReportsService.start]).
class ReportsStart {
  const ReportsStart({
    required this.meta,
    required this.badge,
    required this.tasks,
    required this.submissions,
  });

  final ReportsMeta meta;
  final ReportBadge badge;

  /// Your to-do list: everything not done, and anything returned to you.
  final List<ActivityReport> tasks;

  /// What you submitted in the last 60 days (waiting or approved).
  final List<ActivityReport> submissions;

  factory ReportsStart.fromJson(Map<String, Object?> json) {
    List<ActivityReport> reports(Object? rows) => [
      for (final r in (rows as List? ?? const []))
        ActivityReport.fromJson((r as Map).cast<String, Object?>()),
    ];
    return ReportsStart(
      meta: ReportsMeta.fromJson((json['meta'] as Map).cast<String, Object?>()),
      badge: json['badge'] == null
          ? const ReportBadge()
          : ReportBadge.fromJson(
              (json['badge'] as Map).cast<String, Object?>(),
            ),
      tasks: reports(json['tasks']),
      submissions: reports(json['submissions']),
    );
  }

  Map<String, Object?> toJson() => {
    'meta': meta.toJson(),
    'badge': badge.toJson(),
    'tasks': [for (final t in tasks) t.toJson()],
    'submissions': [for (final s in submissions) s.toJson()],
  };
}

/// Daily reports, read and written online as the signed-in person. The
/// online database decides what each person may see and change.
class DailyReportsService {
  DailyReportsService(this._call, {this.onChanged});

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Called after a task is added, changed, reviewed or deleted.
  final void Function()? onChanged;

  static Map<String, Object?> _map(Object? v) =>
      (v as Map).cast<String, Object?>();

  /// Calls [name] online as it is (for edits sent later from the queue).
  Future<Object?> call(String name, Map<String, Object?> params) =>
      _call(name, params);

  static List<ActivityReport> _reports(Object? rows) => [
    for (final r in (rows as List? ?? const []))
      ActivityReport.fromJson(_map(r)),
  ];

  Future<ReportsMeta> meta() async =>
      ReportsMeta.fromJson(_map(await _call('reports_meta')));

  /// Everything the page opens with, in one call.
  Future<ReportsStart> start() async =>
      ReportsStart.fromJson(_map(await _call('report_start')));

  Future<List<ActivityReport>> list(ReportFilter filter) async =>
      _reports(await _call('report_list', {'p_filter': filter.toJson()}));

  /// Every task matching [filter], fetched [page] at a time (for exports,
  /// which must not stop at the screen's limit). A task that moves between
  /// pages while they are read is kept once.
  Future<List<ActivityReport>> listAll(
    ReportFilter filter, {
    int page = 1000,
    int maxPages = 100,
  }) async {
    final seen = <int>{};
    final out = <ActivityReport>[];
    for (var i = 0; i < maxPages; i++) {
      final rows = _reports(
        await _call('report_list', {
          'p_filter': {...filter.toJson(), 'limit': page, 'offset': i * page},
        }),
      );
      for (final r in rows) {
        final id = r.id;
        if (id == null || seen.add(id)) out.add(r);
      }
      if (rows.length < page) break;
    }
    return out;
  }

  Future<ReportSummary> summary(
    DateTime from,
    DateTime to, {
    int? departmentId,
    int? userId,
  }) async => ReportSummary.fromJson(
    _map(
      await _call('report_summary', {
        'p_from': dateKey(from),
        'p_to': dateKey(to),
        'p_department': departmentId,
        'p_user': ?userId,
      }),
    ),
  );

  /// Adds or changes a task (no [ActivityReport.id]: a new one).
  Future<ActivityReport> save(ActivityReport report) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_save', {
          // (A saved task's steps are saved on their own.)
          'p_report': report.toSaveJson(steps: false),
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Marks it done and sends it for review, dated today. [note] goes on
  /// the timeline for the reviewer.
  Future<ActivityReport> submit(
    ActivityReport report, {
    String note = '',
  }) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_save', {
          'p_report': report.toSaveJson(submit: true, note: note, steps: false),
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Task #[id] as it is now; null when it's gone (or isn't this person's to
  /// see).
  Future<ActivityReport?> byId(int id) async =>
      (await list(ReportFilter(search: '#$id', limit: 1)))
          .where((t) => t.id == id)
          .firstOrNull;

  /// Sends what was saved on this device while offline, as it was.
  Future<ActivityReport> saveQueued(Map<String, Object?> payload) async =>
      ActivityReport.fromJson(
        _map(await _call('report_save', {'p_report': payload})),
      );

  /// Takes back a submission that hasn't been reviewed yet (Undo): it goes
  /// back on the person's list as Doing.
  Future<ActivityReport> withdraw(int id) async {
    final saved = ActivityReport.fromJson(
      _map(await _call('report_withdraw', {'p_report': id})),
    );
    onChanged?.call();
    return saved;
  }

  /// Approves submitted work, or returns it ([approve] false; [comment]
  /// needed) to the person to do again.
  Future<ActivityReport> review(
    int id, {
    required bool approve,
    String comment = '',
  }) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_review', {
          'p_report': id,
          'p_decision': approve ? 'approved' : 'returned',
          'p_comment': comment.trim(),
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  Future<void> delete(int id) async {
    await _call('report_delete', {'p_report': id});
    onChanged?.call();
  }

  /// Pins [id] to the top of this person's board, or unpins it.
  Future<ActivityReport> pin(int id, {required bool on}) async {
    final saved = ActivityReport.fromJson(
      _map(await _call('report_pin', {'p_report': id, 'p_on': on})),
    );
    onChanged?.call();
    return saved;
  }

  /// Saves task [id]'s checklist (ticks, new lines, order) on its own.
  Future<ActivityReport> setChecklist(int id, List<CheckItem> items) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_checklist', {
          'p_report': id,
          'p_items': [for (final i in items) i.toJson()],
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// The saved visa document lists, by country then type.
  Future<List<VisaList>> visaLists() async => [
    for (final l in (await _call('visa_lists', {}) as List? ?? const []))
      VisaList.fromJson((l as Map).cast<String, Object?>()),
  ];

  /// Saves [list] (by its id; a new one with the same country and type
  /// replaces that list).
  Future<VisaList> saveVisaList(VisaList list) async => VisaList.fromJson(
    _map(await _call('visa_list_save', {'p': list.toJson()})),
  );

  Future<void> deleteVisaList(int id) =>
      _call('visa_list_delete', {'p_id': id});

  /// Who helps on task [id]: the whole list ([users]). A helper sends the
  /// list without themselves to stop helping.
  Future<ActivityReport> setHelpers(int id, List<int> users) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_collaborators_set', {
          'p_report': id,
          'p_users': users,
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Snoozes task [id] off its owner's board until [until] (null: back
  /// now).
  Future<ActivityReport> snooze(int id, DateTime? until) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_snooze', {
          'p_report': id,
          'p_until': until == null ? null : dateKey(until),
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Links revenue transaction [revenueId] to task [id], or unlinks it
  /// ([on] false). Only for people who see all transactions.
  Future<ActivityReport> linkPayment(
    int id,
    int revenueId, {
    required bool on,
  }) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_payment_link', {
          'p_report': id,
          'p_revenue': revenueId,
          'p_on': on,
        }),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Task [id] starts once task [after] is finished (null: right away).
  Future<ActivityReport> startAfter(int id, int? after) async {
    final saved = ActivityReport.fromJson(
      _map(
        await _call('report_start_after', {'p_report': id, 'p_after': after}),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// Every transaction ↔ task link this person may see (the tasks they
  /// can open), for the Revenue page.
  Future<List<PaymentTaskLink>> paymentLinks() async => [
    for (final r in (await _call('revenue_task_links') as List? ?? const []))
      PaymentTaskLink.fromJson(_map(r)),
  ];

  /// This person's own order of their cards, top to bottom.
  Future<void> reorder(List<int> ids) async {
    await _call('report_reorder', {'p_ids': ids});
    onChanged?.call();
  }

  /// The week from [from] for each person this one may see.
  Future<List<WeekSummaryRow>> weekSummary(DateTime from) async {
    final rows = await _call('report_week_summary', {'p_from': dateKey(from)});
    return [
      for (final r in (rows as List?) ?? const [])
        WeekSummaryRow.fromJson((r as Map).cast<String, Object?>()),
    ];
  }

  /// The files attached to task [reportId].
  Future<List<ReportFile>> files(int reportId) async =>
      _files[reportId] = _keep(reportId, [
        for (final f
            in (await _call('report_files', {'p_report': reportId}) as List? ??
                const []))
          ReportFile.fromJson(_map(f)),
      ]);

  // What a task's panel shows beside its fields (its conversation and
  // files), kept from the last time they were fetched, so a panel opens
  // with them at once and checks for newer ones in the background.
  final _chats = ChatBook();
  final _files = <int, List<ReportFile>>{};
  final _recent = <int>[];
  final _prefetching = <int>{};

  /// The most tasks whose conversation and files are kept.
  static const keptFeeds = 60;

  T _keep<T>(int id, T value) {
    _recent
      ..remove(id)
      ..add(id);
    while (_recent.length > keptFeeds) {
      final old = _recent.removeAt(0);
      _chats.forget(old);
      _files.remove(old);
    }
    return value;
  }

  TaskChat? cachedChat(int id) => _chats[id];
  List<ReportFile>? cachedFiles(int id) => _files[id];

  /// Fetches a task's conversation and files ahead of it being opened
  /// (pointing at its card), unless they're kept already.
  void prefetch(int id) {
    if (_chats[id] != null || !_prefetching.add(id)) return;
    Future.wait<Object>([chat(id), files(id)])
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _prefetching.remove(id));
  }

  /// Forgets everything kept (signing out).
  void clearKept() {
    _chats.clear();
    _files.clear();
    _recent.clear();
  }

  /// Attaches [bytes] as [name] to task [reportId].
  Future<ReportFile> addFile(
    int reportId, {
    required String name,
    required Uint8List bytes,
    String mime = '',
  }) async {
    final saved = ReportFile.fromJson(
      _map(
        await Uploads.track(
          () => _call('report_file_add', {
            'p_report': reportId,
            'p_name': name,
            'p_mime': mime,
            'p_data': base64Encode(bytes),
          }),
        ),
      ),
    );
    onChanged?.call();
    return saved;
  }

  /// A file's contents.
  Future<Uint8List> fileBytes(int fileId) async => openSentFile(
    _map(await _call('report_file_get', {'p_file': fileId, 'p_links': true})),
  );

  Future<void> deleteFile(int fileId) async {
    await _call('report_file_delete', {'p_file': fileId});
    onChanged?.call();
  }

  /// Its owner opened a task given to them: no longer new.
  Future<void> open(int id) async {
    await _call('report_open', {'p_report': id});
    onChanged?.call();
  }

  // -------------------------------------------------------- Conversation ---

  Future<TaskChat> _chat(
    int reportId,
    String name,
    Map<String, Object?> params,
  ) async => _keep(
    reportId,
    await _chats.ask(
      reportId,
      () async => _map(await _call(name, params)),
      change: name != 'task_chat',
      again: () => chat(reportId),
    ),
  );

  /// A task's conversation. [seen]: the last message on the person's
  /// screen; [typing]: they're writing one (or have stopped).
  Future<TaskChat> chat(int reportId, {int? seen, bool? typing}) =>
      _chat(reportId, 'task_chat', {
        'p_report': reportId,
        'p_known': _chats[reportId]?.stamp,
        'p_seen': seen,
        'p_typing': typing,
      });

  /// Sends a message ([files]: ids from [addChatFile]; [reply]: the
  /// message it answers). Sent twice with the same [key], it's there once.
  Future<TaskChat> sendMessage(
    int reportId,
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) async {
    final all = await _chat(
      reportId,
      'task_chat_send',
      messageParams(
        reportId,
        body,
        reply: reply,
        files: files,
        key: key,
        card: card,
      ),
    );
    onChanged?.call();
    return all;
  }

  static Map<String, Object?> messageParams(
    int reportId,
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) => {
    'p_report': reportId,
    'p_body': body.trim(),
    'p_reply': reply,
    'p_files': files.isEmpty ? null : files,
    'p_key': key,
    // (Only when there is one: a database from before doesn't know it.)
    'p_card': ?card,
  };

  /// Puts a photo, file or voice message online, for the message that is
  /// sent next.
  Future<ReportFile> addChatFile(
    int reportId, {
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  }) async => ReportFile.fromJson(
    _map(
      await Uploads.track(
        () => _call('task_chat_file', {
          'p_report': reportId,
          'p_name': name,
          'p_mime': mime,
          'p_data': base64Encode(bytes),
          'p_voice_ms': voiceMs,
          'p_wave': wave.isEmpty ? null : wave,
        }),
      ),
    ),
  );

  Future<TaskChat> editMessage(int reportId, int id, String body) => _chat(
    reportId,
    'task_chat_edit',
    {'p_comment': id, 'p_body': body.trim()},
  );

  /// Its words and files go for everyone; that there was one stays.
  Future<TaskChat> deleteMessage(int reportId, int id) async {
    final all = await _chat(reportId, 'task_chat_delete', {'p_comment': id});
    onChanged?.call();
    return all;
  }

  /// Adds [emoji] to a message as the signed-in person, or takes it back
  /// if it's there.
  Future<TaskChat> reactMessage(int reportId, int id, String emoji) =>
      _chat(reportId, 'task_chat_react', {'p_comment': id, 'p_emoji': emoji});

  /// The picture of the page a message links to.
  Future<Uint8List?> linkPicture(int id) async {
    final data = await _call('task_chat_picture', {'p_comment': id});
    return data is String && data.isNotEmpty ? sentBytes(data) : null;
  }

  // ----------------------------------------------------------- Templates ---

  /// Every task template one may use (one's own, one's department's and
  /// the office's), by name.
  Future<TemplateList> templates() async =>
      TemplateList.fromJson(_map(await _call('task_templates')));

  /// Adds (no [id]) or changes a template. [body] left out keeps what it
  /// has (renaming, sharing). [departmentId]: an admin sharing with a
  /// department other than their own.
  Future<TaskTemplate> saveTemplate({
    int? id,
    required String name,
    TemplateScope scope = TemplateScope.mine,
    int? departmentId,
    TemplateBody? body,
  }) async => TaskTemplate.fromJson(
    _map(
      await _call('task_template_save', {
        'p_template': {
          'id': ?id,
          'name': name.trim(),
          'scope': scope.code,
          'department_id': ?departmentId,
          if (body != null) 'body': body.toJson(),
        },
      }),
    ),
  );

  Future<void> deleteTemplate(int id) =>
      _call('task_template_delete', {'p_id': id});

  /// Reminds [userIds] to send today's report: a notification each (on
  /// their phone and computer too), once a day. Online leaves out anyone
  /// the caller doesn't oversee, off today, already reported or already
  /// reminded; answers how many were reminded now.
  Future<int> remind(List<int> userIds) async {
    final n = await _call('report_remind', {'p_users': userIds});
    onChanged?.call();
    return (n as num?)?.toInt() ?? 0;
  }

  /// Asks whoever gave the task for more time, until [until]: a line in
  /// its conversation and a notification.
  Future<void> askForTime(
    int reportId,
    DateTime until, {
    String note = '',
  }) async {
    await _call('report_ask_time', {
      'p_report': reportId,
      'p_until': dateKey(until),
      'p_note': note.trim(),
    });
    onChanged?.call();
  }

  /// Too late to take a task back: asks its reviewers to send it back (a
  /// line in its conversation and a notification).
  Future<void> askTakeBack(int reportId, {String note = ''}) async {
    await _call('report_ask_take_back', {
      'p_report': reportId,
      'p_note': note.trim(),
    });
    onChanged?.call();
  }

  /// Asks the person doing a task how it's going (once a day per task);
  /// false when they were asked today already.
  Future<bool> nudge(int reportId) async =>
      await _call('report_nudge', {'p_report': reportId}) == true;

  /// Who reported each working day from [from] to [to] (two months at
  /// most), and how many were approved and returned.
  Future<ReportDays> days(
    DateTime from,
    DateTime to, {
    int? departmentId,
  }) async => ReportDays.fromJson(
    _map(
      await _call('report_days', {
        'p_from': dateKey(from),
        'p_to': dateKey(to),
        'p_department': departmentId,
      }),
    ),
  );

  /// The badge counts; also makes the day's due / overdue reminders.
  Future<ReportBadge> badge() async =>
      ReportBadge.fromJson(_map(await _call('report_badge')));

  /// The newest 60 notifications.
  Future<List<ReportNotification>> notifications() async {
    final rows = await _call('report_notifications');
    return [
      for (final r in (rows as List? ?? const []))
        ReportNotification.fromJson(_map(r)),
    ];
  }

  /// Marks [ids] read (null: all of them).
  Future<void> markRead([List<int>? ids]) async {
    await _call('report_notifications_read', {'p_ids': ids});
  }

  /// Task [id] was opened: nothing about it is new any more. How many
  /// notifications that was.
  Future<int> taskOpened(int id) async =>
      (await _call('report_task_opened', {'p_report': id}) as num?)?.toInt() ??
      0;

  /// Puts notification [id] off until [at], when it comes back as new
  /// (null: back now, unread).
  Future<void> remindLater(int id, DateTime? at) async {
    await _call('report_notification_later', {
      'p_id': id,
      'p_at': at?.toUtc().toIso8601String(),
    });
  }

  /// Admin: creates (no [id]) or changes a department.
  Future<Department> saveDepartment({
    int? id,
    required String name,
    required List<OutputField> outputs,
    bool active = true,
  }) async => Department.fromJson(
    _map(
      await _call('admin_save_department', {
        'p_department': {
          'id': ?id,
          'name': name.trim(),
          'outputs': [for (final o in outputs) o.toJson()],
          'active': active,
        },
      }),
    ),
  );

  /// Admin: removes a department nothing was ever recorded under; anyone
  /// in it is left without one. One with history is refused
  /// (department_in_use): switch it off instead.
  Future<void> deleteDepartment(int id) =>
      _call('admin_delete_department', {'p_id': id});

  /// Admin: exactly who is in department [id], and which of them head it.
  /// They move in from wherever they were; anyone in it not listed is left
  /// without a department.
  Future<void> setDepartmentMembers(
    int id,
    List<({int userId, bool head})> members,
  ) => _call('admin_set_department_members', {
    'p_department': id,
    'p_members': [
      for (final m in members) {'id': m.userId, 'head': m.head},
    ],
  });

  /// Admin: the departments in this order, first to last.
  Future<void> orderDepartments(List<int> ids) =>
      _call('admin_order_departments', {'p_ids': ids});
}

final dailyReportsProvider = Provider<DailyReportsService>((ref) {
  final service = DailyReportsService(
    ref.read(cloudSyncProvider.notifier).callAsUser,
    onChanged: () => ref.read(reportsChangedProvider.notifier).bump(),
  );
  // Signing out or in: nothing kept from the last person's tasks.
  ref.listen(sessionProvider, (_, _) => service.clearKept());
  return service;
});

/// Goes up when tasks change, so the badge and lists check again.
final reportsChangedProvider = NotifierProvider<ReportsChangedNotifier, int>(
  ReportsChangedNotifier.new,
);

class ReportsChangedNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Who is signed in and may open Daily reports (their id), else null. Only
/// this, so a refreshed record for the same person reloads nothing.
final _reportsPerson = Provider<int?>((ref) {
  final user = ref.watch(currentUserProvider);
  return user == null || !user.mayOpen('dailyReports') ? null : user.id;
});

/// Who is signed in: everyone has the bell (leave and tables come to it
/// too), also without the Tasks and reports page.
final _bellPerson = Provider<int?>(
  (ref) => ref.watch(currentUserProvider.select((u) => u?.id)),
);

/// Whether daily reports can be asked for now: accounts on, someone signed
/// in, and the connection up. The signed-in id, else null.
int? _reportsUser(Ref ref) => _online(ref, _reportsPerson);

int? _online(Ref ref, Provider<int?> person) {
  if (!ref.watch(accountsEnabledProvider)) return null;
  final me = ref.watch(person);
  if (me == null) return null;
  if (!ref.watch(cloudSyncProvider.select((s) => s.phase == SyncPhase.live))) {
    return null;
  }
  return me;
}

/// What the Daily reports page opens with, kept up to date in the
/// background and saved on this device, so the page shows at once — even
/// before the connection is up — and refreshes quietly.
final reportStartProvider =
    NotifierProvider<ReportStartNotifier, ReportsStart?>(
      ReportStartNotifier.new,
    );

class ReportStartNotifier extends Notifier<ReportsStart?> {
  static String _key(int user) => 'daily_reports_start_v2_$user';

  Object? _error;

  /// Why the last refresh failed (null when it worked).
  Object? get error => _error;

  int _seq = 0;

  /// The counts the tasks shown go with. (Kept here: what came while nothing
  /// was showing them is still noticed.)
  ReportBadge? _heard;

  /// Something came from someone else (a task given, returned or sent for
  /// review): whatever shows tasks reads them again, on every page.
  void _news(ReportBadge? now) {
    final before = _heard;
    if (now == null || before == null) return;
    _heard = now;
    if (now.workSince(before)) {
      ref.read(reportsChangedProvider.notifier).bump();
    }
  }

  @override
  ReportsStart? build() {
    // Not the tracker's local data: Daily reports lives online only, and a
    // sync after signing in would load it all again for nothing.
    ref.watch(reportsChangedProvider);
    ref.listen(reportBadgeProvider, (_, now) => _news(now));
    final me = ref.watch(_reportsPerson);
    if (me == null) {
      _seq++;
      return null;
    }
    final online = _reportsUser(ref);
    // The copy saved on this device first, then the latest.
    final current = stateOrNull;
    if (current == null || current.meta.myId != me) {
      _heard = null;
      unawaited(_fromDisk(me));
    }
    final own = _own;
    _own = false;
    if (online != null && !own) unawaited(_read(told: true));
    final now = stateOrNull;
    return now != null && now.meta.myId == me ? now : null;
  }

  Future<void> _fromDisk(int me) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(me));
      if (!ref.mounted || raw == null || stateOrNull != null) return;
      if (ref.read(_reportsPerson) != me) return;
      final start = ReportsStart.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
      if (stateOrNull == null && start.meta.myId == me) state = start;
    } catch (_) {
      // A copy from an older version: ignored, the latest replaces it.
    }
  }

  /// The change just told ([reportsChangedProvider]) came from here: it's
  /// read already.
  bool _own = false;

  void _tell() {
    _own = true;
    ref.read(reportsChangedProvider.notifier).bump();
  }

  /// Reads the latest; keeps what's shown if it can't. Anything saved on
  /// this device while offline is sent first. News in it is told to
  /// whatever else shows tasks.
  Future<void> refresh() => _read();

  /// Refresh, pressed or pulled: everything that shows tasks reads them
  /// again, the team's board too.
  Future<void> reload() {
    _tell();
    return _read(told: true);
  }

  Future<void> _read({bool told = false}) async {
    final seq = ++_seq;
    final me = ref.read(_reportsPerson);
    try {
      await ref.read(reportOutboxProvider.notifier).flush();
      await ref.read(editQueueProvider.notifier).flush();
      final badge = ref.read(reportBadgeProvider.notifier);
      final asked = badge.reads;
      final start = await ref.read(dailyReportsProvider).start();
      // Someone else signed in meanwhile: it isn't theirs.
      if (seq != _seq || ref.read(_reportsPerson) != me) return;
      _error = null;
      state = start;
      final had = _heard;
      _heard = start.badge;
      badge.set(start.badge, asked: asked);
      if (!told && had != null && start.badge.workSince(had)) _tell();
      final prefs = await SharedPreferences.getInstance();
      final key = _key(start.meta.myId), text = jsonEncode(start.toJson());
      // Saving writes all of the settings file: only when there's news.
      if (prefs.getString(key) != text) await prefs.setString(key, text);
    } catch (e) {
      if (seq != _seq) return;
      _error = e;
      // Tell the page (it shows the error when there's nothing to show).
      ref.notifyListeners();
    }
  }
}

/// The counts on the Daily reports menu item and the bell: unread
/// notifications and work waiting for review. Checked about once a minute
/// while online and the window can be seen, and whenever tasks change.
final reportBadgeProvider = NotifierProvider<ReportBadgeNotifier, ReportBadge?>(
  ReportBadgeNotifier.new,
);

class ReportBadgeNotifier extends Notifier<ReportBadge?> {
  Timer? _timer;
  Timer? _soon;

  /// How often the badge is checked while online.
  static const every = Duration(seconds: 60);

  /// Windows: checked while the window is minimised or in the tray too
  /// (every other minute), so its notifications come on time. Set by
  /// main(). With the live connection up the online database rings for each
  /// one: then only every ten minutes, in case a ring was missed.
  static bool checkWhileHidden = false;
  static const hiddenEvery = 2, hiddenEveryLive = 10;
  int _hiddenTicks = 0;

  @override
  ReportBadge? build() {
    ref.watch(reportsChangedProvider);
    final me = _online(ref, _bellPerson);
    _timer?.cancel();
    ref.onDispose(() => _timer?.cancel());
    if (me == null) return null;
    _timer = Timer.periodic(every, (_) {
      if (ref.read(appVisibleProvider)) {
        refresh();
      } else if (checkWhileHidden) {
        final rings = ref.read(cloudSyncProvider.notifier).rings;
        if (++_hiddenTicks < (rings ? hiddenEveryLive : hiddenEvery)) return;
        _hiddenTicks = 0;
        refresh();
      }
    });
    ref.listen(appVisibleProvider, (before, visible) {
      if (!visible || before != false) return;
      _hiddenTicks = 0;
      refresh();
    });
    // A message came, or one was read: counted once they stop for a moment.
    ref.listen(inboxChangedProvider, (_, _) {
      if (!ref.read(appVisibleProvider) && !checkWhileHidden) return;
      _soon?.cancel();
      _soon = Timer(const Duration(milliseconds: 300), refresh);
    });
    ref.onDispose(() => _soon?.cancel());
    ref.listen(appInFrontProvider, (_, front) {
      if (front) unawaited(_here());
    });
    unawaited(refresh());
    return stateOrNull;
  }

  /// When the online database was last told the app is in front of this
  /// person ("last seen", in the Inbox), and whom.
  (int?, DateTime)? _told;

  Future<void> _here() async {
    final me = ref.read(_bellPerson);
    final now = DateTime.now();
    if (me == null || !ref.read(appInFrontProvider)) return;
    if (_told case (final who, final at)
        when who == me && now.difference(at) < const Duration(seconds: 45)) {
      return;
    }
    _told = (me, now);
    try {
      await ref.read(inboxServiceProvider).here();
    } catch (_) {
      // Offline for a moment: said with the next check.
    }
  }

  /// Goes up as notifications start being marked read and when that's
  /// done: counts asked for before are out of date after it.
  int get reads => _reads;
  int _reads = 0;
  int _reading = 0;

  /// The newest check whose counts are shown: a slower, older one doesn't
  /// put its counts back.
  int _asked = 0;
  int _shown = 0;

  /// [badge], asked for when [reads] was [asked].
  void set(ReportBadge badge, {required int asked}) {
    if (asked == _reads && _reading == 0) state = badge;
  }

  /// A chat with something new was opened: one fewer at once. (Counts asked
  /// for before are out of date; they're asked for again when the online
  /// database has it as read.)
  void chatRead() {
    final now = state;
    if (now == null || now.inbox == 0) return;
    _reads++;
    state = now.withChatRead();
  }

  /// Marks [ids] read (null: all of them). The count goes down at once, and
  /// is checked again after (so it's right too when this fails).
  Future<void> markRead(List<int>? ids) async {
    final service = ref.read(dailyReportsProvider);
    final now = state;
    _reads++;
    _reading++;
    if (now != null) {
      state = now.withUnread(ids == null ? 0 : max(0, now.unread - ids.length));
    }
    try {
      await service.markRead(ids);
      unawaited(PhoneAlerts.clearShown(ids));
    } finally {
      _reads++;
      _reading--;
      if (ref.mounted) unawaited(refresh());
    }
  }

  /// Task [id] was opened, or what's new in its conversation was read: its
  /// number goes at once, and from the bell and the phone's list too.
  Future<void> taskOpened(int id) async {
    final service = ref.read(dailyReportsProvider);
    final now = state;
    final had = (now?.tasks[id] ?? 0) > 0;
    if (had) {
      _reads++;
      _reading++;
      state = now!.withTaskOpened(id);
    }
    var read = 0;
    try {
      read = await service.taskOpened(id);
    } catch (_) {
      // Offline: the number comes back with the next check.
    } finally {
      if (had) _reading--;
      if (had || read > 0) {
        _reads++;
        if (ref.mounted) unawaited(refresh());
      }
    }
    if (read > 0 && ref.mounted) {
      final list = ref.read(reportNotificationsProvider);
      unawaited(PhoneAlerts.clearRead(list.load));
    }
  }

  Future<void> refresh() async {
    // (Being marked read: checked once that's done.)
    if (_reading > 0) return;
    final me = ref.read(_bellPerson);
    final asked = _reads, turn = ++_asked;
    unawaited(_here());
    try {
      final counts = await ref.read(dailyReportsProvider).badge();
      // Someone else signed in meanwhile: they aren't theirs.
      if (!ref.mounted || ref.read(_bellPerson) != me || turn < _shown) return;
      _shown = turn;
      set(counts, asked: asked);
    } catch (_) {
      // Offline for a moment: keep the last counts.
    }
  }
}

/// The newest notifications. Whoever asks at the same moment (the bell's
/// pop-up, the side panel, the list) shares one request.
final reportNotificationsProvider = Provider<ReportNotificationsLoader>(
  ReportNotificationsLoader.new,
);

class ReportNotificationsLoader {
  ReportNotificationsLoader(this._ref);
  final Ref _ref;
  Future<List<ReportNotification>>? _loading;
  int? _user;

  Future<List<ReportNotification>> load() {
    final now = _loading;
    final me = _ref.read(currentUserProvider)?.id;
    // (Never the last person's, still on its way as someone else signs in.)
    if (now != null && _user == me) return now;
    _user = me;
    final next = _ref.read(dailyReportsProvider).notifications();
    _loading = next;
    next.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_loading, next)) _loading = null;
    });
    return next;
  }
}

/// A short, plain message for a report action that didn't work.
String describeReportError(Object e) {
  ErrorReporter.shown('daily_reports', e);
  if (e is! CloudException) {
    return 'Couldn’t reach the online database. Tasks need an '
        'internet connection — check it and try again.';
  }
  return switch (e.code) {
    'description_required' => 'Give the task a title.',
    'blocker_required' => 'Say what is blocking it, so someone can help.',
    'waiting_required' => 'Say who or what it’s waiting on.',
    'after_finished' =>
      'That task is finished already, so there’s nothing '
          'to wait for.',
    'after_ring' =>
      'That task waits for this one, so they’d both wait '
          'forever. Pick another.',
    'bad_snooze' => 'Pick a day after today, within a year.',
    'too_many' => 'Too many tasks to reorder at once.',
    'comment_required' =>
      'Say why you’re returning it, so they know what to fix.',
    'already_submitted' =>
      'It’s waiting for review, so it can’t be changed. Add a comment '
          'instead; its owner can take it back to change it.',
    'file_too_big' => 'That file is over 10 MB, too big to attach.',
    'too_many_files' => 'A task can have 20 files at most.',
    'blocked_file_type' =>
      'Programs and scripts (like .exe or .bat) can’t be attached. Send a '
          'document, photo or PDF instead.',
    'bad_file' || 'file_name_required' => 'That file couldn’t be read.',
    'not_submitted' => 'It isn’t waiting for review any more.',
    'set_by_assigner' =>
      'What the task is, when it’s due and who reviews it were set by '
          'whoever gave it to you. Ask them in a comment, or ask for more '
          'time.',
    'status_by_doer' =>
      'The person doing it sets its status. Nudge them or add a comment.',
    'needs_review' =>
      'This task has a reviewer, so send it for review instead of marking '
          'it done.',
    'steps_by_assigner' =>
      'You can tick steps and add your own; whoever gave you the task '
          'changes or removes theirs.',
    'ticks_by_doer' => 'The person doing the task ticks its steps.',
    'take_back_expired' =>
      'It was sent more than two hours ago, so it can’t be taken back. Ask '
          'the reviewer to send it back instead.',
    'already_seen' =>
      'The reviewer has opened it, so it can’t be taken back now. Add a '
          'comment instead.',
    'bad_reviewer' => 'Pick someone else to review it.',
    'bad_date' => 'Pick a day from today on.',
    'not_allowed' =>
      'You can’t do that for this task. Whoever gave it changes it, the '
          'person doing it works on it, and its reviewer approves it.',
    'unknown_user' => 'That person’s account no longer exists.',
    'unknown_report' => 'That task no longer exists.',
    'not_sent_yet' =>
      'This task is still waiting to be sent. Try again once you’re back '
          'online.',
    'bad_status' || 'bad_urgency' || 'bad_decision' =>
      'This version of the app is out of date. Update it and try again.',
    'bad_outputs' => 'Each output needs a name (letters, numbers and spaces).',
    'bad_country' => 'Pick the country the visa is for.',
    'visa_type_required' => 'Say which visa it is, e.g. Student visa.',
    'visa_items_required' => 'Add at least one document to the list.',
    'visa_list_exists' =>
      'There’s already a list for that country and visa. Open it to change '
          'it.',
    'unknown_list' => 'That list no longer exists.',
    'name_taken' => 'There’s already a department with that name.',
    'department_in_use' =>
      'Tasks have been recorded under this department, so it can’t be '
          'deleted. Switch it off instead: its history stays.',
    'unknown_department' => 'That department no longer exists.',
    'bad_name' => 'Enter a name.',
    'template_name_required' => 'Give the template a name.',
    'template_name_too_long' =>
      'Keep the template’s name to ${TaskTemplate.maxName} characters.',
    'template_name_taken' =>
      'You already have a template with that name. Pick another name.',
    'too_many_templates' =>
      'You have ${TaskTemplate.maxPerPerson} templates, the most one person '
          'keeps. Delete one you don’t use first.',
    'unknown_template' => 'That template no longer exists.',
    'bad_scope' =>
      'It can’t be shared like that. Share it with your department or the '
          'whole office, or keep it to yourself.',
    'bad_template' =>
      'This version of the app is out of date. Update it and try again.',
    'unknown_comment' || 'not_a_comment' => 'That message was deleted.',
    'bad_card' => 'That can’t be shared: it’s gone, or isn’t yours to see.',
    'nothing_to_send' => 'There’s nothing in it that can be sent on.',
    'comment_too_long' => 'Keep a message to 1,000 characters.',
    'unknown_file' => 'That file is no longer there. Attach it again.',
    'files_away' => filesAwayWords,
    'bad_emoji' =>
      'This version of the app is out of date. Update it and try again.',
    'not_signed_in' =>
      'Your sign-in has ended, or this needs an admin. Sign out and in '
          'again.',
    'needs_update' =>
      'The online database hasn’t been set up for this version yet. Ask '
          'the admin to apply the update.',
    _ => 'That didn’t work. Try again in a minute.',
  };
}

// ------------------------------------------------------------- Offline ---

/// A task saved on this device while offline, waiting to be sent.
class QueuedTask {
  const QueuedTask({
    required this.report,
    required this.payload,
    required this.submit,
    this.error,
  });

  /// How it shows meanwhile ([ActivityReport.pending]; a new one has a
  /// negative id).
  final ActivityReport report;

  /// What is sent (the same as [DailyReportsService.save] sends).
  final Map<String, Object?> payload;
  final bool submit;

  /// Why the online database refused it the last time it was sent (kept
  /// here until it is changed, sent again or discarded).
  final String? error;

  QueuedTask withError(String? why) =>
      QueuedTask(report: report, payload: payload, submit: submit, error: why);

  factory QueuedTask.fromJson(Map<String, Object?> json) {
    final payload = (json['payload'] as Map).cast<String, Object?>();
    final report = ActivityReport.fromJson(
      (json['report'] as Map).cast<String, Object?>(),
    );
    return QueuedTask(
      report: report.clientOp == null && payload['op'] is String
          ? report.copyWith(clientOp: payload['op'] as String)
          : report,
      payload: payload,
      submit: json['submit'] as bool? ?? false,
      error: json['error'] as String?,
    );
  }

  Map<String, Object?> toJson() => {
    'report': report.toJson(),
    'payload': payload,
    'submit': submit,
    'error': ?error,
  };
}

/// A name for creating one new task, unique to this device's try.
String newClientOp() {
  final r = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// What happened to a save: the task as it is now, and whether it is
/// waiting on this device for the connection.
typedef SaveOutcome = ({ActivityReport task, bool queued});

/// Tasks added, changed or submitted while offline, kept on this device
/// (per person) and sent when the connection is back. They show on the
/// lists meanwhile, marked "Waiting to send".
final reportOutboxProvider =
    NotifierProvider<ReportOutboxNotifier, List<QueuedTask>>(
      ReportOutboxNotifier.new,
    );

class ReportOutboxNotifier extends Notifier<List<QueuedTask>> {
  static String _key(int user) => 'daily_reports_outbox_$user';

  int? _user;
  Future<void>? _loading;
  bool _flushing = false;

  /// Why something sent later was refused (shown once, then cleared).
  String? refused;

  @override
  List<QueuedTask> build() {
    // Only who it is: their record read again mustn't start it over while
    // something is being sent.
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    _user = me;
    if (me == null) return const [];
    _loading = _load(me);
    return const [];
  }

  Future<void> _load(int me) async {
    try {
      final items = await _read(me);
      if (items.isNotEmpty && _user == me) state = [...items, ...state];
    } catch (_) {
      // Unreadable: nothing waiting.
    }
  }

  static Future<List<QueuedTask>> _read(int user) async {
    final raw = (await SharedPreferences.getInstance()).getString(_key(user));
    return [
      if (raw != null)
        for (final r in jsonDecode(raw) as List)
          QueuedTask.fromJson((r as Map).cast<String, Object?>()),
    ];
  }

  /// Whose they are, and what they are, is settled now: someone else may
  /// sign in before it's written.
  Future<void> _store() => _write(_user, state);

  static Future<void> _write(int? me, List<QueuedTask> waiting) async {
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

  /// The report day: the server's, unless that was read on an earlier
  /// day (kept from before, offline overnight); then Kenya's today.
  DateTime get _today => _dayOf(ref.read(reportStartProvider)?.meta);

  static DateTime _dayOf(ReportsMeta? meta) {
    final kenya = nairobiToday();
    if (meta == null || meta.today.isBefore(kenya)) return kenya;
    return meta.today;
  }

  /// Saves (or with [submit], submits) [report]; if the connection is down
  /// it waits on this device instead and is sent later, keeping the day it
  /// was done. Errors from the online database (not allowed, a title
  /// needed…) are thrown as usual.
  Future<SaveOutcome> save(
    ActivityReport report, {
    bool submit = false,
    String note = '',
  }) async {
    // Whose it is, should someone else sign in while it's on its way.
    final me = _user;
    final meta = ref.exists(reportStartProvider)
        ? ref.read(reportStartProvider)?.meta
        : null;
    await _loading;
    final service = ref.read(dailyReportsProvider);
    // A new task keeps one name for creating it through every try, online
    // or queued, so it can only be saved once.
    if (!report.isSaved && report.clientOp == null) {
      report = report.copyWith(clientOp: newClientOp());
    }
    if (report.pending) {
      return (task: _queue(report, submit, note), queued: true);
    }
    try {
      final saved = submit
          ? await service.submit(report, note: note)
          : await service.save(report);
      return (task: saved, queued: false);
    } on CloudException catch (e) {
      final again = await _onLatest(
        service,
        e,
        report.toSaveJson(submit: submit, note: note, steps: false),
      );
      if (again == null || _user != me) rethrow;
      final saved = await service.saveQueued(again);
      if (ref.mounted) ref.read(reportsChangedProvider.notifier).bump();
      return (task: saved, queued: false);
    } catch (e) {
      // Only a lost connection is queued; any other fault is shown.
      if (!isConnectionError(e)) rethrow;
      if (_user == me || me == null) {
        return (task: _queue(report, submit, note), queued: true);
      }
      // Kept with theirs, sent when they sign in again.
      final waiting = await _read(me);
      final item = _item(report, submit, note, waiting, meta, _dayOf(meta));
      await _write(me, _with(waiting, item));
      return (task: item.report, queued: true);
    }
  }

  /// Refused because the task changed meanwhile, and what was sent still had
  /// the old of what someone else sets.
  static const _outOfDate = {
    'set_by_assigner',
    'status_by_doer',
    'steps_by_assigner',
    'ticks_by_doer',
  };

  /// [payload] on the task as it is now, for one that was refused ([why])
  /// only because it was made on an older copy: whoever gave the task keeps
  /// what they changed and the doer's status, the doer theirs and what the
  /// task is now. Null: it isn't that, or it can't be read.
  Future<Map<String, Object?>?> _onLatest(
    DailyReportsService service,
    CloudException why,
    Map<String, Object?> payload,
  ) async {
    final id = payload['id'];
    if (id is! int || !_outOfDate.contains(why.code)) return null;
    final ActivityReport? now;
    try {
      now = await service.byId(id);
    } catch (_) {
      return null;
    }
    if (now == null) return null;
    final latest = now.toSaveJson(steps: false);
    return switch (TaskRole.of(now, _user)) {
      TaskRole.doer => {
        ...latest,
        for (final k in const [
          'status',
          'blocker',
          'outputs',
          'submit',
          'note',
          'done_on',
        ])
          if (payload.containsKey(k)) k: payload[k],
      },
      TaskRole.assigner => {
        for (final MapEntry(:key, :value) in payload.entries)
          if (key != 'checklist') key: value,
        for (final k in const ['status', 'blocker']) k: latest[k],
      },
      _ => null,
    };
  }

  static List<QueuedTask> _with(List<QueuedTask> waiting, QueuedTask item) => [
    for (final q in waiting)
      if (q.report.id != item.report.id) q,
    item,
  ];

  ActivityReport _queue(ActivityReport report, bool submit, String note) {
    final item = _item(
      report,
      submit,
      note,
      state,
      ref.read(reportStartProvider)?.meta,
      _today,
    );
    state = _with(state, item);
    unawaited(_store());
    ref.read(reportsChangedProvider.notifier).bump();
    return item.report;
  }

  static QueuedTask _item(
    ActivityReport report,
    bool submit,
    String note,
    List<QueuedTask> waiting,
    ReportsMeta? me,
    DateTime today,
  ) {
    // A change to something already waiting replaces it.
    final old = waiting.where((q) => q.report.id == report.id).firstOrNull;
    final submitting =
        submit || (old?.submit ?? false) && !report.status.isOpen;
    final minId = waiting.fold<int>(
      0,
      (m, q) => (q.report.id ?? 0) < m ? q.report.id! : m,
    );
    final id = report.id ?? minId - 1;
    final shown = report.copyWith(
      departmentId: report.departmentId ?? me?.myDepartmentId,
      id: id,
      pending: true,
      userId: report.userId ?? me?.myId,
      status: submitting ? ReportStatus.done : report.status,
      review: submitting ? ReviewState.submitted : null,
      date: submitting ? today : null,
      submittedAt: submitting ? DateTime.now() : null,
    );
    final payload = shown.toSaveJson(
      submit: submitting,
      note: note,
      doneOn: submitting ? today : null,
      // Steps changed while it waits here go with it; else they're left as
      // they are online.
      steps:
          old != null &&
          (old.payload.containsKey('checklist') ||
              !listEquals(old.report.checklist, report.checklist)),
    );
    return QueuedTask(report: shown, payload: payload, submit: submitting);
  }

  /// Takes back something waiting to be sent (Undo). True if it was there.
  bool cancel(int id) {
    final before = state.length;
    final gone = state.where((q) => q.report.id == id).firstOrNull?.report;
    state = [
      for (final q in state)
        if (q.report.id != id) q,
    ];
    if (state.length == before) return false;
    unawaited(_store());
    // A new one: there will be no task, so its to-do isn't waiting any more.
    if (gone?.clientOp case final op? when !gone!.isSaved) {
      ref.read(reportSentAsProvider.notifier).add(op, ReportSentAs.never);
    }
    return true;
  }

  /// Refusals that are about the connection or the sign-in, not the task:
  /// everything waits and is sent again later.
  static const _tryLater = {
    'not_signed_in',
    'needs_update',
    'busy',
    'slow',
    ...gateCodes,
  };

  /// Sends what is waiting, oldest first. It stops (keeping everything)
  /// when the connection, the sign-in or the online database isn't ready;
  /// a task the online database refuses stays here with the reason, to be
  /// changed or discarded by the person — nothing is thrown away unasked.
  Future<void> flush() async {
    final me = _user;
    await _loading;
    if (_user != me || _flushing || state.isEmpty) return;
    _flushing = true;
    var sent = false, changed = false;
    try {
      final service = ref.read(dailyReportsProvider);
      for (final q in [...state]) {
        // Refused already: it waits to be changed (a new copy, without
        // the reason) or discarded, not sent again as it is.
        if (q.error != null) continue;
        // Changed or taken back since this round began: the next one has it.
        if (!state.any((x) => identical(x, q))) {
          changed = true;
          continue;
        }
        final ActivityReport saved;
        try {
          saved = await _send(service, q.payload, me);
        } on CloudException catch (e) {
          if (_user != me || _tryLater.contains(e.code)) break;
          final why = describeReportError(e);
          refused = why;
          state = [
            for (final x in state) identical(x, q) ? x.withError(why) : x,
          ];
          await _store();
          continue;
        } catch (_) {
          break;
        }
        if (_user != me) {
          // Someone else signed in meanwhile: it isn't sent a second time
          // when this person is back, and the rest waits for them.
          if (me != null) {
            final sentId = q.report.id;
            await _write(me, [
              for (final x in await _read(me))
                if (x.report.id != sentId) x,
            ]);
          }
          break;
        }
        sent = true;
        final op = q.report.clientOp, id = saved.id;
        final had = state.any((x) => x.report.id == q.report.id);
        if (had && op != null && id != null && !q.report.isSaved) {
          ref.read(reportSentAsProvider.notifier).add(op, id);
        }
        state = [
          for (final x in state)
            if (!identical(x, q))
              x.report.id == q.report.id ? _nowSaved(x, saved) : x,
        ];
        await _store();
        if (!had) await _tookBack(service, q, saved);
      }
    } finally {
      _flushing = false;
    }
    if (sent || changed) ref.read(reportsChangedProvider.notifier).bump();
  }

  Future<ActivityReport> _send(
    DailyReportsService service,
    Map<String, Object?> payload,
    int? me,
  ) async {
    try {
      return await service.saveQueued(payload);
    } on CloudException catch (e) {
      final again = _user == me ? await _onLatest(service, e, payload) : null;
      if (again == null || _user != me) rethrow;
      return service.saveQueued(again);
    }
  }

  /// [q] was changed here while the new task it is was being sent: the
  /// change goes to the task that made ([saved]), not into the same one again
  /// (which the online database would take for the first).
  static QueuedTask _nowSaved(QueuedTask q, ActivityReport saved) {
    if (q.report.isSaved || !saved.isSaved) return q;
    final report = q.report.copyWith(id: saved.id);
    final note = q.payload['note'], doneOn = q.payload['done_on'];
    return QueuedTask(
      report: report,
      payload: {
        ...report.toSaveJson(submit: q.submit),
        'note': ?note,
        'done_on': ?doneOn,
      },
      submit: q.submit,
      error: q.error,
    );
  }

  /// Undone here just as it was being sent: undone online too.
  Future<void> _tookBack(
    DailyReportsService service,
    QueuedTask q,
    ActivityReport saved,
  ) async {
    final id = saved.id;
    if (id == null) return;
    try {
      if (q.submit && saved.isSubmitted) await service.withdraw(id);
      if (!q.report.isSaved) await service.delete(id);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Undo of a sent task not made', e, s);
    }
  }

  /// Why each waiting task was refused, by its id (only those refused).
  Map<int, String> get refusals => {
    for (final q in state)
      if (q.error != null && q.report.id != null) q.report.id!: q.error!,
  };
}

/// New tasks that waited on this device and are online now: the id each got,
/// by the name it was made with ([ActivityReport.clientOp]), or
/// [ReportSentAs.never] for one that was discarded.
final reportSentAsProvider = NotifierProvider<ReportSentAs, Map<String, int>>(
  ReportSentAs.new,
);

class ReportSentAs extends Notifier<Map<String, int>> {
  static const never = 0;

  @override
  Map<String, int> build() => const {};

  void add(String op, int id) => state = {...state, op: id};
}

/// Tasks deleted a moment ago, hidden while their Undo is offered.
final reportHiddenProvider = NotifierProvider<ReportHiddenNotifier, Set<int>>(
  ReportHiddenNotifier.new,
);

class ReportHiddenNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  void hide(int id) => state = {...state, id};
  void show(int id) => state = {...state}..remove(id);
}

/// What the page shows: the latest from [reportStartProvider], with what is
/// waiting to be sent and without what was just deleted.
final reportViewProvider = Provider<ReportsStart?>((ref) {
  final start = ref.watch(reportStartProvider);
  if (start == null) return null;
  final queued = ref.watch(reportOutboxProvider);
  final hidden = ref.watch(reportHiddenProvider);
  // Quick edits waiting to be sent (steps, snoozes, pins), by task.
  final edits = <String, List<QueuedEdit>>{};
  for (final q in ref.watch(editQueueProvider)) {
    if (q.area == EditArea.reports) (edits[q.target] ??= []).add(q);
  }
  if (queued.isEmpty && hidden.isEmpty && edits.isEmpty) return start;
  final replaced = {for (final q in queued) q.report.id};
  bool keep(ActivityReport t) =>
      !hidden.contains(t.id) && !replaced.contains(t.id);
  ActivityReport shown(ActivityReport t) {
    final mine = edits['${t.id}'];
    return mine == null ? t : withQueuedEdits(t, mine, start.meta.myId);
  }

  final waiting = [
    for (final q in queued)
      if (!hidden.contains(q.report.id)) q.report,
  ];
  return ReportsStart(
    meta: start.meta,
    badge: start.badge,
    tasks: [
      ...waiting.where((t) => t.isOpen),
      ...start.tasks.where(keep).map(shown),
    ],
    submissions: [
      ...waiting.where((t) => t.isSubmitted),
      ...start.submissions.where(keep).map(shown),
    ],
  );
});

// ------------------------------------------------------- Remembered ---

/// The last choices in Add activity, kept per person on this device:
/// Done today or To do, and the urgency.
typedef ReportChoices = ({String mode, TaskUrgency urgency});

final reportChoicesProvider =
    NotifierProvider<ReportChoicesNotifier, ReportChoices>(
      ReportChoicesNotifier.new,
    );

class ReportChoicesNotifier extends Notifier<ReportChoices> {
  static const _default = (mode: 'done', urgency: TaskUrgency.normal);
  static String _key(int user) => 'daily_reports_choices_$user';

  @override
  ReportChoices build() {
    final me = ref.watch(currentUserProvider)?.id;
    if (me != null) unawaited(_load(me));
    return _default;
  }

  Future<void> _load(int me) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(me));
      if (raw == null) return;
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      // Someone else signed in meanwhile: these aren't theirs.
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      state = (
        mode: j['mode'] as String? ?? 'done',
        urgency: TaskUrgency.fromCode(j['urgency'] as String?),
      );
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Task defaults not read', e, s);
    }
  }

  Future<void> remember({String? mode, TaskUrgency? urgency}) async {
    final now = (mode: mode ?? state.mode, urgency: urgency ?? state.urgency);
    state = now;
    final me = ref.read(currentUserProvider)?.id;
    if (me == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(me),
      jsonEncode({'mode': now.mode, 'urgency': now.urgency.code}),
    );
  }
}

/// Insights' last answers and choices, kept while the app is open (and
/// forgotten when someone else signs in), so the page shows them at once
/// and refreshes quietly instead of loading from nothing each visit.
final reportMemoProvider = Provider<Map<String, Object?>>((ref) {
  ref.watch(currentUserProvider.select((u) => u?.id));
  return {};
});

/// How My week is shown: the board by status (where it opens), the week
/// by day, or the month (a calendar by due day).
enum MyWeekLayout { week, board, month }

final myWeekLayoutProvider =
    NotifierProvider<MyWeekLayoutNotifier, MyWeekLayout>(
      MyWeekLayoutNotifier.new,
    );

class MyWeekLayoutNotifier extends Notifier<MyWeekLayout> {
  @override
  MyWeekLayout build() => MyWeekLayout.board;

  /// Kept while the app is open; it opens on the board again next time.
  void set(MyWeekLayout v) => state = v;
}

/// What Team shows: the tasks (where it opens), or who has reported.
enum TeamLayout { people, tasks }

final teamLayoutProvider = NotifierProvider<TeamLayoutNotifier, TeamLayout>(
  TeamLayoutNotifier.new,
);

class TeamLayoutNotifier extends Notifier<TeamLayout> {
  @override
  TeamLayout build() => TeamLayout.tasks;

  /// Kept while the app is open; it opens on the tasks again next time,
  /// as My week opens on the board.
  void set(TeamLayout v) => state = v;
}

// ----------------------------------------------------------- Requests ---

/// Asks the Daily reports page to put the cursor somewhere: the quick line
/// (the N key, the 4 pm reminder) or the search (the / key).
/// What Daily reports is asked to show: a new task (N), its search (/),
/// the team board, Reporting, or a task to give someone (Ctrl+K).
enum ReportFocus { quickLine, search, mine, team, reporting, assign }

final reportFocusProvider = NotifierProvider<ReportFocusNotifier, ReportFocus?>(
  ReportFocusNotifier.new,
);

class ReportFocusNotifier extends Notifier<ReportFocus?> {
  @override
  ReportFocus? build() => null;

  void request(ReportFocus f) => state = f;
  void done() => state = null;
}
