import 'package:flutter/material.dart';

/// The groups [ActionRight]s are shown in.
enum ActionGroup {
  money('Money', Icons.payments_outlined),
  tasks('Tasks', Icons.task_alt_outlined),
  students('Students', Icons.school_outlined),
  people('People', Icons.groups_outlined);

  const ActionGroup(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// One action an admin can take away from a role or a person (Settings ›
/// Users). Taking one away never gives anything the access level doesn't
/// already allow, and admins always keep every action.
///
/// [server] actions are refused by the online database too; the others
/// happen on the device (exports, changing many tasks at once), so the app
/// hides them.
enum ActionRight {
  receipts(
    'receipts',
    ActionGroup.money,
    'Make receipts',
    'Issue and print PDF receipts for payments.',
  ),
  exportMoney(
    'export_money',
    ActionGroup.money,
    'Export revenue',
    'Download revenue and forecasts as Excel.',
    server: false,
  ),
  assign(
    'assign',
    ActionGroup.tasks,
    'Give tasks to others',
    'Assign tasks and visa task lists to other people.',
  ),
  review(
    'review',
    ActionGroup.tasks,
    'Approve or return tasks',
    'Review tasks sent to them; management reviews instead.',
  ),
  deleteTasks(
    'delete_tasks',
    ActionGroup.tasks,
    'Delete or cancel tasks',
    'Delete their own tasks or cancel ones they gave.',
  ),
  bulkTasks(
    'bulk_tasks',
    ActionGroup.tasks,
    'Change many tasks at once',
    'Select several tasks and change them together.',
    server: false,
  ),
  editStudents(
    'edit_students',
    ActionGroup.students,
    'Change students',
    'Status, steps, who looks after them and linked applications. '
        'Notes stay open.',
  ),
  studentDocs(
    'student_docs',
    ActionGroup.students,
    'Client documents',
    'Add, change and remove documents and expiry dates.',
  ),
  driveFolders(
    'drive_folders',
    ActionGroup.students,
    'Link Drive folders',
    'Choose or change the Google Drive folder of a client.',
  ),
  exportStudents(
    'export_students',
    ActionGroup.students,
    'Download students',
    'Download the student list as Excel.',
    server: false,
  ),
  approveLeave(
    'approve_leave',
    ActionGroup.people,
    'Approve leave',
    'Approve or decline leave as a department head.',
  ),
  teamActivity(
    'team_activity',
    ActionGroup.people,
    'See team activity',
    'The Team activity card: who is working on what today.',
  );

  const ActionRight(
    this.code,
    this.group,
    this.label,
    this.detail, {
    this.server = true,
  });

  /// The name the online database uses.
  final String code;
  final ActionGroup group;
  final String label;
  final String detail;

  /// Also refused by the online database (not just hidden in the app).
  final bool server;

  static ActionRight? fromCode(String code) =>
      values.where((a) => a.code == code).firstOrNull;

  /// The codes in [json] the app knows, in a set.
  static Set<String> parse(Object? json) => {
    for (final c in (json as List? ?? const []))
      if (fromCode('$c') != null) '$c',
  };

  /// "2 actions taken away" / "Every action".
  static String describe(Set<String> blocked) {
    final n = blocked.where((c) => fromCode(c) != null).length;
    return n == 0
        ? 'Every action'
        : n == 1
        ? '1 action taken away'
        : '$n actions taken away';
  }
}
