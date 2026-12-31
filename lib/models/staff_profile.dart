/// Staff profiles: each account's work basics (no private HR details), a
/// small photo, and a new person's welcome checklist.
library;

/// "MW" for Mary Wanjiru, "A" for Admin; "?" with no name.
String personInitials(String name) {
  final words = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  String first(String w) => String.fromCharCode(w.runes.first).toUpperCase();
  if (words.length == 1) return first(words.first);
  return first(words.first) + first(words.last);
}

DateTime? _time(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal();
DateTime? _day(Object? v) {
  final d = DateTime.tryParse('${v ?? ''}');
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

int? _int(Object? v) => v is num ? v.toInt() : null;

/// Someone in the team list: for avatars, names and "Who's who".
class StaffPerson {
  const StaffPerson({
    required this.id,
    required this.fullName,
    this.departmentId,
    this.department = '',
    this.head = false,
    this.jobTitle = '',
    this.photoVersion,
  });

  final int id;
  final String fullName;
  final int? departmentId;
  final String department;

  /// Head of their department.
  final bool head;
  final String jobTitle;

  /// Changes with every new photo; null without one.
  final int? photoVersion;

  String get initials => personInitials(fullName);

  factory StaffPerson.fromJson(Map<String, Object?> j) => StaffPerson(
    id: (j['id'] as num).toInt(),
    fullName: '${j['full_name'] ?? ''}',
    departmentId: _int(j['department_id']),
    department: '${j['department'] ?? ''}',
    head: j['head'] == true,
    jobTitle: '${j['job_title'] ?? ''}',
    photoVersion: _int(j['photo_version']),
  );
}

/// One of the person's tasks the viewer may see.
class ProfileTask {
  const ProfileTask({
    required this.id,
    required this.description,
    required this.status,
    this.dueDate,
    this.updatedAt,
  });

  final int id;
  final String description;

  /// to_do, in_progress, blocked, waiting, done.
  final String status;
  final DateTime? dueDate;
  final DateTime? updatedAt;

  bool get done => status == 'done';

  /// "To do", "In progress"…
  String get statusLabel => switch (status) {
    'to_do' => 'To do',
    'in_progress' => 'In progress',
    'blocked' => 'Blocked',
    'waiting' => 'Waiting',
    'done' => 'Done',
    _ => status,
  };

  factory ProfileTask.fromJson(Map<String, Object?> j) => ProfileTask(
    id: (j['id'] as num).toInt(),
    description: '${j['description'] ?? ''}',
    status: '${j['status'] ?? ''}',
    dueDate: _day(j['due_date']),
    updatedAt: _time(j['updated_at']),
  );
}

/// A person's profile, as the signed-in person sees it.
class StaffProfile {
  const StaffProfile({
    required this.id,
    required this.fullName,
    this.active = true,
    this.departmentId,
    this.department = '',
    this.head = false,
    this.jobTitle = '',
    this.phone = '',
    this.workEmail = '',
    this.startDate,
    this.photoVersion,
    this.lastActive,
    this.lastActiveHidden = false,
    this.canEdit = false,
    this.canEditStart = false,
    this.openTasks,
    this.recentTasks,
  });

  final int id;
  final String fullName;
  final bool active;
  final int? departmentId;
  final String department;
  final bool head;
  final String jobTitle;
  final String phone;
  final String workEmail;
  final DateTime? startDate;
  final int? photoVersion;

  /// Their last sign-in, or the last time a device of theirs checked in.
  final DateTime? lastActive;

  /// They hide it (from everyone but themselves and the admins).
  final bool lastActiveHidden;

  /// The viewer may change the work basics (their own, or as an admin).
  final bool canEdit;

  /// Only an admin changes the start date.
  final bool canEditStart;

  /// Their open tasks the viewer may see; null when the viewer doesn't
  /// have Daily reports.
  final int? openTasks;

  /// Their latest few tasks the viewer may see, newest first; null
  /// without Daily reports.
  final List<ProfileTask>? recentTasks;

  String get initials => personInitials(fullName);

  /// Job title and department: "Counsellor · Australia".
  String get roleLine => [
    if (jobTitle.trim().isNotEmpty) jobTitle.trim(),
    if (department.trim().isNotEmpty) department.trim(),
  ].join(' · ');

  factory StaffProfile.fromJson(Map<String, Object?> j) => StaffProfile(
    id: (j['id'] as num).toInt(),
    fullName: '${j['full_name'] ?? ''}',
    active: j['active'] != false,
    departmentId: _int(j['department_id']),
    department: '${j['department'] ?? ''}',
    head: j['head'] == true,
    jobTitle: '${j['job_title'] ?? ''}',
    phone: '${j['phone'] ?? ''}',
    workEmail: '${j['work_email'] ?? ''}',
    startDate: _day(j['start_date']),
    photoVersion: _int(j['photo_version']),
    lastActive: _time(j['last_active']),
    lastActiveHidden: j['last_active_hidden'] == true,
    canEdit: j['can_edit'] == true,
    canEditStart: j['can_edit_start'] == true,
    openTasks: _int(j['open_tasks']),
    recentTasks: switch (j['recent_tasks']) {
      final List<dynamic> l => [
        for (final t in l)
          if (t is Map) ProfileTask.fromJson(t.cast<String, Object?>()),
      ],
      _ => null,
    },
  );
}

/// The steps of the welcome checklist.
enum OnboardingStep {
  profile('profile', 'Add a photo and your phone'),
  notifications('notifications', 'Turn on notifications'),
  tour('tour', 'Take the app tour'),
  whosWho('whos_who', 'See who’s who');

  const OnboardingStep(this.code, this.label);
  final String code;
  final String label;
}

/// Where someone is with the welcome checklist.
class OnboardingStatus {
  const OnboardingStatus({
    required this.userId,
    this.started = false,
    this.dismissed = false,
    this.steps = const {},
  });

  final int userId;

  /// They had it (new people, from choosing their own password; or
  /// opened it themselves).
  final bool started;

  /// Put away with "Finish later".
  final bool dismissed;
  final Set<OnboardingStep> steps;

  int get done => steps.length;
  int get total => OnboardingStep.values.length;
  bool get complete => done >= total;

  bool has(OnboardingStep s) => steps.contains(s);

  /// Shown by itself when the app opens.
  bool get showsItself => started && !dismissed && !complete;

  /// "2 of 4 done", "All done".
  String get label => complete ? 'All done' : '$done of $total done';

  OnboardingStatus withStep(OnboardingStep s) => OnboardingStatus(
    userId: userId,
    started: started,
    dismissed: dismissed,
    steps: {...steps, s},
  );

  factory OnboardingStatus.fromJson(Map<String, Object?> j) => OnboardingStatus(
    userId: _int(j['user_id']) ?? 0,
    started: j['started'] == true,
    dismissed: j['dismissed'] == true,
    steps: {
      for (final s in OnboardingStep.values)
        if (j[s.code] == true) s,
    },
  );
}
