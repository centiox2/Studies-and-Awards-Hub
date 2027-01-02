import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'daily_reports/chat/chat_shared_card.dart' show showPaymentCard;
import 'inbox/share_things.dart' show paymentCard;
import '../services/app_links.dart';
import '../services/converter/converter_state.dart' show scanAskedProvider;
import '../services/daily_reports_service.dart';
import '../services/inbox_service.dart';
import '../services/students_service.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import 'app_insights/app_insights_screen.dart'
    show InsightsView, insightsViewProvider;
import 'applications/applications_screen.dart' show showApplicationDetails;
import 'daily_reports/notifications_sheet.dart' show showReportNotifications;
import 'daily_reports/open_notification.dart' show openNotification;
import 'daily_reports/report_editor.dart' show reportSnack;
import 'daily_reports/task_detail.dart' show showReportDetails;
import 'reports/reports_screen.dart' show showStaffProfile;
import 'tables/open_table_link.dart';
import 'todo/quick_todo.dart' show showQuickTodo;
import 'tools/tools_view.dart';

/// A whole S&A Hub link typed or pasted into a search box (a task's,
/// a student's…): opens what it points to and empties the box. False when
/// the text isn't one.
bool openTypedLink(
  BuildContext context,
  WidgetRef ref,
  TextEditingController box,
) {
  final link = AppLink.parse(box.text);
  if (link == null) return false;
  box.clear();
  openAppLink(context, ref, link);
  return true;
}

/// Opens [link] from the shell's [context]: the page, or the task,
/// student, client or staff record over it. Says so when it can't be
/// opened (not allowed, deleted, offline). Returns whether it opened.
/// [talk]: it's about something said on the task, so a phone shows its
/// conversation first.
Future<bool> openAppLink(
  BuildContext context,
  WidgetRef ref,
  AppLink link, {
  bool talk = false,
}) async {
  if (link.kind == LinkKind.notification) {
    return _openTapped(context, ref, link);
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) {
    if (messenger != null) reportSnack(messenger, text);
  }

  // (Also for staff with only the list of payments, not the page.)
  if (link.kind == LinkKind.payment) {
    final payment = ref.read(seesTransactionsProvider)
        ? ref.read(revenueRepositoryProvider).entry(int.parse(link.id))
        : null;
    if (payment == null) {
      say('That payment was removed, or isn’t one you can see.');
      return false;
    }
    await showPaymentCard(context, paymentCard(payment));
    return true;
  }
  final allowed = ref.read(availableAppTabsProvider);
  final tab = linkTab(link);
  // Your own staff record opens from your name even without Staff.
  final ownRecord =
      link.kind == LinkKind.staff &&
      ref.read(linkedStaffProvider)?.id.toString() == link.id;
  // Whether a table is theirs is asked again online (openTableLink).
  final table = link.kind == LinkKind.table;
  if (!allowed.contains(tab) && !ownRecord && !table) {
    say('That link is for ${tab.label}, which you can’t open.');
    return false;
  }
  final actions = ref.read(appActionsProvider);
  switch (link.kind) {
    case LinkKind.page:
      if (link.id == AppLink.security) {
        ref.read(insightsViewProvider.notifier).open(InsightsView.security);
      }
      actions.selectTab(tab);
      return true;
    case LinkKind.table:
      return openTableLink(context, ref, link, say);
    case LinkKind.chat:
      final [chat, ...rest] = link.id.split('/');
      ref
          .read(chatRequestProvider.notifier)
          .open(
            ChatRequest(
              int.parse(chat),
              message: rest.isEmpty ? null : int.parse(rest.first),
            ),
          );
      actions.selectTab(AppTab.inbox);
      return true;
    case LinkKind.notification || LinkKind.payment:
      return false; // (above)
    case LinkKind.newTask:
      actions.selectTab(AppTab.dailyReports);
      ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      return true;
    case LinkKind.newTodo:
      actions.selectTab(AppTab.todo);
      await showQuickTodo(context);
      return true;
    case LinkKind.newScan:
      ref.read(scanAskedProvider.notifier).ask();
      openTool(ref, ToolsView.converter);
      return true;
    case LinkKind.student:
      actions.selectTab(AppTab.students);
      ref
          .read(studentsFocusProvider.notifier)
          .request(StudentsFocus(studentId: link.id));
      return true;
    case LinkKind.client:
      final all = ref.read(applicationRepositoryProvider).all();
      // (Shared in a chat, it's the client's name.)
      final a =
          all.where((a) => a.key == link.id).firstOrNull ??
          all
              .where(
                (a) => a.student.trim().toLowerCase() == link.id.toLowerCase(),
              )
              .firstOrNull;
      if (a == null) {
        ref.read(recentlyViewedProvider.notifier).forget(link);
        say('That application isn’t in Applications any more.');
        return false;
      }
      actions.selectTab(AppTab.applications);
      await showApplicationDetails(context, ref, a);
      return true;
    case LinkKind.staff:
      final id = int.parse(link.id);
      if (!ref.read(staffListProvider).any((s) => s.id == id)) {
        ref.read(recentlyViewedProvider.notifier).forget(link);
        say('That staff record isn’t here any more.');
        return false;
      }
      await showStaffProfile(context, id);
      return true;
    case LinkKind.task:
      final id = int.parse(link.id);
      final service = ref.read(dailyReportsProvider);
      try {
        final meta =
            ref.read(reportStartProvider)?.meta ?? await service.meta();
        final found = await service.list(
          ReportFilter(search: '#$id', limit: 1),
        );
        final task = found.where((t) => t.id == id).firstOrNull;
        if (!context.mounted) return false;
        if (task == null) {
          ref.read(recentlyViewedProvider.notifier).forget(link);
          say('That task was deleted, or isn’t one you can see.');
          return false;
        }
        actions.selectTab(AppTab.dailyReports);
        await showReportDetails(context, meta: meta, report: task, talk: talk);
        return true;
      } catch (e) {
        say(describeReportError(e));
        return false;
      }
  }
}

/// A notification tapped outside the app (Windows, the phone): read, and
/// opened as from the list. The list itself when it isn't there any more
/// (or is someone else's: the device is shared).
Future<bool> _openTapped(
  BuildContext context,
  WidgetRef ref,
  AppLink link,
) async {
  final id = int.tryParse(link.id);
  if (id != null) {
    try {
      final n = (await ref.read(reportNotificationsProvider).load())
          .where((n) => n.id == id)
          .firstOrNull;
      if (n != null) {
        if (!context.mounted) return false;
        if (!n.read) {
          ref.read(reportBadgeProvider.notifier).markRead([n.id]).ignore();
        }
        await openNotification(context, ref, n);
        return true;
      }
    } catch (_) {
      // Offline: the list says so, and can be tried again.
    }
  }
  if (!context.mounted) return false;
  await showReportNotifications(context, ref);
  return true;
}
