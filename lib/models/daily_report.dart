/// Daily reports, as tasks.
///
/// Every entry is a task that belongs to one person. It sits on their to-do
/// list (to do / doing / blocked) until it's done. When it's done it is
/// submitted, and the server dates it with the day it was submitted. A
/// reviewer (whoever assigned it, a department head or a manager) then
/// approves it or returns it with a comment.
///
/// Kept only in the online database (never copied to every device).
library;

import 'dart:math' show max;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';

import 'inbox.dart';
import 'notification_kind.dart';
import 'visa.dart';

export 'inbox.dart';
export 'notification_kind.dart';
export 'task_template.dart';
export 'visa.dart';

/// Where the work is.
enum ReportStatus {
  toDo('to_do', 'To do', Icons.radio_button_unchecked),
  inProgress('in_progress', 'Doing', Icons.timelapse),
  blocked('blocked', 'Blocked', Icons.block),

  /// Waiting on someone else (who or what is in the blocker): no due-time
  /// alert meanwhile.
  waiting('waiting', 'Waiting', Icons.pause_circle_outline),
  done('done', 'Done', Icons.check_circle);

  const ReportStatus(this.code, this.label, this.icon);
  final String code;
  final String label;
  final IconData icon;

  bool get isOpen => this != done;

  /// The statuses a person picks while working (Done goes through Submit).
  static const working = [toDo, inProgress, waiting, blocked];

  /// Needs a reason: what's blocking it, or who it's waiting on.
  bool get needsReason => this == blocked || this == waiting;

  static ReportStatus fromCode(String? code) =>
      values.firstWhere((s) => s.code == code, orElse: () => toDo);
}

/// How often a task comes back: when one is done, the next is added,
/// due on the next date.
enum TaskRepeat {
  weekly('weekly', 'Every week'),
  monthly('monthly', 'Every month');

  const TaskRepeat(this.code, this.label);
  final String code;
  final String label;

  static TaskRepeat? fromCode(String? code) =>
      values.where((r) => r.code == code).firstOrNull;
}

/// Someone who can be @mentioned in a task's comments.
class MentionPerson {
  const MentionPerson(this.id, this.fullName, this.username, {this.note = ''});

  /// Said beside them ("Not in this chat").
  final String note;
  final int id;
  final String fullName;
  final String username;

  factory MentionPerson.fromJson(Map<String, Object?> json) => MentionPerson(
    (json['id'] as num).toInt(),
    json['full_name'] as String? ?? '',
    json['username'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'full_name': fullName,
    'username': username,
  };
}

/// One line of a task's checklist.
class CheckItem {
  const CheckItem({
    required this.id,
    required this.text,
    this.done = false,
    this.students = const [],
    this.payments = const [],
    this.records = const [],
    this.files = const [],
    this.match = const [],
    this.auto = false,
  });

  final String id;
  final String text;
  final bool done;

  /// A visa task's document: words looked for in its client's Drive
  /// folder's file names. None: a person ticks it.
  final List<String> match;

  /// Ticked by the Drive check (which takes back only its own ticks).
  final bool auto;

  /// Looked for in Drive.
  bool get isDocument => match.isNotEmpty;

  /// Students this step is about (names, as on the task).
  final List<String> students;

  /// Revenue transactions this step is about (ids on the Revenue page).
  final List<int> payments;

  /// Records of the Tables page this step is about. The database keeps only
  /// which they are; their names come from the task's own records.
  final List<TaskRecordRef> records;

  /// The task's files this step is about.
  final List<int> files;

  /// It's about something: a payment, a record, a file, a student.
  bool get linked =>
      students.isNotEmpty ||
      payments.isNotEmpty ||
      records.isNotEmpty ||
      files.isNotEmpty;

  /// The most students, payments, records or files on one step.
  static const maxLinks = 10;

  /// The most a task's checklist holds.
  static const max = 50;

  /// A new item's id: unique enough within one task.
  static String newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
      (_seq++ % 1296).toRadixString(36);
  static int _seq = 0;

  factory CheckItem.fromJson(Map<String, Object?> json) => CheckItem(
    id: '${json['id'] ?? ''}',
    text: json['text'] as String? ?? '',
    done: json['done'] as bool? ?? false,
    students: [
      for (final v in (json['students'] as List?) ?? const [])
        if (v is String && v.trim().isNotEmpty) v.trim(),
    ],
    payments: [
      for (final v in (json['payments'] as List?) ?? const [])
        if (v is num) v.toInt(),
    ],
    records: [
      for (final v in (json['records'] as List?) ?? const [])
        if (v is Map && v['table'] is num && v['rec'] is String)
          TaskRecordRef.fromJson(v.cast()),
    ],
    files: [
      for (final v in (json['files'] as List?) ?? const [])
        if (v is num) v.toInt(),
    ],
    match: [
      for (final v in (json['match'] as List?) ?? const [])
        if (v is String && v.trim().isNotEmpty) v.trim(),
    ],
    auto: json['auto'] == true,
  );

  /// Match words go whenever there are any: the server keeps a step's
  /// words unless whoever gave the task sends new ones. Records and files
  /// always go: a step sent without them (an older app's) keeps its own.
  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'done': done,
    if (students.isNotEmpty) 'students': students,
    if (payments.isNotEmpty) 'payments': payments,
    'records': [for (final r in records) r.toJson()],
    'files': files,
    if (match.isNotEmpty) 'match': match,
    if (auto) 'auto': true,
  };

  /// A tick or untick by a person (never the Drive check's own).
  CheckItem ticked(bool on) => copyWith(done: on, auto: false);

  CheckItem copyWith({
    String? text,
    bool? done,
    List<String>? students,
    List<int>? payments,
    List<TaskRecordRef>? records,
    List<int>? files,
    List<String>? match,
    bool? auto,
  }) => CheckItem(
    id: id,
    text: text ?? this.text,
    done: done ?? this.done,
    students: students ?? this.students,
    payments: payments ?? this.payments,
    records: records ?? this.records,
    files: files ?? this.files,
    match: match ?? this.match,
    auto: auto ?? this.auto,
  );

  @override
  bool operator ==(Object other) =>
      other is CheckItem &&
      other.id == id &&
      other.text == text &&
      other.done == done &&
      other.auto == auto &&
      listEquals(other.students, students) &&
      listEquals(other.payments, payments) &&
      listEquals(other.records, records) &&
      listEquals(other.files, files) &&
      listEquals(other.match, match);

  @override
  int get hashCode => Object.hash(
    id,
    text,
    done,
    auto,
    Object.hashAll(students),
    Object.hashAll(payments),
    Object.hashAll(records),
    Object.hashAll(files),
    Object.hashAll(match),
  );
}

/// How urgent a task is: the colour on its card.
enum TaskUrgency {
  low('low', 'Low'),
  normal('normal', 'Normal'),
  high('high', 'High'),
  urgent('urgent', 'Urgent');

  const TaskUrgency(this.code, this.label);
  final String code;
  final String label;

  /// Grey, blue, orange, red — the same in light and dark.
  Color color(Brightness b) => switch (this) {
    low =>
      b == Brightness.dark ? const Color(0xFF9AA3AF) : const Color(0xFF6B7280),
    normal =>
      b == Brightness.dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
    high =>
      b == Brightness.dark ? const Color(0xFFFB923C) : const Color(0xFFEA580C),
    urgent =>
      b == Brightness.dark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
  };

  static TaskUrgency fromCode(String? code) =>
      values.firstWhere((u) => u.code == code, orElse: () => normal);
}

/// Where a task is in review.
enum ReviewState {
  none('none', 'Not submitted'),
  submitted('submitted', 'Waiting for review'),
  approved('approved', 'Approved'),
  returned('returned', 'Returned');

  const ReviewState(this.code, this.label);
  final String code;
  final String label;

  static ReviewState fromCode(String? code) =>
      values.firstWhere((r) => r.code == code, orElse: () => none);
}

/// What a person may see: their own reports, their department's, or all.
enum ReportScope {
  own,
  department,
  all;

  static ReportScope fromCode(String? code) => switch (code) {
    'all' => all,
    'department' => department,
    _ => own,
  };
}

/// Report access an admin gives each account.
enum ReportAccess {
  employee('employee', 'Employee', 'Records and sees their own tasks'),
  head(
    'head',
    'Department head',
    'Also sees, assigns and reviews tasks in their department',
  ),
  manager(
    'manager',
    'Operations manager',
    'Sees, assigns and reviews every department’s tasks, with exports',
  );

  const ReportAccess(this.code, this.label, this.summary);
  final String code;
  final String label;
  final String summary;

  static ReportAccess fromCode(String? code) =>
      values.firstWhere((a) => a.code == code, orElse: () => employee);
}

/// One measurable output a department records ("Applications submitted").
class OutputField {
  const OutputField(this.key, this.label);

  final String key;
  final String label;

  factory OutputField.fromJson(Map<String, Object?> json) =>
      OutputField(json['key'] as String, json['label'] as String);

  Map<String, Object?> toJson() => {'key': key, 'label': label};

  /// A key from a label: "COEs issued" → "coes_issued".
  static String keyFor(String label) {
    final key = label
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final short = key.length > 40 ? key.substring(0, 40) : key;
    return short.isEmpty ? 'output' : short;
  }
}

class Department {
  const Department({
    required this.id,
    required this.name,
    this.outputs = const [],
    this.active = true,
    this.position = 0,
  });

  final int id;
  final String name;
  final List<OutputField> outputs;
  final bool active;
  final int position;

  factory Department.fromJson(Map<String, Object?> json) => Department(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    outputs: [
      for (final o in (json['outputs'] as List? ?? const []))
        OutputField.fromJson((o as Map).cast<String, Object?>()),
    ],
    active: json['active'] as bool? ?? true,
    position: (json['position'] as num?)?.toInt() ?? 0,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'outputs': [for (final o in outputs) o.toJson()],
    'active': active,
    'position': position,
  };

  String outputLabel(String key) =>
      outputs.where((o) => o.key == key).firstOrNull?.label ??
      key.replaceAll('_', ' ');
}

DateTime? _date(Object? v) =>
    v == null || '$v'.isEmpty ? null : DateTime.tryParse('$v');

/// A calendar day from the server ("2026-11-15"), as a local date.
DateTime? _day(Object? v) {
  final d = _date(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

/// The time on the clock in Kenya (UTC+3, no daylight saving), where the
/// report day and its deadline are set, whatever this device's own clock
/// zone is. Only its fields (day, hour, minute) are meant to be read.
DateTime nairobiNow([DateTime? now]) =>
    (now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));

/// Today's date in Kenya, as a local date (like [ReportsMeta.today]).
DateTime nairobiToday([DateTime? now]) {
  final n = nairobiNow(now);
  return DateTime(n.year, n.month, n.day);
}

String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

const _unset = Object();

/// The countries a task can be about (as the online database keeps them),
/// in the order their flags show.
const taskCountryIds = [
  'australia',
  'germany',
  'new_zealand',
  'uk',
  'canada',
  'ireland',
];

/// [ids] that are task countries, once each, in [taskCountryIds] order.
List<String> cleanCountries(Iterable<String> ids) {
  final given = ids.toSet();
  return [
    for (final c in taskCountryIds)
      if (given.contains(c)) c,
  ];
}

/// The task another one waits for: it can start once this is finished.
class TaskAfter {
  const TaskAfter({required this.id, required this.title, this.waits = true});

  final int id;
  final String title;

  /// Not finished yet.
  final bool waits;

  String get ref => '#$id';

  static TaskAfter? fromJson(Object? json) => json is Map && json['id'] is num
      ? TaskAfter(
          id: (json['id'] as num).toInt(),
          title: '${json['title'] ?? ''}',
          waits: json['waits'] as bool? ?? false,
        )
      : null;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'waits': waits};
}

class ActivityReport {
  const ActivityReport({
    this.id,
    this.userId,
    this.userName = '',
    this.departmentId,
    this.departmentName = '',
    this.date,
    required this.description,
    this.details = '',
    this.reference = '',
    this.outputs = const {},
    this.status = ReportStatus.toDo,
    this.blocker = '',
    this.urgency = TaskUrgency.normal,
    this.dueDate,
    this.createdAt,
    this.updatedAt,
    this.submittedAt,
    this.assignedBy,
    this.assignedByName = '',
    this.review = ReviewState.none,
    this.reviewedBy,
    this.reviewedByName = '',
    this.reviewedAt,
    this.commentCount = 0,
    this.lastReviewNote = '',
    this.pending = false,
    this.clientOp,
    this.repeat,
    this.dueMinute,
    this.openedAt,
    this.pinnedBy = const [],
    this.fileCount = 0,
    this.checklist = const [],
    this.snoozedUntil,
    this.boardRank,
    this.reviewerId,
    this.reviewerName = '',
    this.reviewerChosen = false,
    this.moreReviewers = const [],
    this.reviewSeenAt,
    this.helpers = const [],
    this.countries = const [],
    this.paymentIds = const [],
    this.newRecords = const [],
    this.visa,
    this.after,
  });

  final int? id;
  final int? userId;
  final String userName;
  final int? departmentId;
  final String departmentName;

  /// The day it was submitted for (set by the server on submit, Kenya
  /// time). Null until then.
  final DateTime? date;

  /// The task's title: what needs doing, or what was done.
  final String description;

  /// What the person did, in their words (written when they submit).
  final String details;
  final String reference;
  final Map<String, int> outputs;
  final ReportStatus status;
  final String blocker;
  final TaskUrgency urgency;
  final DateTime? dueDate;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// When it was submitted (this device's time zone).
  final DateTime? submittedAt;

  /// Who gave this task to the person; null when they added it themselves.
  final int? assignedBy;
  final String assignedByName;
  final ReviewState review;
  final int? reviewedBy;
  final String reviewedByName;
  final DateTime? reviewedAt;
  final int commentCount;

  /// The reviewer's latest note (approved or returned).
  final String lastReviewNote;

  /// Saved on this device while offline; sent when the connection is back.
  /// A new one has a negative [id] until then.
  final bool pending;

  /// For a new task: this device's name for creating it, sent with every
  /// try, so the online database saves it once even if a reply was lost
  /// and it is sent again.
  final String? clientOp;

  /// Comes back every week or month (null: once).
  final TaskRepeat? repeat;

  /// The time on [dueDate] it's due by, in minutes after midnight (Kenya
  /// time). Null: by 5 pm, when its owner and whoever gave it are told if
  /// it hasn't been sent for review.
  final int? dueMinute;

  /// When its owner first opened it; null while a task given to them is
  /// still new.
  final DateTime? openedAt;

  /// Who pinned it to the top of their board.
  final List<int> pinnedBy;

  /// How many files are attached to it.
  final int fileCount;

  /// Its checklist, in order.
  final List<CheckItem> checklist;

  /// Off its owner's board until this day (Kenya time); null: not snoozed.
  final DateTime? snoozedUntil;

  /// Where its owner put it on their board (1 at the top); null: not
  /// placed, after the placed ones.
  final int? boardRank;

  /// Who approves or returns it: whoever gave it, else the head of the
  /// doer's department; null: management (anyone who sees every task).
  final int? reviewerId;
  final String reviewerName;

  /// The reviewer was picked here (or set to nobody), so it's sent with
  /// the save; otherwise the online database keeps or chooses it.
  final bool reviewerChosen;

  /// More reviewers after the first ([reviewerId]); any of them can
  /// approve or return it.
  final List<MentionPerson> moreReviewers;

  /// Every reviewer's id, the first one first.
  List<int> get reviewerIds => [
    ?reviewerId,
    for (final r in moreReviewers)
      if (r.id != reviewerId) r.id,
  ];

  /// [me] is one of its reviewers.
  bool isReviewer(int? me) => me != null && reviewerIds.contains(me);

  /// When the reviewer opened it after it was sent; from then it can't be
  /// taken back.
  final DateTime? reviewSeenAt;

  /// People asked to help on it: they see it on their week, tick its
  /// steps and join the conversation.
  final List<MentionPerson> helpers;

  /// Countries it's about, shown as flags: ids from [taskCountryIds], in
  /// that order.
  final List<String> countries;

  /// Revenue transactions linked to it (ids on the Revenue page). Linked
  /// and unlinked on their own, by people who see all transactions.
  final List<int> paymentIds;

  /// Records of the Tables page to link to a new task as it's saved. A
  /// saved task's own are read with it open (task_records.dart).
  final List<TaskRecordRef> newRecords;

  /// A visa task's client, visa and Drive folder; null: not a visa task.
  final TaskVisa? visa;

  /// The task it starts after (null: it doesn't wait for one).
  final TaskAfter? after;

  /// Its turn hasn't come: the one it starts after isn't finished. Nothing
  /// says it's late meanwhile.
  bool get startsLater => status.isOpen && (after?.waits ?? false);

  /// [me] was asked to help on it.
  bool isHelper(int? me) => me != null && helpers.any((h) => h.id == me);

  /// Checklist items ticked.
  int get checkedCount => checklist.where((i) => i.done).length;

  /// Snoozed past [today]: kept off its owner's board.
  bool isSnoozedOn(DateTime today) =>
      snoozedUntil != null && snoozedUntil!.isAfter(today);

  /// Waiting on someone else: who or what.
  bool get isWaiting => status == ReportStatus.waiting;

  /// 5 pm: when a task with a date and no time is due.
  static const defaultDueMinute = 17 * 60;

  /// Given to [me] by someone else and not opened yet.
  bool isNewFor(int? me) =>
      me != null &&
      userId == me &&
      isSaved &&
      assignedBy != null &&
      assignedBy != me &&
      openedAt == null &&
      review == ReviewState.none;

  bool isPinnedBy(int? me) => me != null && pinnedBy.contains(me);

  /// When it's due: [dueDate] at [dueMinute] (5 pm without one), as a
  /// time on the same clock as [dueDate]. Null without a date.
  DateTime? get dueAt {
    final d = dueDate;
    if (d == null) return null;
    final m = dueMinute ?? defaultDueMinute;
    return DateTime(d.year, d.month, d.day, m ~/ 60, m % 60);
  }

  bool get isAssigned => assignedBy != null || assignedByName.isNotEmpty;

  /// "#123", the number people quote.
  String get ref => id == null || id! < 0 ? '' : '#$id';

  /// Known to the online database (not only waiting on this device).
  bool get isSaved => id != null && id! > 0;

  /// On the person's list: not done yet, or done but returned to them.
  bool get isOpen => status.isOpen || review == ReviewState.returned;

  bool get isSubmitted => review == ReviewState.submitted;

  /// Open and due on [today].
  bool isDueToday(DateTime today) =>
      status.isOpen && !startsLater && dueDate != null && dueDate == today;

  /// Open and past its due date (on [today]).
  bool isOverdue(DateTime today) =>
      status.isOpen &&
      !startsLater &&
      dueDate != null &&
      dueDate!.isBefore(today);

  int get totalOutput => outputs.values.fold(0, (a, b) => a + b);

  factory ActivityReport.fromJson(Map<String, Object?> json) => ActivityReport(
    id: (json['id'] as num?)?.toInt(),
    userId: (json['user_id'] as num?)?.toInt(),
    userName: json['user_name'] as String? ?? '',
    departmentId: (json['department_id'] as num?)?.toInt(),
    departmentName: json['department_name'] as String? ?? '',
    date: _day(json['report_date']),
    description: json['description'] as String? ?? '',
    details: json['details'] as String? ?? '',
    reference: json['reference'] as String? ?? '',
    outputs: {
      for (final e in ((json['outputs'] as Map?) ?? const {}).entries)
        '${e.key}': (e.value as num).toInt(),
    },
    status: ReportStatus.fromCode(json['status'] as String?),
    blocker: json['blocker'] as String? ?? '',
    urgency: TaskUrgency.fromCode(json['urgency'] as String?),
    dueDate: _day(json['due_date']),
    createdAt: _date(json['created_at'])?.toLocal(),
    updatedAt: _date(json['updated_at'])?.toLocal(),
    submittedAt: _date(json['submitted_at'])?.toLocal(),
    assignedBy: (json['assigned_by'] as num?)?.toInt(),
    assignedByName: json['assigned_by_name'] as String? ?? '',
    review: ReviewState.fromCode(json['review'] as String?),
    reviewedBy: (json['reviewed_by'] as num?)?.toInt(),
    reviewedByName: json['reviewed_by_name'] as String? ?? '',
    reviewedAt: _date(json['reviewed_at'])?.toLocal(),
    commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
    lastReviewNote: json['last_review_note'] as String? ?? '',
    pending: json['pending'] as bool? ?? false,
    clientOp: json['client_op'] as String?,
    repeat: TaskRepeat.fromCode(json['repeat'] as String?),
    dueMinute: parseDueTime(json['due_time'] as String?),
    // Saved before 3.3.0 (no opened_at at all): counts as seen.
    openedAt: json.containsKey('opened_at')
        ? _date(json['opened_at'])?.toLocal()
        : DateTime.fromMillisecondsSinceEpoch(0),
    pinnedBy: [
      for (final v in (json['pinned_by'] as List?) ?? const [])
        (v as num).toInt(),
    ],
    fileCount: (json['file_count'] as num?)?.toInt() ?? 0,
    checklist: [
      for (final i in (json['checklist'] as List?) ?? const [])
        if (i is Map) CheckItem.fromJson(i.cast<String, Object?>()),
    ],
    snoozedUntil: _day(json['snoozed_until']),
    boardRank: (json['board_rank'] as num?)?.toInt(),
    reviewerId: (json['reviewer_id'] as num?)?.toInt(),
    reviewerName: json['reviewer_name'] as String? ?? '',
    moreReviewers: _moreReviewers(json),
    reviewSeenAt: _date(json['review_seen_at'])?.toLocal(),
    helpers: [
      for (final h in (json['collaborators'] as List?) ?? const [])
        if (h is Map && h['id'] is num)
          MentionPerson.fromJson(h.cast<String, Object?>()),
    ],
    countries: cleanCountries([
      for (final c in (json['countries'] as List?) ?? const []) '$c',
    ]),
    paymentIds: [
      for (final v in (json['payment_ids'] as List?) ?? const [])
        if (v is num) v.toInt(),
    ],
    newRecords: [
      for (final r in (json['records'] as List?) ?? const [])
        if (r is Map && r['table'] is num) TaskRecordRef.fromJson(r.cast()),
    ],
    visa: json['visa'] is Map
        ? TaskVisa.fromJson((json['visa'] as Map).cast<String, Object?>())
        : null,
    after: TaskAfter.fromJson(json['after']),
  );

  /// The reviewers after the first: named ones from the online database,
  /// else the ids saved with the task here.
  static List<MentionPerson> _moreReviewers(Map<String, Object?> json) {
    final first = (json['reviewer_id'] as num?)?.toInt();
    final named = json['reviewers'];
    if (named is List) {
      return [
        for (final r in named)
          if (r is Map && r['id'] is num && (r['id'] as num).toInt() != first)
            MentionPerson.fromJson(r.cast<String, Object?>()),
      ];
    }
    return [
      for (final v in (json['more_reviewers'] as List?) ?? const [])
        if (v is num && v.toInt() != first) MentionPerson(v.toInt(), '', ''),
    ];
  }

  /// "09:30" or "09:30:00" to minutes after midnight; null if empty or
  /// not a time.
  static int? parseDueTime(String? s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s ?? '');
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    return h * 60 + min;
  }

  /// Minutes after midnight as "09:30".
  static String dueTimeKey(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';

  /// The same shape the server sends, to keep a copy on this device.
  Map<String, Object?> toJson() => {
    'id': id,
    'user_id': userId,
    'user_name': userName,
    'department_id': departmentId,
    'department_name': departmentName,
    'report_date': date == null ? null : dateKey(date!),
    'description': description,
    'details': details,
    'reference': reference,
    'outputs': outputs,
    'status': status.code,
    'blocker': blocker,
    'urgency': urgency.code,
    'due_date': dueDate == null ? null : dateKey(dueDate!),
    'created_at': createdAt?.toUtc().toIso8601String(),
    'updated_at': updatedAt?.toUtc().toIso8601String(),
    'submitted_at': submittedAt?.toUtc().toIso8601String(),
    'assigned_by': assignedBy,
    'assigned_by_name': assignedByName,
    'review': review.code,
    'reviewed_by': reviewedBy,
    'reviewed_by_name': reviewedByName,
    'reviewed_at': reviewedAt?.toUtc().toIso8601String(),
    'comment_count': commentCount,
    'last_review_note': lastReviewNote,
    if (pending) 'pending': true,
    'client_op': ?clientOp,
    'repeat': ?repeat?.code,
    if (dueMinute != null) 'due_time': dueTimeKey(dueMinute!),
    'opened_at': openedAt?.toUtc().toIso8601String(),
    if (pinnedBy.isNotEmpty) 'pinned_by': pinnedBy,
    if (fileCount > 0) 'file_count': fileCount,
    if (checklist.isNotEmpty)
      'checklist': [for (final i in checklist) i.toJson()],
    if (snoozedUntil != null) 'snoozed_until': dateKey(snoozedUntil!),
    'board_rank': ?boardRank,
    'reviewer_id': ?reviewerId,
    if (reviewerName.isNotEmpty) 'reviewer_name': reviewerName,
    if (moreReviewers.isNotEmpty)
      'reviewers': [
        if (reviewerId != null) {'id': reviewerId, 'full_name': reviewerName},
        for (final r in moreReviewers) r.toJson(),
      ],
    'review_seen_at': ?reviewSeenAt?.toUtc().toIso8601String(),
    if (helpers.isNotEmpty)
      'collaborators': [for (final h in helpers) h.toJson()],
    if (countries.isNotEmpty) 'countries': countries,
    if (paymentIds.isNotEmpty) 'payment_ids': paymentIds,
    if (newRecords.isNotEmpty)
      'records': [for (final r in newRecords) r.toJson()],
    if (visa != null) 'visa': visa!.toJson(),
    'after': ?after?.toJson(),
  };

  ActivityReport copyWith({
    int? userId,
    String? description,
    String? details,
    String? reference,
    Map<String, int>? outputs,
    ReportStatus? status,
    String? blocker,
    TaskUrgency? urgency,
    Object? dueDate = _unset,
    int? id,
    int? departmentId,
    ReviewState? review,
    DateTime? date,
    DateTime? submittedAt,
    bool? pending,
    String? clientOp,
    Object? repeat = _unset,
    Object? dueMinute = _unset,
    DateTime? openedAt,
    List<int>? pinnedBy,
    List<CheckItem>? checklist,
    Object? snoozedUntil = _unset,
    Object? boardRank = _unset,
    Object? reviewerId = _unset,
    String? reviewerName,
    List<MentionPerson>? moreReviewers,
    List<MentionPerson>? helpers,
    List<String>? countries,
    List<int>? paymentIds,
    Object? visa = _unset,
  }) => ActivityReport(
    id: id ?? this.id,
    userId: userId ?? this.userId,
    userName: userName,
    departmentId: departmentId ?? this.departmentId,
    departmentName: departmentName,
    date: date ?? this.date,
    description: description ?? this.description,
    details: details ?? this.details,
    reference: reference ?? this.reference,
    outputs: outputs ?? this.outputs,
    status: status ?? this.status,
    blocker: blocker ?? this.blocker,
    urgency: urgency ?? this.urgency,
    dueDate: identical(dueDate, _unset) ? this.dueDate : dueDate as DateTime?,
    createdAt: createdAt,
    updatedAt: updatedAt,
    submittedAt: submittedAt ?? this.submittedAt,
    assignedBy: assignedBy,
    assignedByName: assignedByName,
    review: review ?? this.review,
    reviewedBy: reviewedBy,
    reviewedByName: reviewedByName,
    reviewedAt: reviewedAt,
    commentCount: commentCount,
    lastReviewNote: lastReviewNote,
    pending: pending ?? this.pending,
    clientOp: clientOp ?? this.clientOp,
    repeat: identical(repeat, _unset) ? this.repeat : repeat as TaskRepeat?,
    dueMinute: identical(dueMinute, _unset)
        ? this.dueMinute
        : dueMinute as int?,
    openedAt: openedAt ?? this.openedAt,
    pinnedBy: pinnedBy ?? this.pinnedBy,
    fileCount: fileCount,
    checklist: checklist ?? this.checklist,
    snoozedUntil: identical(snoozedUntil, _unset)
        ? this.snoozedUntil
        : snoozedUntil as DateTime?,
    boardRank: identical(boardRank, _unset)
        ? this.boardRank
        : boardRank as int?,
    reviewerId: identical(reviewerId, _unset)
        ? this.reviewerId
        : reviewerId as int?,
    reviewerName: reviewerName ?? this.reviewerName,
    reviewerChosen:
        reviewerChosen ||
        !identical(reviewerId, _unset) ||
        moreReviewers != null,
    moreReviewers: identical(reviewerId, _unset) || reviewerId != null
        ? moreReviewers ?? this.moreReviewers
        : const [],
    reviewSeenAt: reviewSeenAt,
    helpers: helpers ?? this.helpers,
    countries: countries == null ? this.countries : cleanCountries(countries),
    paymentIds: paymentIds ?? this.paymentIds,
    newRecords: newRecords,
    visa: identical(visa, _unset) ? this.visa : visa as TaskVisa?,
    after: after,
  );

  /// The same task with another status (one-tap status changes).
  ActivityReport withStatus(ReportStatus next) => copyWith(status: next);

  /// What is sent to save it. A task with [userId] set to someone else is
  /// assigned to them; [submit] marks it done and sends it for review,
  /// dated today by the server, or [doneOn] (the day it was done, when it
  /// was saved offline and sent later).
  ///
  /// Without its [steps], a saved task keeps those the online database has:
  /// a change to something else doesn't undo a tick made meanwhile.
  Map<String, Object?> toSaveJson({
    bool submit = false,
    String note = '',
    DateTime? doneOn,
    bool steps = true,
  }) => {
    if (isSaved) 'id': id,
    if (!isSaved) 'op': ?clientOp,
    'user_id': ?userId,
    'description': description.trim(),
    'details': details.trim(),
    'reference': reference.trim(),
    'outputs': outputs,
    'status': status.code,
    'blocker': blocker.trim(),
    'urgency': urgency.code,
    if (reviewerChosen) 'reviewer_id': reviewerId,
    if (reviewerChosen) 'reviewer_ids': reviewerIds,
    'due_date': dueDate == null ? null : dateKey(dueDate!),
    'due_time': dueDate == null || dueMinute == null
        ? null
        : dueTimeKey(dueMinute!),
    'repeat': repeat?.code,
    if (steps || !isSaved) 'checklist': [for (final i in checklist) i.toJson()],
    if (submit) 'submit': true,
    if (submit && note.trim().isNotEmpty) 'note': note.trim(),
    if (submit && doneOn != null) 'done_on': dateKey(doneOn),
    // A new task's helpers are sent with it; later, they're set on their own.
    if (!isSaved && helpers.isNotEmpty)
      'collaborators': [for (final h in helpers) h.id],
    // A new task's payments are linked as it's saved; later, on their own.
    if (!isSaved && paymentIds.isNotEmpty) 'payment_ids': paymentIds,
    if (!isSaved && newRecords.isNotEmpty)
      'records': [
        for (final r in newRecords) {'table': r.table, 'rec': r.rec},
      ],
    'countries': countries,
    // Kept by the server unless the task's owner or whoever gave it sends it.
    if (visa != null) 'visa': visa!.toSaveJson(),
  };
}

/// A revenue transaction linked to a task, as the Revenue page shows it.
class PaymentTaskLink {
  const PaymentTaskLink({
    required this.revenueId,
    required this.reportId,
    required this.description,
    this.userName = '',
    this.status = ReportStatus.toDo,
    this.review = ReviewState.none,
  });

  final int revenueId;
  final int reportId;
  final String description;
  final String userName;
  final ReportStatus status;
  final ReviewState review;

  factory PaymentTaskLink.fromJson(Map<String, Object?> json) =>
      PaymentTaskLink(
        revenueId: (json['revenue_id'] as num).toInt(),
        reportId: (json['report_id'] as num).toInt(),
        description: json['description'] as String? ?? '',
        userName: json['user_name'] as String? ?? '',
        status: ReportStatus.fromCode(json['status'] as String?),
        review: ReviewState.fromCode(json['review'] as String?),
      );
}

/// A file attached to a task (its contents are fetched when it's opened).
class ReportFile {
  const ReportFile({
    required this.id,
    required this.reportId,
    required this.name,
    required this.size,
    this.mime = 'application/octet-stream',
    this.userId,
    this.userName = '',
    this.createdAt,
    this.inDrive = false,
    this.driveId,
    this.linked = false,
    this.voiceMs,
    this.wave = const [],
    this.gone = false,
  });

  final int id;
  final int reportId;
  final String name;
  final int size;
  final String mime;
  final int? userId;
  final String userName;
  final DateTime? createdAt;

  /// Kept in the client's Google Drive folder (opened through Drive).
  final bool inDrive;

  /// The file's id in Google Drive (for "Open in Google Drive").
  final String? driveId;

  /// A file that was already in the office Drive, linked to the task
  /// rather than uploaded: it's opened from where it is.
  final bool linked;

  /// A voice message in the task's conversation: how long it is, and how
  /// loud it is along the way (0 to 100).
  final int? voiceMs;
  final List<int> wave;

  /// Cleared to make room in the online database: only its name is left.
  final bool gone;

  bool get isVoice => voiceMs != null;

  /// A photo this app can show.
  bool get isPhoto => !isVoice && isPhotoName(name);

  static bool isPhotoName(String name) => RegExp(
    r'\.(png|jpe?g|gif|webp|bmp)$',
    caseSensitive: false,
  ).hasMatch(name);

  /// "PDF", "XLSX": the ending of its name; "FILE" without a short one.
  String get ending {
    final m = RegExp(r'\.([A-Za-z0-9]{1,5})$').firstMatch(openName);
    return m == null ? 'FILE' : m.group(1)!.toUpperCase();
  }

  /// A Google Doc, Sheet or Slides file: it opens as a PDF.
  bool get isGoogleFile => mime.startsWith('application/vnd.google-apps.');

  /// The name it's opened or saved as ("Offer letter.pdf" for a Doc).
  String get openName =>
      isGoogleFile && !name.toLowerCase().endsWith('.pdf') ? '$name.pdf' : name;

  /// The file in Google Drive, in the browser; null when it isn't there.
  Uri? get driveUrl => driveId == null || driveId!.isEmpty
      ? null
      : Uri.https('drive.google.com', '/file/d/$driveId/view');

  factory ReportFile.fromJson(Map<String, Object?> j) => ReportFile(
    id: (j['id'] as num).toInt(),
    reportId: (j['report_id'] as num).toInt(),
    name: j['name'] as String? ?? 'file',
    size: (j['size'] as num?)?.toInt() ?? 0,
    mime: j['mime'] as String? ?? 'application/octet-stream',
    userId: (j['user_id'] as num?)?.toInt(),
    userName: j['user_name'] as String? ?? '',
    createdAt: _date(j['created_at'])?.toLocal(),
    inDrive: j['drive'] == true,
    driveId: j['drive_id'] as String?,
    linked: j['linked'] == true,
    gone: j['gone'] == true,
    voiceMs: (j['voice_ms'] as num?)?.toInt(),
    wave: [
      for (final v in (j['wave'] as List?) ?? const [])
        if (v is num) v.toInt(),
    ],
  );

  /// The largest file that can be attached: 10 MB.
  static const maxBytes = 10 * 1024 * 1024;

  /// The largest file that goes to Google Drive: 20 MB.
  static const maxDriveBytes = 20 * 1024 * 1024;

  /// "820 KB", "2.4 MB".
  String get sizeText => sizeWords(size);

  static String sizeWords(int size) {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).round()} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

/// One line in a task's timeline: a comment, or a submit / approve /
/// return (with the note that came with it).
enum CommentKind {
  comment('comment'),
  submitted('submitted'),
  approved('approved'),
  returned('returned'),

  /// The due date changed (the body says to what).
  dueChanged('due_changed'),

  /// Snoozed (the body says until when).
  snoozed('snoozed'),

  /// People asked to help, or no longer (the body names them).
  helpersAdded('helpers_added'),
  helpersRemoved('helpers_removed'),

  /// A group in the Inbox: made, renamed, someone added, taken out, made a
  /// manager or no longer one, gone (the body: its name, or theirs).
  groupMade('group_made'),
  groupRenamed('group_renamed'),
  groupAdded('group_added'),
  groupRemoved('group_removed'),
  groupManager('group_manager'),
  groupMember('group_member'),
  groupLeft('group_left');

  const CommentKind(this.code);
  final String code;

  static CommentKind fromCode(String? code) =>
      values.firstWhere((k) => k.code == code, orElse: () => comment);
}

class ReportComment {
  const ReportComment({
    required this.id,
    required this.body,
    required this.createdAt,
    this.kind = CommentKind.comment,
    this.userId,
    this.userName = '',
    this.parentId,
    this.reactions = const [],
    this.editedAt,
    this.deleted = false,
    this.deletedBy,
    this.forwarded = false,
    this.files = const [],
    this.link,
    this.card,
    this.poll,
    this.starred = false,
  });

  final int id;
  final String body;
  final DateTime createdAt;
  final CommentKind kind;
  final int? userId;
  final String userName;

  /// The message this one answers (null: not an answer).
  final int? parentId;

  /// Its reactions, in the set's order.
  final List<CommentReaction> reactions;

  /// When its words were last changed (null: never).
  final DateTime? editedAt;

  /// Its words and files are gone; that there was one still shows.
  final bool deleted;
  final int? deletedBy;

  /// Sent on from another task.
  final bool forwarded;

  /// Photos, files and voice messages sent with it.
  final List<ReportFile> files;

  /// The page its first link opens, once that's been read.
  final LinkPreview? link;

  /// Something of the app shared in it (the Inbox).
  final SharedCard? card;

  /// It asks something with answers to choose from; [body] is the question
  /// (the Inbox).
  final ChatPoll? poll;

  /// This person starred it (the Inbox).
  final bool starred;

  /// Something a person wrote (not a line saying what happened).
  bool get isMessage => kind == CommentKind.comment;

  ReportComment withReactions(List<CommentReaction> reactions) => ReportComment(
    id: id,
    body: body,
    createdAt: createdAt,
    kind: kind,
    userId: userId,
    userName: userName,
    parentId: parentId,
    reactions: reactions,
    editedAt: editedAt,
    deleted: deleted,
    deletedBy: deletedBy,
    forwarded: forwarded,
    files: files,
    link: link,
    card: card,
    poll: poll,
    starred: starred,
  );

  /// [me] reacted with [emoji].
  bool reacted(String emoji, int? me) => reactions.any(
    (r) => r.emoji == emoji && me != null && r.userIds.contains(me),
  );

  factory ReportComment.fromJson(Map<String, Object?> json) => ReportComment(
    id: (json['id'] as num).toInt(),
    body: json['body'] as String? ?? '',
    createdAt: _date(json['created_at'])!.toLocal(),
    kind: CommentKind.fromCode(json['kind'] as String?),
    userId: (json['user_id'] as num?)?.toInt(),
    userName: json['user_name'] as String? ?? '',
    parentId: (json['parent_id'] as num?)?.toInt(),
    reactions: [
      for (final r in (json['reactions'] as List?) ?? const [])
        if (r is Map) CommentReaction.fromJson(r.cast<String, Object?>()),
    ],
    editedAt: _date(json['edited_at'])?.toLocal(),
    deleted: json['deleted'] == true,
    deletedBy: (json['deleted_by'] as num?)?.toInt(),
    forwarded: json['forwarded'] == true,
    files: [
      for (final f in (json['files'] as List?) ?? const [])
        if (f is Map) ReportFile.fromJson(f.cast<String, Object?>()),
    ],
    link: json['link'] is Map
        ? LinkPreview.fromJson((json['link'] as Map).cast<String, Object?>())
        : null,
    card: json['card'] is Map
        ? SharedCard((json['card'] as Map).cast<String, Object?>())
        : null,
    poll: json['poll'] is Map
        ? ChatPoll.fromJson((json['poll'] as Map).cast<String, Object?>())
        : null,
    starred: json['starred'] == true,
  );
}

/// The page a link opens: its own title, line about it and picture (kept
/// by the server: this device never asks the site).
class LinkPreview {
  const LinkPreview({
    required this.url,
    required this.title,
    this.about = '',
    this.hasImage = false,
  });

  final String url;
  final String title;
  final String about;
  final bool hasImage;

  /// "example.com".
  String get site {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  factory LinkPreview.fromJson(Map<String, Object?> json) => LinkPreview(
    url: json['url'] as String? ?? '',
    title: json['title'] as String? ?? '',
    about: json['about'] as String? ?? '',
    hasImage: json['image'] == true,
  );
}

/// Someone on a task, and the last message they've seen.
class ChatPerson {
  const ChatPerson({
    required this.id,
    required this.name,
    this.upto = 0,
    int? got,
    this.username = '',
    this.manager = false,
    this.active = true,
    this.status,
  }) : got = got ?? upto;

  final int id;
  final String name;
  final int upto;

  /// The last message that has reached their app.
  final int got;

  /// In the Inbox: the name they're tagged with, whether they manage the
  /// group, and whether they still have an account.
  final String username;
  final bool manager;
  final bool active;

  /// What they said they're doing now (null: nothing).
  final PersonStatus? status;

  factory ChatPerson.fromJson(Map<String, Object?> json) => ChatPerson(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String? ?? '',
    upto: (json['upto'] as num?)?.toInt() ?? 0,
    got: (json['got'] as num?)?.toInt(),
    username: json['username'] as String? ?? '',
    manager: json['manager'] == true,
    active: json['active'] != false,
    status: PersonStatus.of(json['status']),
  );

  /// Those of [people] whom [me]'s messages are for: without the ones who no
  /// longer have an account, unless nobody else is there. (The database:
  /// private.chat_tick.)
  static List<ChatPerson> others(List<ChatPerson> people, int me) {
    final all = [
      for (final p in people)
        if (p.id != me) p,
    ];
    final here = [
      for (final p in all)
        if (p.active) p,
    ];
    return here.isEmpty ? all : here;
  }
}

/// A task's conversation as last read: its messages, who is on the task
/// and how far each has read, and who is typing.
class TaskChat {
  const TaskChat({
    this.stamp,
    this.messages = const [],
    this.upto = 0,
    this.people = const [],
    this.typing = const [],
    this.more = false,
    this.info,
  });

  /// Tells one state of the messages from another.
  final String? stamp;
  final List<ReportComment> messages;

  /// The last message the signed-in person has seen.
  final int upto;
  final List<ChatPerson> people;
  final List<ChatPerson> typing;

  /// There are older messages than these.
  final bool more;

  /// The chat itself, in the Inbox (null: a task's conversation).
  final ChatInfo? info;

  /// Messages from others that [me] hasn't seen.
  int unread(int me) => messages
      .where((m) => m.id > upto && m.isMessage && !m.deleted && m.userId != me)
      .length;

  /// [json] as the server answers; the messages of [before] when they
  /// haven't changed.
  factory TaskChat.fromJson(Map<String, Object?> json, [TaskChat? before]) {
    List<ChatPerson> people(Object? rows) => [
      for (final p in (rows as List?) ?? const [])
        ChatPerson.fromJson((p as Map).cast<String, Object?>()),
    ];
    return TaskChat(
      stamp: json['stamp'] as String?,
      messages: switch (json['messages']) {
        final List rows => [
          for (final r in rows)
            ReportComment.fromJson((r as Map).cast<String, Object?>()),
        ],
        _ => before?.messages ?? const [],
      },
      upto: (json['upto'] as num?)?.toInt() ?? 0,
      people: people(json['people']),
      typing: people(json['typing']),
      more: json['more'] == true,
      info: json['chat'] is Map
          ? ChatInfo.fromJson((json['chat'] as Map).cast<String, Object?>())
          : null,
    );
  }
}

/// One emoji on a comment, and who pressed it.
class CommentReaction {
  const CommentReaction({
    required this.emoji,
    this.userIds = const [],
    this.names = const [],
  });

  /// The reactions offered first, in order (any of the app's emoji can be
  /// one: widgets/emoji_sheet.dart).
  static const set = ['👍', '✅', '👀', '🎉', '❤️', '🙏'];

  final String emoji;
  final List<int> userIds;

  /// Their names, in the same order (blank when unknown).
  final List<String> names;

  int get count => userIds.length;

  factory CommentReaction.fromJson(Map<String, Object?> json) =>
      CommentReaction(
        emoji: json['emoji'] as String? ?? '',
        userIds: [
          for (final v in (json['user_ids'] as List?) ?? const [])
            if (v is num) v.toInt(),
        ],
        names: [
          for (final v in (json['names'] as List?) ?? const []) '${v ?? ''}',
        ],
      );
}

/// One person in the reports, for filters, compliance and assigning.
class ReportPerson {
  const ReportPerson({
    required this.id,
    required this.fullName,
    this.departmentId,
    this.active = true,
    this.staffId,
  });

  final int id;
  final String fullName;
  final int? departmentId;
  final bool active;

  /// Their name in the Weekly tracker, when the admin linked one.
  final int? staffId;

  factory ReportPerson.fromJson(Map<String, Object?> json) => ReportPerson(
    id: (json['id'] as num).toInt(),
    fullName: json['full_name'] as String,
    departmentId: (json['department_id'] as num?)?.toInt(),
    active: json['active'] as bool? ?? true,
    staffId: (json['staff_id'] as num?)?.toInt(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'full_name': fullName,
    'department_id': departmentId,
    'active': active,
    if (staffId != null) 'staff_id': staffId,
  };
}

/// What the Daily reports page needs to start.
class ReportsMeta {
  const ReportsMeta({
    required this.today,
    required this.myId,
    required this.myName,
    required this.myDepartmentId,
    required this.scope,
    required this.departments,
    required this.people,
    this.canAssign = false,
    this.mentionable = const [],
    this.heads = const {},
    this.deadlineMinute = defaultDeadline,
  });

  /// 17:30: when a day's report is due, unless the server says otherwise.
  static const defaultDeadline = 17 * 60 + 30;

  /// Today in Kenya, per the online database.
  final DateTime today;
  final int myId;
  final String myName;
  final int? myDepartmentId;
  final ReportScope scope;
  final List<Department> departments;
  final List<ReportPerson> people;

  /// Gives tasks to others (everyone, since 3.9.0).
  final bool canAssign;

  /// Everyone else who can be @mentioned in comments.
  final List<MentionPerson> mentionable;

  /// Each department's head (the first, when there are several).
  final Map<int, int> heads;

  /// When today's report is due, in minutes after midnight (Kenya time).
  final int deadlineMinute;

  /// Who a task gets as its reviewer when nobody picks one: whoever gave
  /// it, else the head of [owner]'s department; null: management (every
  /// task is reviewed).
  int? defaultReviewer({required int? owner, int? assignedBy}) {
    if (assignedBy != null && assignedBy != owner) return assignedBy;
    final dept = owner == myId ? myDepartmentId : person(owner)?.departmentId;
    final head = dept == null ? null : heads[dept];
    return head == owner ? null : head;
  }

  /// A name for [id]: from the people list, the mention list or "you".
  String nameOf(int? id) {
    if (id == null) return '';
    if (id == myId) return myName;
    return person(id)?.fullName ??
        mentionable.where((p) => p.id == id).firstOrNull?.fullName ??
        '';
  }

  Department? department(int? id) =>
      departments.where((d) => d.id == id).firstOrNull;

  Department? get myDepartment => department(myDepartmentId);

  /// Sees more than their own tasks (heads, managers, admins, director).
  bool get seesOthers => scope != ReportScope.own;

  /// Reviews other people's submitted work.
  bool get reviews => scope != ReportScope.own || canAssign;

  /// Everyone active who can be given work or asked to help, except
  /// [except], by name.
  List<MentionPerson> everyone({Set<int> except = const {}}) {
    final seen = <int>{...except};
    final all = <MentionPerson>[
      for (final p in people)
        if (p.active && seen.add(p.id)) MentionPerson(p.id, p.fullName, ''),
      for (final p in mentionable)
        if (seen.add(p.id)) p,
    ];
    return all..sort(
      (a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
    );
  }

  ReportPerson? person(int? id) => people.where((p) => p.id == id).firstOrNull;

  factory ReportsMeta.fromJson(Map<String, Object?> json) {
    final me = (json['me'] as Map).cast<String, Object?>();
    final scope = ReportScope.fromCode(me['scope'] as String?);
    return ReportsMeta(
      today: _day(json['today'])!,
      myId: (me['id'] as num).toInt(),
      myName: me['full_name'] as String? ?? '',
      myDepartmentId: (me['department_id'] as num?)?.toInt(),
      scope: scope,
      canAssign: me['can_assign'] as bool? ?? scope != ReportScope.own,
      departments: [
        for (final d in (json['departments'] as List? ?? const []))
          Department.fromJson((d as Map).cast<String, Object?>()),
      ],
      people: [
        for (final p in (json['people'] as List? ?? const []))
          ReportPerson.fromJson((p as Map).cast<String, Object?>()),
      ],
      mentionable: [
        for (final p in (json['mentionable'] as List? ?? const []))
          MentionPerson.fromJson((p as Map).cast<String, Object?>()),
      ],
      heads: {
        for (final h in (json['heads'] as List? ?? const []).reversed)
          if (h is Map && h['department_id'] is num && h['id'] is num)
            (h['department_id'] as num).toInt(): (h['id'] as num).toInt(),
      },
      deadlineMinute:
          ActivityReport.parseDueTime(json['deadline'] as String?) ??
          defaultDeadline,
    );
  }

  Map<String, Object?> toJson() => {
    'today': dateKey(today),
    'me': {
      'id': myId,
      'full_name': myName,
      'department_id': myDepartmentId,
      'scope': scope.name,
      'can_assign': canAssign,
    },
    'departments': [for (final d in departments) d.toJson()],
    'people': [for (final p in people) p.toJson()],
    'mentionable': [for (final p in mentionable) p.toJson()],
    'heads': [
      for (final e in heads.entries) {'id': e.value, 'department_id': e.key},
    ],
    'deadline': ActivityReport.dueTimeKey(deadlineMinute),
  };
}

/// The small counts the app shows as badges (polled about once a minute).
class ReportBadge {
  const ReportBadge({
    this.unread = 0,
    this.latest,
    this.toReview = 0,
    this.submittedToday = false,
    this.needsReport = false,
    this.messages = 0,
    this.inbox = 0,
    this.tasks = const {},
  });

  /// Notifications not read yet, without those about messages.
  final int unread;

  /// Unread ones about messages, and chats with something new: the Inbox
  /// has a number of its own.
  final int messages;
  final int inbox;

  /// How many of [unread] are about each task (by its number): shown on the
  /// task until it's opened.
  final Map<int, int> tasks;

  /// The newest unread one's number, 0 for none: goes up with each new one,
  /// also when others are read meanwhile. Null: an older online database.
  final int? latest;

  /// Whether something new came since [before]. [unread] alone would miss
  /// one that came as another was read.
  bool newSince(ReportBadge before) => latest != null && before.latest != null
      ? latest! > before.latest!
      : unread > before.unread;

  /// Whether something other than a message came since [before], or the work
  /// waiting for review changed: tasks and leave are read again.
  bool workSince(ReportBadge before) =>
      toReview != before.toReview ||
      newSince(before) &&
          !(messages > before.messages && unread == before.unread);

  /// The same, with one chat fewer that has something new.
  ReportBadge withChatRead() => ReportBadge(
    unread: unread,
    latest: latest,
    toReview: toReview,
    submittedToday: submittedToday,
    needsReport: needsReport,
    messages: messages,
    inbox: inbox > 0 ? inbox - 1 : 0,
    tasks: tasks,
  );

  /// The same, with task [id] opened: nothing about it is new.
  ReportBadge withTaskOpened(int id) => ReportBadge(
    unread: max(0, unread - (tasks[id] ?? 0)),
    latest: latest,
    toReview: toReview,
    submittedToday: submittedToday,
    needsReport: needsReport,
    messages: messages,
    inbox: inbox,
    tasks: {...tasks}..remove(id),
  );

  /// The same, with [count] unread.
  ReportBadge withUnread(int count) => ReportBadge(
    unread: count,
    latest: latest,
    toReview: toReview,
    submittedToday: submittedToday,
    needsReport: needsReport,
    messages: messages,
    inbox: inbox,
    tasks: count == 0 ? const {} : tasks,
  );

  /// Submitted work waiting for this person to review.
  final int toReview;
  final bool submittedToday;

  /// Has a department, so is expected to submit daily.
  final bool needsReport;

  /// The number on the Daily reports menu item.
  int get count => unread + toReview;

  factory ReportBadge.fromJson(Map<String, Object?> json) => ReportBadge(
    unread:
        ((json['unread'] as num?)?.toInt() ?? 0) -
        ((json['messages'] as num?)?.toInt() ?? 0),
    messages: (json['messages'] as num?)?.toInt() ?? 0,
    inbox: (json['inbox'] as num?)?.toInt() ?? 0,
    latest: (json['latest'] as num?)?.toInt(),
    toReview: (json['to_review'] as num?)?.toInt() ?? 0,
    submittedToday: json['submitted_today'] as bool? ?? false,
    needsReport: json['needs_report'] as bool? ?? false,
    tasks: {
      for (final MapEntry(:key, :value)
          in (json['tasks'] as Map? ?? const {}).entries)
        if ((int.tryParse('$key'), value) case (final id?, final num n))
          id: n.toInt(),
    },
  );

  Map<String, Object?> toJson() => {
    // As the server says it: all of them.
    'unread': unread + messages,
    'messages': messages,
    'inbox': inbox,
    'latest': ?latest,
    'to_review': toReview,
    'submitted_today': submittedToday,
    'needs_report': needsReport,
    if (tasks.isNotEmpty)
      'tasks': {for (final e in tasks.entries) '${e.key}': e.value},
  };

  /// The same counts are the same badge: checked every minute, it only
  /// redraws the menu when one changed.
  @override
  bool operator ==(Object other) =>
      other is ReportBadge &&
      other.unread == unread &&
      other.messages == messages &&
      other.inbox == inbox &&
      other.latest == latest &&
      other.toReview == toReview &&
      other.submittedToday == submittedToday &&
      other.needsReport == needsReport &&
      mapEquals(other.tasks, tasks);

  @override
  int get hashCode => Object.hash(
    unread,
    messages,
    inbox,
    latest,
    toReview,
    submittedToday,
    needsReport,
    Object.hashAllUnordered([
      for (final e in tasks.entries) Object.hash(e.key, e.value),
    ]),
  );
}

/// [title] with the part of the app it's from in front.
String placed(String place, String title) =>
    place.isEmpty ? title : '$place: $title';

class ReportNotification {
  const ReportNotification({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.reportId,
    this.body = '',
    this.read = false,
    this.actorName = '',
    this.task = '',
    this.urgency,
    this.report,
    this.studentId,
    this._code,
    this.ownTitle = '',
    this.link = '',
    this._popsUp,
  });

  final int id;
  final NotificationKind kind;

  /// The server's name for the kind ([kind] is `other` for one this
  /// version doesn't know).
  String get code => _code ?? kind.code;
  final String? _code;

  /// The title the server wrote (empty: worded by its kind).
  final String ownTitle;

  /// Where a tap goes, a sahub:// link (empty: by its kind).
  final String link;

  /// Shown on a phone or computer straight away, unless switched off.
  bool get popsUp => _popsUp ?? kind.popsUp;
  final bool? _popsUp;

  /// The student a follow-up or document reminder is about.
  final String? studentId;
  final DateTime createdAt;
  final int? reportId;
  final String body;
  final bool read;
  final String actorName;

  /// The task's title now (empty when it was deleted).
  final String task;
  final TaskUrgency? urgency;

  /// The task as it is now, to open at once (null when deleted or no
  /// longer visible).
  final ActivityReport? report;

  /// Someone wrote @you: in a task, or in a comment on a record.
  bool get mentionsYou =>
      kind == NotificationKind.mention ||
      // (The server's title says which of the two it is.)
      kind == NotificationKind.gridComment &&
          ownTitle.contains(' mentioned you ');

  /// One line: who did what (the task's title is in [detail]).
  String get title {
    if (ownTitle.isNotEmpty) return ownTitle;
    final who = actorName.isEmpty ? 'Someone' : actorName;
    return switch (kind) {
      NotificationKind.assigned =>
        body.startsWith('Updated: ')
            ? '$who updated a task for you'
            : body.startsWith('Helping: ')
            ? '$who asked you to help on a task'
            : '$who assigned you a task',
      NotificationKind.reassigned => '$who gave your task to someone else',
      NotificationKind.submitted => '$who sent a task for your review',
      NotificationKind.approved => '$who approved your task',
      NotificationKind.returned => '$who returned your task',
      NotificationKind.comment => '$who commented on a task',
      NotificationKind.blocked => '$who is blocked on a task',
      NotificationKind.dueToday => 'A task is due today',
      NotificationKind.overdue =>
        body.startsWith('Not sent')
            ? 'Your task is past its due time'
            : 'A task you gave is past its due time',
      NotificationKind.reminder => 'Daily report reminder',
      NotificationKind.mention =>
        body.startsWith('Details: ') || body.startsWith('Checklist: ')
            ? '$who mentioned you in a task'
            : '$who mentioned you in a comment',
      NotificationKind.followUp => 'Students to follow up',
      NotificationKind.docExpiry => 'A client’s document expires soon',
      NotificationKind.offerWait => 'An offer letter is late',
      NotificationKind.digest => 'Your morning summary',
      NotificationKind.leaveRequest =>
        body.startsWith('Cancelled: ')
            ? '$who cancelled their leave'
            : '$who asked for leave',
      NotificationKind.leaveDecision =>
        body.startsWith('Declined: ')
            ? '$who declined your leave'
            : '$who approved your leave',
      // (The server words these.)
      NotificationKind.gridComment => '$who commented on a record',
      NotificationKind.gridFollow => 'A record you follow changed',
      NotificationKind.message => '$who sent you a message',
      NotificationKind.newDevice =>
        'Your account was signed in on a new device',
      NotificationKind.appError => 'A problem in the app',
      NotificationKind.appNote => '$who wrote what could be better',
      NotificationKind.other => 'New in S&A Hub',
    };
  }

  /// Where in the app it came from ("Inbox", "Tasks"…); empty for what
  /// belongs to no page.
  String get place => switch (kind.topic) {
    NotificationTopic.tasks => 'Tasks',
    NotificationTopic.students => 'Students',
    NotificationTopic.leave => 'Leave',
    NotificationTopic.tables => 'Tables',
    // (Also a kind newer than this version, by where it leads.)
    NotificationTopic.other =>
      kind == NotificationKind.message || link.startsWith('sahub://chat/')
          ? 'Inbox'
          : link.startsWith('sahub://table/')
          ? 'Tables'
          : '',
  };

  /// As Windows and Android show it, where nothing else says where it's
  /// from: "Inbox: Ellis · Visa team". push-sender words them the same.
  String get placedTitle => placed(place, title);

  /// The same notification, read.
  ReportNotification asRead() => ReportNotification(
    id: id,
    kind: kind,
    createdAt: createdAt,
    reportId: reportId,
    body: body,
    read: true,
    actorName: actorName,
    task: task,
    urgency: urgency,
    report: report,
    studentId: studentId,
    code: _code,
    ownTitle: ownTitle,
    link: link,
    popsUp: _popsUp,
  );

  /// What the server puts before the text to say which case it is; the
  /// title says that already.
  static final _lead = RegExp(r'^(Updated|Helping|Details|Checklist): ');

  /// The detail under the title: the note or comment, else the task.
  String get detail {
    if (ownTitle.isNotEmpty || kind == NotificationKind.other) return body;
    // Leave: what and when ("Annual leave, 4 Jan – 8 Jan 2027…").
    if (kind == NotificationKind.leaveRequest ||
        kind == NotificationKind.leaveDecision) {
      return body.replaceFirst(RegExp(r'^(Cancelled|Approved|Declined): '), '');
    }
    final text = body.replaceFirst(_lead, '');
    switch (kind) {
      case NotificationKind.reminder ||
          NotificationKind.overdue ||
          NotificationKind.digest:
        return body.isEmpty ? task : body;
      case NotificationKind.returned ||
          NotificationKind.comment ||
          NotificationKind.blocked ||
          NotificationKind.approved ||
          NotificationKind.mention:
        // (Without its task, the server gives the text as the task too.)
        if (text.isEmpty) return task;
        return task.isEmpty || task == body ? text : '“$task”: $text';
      default:
        return task.isEmpty || task == body ? text : task;
    }
  }

  factory ReportNotification.fromJson(Map<String, Object?> json) =>
      ReportNotification(
        id: (json['id'] as num).toInt(),
        kind: NotificationKind.fromCode(json['kind'] as String?),
        createdAt: _date(json['created_at'])!.toLocal(),
        reportId: (json['report_id'] as num?)?.toInt(),
        body: json['body'] as String? ?? '',
        read: json['read'] as bool? ?? false,
        actorName: json['actor_name'] as String? ?? '',
        task: json['task'] as String? ?? '',
        urgency: json['urgency'] == null
            ? null
            : TaskUrgency.fromCode(json['urgency'] as String?),
        report: json['report'] is Map
            ? ActivityReport.fromJson(
                (json['report'] as Map).cast<String, Object?>(),
              )
            : null,
        studentId: json['student_id'] as String?,
        code: json['kind'] as String?,
        ownTitle: json['title'] as String? ?? '',
        link: json['link'] as String? ?? '',
        popsUp: json['pops_up'] as bool?,
      );
}

/// One department's figures for a period.
class DepartmentSummary {
  const DepartmentSummary({
    required this.id,
    required this.name,
    required this.activities,
    required this.completed,
    required this.open,
    required this.blocked,
    required this.awaiting,
    required this.people,
    required this.outputs,
  });

  final int id;
  final String name;

  /// Submitted in the period.
  final int activities;

  /// Approved, of those.
  final int completed;

  /// Not done yet (any date).
  final int open;
  final int blocked;

  /// Waiting for review.
  final int awaiting;
  final int people;
  final Map<String, int> outputs;

  factory DepartmentSummary.fromJson(Map<String, Object?> json) =>
      DepartmentSummary(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        activities: (json['activities'] as num?)?.toInt() ?? 0,
        completed: (json['completed'] as num?)?.toInt() ?? 0,
        open: (json['open'] as num?)?.toInt() ?? 0,
        blocked: (json['blocked'] as num?)?.toInt() ?? 0,
        awaiting: (json['awaiting'] as num?)?.toInt() ?? 0,
        people: (json['people'] as num?)?.toInt() ?? 0,
        outputs: {
          for (final e in ((json['outputs'] as Map?) ?? const {}).entries)
            '${e.key}': (e.value as num).toInt(),
        },
      );
}

/// Whether one person has been submitting reports.
class ComplianceRow {
  const ComplianceRow({
    required this.id,
    required this.fullName,
    required this.departmentName,
    required this.daysSubmitted,
    required this.entries,
    required this.submittedToday,
    this.open = 0,
    this.lastDate,
    this.offToday = false,
    this.remindedToday = false,
  });

  final int id;
  final String fullName;
  final String departmentName;
  final int daysSubmitted;
  final int entries;
  final bool submittedToday;

  /// Off today in the Tracker: not chased for a report.
  final bool offToday;

  /// Already reminded today (by someone, from Who has reported).
  final bool remindedToday;

  /// Expected to report today and hasn't yet.
  bool get missingToday => !submittedToday && !offToday;

  /// Tasks on their list now.
  final int open;
  final DateTime? lastDate;

  factory ComplianceRow.fromJson(Map<String, Object?> json) => ComplianceRow(
    id: (json['id'] as num).toInt(),
    fullName: json['full_name'] as String,
    departmentName: json['department_name'] as String? ?? '',
    daysSubmitted: (json['days_submitted'] as num?)?.toInt() ?? 0,
    entries: (json['entries'] as num?)?.toInt() ?? 0,
    submittedToday: json['submitted_today'] as bool? ?? false,
    open: (json['open'] as num?)?.toInt() ?? 0,
    lastDate: _day(json['last_date']),
    offToday: json['off_today'] as bool? ?? false,
    remindedToday: json['reminded_today'] as bool? ?? false,
  );
}

/// The team figures for a period.
class ReportSummary {
  const ReportSummary({
    required this.from,
    required this.to,
    required this.today,
    required this.workingDays,
    required this.status,
    required this.review,
    required this.departments,
    required this.compliance,
    required this.overdue,
    required this.attention,
  });

  final DateTime from;
  final DateTime to;
  final DateTime today;

  /// Monday–Friday in the period, up to today.
  final int workingDays;

  /// Open tasks now by status, plus Done for the ones submitted in the
  /// period.
  final Map<ReportStatus, int> status;

  /// Tasks submitted in the period, by where they are in review.
  final Map<ReviewState, int> review;
  final List<DepartmentSummary> departments;
  final List<ComplianceRow> compliance;
  final List<ActivityReport> overdue;

  /// Blocked, returned, or urgent and not done.
  final List<ActivityReport> attention;

  int count(ReportStatus s) => status[s] ?? 0;
  int reviewed(ReviewState r) => review[r] ?? 0;

  /// Submitted in the period.
  int get submitted => review.values.fold(0, (a, b) => a + b);

  /// Not done yet.
  int get open => [
    for (final s in ReportStatus.values)
      if (s.isOpen) count(s),
  ].fold(0, (a, b) => a + b);

  factory ReportSummary.fromJson(Map<String, Object?> json) {
    List<ActivityReport> reports(Object? list) => [
      for (final r in (list as List? ?? const []))
        ActivityReport.fromJson((r as Map).cast<String, Object?>()),
    ];
    return ReportSummary(
      from: _day(json['from'])!,
      to: _day(json['to'])!,
      today: _day(json['today'])!,
      workingDays: (json['working_days'] as num?)?.toInt() ?? 0,
      status: {
        for (final e in ((json['status'] as Map?) ?? const {}).entries)
          ReportStatus.fromCode('${e.key}'): (e.value as num).toInt(),
      },
      review: {
        for (final e in ((json['review'] as Map?) ?? const {}).entries)
          ReviewState.fromCode('${e.key}'): (e.value as num).toInt(),
      },
      departments: [
        for (final d in (json['departments'] as List? ?? const []))
          DepartmentSummary.fromJson((d as Map).cast<String, Object?>()),
      ],
      compliance: [
        for (final c in (json['compliance'] as List? ?? const []))
          ComplianceRow.fromJson((c as Map).cast<String, Object?>()),
      ],
      overdue: reports(json['overdue']),
      attention: reports(json['attention']),
    );
  }
}

/// The filter for listing tasks.
class ReportFilter {
  const ReportFilter({
    this.from,
    this.to,
    this.departmentId,
    this.userId,
    this.statuses,
    this.reviews,
    this.urgency,
    this.openOnly = false,
    this.overdueOnly = false,
    this.assignedByMe = false,
    this.toReview = false,
    this.reviewedByMe = false,
    this.oversee = false,
    this.search,
    this.limit,
  });

  /// Submitted on or after (tasks not submitted have no date).
  final DateTime? from;
  final DateTime? to;
  final int? departmentId;
  final int? userId;
  final List<ReportStatus>? statuses;
  final List<ReviewState>? reviews;
  final TaskUrgency? urgency;
  final bool openOnly;
  final bool overdueOnly;
  final bool assignedByMe;

  /// Submitted and waiting for this person to review.
  final bool toReview;
  final bool reviewedByMe;

  /// Only others' tasks this person gave them or reviews (the team board
  /// of someone who sees just their own work).
  final bool oversee;

  /// Words in the title, details, people or department, or "#123".
  final String? search;
  final int? limit;

  Map<String, Object?> toJson() => {
    if (from != null) 'from': dateKey(from!),
    if (to != null) 'to': dateKey(to!),
    'department_id': ?departmentId,
    'user_id': ?userId,
    if (statuses != null) 'statuses': [for (final s in statuses!) s.code],
    if (reviews != null) 'reviews': [for (final r in reviews!) r.code],
    if (urgency != null) 'urgency': urgency!.code,
    if (openOnly) 'open_only': true,
    if (overdueOnly) 'overdue_only': true,
    if (assignedByMe) 'assigned_by_me': true,
    if (toReview) 'to_review': true,
    if (reviewedByMe) 'reviewed_by_me': true,
    if (oversee) 'oversee': true,
    if (search != null && search!.trim().isNotEmpty) 'search': search!.trim(),
    'limit': ?limit,
  };
}

/// The students a task is about: in Applications and in Student tracker,
/// any number of each. Kept in the task's one reference text
/// ("Applications: Brian Sample · Student tracker: Doreen Kiptoo · Ben
/// Mwangi"), so search, exports and the AI summary read it as before.
class TaskRefs {
  const TaskRefs({this.applications = const [], this.trackers = const []});

  /// Reads "Applications: A · B · Student tracker: C · D": each name
  /// belongs to the label before it. Older free text counts as an
  /// application.
  factory TaskRefs.parse(String text) {
    final applications = <String>[];
    final trackers = <String>[];
    var into = applications;
    for (final part in text.split(_sep)) {
      var t = part.trim();
      if (t.startsWith(_app)) {
        into = applications;
        t = t.substring(_app.length).trim();
      } else if (t.startsWith(_tracker)) {
        into = trackers;
        t = t.substring(_tracker.length).trim();
      }
      if (t.isNotEmpty && !into.contains(t)) into.add(t);
    }
    return TaskRefs(applications: applications, trackers: trackers);
  }

  static const _app = 'Applications:';
  static const _tracker = 'Student tracker:';
  static const _sep = ' · ';

  /// Students in Applications.
  final List<String> applications;

  /// Students in Student tracker.
  final List<String> trackers;

  bool get isEmpty => applications.isEmpty && trackers.isEmpty;

  /// Every student named, tracker ones first, each once.
  List<String> get names => {...trackers, ...applications}.toList();

  /// "Ben Mwangi", "Ben Mwangi +2" (for a card).
  String get short {
    final all = names;
    if (all.isEmpty) return '';
    return all.length == 1 ? all.single : '${all.first} +${all.length - 1}';
  }

  TaskRefs removing(String name, {required bool tracker}) => TaskRefs(
    applications: tracker
        ? applications
        : [...applications.where((a) => a != name)],
    trackers: tracker ? [...trackers.where((t) => t != name)] : trackers,
  );

  /// What is saved.
  String get text => [
    if (applications.isNotEmpty) '$_app ${applications.join(_sep)}',
    if (trackers.isNotEmpty) '$_tracker ${trackers.join(_sep)}',
  ].join(_sep);
}

/// One person's week (report_week_summary): what was given, sent,
/// approved and returned that week; what's open, waiting, blocked and
/// late now.
class WeekSummaryRow {
  const WeekSummaryRow({
    required this.userId,
    required this.name,
    this.departmentName = '',
    this.given = 0,
    this.added = 0,
    this.sent = 0,
    this.onTime = 0,
    this.approved = 0,
    this.returned = 0,
    this.open = 0,
    this.waiting = 0,
    this.blocked = 0,
    this.late = 0,
    this.lateTasks = const [],
  });

  final int userId;
  final String name;
  final String departmentName;
  final int given;
  final int added;
  final int sent;

  /// Of [sent], how many by their due time (or with no due date).
  final int onTime;
  final int approved;
  final int returned;
  final int open;
  final int waiting;
  final int blocked;
  final int late;

  /// The first few late tasks: id, title and due date.
  final List<(int, String, DateTime?)> lateTasks;

  /// Sent by the due time, of all sent: null when nothing was sent.
  double? get onTimeRate => sent == 0 ? null : onTime / sent;

  /// Nothing happened and nothing is open.
  bool get isQuiet => given + added + sent + approved + returned + open == 0;

  factory WeekSummaryRow.fromJson(Map<String, Object?> j) {
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return WeekSummaryRow(
      userId: n('user_id'),
      name: j['name'] as String? ?? '',
      departmentName: j['department_name'] as String? ?? '',
      given: n('given'),
      added: n('added'),
      sent: n('sent'),
      onTime: n('on_time'),
      approved: n('approved'),
      returned: n('returned'),
      open: n('open'),
      waiting: n('waiting'),
      blocked: n('blocked'),
      late: n('late'),
      lateTasks: [
        for (final t in (j['late_titles'] as List?) ?? const [])
          if (t is Map)
            (
              (t['id'] as num).toInt(),
              t['title'] as String? ?? '',
              _day(t['due_date']),
            ),
      ],
    );
  }
}

/// A record of the Tables page, with what it and its table are called.
class TaskRecordRef {
  const TaskRecordRef({
    required this.table,
    required this.rec,
    this.name = '',
    this.tableName = '',
  });

  final int table;
  final String rec;
  final String name;
  final String tableName;

  factory TaskRecordRef.fromJson(Map<String, Object?> j) => TaskRecordRef(
    table: (j['table'] as num).toInt(),
    rec: '${j['rec']}',
    name: '${j['name'] ?? ''}',
    tableName: '${j['table_name'] ?? ''}',
  );

  Map<String, Object?> toJson() => {
    'table': table,
    'rec': rec,
    'name': name,
    'table_name': tableName,
  };

  /// The same record, whatever it was called when it was chosen.
  @override
  bool operator ==(Object other) =>
      other is TaskRecordRef && other.table == table && other.rec == rec;

  @override
  int get hashCode => Object.hash(table, rec);
}
