import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../services/app_links.dart';
import '../services/daily_reports_service.dart';
import '../services/students_service.dart';
import '../state/app_state.dart';
import '../state/menu_pages.dart';
import '../widgets/motion.dart';
import '../widgets/parts/parts.dart';
import 'daily_reports/notifications_sheet.dart' show showReportNotifications;
import 'home/home_actions.dart' show homeActionsProvider;
import 'open_link.dart';
import 'quick_search/quick_search_dialog.dart' show showQuickSearch, viewedAgo;
import 'settings/navigation_section.dart' show NavigationEditor;
import 'todo/quick_todo.dart' show showQuickTodo;
import 'weekly_tracker/new_week_dialog.dart' show showNewWeekDialog;

/// One thing to do from a page's bottom-bar button.
class BarAction {
  const BarAction(this.key, this.icon, this.label, this.run, {this.detail});

  final String key;
  final IconData icon;
  final String label;
  final String? detail;

  /// Runs with the shell's context, once the sheet has closed.
  final void Function(BuildContext context, WidgetRef ref) run;
}

/// What a page's button offers when held: the quick actions of all its views
/// (null: the More button, which offers only changing the bar).
List<BarAction> barActions(WidgetRef ref, MenuEntry? entry) => [
  for (final view in entry?.views ?? const <AppTab>[])
    ..._viewActions(ref, view),
];

List<BarAction> _viewActions(WidgetRef ref, AppTab tab) {
  void go(WidgetRef ref, AppTab t) => ref.read(appActionsProvider).selectTab(t);
  final role = ref.read(sessionProvider);
  final meta = ref.read(reportStartProvider)?.meta;
  return switch (tab) {
    AppTab.start => ref.read(homeActionsProvider),
    AppTab.dailyReports => [
      BarAction(
        'new-task',
        Icons.add_task,
        'New task',
        (context, ref) =>
            openAppLink(context, ref, const AppLink(LinkKind.newTask)),
      ),
      if (meta?.canAssign ?? false)
        BarAction(
          'assign-task',
          Icons.person_add_alt_1_outlined,
          'Assign a task',
          detail: 'Give work to someone, or several people',
          (context, ref) {
            go(ref, AppTab.dailyReports);
            ref.read(reportFocusProvider.notifier).request(ReportFocus.assign);
          },
        ),
      BarAction('notifications', Icons.notifications_none, 'Notifications', (
        context,
        ref,
      ) {
        go(ref, AppTab.dailyReports);
        showReportNotifications(context, ref);
      }),
      if (meta?.seesOthers ?? false)
        BarAction(
          'team',
          Icons.groups_outlined,
          'Team',
          detail: 'Who has reported, and what waits for your review',
          (context, ref) {
            go(ref, AppTab.dailyReports);
            ref.read(reportFocusProvider.notifier).request(ReportFocus.team);
          },
        ),
    ],
    AppTab.todo => [
      BarAction('new-todo', Icons.add_circle_outline, 'New to-do', (
        context,
        ref,
      ) {
        go(ref, AppTab.todo);
        showQuickTodo(context);
      }),
    ],
    AppTab.students => [
      BarAction(
        'follow-ups',
        Icons.person_search_outlined,
        'Students to follow up',
        detail: 'Yours with no dated note for 30 days',
        (context, ref) {
          go(ref, AppTab.students);
          ref
              .read(studentsFocusProvider.notifier)
              .request(const StudentsFocus(followUps: true));
        },
      ),
    ],
    AppTab.week when role?.canEdit ?? false => [
      BarAction(
        'new-week',
        Icons.add,
        'New week',
        detail: 'Create or open a Monday–Friday week',
        (context, ref) async {
          final container = ProviderScope.containerOf(context, listen: false);
          final id = await showNewWeekDialog(context, ref);
          if (id != null) {
            container.read(appActionsProvider).selectTab(AppTab.week);
          }
        },
      ),
    ],
    _ => const [],
  };
}

/// Holding a bottom-bar button: that page's quick actions, what was
/// opened there lately, and changing the bar. [entry] null: the More button.
Future<void> showBarActions(
  BuildContext context,
  WidgetRef ref,
  MenuEntry? entry,
) {
  HapticFeedback.mediumImpact();
  final actions = barActions(ref, entry);
  final recent = entry == null
      ? const <RecentItem>[]
      : [
          for (final r in ref.read(recentlyViewedProvider))
            if (entry.has(linkTab(r.link))) r,
        ].take(4).toList();
  return showPhoneSheet(
    context,
    key: const ValueKey('bar-actions'),
    build: (sheet) {
      VoidCallback then(void Function(BuildContext, WidgetRef) action) => () {
        Navigator.of(sheet).pop();
        final shell = ref.read(shellContextProvider);
        if (shell != null && shell.mounted) action(shell, ref);
      };
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Dt.s4),
          child: Row(
            children: [
              if (entry != null) ...[
                Icon(entry.icon, size: 20, color: sheet.clarity.text),
                const SizedBox(width: Dt.s8),
              ],
              Expanded(
                child: Text(
                  entry?.label ?? 'Bottom bar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(sheet).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        if (actions.isNotEmpty)
          AppRows(
            children: [
              for (final a in actions)
                PhoneSheetRow(
                  key: ValueKey('bar-action-${a.key}'),
                  icon: Icon(a.icon),
                  label: a.label,
                  detail: a.detail,
                  onTap: then(a.run),
                ),
            ],
          ),
        if (recent.isNotEmpty) ...[
          const PhoneSheetHeading('Recently viewed'),
          AppRows(
            children: [
              for (final r in recent)
                PhoneSheetRow(
                  key: ValueKey('bar-recent-${r.link.url}'),
                  icon: const Icon(Icons.history),
                  label: r.title,
                  detail: viewedAgo(r.at, DateTime.now()),
                  onTap: then(
                    (context, ref) => openAppLink(context, ref, r.link),
                  ),
                ),
            ],
          ),
        ],
        AppRows(
          children: [
            if (entry != null)
              PhoneSheetRow(
                key: const ValueKey('bar-action-search'),
                icon: const Icon(Icons.search),
                label: 'Search',
                onTap: then((context, _) => showQuickSearch(context)),
              ),
            PhoneSheetRow(
              key: const ValueKey('bar-action-edit'),
              icon: const Icon(Icons.tune_rounded),
              label: 'Change the bottom bar',
              detail: 'Choose the four pages it shows',
              onTap: then(
                (context, _) => showAppDialog<void>(
                  page: true,
                  context: context,
                  builder: (_) => const NavigationEditor(),
                ),
              ),
            ),
          ],
        ),
      ];
    },
  );
}
