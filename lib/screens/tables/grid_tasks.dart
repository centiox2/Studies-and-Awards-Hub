import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/task_records.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../daily_reports/report_editor.dart' show showReportEditor;
import '../revenue/payment_links.dart' show openLinkedTask;
import '../../l10n/words.dart';

/// The tasks a record is linked to, to open, and a new one about it
/// ([name] and [tableName]: what the record and its table are called).
/// Nothing for who doesn't have the Tasks page.
class GridRecordTasks extends ConsumerStatefulWidget {
  const GridRecordTasks({
    super.key,
    required this.table,
    required this.tableName,
    required this.rec,
    required this.name,
    required this.say,
  });

  final int table;
  final String tableName;
  final String rec;
  final String name;
  final ValueChanged<String> say;

  @override
  ConsumerState<GridRecordTasks> createState() => _GridRecordTasksState();
}

class _GridRecordTasksState extends ConsumerState<GridRecordTasks> {
  static const _few = 3;
  bool _all = false;
  bool _busy = false;

  Future<void> _make({bool assign = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(dailyReportsProvider);
      final meta = ref.read(reportStartProvider)?.meta ?? await service.meta();
      if (!mounted) return;
      final saved = await showReportEditor(
        context,
        meta: meta,
        assign: assign,
        records: [
          TaskRecordRef(
            table: widget.table,
            rec: widget.rec,
            name: widget.name,
            tableName: widget.tableName,
          ),
        ],
      );
      if (saved == null || !mounted) return;
      ref.invalidate(
        recordTasksProvider((table: widget.table, rec: widget.rec)),
      );
      widget.say(
        saved.pending
            ? 'The task is sent, with this record, once you’re online'
            : 'The task was made',
      );
    } catch (e) {
      if (mounted) widget.say(describeReportError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(availableAppTabsProvider).contains(AppTab.dailyReports)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final c = context.clarity;
    final tasks =
        ref
            .watch(recordTasksProvider((table: widget.table, rec: widget.rec)))
            .value ??
        const <RecordTask>[];
    final assigns =
        ref.watch(reportStartProvider.select((s) => s?.meta.canAssign)) ??
        false;
    final shown = _all ? tasks : tasks.take(_few);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Container(
      key: const ValueKey('grid-record-tasks'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.task_alt, size: 16, color: c.textSecondary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      tasks.isEmpty ? 'No tasks yet' : 'Tasks',
                      style: tasks.isEmpty
                          ? muted
                          : theme.textTheme.titleSmall?.copyWith(
                              fontSize: 13.5,
                            ),
                    ),
                  ),
                ],
              ),
              Wrap(
                children: [
                  if (assigns)
                    TextButton(
                      key: const ValueKey('grid-record-task-assign'),
                      onPressed: _busy ? null : () => _make(assign: true),
                      child: const Text('Assign'),
                    ),
                  TextButton.icon(
                    key: const ValueKey('grid-record-task-new'),
                    onPressed: _busy ? null : _make,
                    icon: const Icon(Icons.add, size: 18),
                    label: const TrText('New task'),
                  ),
                ],
              ),
            ],
          ),
          for (final t in shown)
            InkWell(
              key: ValueKey('grid-record-task-${t.id}'),
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: () => openLinkedTask(context, ref, t.id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 7, 6, 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: t.approved ? c.textMuted : null,
                            ),
                          ),
                          Text(
                            [
                              if (t.person.isNotEmpty) t.person,
                              t.state,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 18, color: c.textMuted),
                  ],
                ),
              ),
            ),
          if (tasks.length > _few)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('grid-record-tasks-all'),
                onPressed: () => setState(() => _all = !_all),
                child: Text(
                  _all ? 'Show fewer' : 'Show all ${tasks.length} tasks',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
