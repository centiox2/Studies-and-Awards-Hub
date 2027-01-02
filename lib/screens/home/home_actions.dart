import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/grid_tables.dart';
import '../../services/leave_service.dart' show leaveAvailableProvider;
import '../../services/photo_text.dart' show photoTextSupported;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/search_field.dart';
import '../bar_actions.dart' show BarAction;
import '../daily_reports/report_editor.dart' show TaskActions;
import '../daily_reports/wrap_up.dart' show showWrapUp;
import '../leave/leave_screen.dart' show LeaveTab, showLeaveDialog;
import '../open_link.dart';
import '../revenue/scan_payments.dart' show scanPaymentPhotos;
import '../tables/grid_tabs.dart' show gridTableGroups;
import '../todo/quick_todo.dart' show showQuickTodo;
import '../../l10n/words.dart';

/// The tables this person may add records to.
final _addableTablesProvider = Provider.autoDispose<List<GridTable>>(
  (ref) => [
    if (ref.watch(availableAppTabsProvider).contains(AppTab.tables))
      for (final t
          in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
        if (!t.archived && t.level >= 2 && t.practiceOf == null) t,
  ],
);

/// What can be started from Home, by what the person may do. The phone's
/// Home button offers the same when held.
final homeActionsProvider = Provider.autoDispose<List<BarAction>>((ref) {
  final tabs = ref.watch(availableAppTabsProvider);
  final reports = tabs.contains(AppTab.dailyReports);
  final reporting =
      reports &&
      (ref.watch(reportBadgeProvider.select((b) => b?.needsReport)) ??
          ref.watch(
            reportStartProvider.select((s) => s?.badge.needsReport ?? false),
          ));
  final assigns =
      reports &&
      ref.watch(reportStartProvider.select((s) => s?.meta.canAssign ?? false));
  return [
    if (reports)
      BarAction(
        'new-task',
        Icons.add_task,
        'New task',
        (context, ref) =>
            openAppLink(context, ref, const AppLink(LinkKind.newTask)),
      ),
    if (reporting)
      const BarAction(
        'write-report',
        Icons.edit_note_outlined,
        'Write today’s report',
        writeTodaysReport,
      ),
    if (tabs.contains(AppTab.todo))
      BarAction(
        'new-todo',
        Icons.checklist,
        'Add a to-do',
        (context, _) => showQuickTodo(context),
      ),
    if (assigns)
      BarAction(
        'assign-task',
        Icons.person_add_alt_1_outlined,
        'Assign a task',
        (_, ref) {
          ref.read(appActionsProvider).selectTab(AppTab.dailyReports);
          ref.read(reportFocusProvider.notifier).request(ReportFocus.assign);
        },
      ),
    if (tabs.contains(AppTab.week) && ref.watch(canEditProvider))
      BarAction(
        'enter-clients',
        Icons.edit_calendar_outlined,
        'Enter client numbers',
        (_, ref) => ref.read(appActionsProvider).selectTab(AppTab.week),
      ),
    if (photoTextSupported &&
        tabs.contains(AppTab.revenue) &&
        ref.watch(isAdminProvider) &&
        ref.watch(seesRevenueProvider))
      BarAction(
        'scan-payments',
        Icons.document_scanner_outlined,
        'Scan payments',
        (context, ref) {
          final now = DateTime.now();
          final today = midnightOf(now);
          ref.read(revenueDateProvider.notifier).set(today);
          ref.read(appActionsProvider).selectTab(AppTab.revenue);
          scanPaymentPhotos(context, ref, today);
        },
      ),
    if (ref.watch(_addableTablesProvider).isNotEmpty)
      const BarAction(
        'add-record',
        Icons.playlist_add,
        'Add a record',
        addTableRecord,
      ),
    if (ref.watch(leaveAvailableProvider))
      BarAction(
        'ask-leave',
        Icons.luggage_outlined,
        'Ask for leave',
        (context, _) => showLeaveDialog(context, tab: LeaveTab.mine),
      ),
  ];
});

/// Today's report is the work sent for review: ticks what was finished and
/// sends it together (Wrap up my day). With nothing to tick, straight to
/// the box to write what was done.
Future<void> writeTodaysReport(BuildContext context, WidgetRef ref) async {
  final start = ref.read(reportViewProvider);
  final today = start?.meta.today;
  final open = [
    if (start != null)
      for (final t in start.tasks)
        if (t.isOpen &&
            !t.pending &&
            !t.status.needsReason &&
            !t.isSnoozedOn(today!))
          t,
  ];
  if (start == null || open.isEmpty) {
    await openAppLink(context, ref, const AppLink(LinkKind.newTask));
    return;
  }
  final actions = TaskActions(context, ref);
  final sent = await showWrapUp(context, meta: start.meta, tasks: open);
  if (sent == null || sent.isEmpty) return;
  final queued = sent.where((o) => o.queued).length;
  actions.snack(
    'Sent ${sent.length} task${sent.length == 1 ? '' : 's'} for review'
    '${queued == 0 ? '' : ' ($queued not sent yet)'}',
    onUndo: () => actions.undoAll(sent),
  );
}

/// Chooses a table, opens it and starts a record in it.
Future<void> addTableRecord(BuildContext context, WidgetRef ref) async {
  final tables = ref.read(_addableTablesProvider);
  if (tables.isEmpty) return;
  final actions = ref.read(appActionsProvider);
  final open = ref.read(tableRequestProvider.notifier);
  final add = ref.read(tableAddRequestProvider.notifier);
  final table = tables.length == 1
      ? tables.single.id
      : await showAppDialog<int>(
          context: context,
          builder: (_) => _TablePicker(tables: tables),
        );
  if (table == null) return;
  add.set(table);
  open.set(table);
  actions.selectTab(AppTab.tables);
}

class _TablePicker extends StatefulWidget {
  const _TablePicker({required this.tables});
  final List<GridTable> tables;

  @override
  State<_TablePicker> createState() => _TablePickerState();
}

class _TablePickerState extends State<_TablePicker> {
  /// From this many tables there's a box to find one.
  static const _findFrom = 8;

  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final groups = gridTableGroups(widget.tables, _find.text);
    return AppDialog(
      key: const ValueKey('home-table-picker'),
      title: const TrText('Add a record to'),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      content: SizedBox(
        width: 420,
        height: (MediaQuery.sizeOf(context).height * 0.5).clamp(200.0, 460.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.tables.length >= _findFrom)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: SearchField(
                  key: const ValueKey('home-table-find'),
                  controller: _find,
                  autofocus: AppLayout.sidebar(context),
                  onChanged: (_) => setState(() {}),
                  // Enter takes the first one found.
                  onSubmitted: (_) {
                    if (groups.values.firstOrNull?.first case final t?) {
                      Navigator.pop(context, t.id);
                    }
                  },
                  hint: 'Find a table',
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: TrText(
                        'No table like that',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.textMuted),
                      ),
                    ),
                  for (final tables in groups.values)
                    for (final t in tables)
                      ListTile(
                        key: ValueKey('home-table-${t.id}'),
                        leading: Icon(
                          Icons.table_chart_outlined,
                          size: 20,
                          color: c.textMuted,
                        ),
                        title: Text(t.name, style: theme.textTheme.bodyMedium),
                        subtitle: t.group.isEmpty ? null : Text(t.group),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                        onTap: () => Navigator.pop(context, t.id),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
