import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart'
    show StudentsFocus, studentsFocusProvider;
import '../../state/app_state.dart';
import '../leave/leave_screen.dart' show LeaveTab, showLeaveDialog;
import '../open_link.dart' show openAppLink;
import 'report_editor.dart' show reportSnack;
import 'task_detail.dart' show showReportDetails;

/// Where a tap on a notification goes, wherever it was tapped (the bell's
/// list, the notice in the app, Windows, the phone): its own link when it
/// brings one, else by its kind. Says so when that's no longer there.
///
/// [context] and [ref] are those of the page under the list, not the
/// list's own (it closes).
Future<void> openNotification(
  BuildContext context,
  WidgetRef ref,
  ReportNotification n,
) async {
  // Something said on a task: a phone opens on its conversation.
  final talk =
      n.kind == NotificationKind.comment || n.kind == NotificationKind.mention;
  if (AppLink.parse(n.link) case final link?
      when link.kind != LinkKind.notification) {
    await openAppLink(context, ref, link, talk: talk);
    return;
  }
  final appActions = ref.read(appActionsProvider);
  switch (n.kind) {
    // Students to follow up: My students, only those, or the one.
    // A document expiring: that client.
    case NotificationKind.followUp || NotificationKind.docExpiry:
      ref
          .read(studentsFocusProvider.notifier)
          .request(
            StudentsFocus(
              followUps: n.kind == NotificationKind.followUp,
              studentId: n.studentId,
            ),
          );
      appActions.selectTab(AppTab.students);
    // Leave: the requests waiting for an answer; one's own leave once
    // answered; the calendar when approved leave was cancelled.
    case NotificationKind.leaveRequest || NotificationKind.leaveDecision:
      await showLeaveDialog(
        context,
        tab: n.kind == NotificationKind.leaveDecision
            ? LeaveTab.mine
            : n.body.startsWith('Cancelled: ')
            ? LeaveTab.calendar
            : LeaveTab.approvals,
      );
    default:
      if (n.reportId != null) return _openTask(context, ref, n, talk);
      // One from a newer version without a link: it was all there to read.
      if (n.kind == NotificationKind.other) return;
      // The daily reminder: straight to the add box, ready to type.
      if (n.kind == NotificationKind.reminder) {
        ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      }
      appActions.selectTab(AppTab.dailyReports);
  }
}

/// (A manager's "how is it going?" is a reminder about a task: it opens
/// the task.)
Future<void> _openTask(
  BuildContext context,
  WidgetRef ref,
  ReportNotification n,
  bool talk,
) async {
  final service = ref.read(dailyReportsProvider);
  final messenger = ScaffoldMessenger.of(context);
  final start = ref.read(reportStartProvider);
  try {
    final task = await notificationTask(service, n);
    if (task == null) {
      reportSnack(
        messenger,
        'That task was deleted, or isn’t one you can see any more.',
      );
      return;
    }
    final meta = start?.meta ?? await service.meta();
    if (!context.mounted) return;
    await showReportDetails(context, meta: meta, report: task, talk: talk);
  } catch (e) {
    reportSnack(messenger, describeReportError(e));
  }
}

/// The task a notification is about, as it is now; null when it was
/// deleted or can no longer be seen. Usually it comes with the
/// notification, so it opens at once.
Future<ActivityReport?> notificationTask(
  DailyReportsService service,
  ReportNotification n,
) async {
  final id = n.reportId;
  if (id == null) return null;
  if (n.report case final task?) return task;
  final found = await service.list(ReportFilter(search: '#$id', limit: 1));
  return found.where((t) => t.id == id).firstOrNull;
}
