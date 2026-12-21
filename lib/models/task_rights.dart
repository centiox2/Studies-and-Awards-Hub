import 'daily_report.dart';

/// What someone is to a task. The online database works it out the same
/// way and checks every change against it.
enum TaskRole {
  /// Theirs, and nobody gave it to them.
  own,

  /// They gave it to someone.
  assigner,

  /// Someone gave it to them.
  doer,

  /// They approve or return it.
  reviewer,

  /// They were asked to help: they tick its steps and comment.
  helper,

  /// They can see it (a head or a manager) and comment.
  viewer;

  static TaskRole of(ActivityReport t, int? me) {
    if (me == null) return viewer;
    if (t.userId == me && (t.assignedBy == null || t.assignedBy == me)) {
      return own;
    }
    if (t.assignedBy == me) return assigner;
    if (t.userId == me) return doer;
    if (t.isReviewer(me)) return reviewer;
    if (t.isHelper(me)) return helper;
    return viewer;
  }
}

/// Who may do what on a task, one rule each, as agreed:
///
/// | Can they…               | Assigner        | Reviewer | Doer          | Own task          | Helper |
/// |-------------------------|-----------------|----------|---------------|-------------------|--------|
/// | Edit title and details  | yes             | no       | comments only | yes               | no     |
/// | Change the due date     | yes             | no       | asks for time | yes               | no     |
/// | Change urgency          | yes             | no       | no            | yes               | no     |
/// | Set status              | sees it         | sees it  | yes           | yes               | no     |
/// | Tick checklist steps    | no              | no       | yes           | yes               | yes    |
/// | Add or remove steps     | yes             | no       | add, not remove | yes             | add    |
/// | Attach files            | yes             | no       | yes           | yes               | no     |
/// | Comment and @mention    | yes             | yes      | yes           | yes               | yes    |
/// | Give it to someone else | yes             | no       | no            | yes               | no     |
/// | Ask people to help      | yes             | no       | yes           | yes               | leave  |
/// | Change the reviewer     | yes             | no       | no            | yes (not to themselves) | no |
/// | Send for review         | no              | no       | yes           | yes               | no     |
/// | Approve or return       | if they review  | yes      | no            | no                | no     |
/// | Delete                  | cancel (history kept) | no | no           | yes               | no     |
///
/// Every task is reviewed: by its reviewer, else by management (anyone who
/// sees every task). Sent for review or approved, nothing changes but
/// comments; the sender takes it back until the reviewer opens it.
class TaskRights {
  TaskRights(
    this.task, {
    required this.me,
    this.canAssign = false,
    this.seesAll = false,
    this.blocked = const {},
  }) : role = TaskRole.of(task, me);

  /// For a [ReportsMeta]'s person, without the actions in [blocked] (codes
  /// an admin took away from them: 'review', 'delete_tasks').
  factory TaskRights.of(
    ActivityReport task,
    ReportsMeta meta, {
    Set<String> blocked = const {},
  }) => TaskRights(
    task,
    me: meta.myId,
    canAssign: meta.canAssign,
    seesAll: meta.scope == ReportScope.all,
    blocked: blocked,
  );

  final ActivityReport task;
  final int? me;

  /// May give tasks to others at all (heads, managers, admins).
  final bool canAssign;

  /// A manager, director or admin: reviews what was sent before tasks had
  /// a reviewer, or whose reviewer has left.
  final bool seesAll;

  /// Actions an admin took away from this person (the online database
  /// refuses them too).
  final Set<String> blocked;
  final TaskRole role;

  bool get _owns => role == TaskRole.own || role == TaskRole.assigner;
  bool get _works => role == TaskRole.own || role == TaskRole.doer;

  /// Sent for review or approved: only comments until it's back.
  bool get locked =>
      task.review == ReviewState.submitted ||
      task.review == ReviewState.approved;

  /// Saved on this device only: changes wait until it's sent.
  bool get _live => !task.pending;

  bool get editContent => _owns && !locked && _live;
  bool get changeDue => _owns && !locked && _live;
  bool get changeUrgency => _owns && !locked && _live;
  bool get changeReviewer => _owns && !locked && _live;

  /// Own tasks only when this person assigns tasks at all.
  bool get reassign =>
      !locked &&
      _live &&
      (role == TaskRole.assigner || (role == TaskRole.own && canAssign));

  bool get setStatus => _works && !locked && _live && task.status.isOpen;
  bool get tickSteps => (_works || role == TaskRole.helper) && !locked && _live;
  bool get addSteps =>
      (_owns || role == TaskRole.doer || role == TaskRole.helper) &&
      !locked &&
      _live &&
      task.isSaved;
  bool get removeSteps => _owns && !locked && _live && task.isSaved;
  bool get attachFiles =>
      (_owns || role == TaskRole.doer) && !locked && task.isSaved && _live;
  bool get comment => task.isSaved;

  /// The doer asks the assigner instead of changing the date.
  bool get askForTime =>
      role == TaskRole.doer && !locked && _live && task.isSaved;

  /// A person reviews it; otherwise management does.
  bool get hasReviewer => task.reviewerId != null;

  /// Everything finished is sent for review.
  bool get sendForReview =>
      _works && !locked && _live && task.status != ReportStatus.done;

  /// Who helps: set by whoever owns, gave or does it, once it's saved
  /// (not while it's with the reviewer or once approved).
  bool get manageHelpers =>
      (_owns || role == TaskRole.doer) && !locked && _live && task.isSaved;

  /// A helper stops helping.
  bool get leaveHelping => role == TaskRole.helper && _live;

  bool get review =>
      !blocked.contains('review') &&
      task.review == ReviewState.submitted &&
      task.userId != me &&
      (task.isReviewer(me) || (task.reviewerId == null && seesAll));

  /// How long after sending it can be taken back.
  static const takeBackWindow = Duration(hours: 2);

  /// When it can no longer be taken back (null: not sent).
  DateTime? get takeBackUntil => task.submittedAt?.add(takeBackWindow);

  /// The sender takes it back within [takeBackWindow] of sending it, until
  /// the reviewer opens it.
  bool takeBackAt(DateTime now) =>
      task.userId == me &&
      task.review == ReviewState.submitted &&
      task.reviewSeenAt == null &&
      task.isSaved &&
      (takeBackUntil == null || now.isBefore(takeBackUntil!));

  bool get takeBack => takeBackAt(DateTime.now());

  /// Too late to take it back: the sender asks the reviewers to send it
  /// back instead.
  bool askTakeBackAt(DateTime now) =>
      task.userId == me &&
      task.review == ReviewState.submitted &&
      task.isSaved &&
      !takeBackAt(now);

  bool get askTakeBack => askTakeBackAt(DateTime.now());

  /// Approved stays approved; only its reviewer reopens it (returns it).
  bool get reopen =>
      !blocked.contains('review') &&
      task.review == ReviewState.approved &&
      task.reviewedBy == me;

  /// The assigner nudges the person doing it.
  bool get nudge =>
      role == TaskRole.assigner &&
      task.status.isOpen &&
      !locked &&
      task.isSaved;

  bool get delete =>
      !blocked.contains('delete_tasks') &&
      role == TaskRole.own &&
      task.review != ReviewState.submitted &&
      task.review != ReviewState.approved;

  /// The assigner cancels; the history keeps it.
  /// Not while it's sent for review: approve or return it first.
  bool get cancel =>
      !blocked.contains('delete_tasks') &&
      role == TaskRole.assigner &&
      task.review != ReviewState.submitted &&
      task.review != ReviewState.approved;

  /// Anything here this person may change (the "Saved" mark shows only
  /// then).
  bool get editsAnything =>
      editContent || setStatus || tickSteps || addSteps || attachFiles;
}
