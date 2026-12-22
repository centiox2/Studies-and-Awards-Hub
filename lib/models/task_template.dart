/// Task templates: a task kept to start new ones from.
///
/// Everyone keeps their own; admins and department heads can also share
/// one with a department or the whole office. Kept only online.
library;

import 'daily_report.dart';

/// Who a template is shared with.
enum TemplateScope {
  mine('mine', 'Only me'),
  department('department', 'Department'),
  office('office', 'Whole office');

  const TemplateScope(this.code, this.label);
  final String code;
  final String label;

  static TemplateScope fromCode(String? code) =>
      values.firstWhere((s) => s.code == code, orElse: () => mine);
}

/// What a template fills in on the task form.
class TemplateBody {
  const TemplateBody({
    this.title = '',
    this.details = '',
    this.checklist = const [],
    this.urgency = TaskUrgency.normal,
    this.people = const [],
    this.helpers = const [],
    this.dueDays,
    this.dueMinute,
    this.repeat,
  });

  final String title;
  final String details;

  /// The checklist's lines, in order.
  final List<String> checklist;
  final TaskUrgency urgency;

  /// Who it's for (Assign a task).
  final List<int> people;

  /// Who is asked to help (a task of one's own).
  final List<int> helpers;

  /// Due so many days after the day it's used (0: that day); null: no due
  /// day.
  final int? dueDays;

  /// The time on that day, in minutes after midnight; null: the usual.
  final int? dueMinute;
  final TaskRepeat? repeat;

  /// The most checklist lines, people and helpers kept (as online).
  static const maxSteps = 50;
  static const maxPeople = 20;
  static const maxHelpers = 10;

  /// The furthest a due day may be.
  static const maxDueDays = 365;

  /// The due day for a template used on [today].
  DateTime? dueOn(DateTime today) => dueDays == null
      ? null
      : DateTime(today.year, today.month, today.day + dueDays!);

  /// "Due in 2 days at 10:00", "Due the same day", or ''.
  String get dueText {
    final d = dueDays;
    if (d == null) return '';
    final day = switch (d) {
      0 => 'Due the same day',
      1 => 'Due the next day',
      _ => 'Due in $d days',
    };
    final m = dueMinute;
    if (m == null) return day;
    final hh = (m ~/ 60).toString().padLeft(2, '0');
    final mm = (m % 60).toString().padLeft(2, '0');
    return '$day at $hh:$mm';
  }

  static List<int> _ids(Object? v) => [
    for (final x in (v as List?) ?? const [])
      if (x is num) x.toInt(),
  ];

  factory TemplateBody.fromJson(Map<String, Object?> json) => TemplateBody(
    title: json['title'] as String? ?? '',
    details: json['details'] as String? ?? '',
    checklist: [
      for (final s in (json['checklist'] as List?) ?? const [])
        if (s is String && s.trim().isNotEmpty) s,
    ],
    urgency: TaskUrgency.fromCode(json['urgency'] as String?),
    people: _ids(json['people']),
    helpers: _ids(json['helpers']),
    dueDays: (json['due_days'] as num?)?.toInt(),
    dueMinute: (json['due_minute'] as num?)?.toInt(),
    repeat: TaskRepeat.fromCode(json['repeat'] as String?),
  );

  Map<String, Object?> toJson() => {
    'title': title.trim(),
    'details': details.trim(),
    'checklist': [
      for (final s in checklist.take(maxSteps))
        if (s.trim().isNotEmpty) s.trim(),
    ],
    'urgency': urgency.code,
    'people': people.take(maxPeople).toList(),
    'helpers': helpers.take(maxHelpers).toList(),
    'due_days': dueDays,
    'due_minute': dueDays == null ? null : dueMinute,
    'repeat': repeat?.code,
  };
}

class TaskTemplate {
  const TaskTemplate({
    required this.id,
    required this.name,
    this.scope = TemplateScope.mine,
    this.departmentId,
    this.departmentName = '',
    this.ownerId,
    this.ownerName = '',
    this.mine = true,
    this.canEdit = true,
    this.body = const TemplateBody(),
    this.updatedAt,
  });

  final int id;
  final String name;
  final TemplateScope scope;
  final int? departmentId;
  final String departmentName;
  final int? ownerId;
  final String ownerName;

  /// The caller made it.
  final bool mine;

  /// The caller may rename, change, share or delete it (its owner, or an
  /// admin).
  final bool canEdit;
  final TemplateBody body;
  final DateTime? updatedAt;

  /// The longest name.
  static const maxName = 80;

  /// The most templates one person keeps.
  static const maxPerPerson = 100;

  /// "Only me", "Admissions", "Whole office".
  String get sharedWith => switch (scope) {
    TemplateScope.mine => 'Only me',
    TemplateScope.department =>
      departmentName.isEmpty ? 'Department' : departmentName,
    TemplateScope.office => 'Whole office',
  };

  factory TaskTemplate.fromJson(Map<String, Object?> json) => TaskTemplate(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String? ?? '',
    scope: TemplateScope.fromCode(json['scope'] as String?),
    departmentId: (json['department_id'] as num?)?.toInt(),
    departmentName: json['department_name'] as String? ?? '',
    ownerId: (json['owner_id'] as num?)?.toInt(),
    ownerName: json['owner_name'] as String? ?? '',
    mine: json['mine'] as bool? ?? false,
    canEdit: json['can_edit'] as bool? ?? false,
    body: json['body'] is Map
        ? TemplateBody.fromJson((json['body'] as Map).cast<String, Object?>())
        : const TemplateBody(),
    updatedAt: DateTime.tryParse('${json['updated_at'] ?? ''}')?.toLocal(),
  );
}

/// Every template one may use, and whether one may share.
class TemplateList {
  const TemplateList({
    this.templates = const [],
    this.admin = false,
    this.canShare = false,
    this.departmentId,
  });

  final List<TaskTemplate> templates;
  final bool admin;
  final bool canShare;
  final int? departmentId;

  List<TaskTemplate> get mine => [
    for (final t in templates)
      if (t.mine) t,
  ];

  /// Shared with a department (not one's own).
  List<TaskTemplate> get department => [
    for (final t in templates)
      if (!t.mine && t.scope == TemplateScope.department) t,
  ];

  /// Shared with the whole office (not one's own).
  List<TaskTemplate> get office => [
    for (final t in templates)
      if (!t.mine && t.scope == TemplateScope.office) t,
  ];

  factory TemplateList.fromJson(Map<String, Object?> json) {
    final me = (json['me'] as Map? ?? const {}).cast<String, Object?>();
    return TemplateList(
      templates: [
        for (final t in (json['templates'] as List?) ?? const [])
          TaskTemplate.fromJson((t as Map).cast<String, Object?>()),
      ],
      admin: me['admin'] as bool? ?? false,
      canShare: me['can_share'] as bool? ?? false,
      departmentId: (me['department_id'] as num?)?.toInt(),
    );
  }
}
