import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_links.dart';
import '../services/daily_reports_service.dart';
import '../services/grid_tables.dart' show gridTablesProvider;
import '../services/students_service.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import 'applications/applications_screen.dart' show showApplicationDetails;
import 'daily_reports/report_editor.dart' show reportSnack;
import 'daily_reports/task_detail.dart' show showReportDetails;
import 'reports/reports_screen.dart' show showStaffProfile;
import 'todo/quick_todo.dart' show showQuickTodo;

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
Future<bool> openAppLink(
  BuildContext context,
  WidgetRef ref,
  AppLink link,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) {
    if (messenger != null) reportSnack(messenger, text);
  }

  final allowed = ref.read(availableAppTabsProvider);
  final tab = linkTab(link);
  // Your own staff record opens from your name even without Staff.
  final ownRecord =
      link.kind == LinkKind.staff &&
      ref.read(linkedStaffProvider)?.id.toString() == link.id;
  if (!allowed.contains(tab) && !ownRecord) {
    say('That link is for ${tab.label}, which you can’t open.');
    return false;
  }
  final actions = ref.read(appActionsProvider);
  switch (link.kind) {
    case LinkKind.page:
      actions.selectTab(tab);
      return true;
    case LinkKind.newTask:
      actions.selectTab(AppTab.dailyReports);
      ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      return true;
    case LinkKind.newTodo:
      actions.selectTab(AppTab.todo);
      await showQuickTodo(context);
      return true;
    case LinkKind.student:
      actions.selectTab(AppTab.students);
      ref
          .read(studentsFocusProvider.notifier)
          .request(StudentsFocus(studentId: link.id));
      return true;
    case LinkKind.client:
      final a = ref
          .read(applicationRepositoryProvider)
          .all()
          .where((a) => a.key == link.id)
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
    case LinkKind.table:
      final id = int.parse(link.id);
      final tables = ref.read(gridTablesProvider).value ?? const [];
      if (!tables.any((t) => t.id == id && !t.archived)) {
        ref.read(recentlyViewedProvider.notifier).forget(link);
        say('That table isn’t one you can open any more.');
        return false;
      }
      ref.read(tableRequestProvider.notifier).set(id);
      actions.selectTab(AppTab.tables);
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
        await showReportDetails(context, meta: meta, report: task);
        return true;
      } catch (e) {
        say(describeReportError(e));
        return false;
      }
  }
}
