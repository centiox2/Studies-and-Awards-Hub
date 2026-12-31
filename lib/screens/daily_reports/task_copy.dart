import 'package:flutter/material.dart';

import '../../services/daily_reports_service.dart';
import 'report_editor.dart';

/// [t] as a new task: its title, details, steps (none ticked), countries,
/// helpers, reviewers and urgency. Not its dates, counts, files or how far
/// it got.
ActivityReport copyOfTask(ActivityReport t) => ActivityReport(
  description: t.description,
  details: t.details,
  reference: t.reference,
  urgency: t.urgency,
  checklist: [
    for (final i in t.checklist) CheckItem(id: CheckItem.newId(), text: i.text),
  ],
  countries: t.countries,
  helpers: t.helpers,
  reviewerId: t.reviewerId,
  reviewerName: t.reviewerName,
  reviewerChosen: t.reviewerChosen,
  moreReviewers: t.moreReviewers,
);

/// Opens New task filled as a copy of [t]: for the same person when it's
/// someone else's and this person gives out tasks, else for themselves.
/// Returns the one saved.
Future<ActivityReport?> duplicateTask(
  BuildContext context, {
  required ReportsMeta meta,
  required ActivityReport task,
}) {
  final give =
      meta.canAssign &&
      task.userId != meta.myId &&
      meta.people.any((p) => p.id == task.userId);
  return showReportEditor(
    context,
    meta: meta,
    draft: ReportDraft(
      task: copyOfTask(task),
      mode: TaskMode.todo,
      people: {if (give) task.userId!},
      assign: give,
    ),
  );
}
