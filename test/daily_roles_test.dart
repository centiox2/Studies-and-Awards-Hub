import 'package:client_tracker/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rules table agreed for Daily reports: who may do what on a task.
void main() {
  const assigner = 1, doer = 2, reviewer = 3, other = 4;

  ActivityReport given({
    ReviewState review = ReviewState.none,
    ReportStatus status = ReportStatus.inProgress,
    int? reviewerId = assigner,
    DateTime? seen,
  }) => ActivityReport(
    id: 10,
    userId: doer,
    assignedBy: assigner,
    reviewerId: reviewerId,
    description: 'Call the embassy',
    status: status,
    review: review,
    reviewSeenAt: seen,
    openedAt: DateTime(2026),
  );

  ActivityReport own({int? reviewerId}) => ActivityReport(
    id: 11,
    userId: doer,
    reviewerId: reviewerId,
    description: 'Tidy the files',
    openedAt: DateTime(2026),
  );

  TaskRights as(ActivityReport t, int me) => TaskRights(t, me: me);

  test('roles', () {
    expect(TaskRole.of(given(), assigner), TaskRole.assigner);
    expect(TaskRole.of(given(), doer), TaskRole.doer);
    expect(
      TaskRole.of(given(reviewerId: reviewer), reviewer),
      TaskRole.reviewer,
    );
    expect(TaskRole.of(given(), other), TaskRole.viewer);
    expect(TaskRole.of(own(), doer), TaskRole.own);
  });

  test('the assigner owns what it is and when; the doer works on it', () {
    final a = as(given(), assigner);
    expect(a.editContent && a.changeDue && a.changeUrgency, isTrue);
    expect(a.reassign && a.changeReviewer, isTrue);
    expect(a.setStatus || a.tickSteps, isFalse);
    expect(a.addSteps && a.removeSteps && a.attachFiles, isTrue);
    expect(a.sendForReview || a.markDone, isFalse);
    expect(a.nudge, isTrue);
    expect(a.cancel, isTrue);
    expect(a.delete, isFalse);

    final d = as(given(), doer);
    expect(d.editContent || d.changeDue || d.changeUrgency, isFalse);
    expect(d.reassign || d.changeReviewer, isFalse);
    expect(d.setStatus && d.tickSteps && d.addSteps && d.attachFiles, isTrue);
    expect(d.removeSteps, isFalse);
    expect(d.askForTime, isTrue);
    expect(d.sendForReview, isTrue);
    expect(d.markDone, isFalse);
    expect(d.delete || d.cancel, isFalse);
  });

  test('the reviewer only comments, then approves or returns', () {
    final r = as(given(reviewerId: reviewer), reviewer);
    expect(r.editContent || r.setStatus || r.tickSteps || r.addSteps, isFalse);
    expect(r.attachFiles, isFalse);
    expect(r.comment, isTrue);
    expect(r.review, isFalse); // nothing sent yet
    final sent = as(
      given(reviewerId: reviewer, review: ReviewState.submitted),
      reviewer,
    );
    expect(sent.review, isTrue);
    expect(sent.editsAnything, isFalse);
  });

  test('own tasks: done straight away without a reviewer, sent with one', () {
    final alone = as(own(), doer);
    expect(alone.markDone, isTrue);
    expect(alone.sendForReview, isFalse);
    expect(alone.delete, isTrue);
    final checked = as(own(reviewerId: reviewer), doer);
    expect(checked.markDone, isFalse);
    expect(checked.sendForReview, isTrue);
    expect(checked.review, isFalse);
  });

  test('sent: locked; taken back until the reviewer opens it', () {
    final sent = given(review: ReviewState.submitted);
    final d = as(sent, doer);
    expect(d.locked, isTrue);
    expect(d.setStatus || d.tickSteps || d.editContent, isFalse);
    expect(d.takeBack, isTrue);
    expect(
      as(
        given(review: ReviewState.submitted, seen: DateTime(2026)),
        doer,
      ).takeBack,
      isFalse,
    );
    expect(as(sent, assigner).editContent, isFalse);
    expect(as(sent, assigner).review, isTrue); // the assigner reviews it
  });

  test('approved is final; only its reviewer reopens it', () {
    final t = ActivityReport(
      id: 12,
      userId: doer,
      assignedBy: assigner,
      reviewerId: assigner,
      reviewedBy: assigner,
      description: 'x',
      status: ReportStatus.done,
      review: ReviewState.approved,
    );
    expect(as(t, assigner).reopen, isTrue);
    expect(as(t, doer).reopen, isFalse);
    expect(as(t, assigner).cancel, isFalse);
    expect(as(t, doer).editsAnything, isFalse);
  });

  test('a new task gets whoever gave it, else the department head', () {
    final meta = ReportsMeta(
      today: DateTime(2026, 12, 9),
      myId: 5,
      myName: 'Mary',
      myDepartmentId: 7,
      scope: ReportScope.own,
      departments: const [],
      people: const [],
      heads: const {7: 9},
    );
    expect(meta.defaultReviewer(owner: 5), 9);
    expect(meta.defaultReviewer(owner: 5, assignedBy: 3), 3);
    final head = ReportsMeta(
      today: DateTime(2026, 12, 9),
      myId: 9,
      myName: 'Head',
      myDepartmentId: 7,
      scope: ReportScope.department,
      departments: const [],
      people: const [],
      heads: const {7: 9},
    );
    expect(head.defaultReviewer(owner: 9), isNull);
    final none = ReportsMeta(
      today: DateTime(2026, 12, 9),
      myId: 5,
      myName: 'Mary',
      myDepartmentId: null,
      scope: ReportScope.own,
      departments: const [],
      people: const [],
    );
    expect(none.defaultReviewer(owner: 5), isNull);
  });

  test('the reviewer is sent only when it was picked', () {
    final t = own();
    expect(t.toSaveJson().containsKey('reviewer_id'), isFalse);
    final picked = t.copyWith(reviewerId: null);
    expect(picked.toSaveJson()['reviewer_id'], isNull);
    expect(picked.toSaveJson().containsKey('reviewer_id'), isTrue);
    expect(t.copyWith(reviewerId: 3).toSaveJson()['reviewer_id'], 3);
  });

  test('who reported each day', () {
    final days = ReportDays.fromJson({
      'today': '2026-12-09',
      'deadline': '17:30',
      'approved': 4,
      'returned': 1,
      'people': [
        {
          'id': 2,
          'name': 'Rhab',
          'department_id': 7,
          'department_name': 'Admissions',
          'days': [
            {
              'day': '2026-12-07',
              'state': 'sent',
              'at': '2026-12-07T13:10:00Z',
            },
            {
              'day': '2026-12-08',
              'state': 'late',
              'at': '2026-12-08T16:05:00Z',
            },
            {'day': '2026-12-09', 'state': 'not_yet'},
          ],
        },
        {
          'id': 3,
          'name': 'Cynthia',
          'days': [
            {'day': '2026-12-07', 'state': 'missed'},
            {'day': '2026-12-08', 'state': 'off'},
            {'day': '2026-12-09', 'state': 'sent'},
          ],
        },
      ],
    });
    expect(days.deadlineMinute, 17 * 60 + 30);
    expect(days.sent, 3);
    expect(days.onTime, 2);
    expect(days.missed, 1);
    expect(days.onTimeShare, closeTo(2 / 3, 1e-9));
    expect(days.countOn(DateTime(2026, 12, 8)), (reported: 1, expected: 1));
    expect(days.countOn(DateTime(2026, 12, 9)), (reported: 1, expected: 2));
    expect(days.people.first.reported, 2);
    expect(days.people.last.expected, 2);
  });
}
