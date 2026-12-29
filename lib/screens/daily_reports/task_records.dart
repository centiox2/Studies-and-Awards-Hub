import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/edit_queue.dart' show EditArea;
import '../../services/grid_edits.dart';
import '../../services/grid_search.dart' show openGridRecordAt;
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/profile_service.dart' show staffDirectoryProvider;
import '../../services/task_records.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/queued_edits.dart';
import '../tables/grid_cells.dart';
import '../tables/grid_editing.dart';
import '../tables/grid_find.dart';
import '../tables/grid_record.dart';
import '../tables/grid_undo.dart';
import 'chat/chat_style.dart' show ChatColors;
import 'report_editor.dart' show reportSnack;

/// As the task window's other links ("Attach a file").
ButtonStyle _linkStyle(BuildContext context) => TextButton.styleFrom(
  foregroundColor: ChatColors.of(context).link,
  visualDensity: VisualDensity.compact,
  padding: const EdgeInsets.symmetric(horizontal: 8),
  textStyle: Theme.of(context).textTheme.labelLarge
      ?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600),
);

/// Finds a record in the tables and links it to [task]; [linked]: those it
/// has already. [messages]: where it says what went wrong, if not on the
/// page of [context].
Future<void> linkTaskRecord(
  BuildContext context,
  WidgetRef ref,
  int task,
  Set<(int, String)> linked, {
  ScaffoldMessengerState? messages,
}) async {
  final messenger = messages ?? ScaffoldMessenger.of(context);
  if (linked.length >= maxTaskRecords) {
    reportSnack(messenger, 'A task can have up to $maxTaskRecords records.');
    return;
  }
  final picked = await pickGridRecord(context, without: linked);
  if (picked == null || !context.mounted) return;
  try {
    await ref
        .read(taskRecordsProvider(task).notifier)
        .link(picked.table, picked.rec);
  } catch (e) {
    if (messenger.mounted) reportSnack(messenger, describeTaskRecordError(e));
  }
}

/// The records linked to a task, each with its main fields, to change here.
/// [onLeave] closes the task, to go to the Tables page.
class TaskRecordsBox extends ConsumerWidget {
  const TaskRecordsBox({
    super.key,
    required this.task,
    required this.records,
    required this.onLeave,
  });

  final int task;
  final TaskRecords records;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final few = records.count <= 2;
    final more = records.other;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final t in records.tables)
          for (final r in t.data.rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _RecordCard(
                key: ValueKey('task-record-${t.id}-${r.rec}'),
                task: task,
                table: t,
                row: r,
                open: few,
                onLeave: onLeave,
              ),
            ),
        if (more > 0)
          Padding(
            key: const ValueKey('task-records-other'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(Icons.lock_outline, size: 14, color: c.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${more == 1 ? '1 record' : '$more records'} in tables '
                    'that aren’t open to you',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (ref.watch(gridTablesProvider).value?.isNotEmpty ?? false)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('task-records-link'),
              style: _linkStyle(context),
              onPressed: () =>
                  linkTaskRecord(context, ref, task, records.linked),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Link a record'),
            ),
          ),
      ],
    );
  }
}

class _RecordCard extends ConsumerStatefulWidget {
  const _RecordCard({
    super.key,
    required this.task,
    required this.table,
    required this.row,
    required this.open,
    required this.onLeave,
  });

  final int task;
  final TaskRecordTable table;
  final GridRow row;

  /// Whether its fields show at first.
  final bool open;
  final VoidCallback onLeave;

  @override
  ConsumerState<_RecordCard> createState() => _RecordCardState();
}

class _RecordCardState extends ConsumerState<_RecordCard> {
  late bool _open = widget.open;

  /// The whole table is being read, to show all of the record.
  bool _reading = false;

  int get _table => widget.table.id;
  String get _rec => widget.row.rec;

  /// The record as it is now: from its table when that was read, which is
  /// then the newest.
  GridRow get _now =>
      gridDataLoaded(ref.exists, ref.read, _table)?.rowByRec[_rec] ??
      widget.row;

  GridWords _words = const GridWords();

  String _name(GridRow row) => _words.name(widget.table.data, row);

  Future<void> _ask(BuildContext cell, GridField f) async {
    // As it's seen now: changed by someone else meanwhile, it asks.
    final row = _now;
    final box = cell.findRenderObject()! as RenderBox;
    final to = await askGridValue(
      cell,
      f,
      row[f],
      near: gridTouch ? null : box.localToGlobal(Offset.zero) & box.size,
    );
    if (to != null && mounted) await _save(row, f, to.value);
  }

  /// Puts [to] in [f]. [back]: this takes a change back.
  Future<void> _save(
    GridRow row,
    GridField f,
    Object? to, {
    bool back = false,
  }) async {
    if (gridSameCell(row[f], to)) return;
    final messenger = ScaffoldMessenger.of(context);
    final records = ref.read(taskRecordsProvider(widget.task).notifier);
    final history = ref.read(gridUndoProvider(_table));
    final label = '${f.name} · ${_name(row)}';
    final part = GridBefore(row.rec, {f.key: row[f]}, {f.key: to});
    final step = GridCellsStep(label)..parts.add(part);
    // It can be taken back from the Tables page as well.
    history.add(step, back ? GridDid.undone : GridDid.now);
    try {
      final saved = await records.change(_table, row, f, to, label: label);
      part.kept(saved);
      if (saved.clashes.containsKey(f.key)) {
        history.forget(step);
        if (!mounted) return;
        final theirs = saved.clashes[f.key];
        final mine = await askGridClash(
          context,
          _words,
          [f],
          {f: to},
          saved.clashes,
        );
        if (mine != true || !mounted) return;
        await _save(
          row.withCells({...row.cells, f.key: theirs}),
          f,
          to,
          back: back,
        );
        return;
      }
      if (!messenger.mounted) return;
      reportSnack(
        messenger,
        saved.waiting
            ? '${f.name} is kept on this device until it can be sent'
            : back
            ? '${f.name} is as it was'
            : '${f.name} saved in ${widget.table.name}',
        onUndo: back || saved.waiting
            ? null
            : () {
                if (!mounted || !history.forget(step)) return;
                // Against what this change left there.
                final now = _now;
                _save(
                  now.withCells({...now.cells, f.key: part.after[f.key]}),
                  f,
                  part.cells[f.key],
                  back: true,
                );
              },
      );
    } catch (e) {
      history.forget(step);
      if (messenger.mounted) {
        reportSnack(messenger, '$label: ${describeGridError(e)}');
      }
    }
  }

  /// Everything in it, as on the Tables page: that reads the whole table.
  Future<void> _all() async {
    if (_reading) return;
    final messenger = ScaffoldMessenger.of(context);
    final table = gridDataProvider(_table);
    setState(() => _reading = true);
    try {
      if (ref.exists(table) && ref.read(table).hasError) ref.invalidate(table);
      await ref.read(table.future);
      if (!mounted) return;
      setState(() => _reading = false);
      await showGridRecord(context, table: _table, rec: _rec);
    } catch (e) {
      if (messenger.mounted) reportSnack(messenger, describeGridError(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _takeOff() async {
    final messenger = ScaffoldMessenger.of(context);
    final records = ref.read(taskRecordsProvider(widget.task).notifier);
    final table = _table, rec = _rec, name = _name(_now);
    Future<void> link(bool on) async {
      try {
        await records.link(table, rec, on: on);
        if (!on && messenger.mounted) {
          reportSnack(
            messenger,
            '$name is no longer on this task',
            onUndo: () => link(true),
          );
        }
      } catch (e) {
        if (messenger.mounted) {
          reportSnack(messenger, describeTaskRecordError(e));
        }
      }
    }

    await link(false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final small = widget.table.data;
    final whole = gridDataLoaded(ref.exists, ref.watch, _table);
    final row = whole?.rowByRec[_rec] ?? widget.row;
    final mayEdit = (whole ?? small).mayEdit;
    final people = small.fields.any((f) => f.type == GridType.people)
        ? ref.watch(staffDirectoryProvider).value
        : null;
    _words = GridWords(
      people: {for (final p in people ?? const []) p.id: p.fullName},
    );
    final fields = small.fields.skip(1).toList();
    // Closed, it still says where the record is.
    final tag = _open
        ? null
        : fields
              .where((f) => f.type == GridType.choice)
              .take(1)
              .map((f) => GridWords.choicesOf(f, row[f]).firstOrNull)
              .nonNulls
              .firstOrNull;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12.5,
    );
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _open,
              child: InkWell(
                key: ValueKey('task-record-head-$_rec'),
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.table_chart_outlined,
                        size: 18,
                        color: c.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _name(row),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontSize: 14.5,
                              ),
                            ),
                            Text(
                              widget.table.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ],
                        ),
                      ),
                      if (tag != null) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 132),
                          child: GridTag(tag),
                        ),
                      ],
                      const SizedBox(width: 4),
                      PhoneMoreMenu(
                        key: ValueKey('task-record-more-$_rec'),
                        outlined: false,
                        items: [
                          (
                            key: const ValueKey('task-record-tables'),
                            icon: Icons.table_chart_outlined,
                            label: 'Open in Tables',
                            onTap: () {
                              openGridRecordAt(ref, _table, _rec);
                              widget.onLeave();
                            },
                          ),
                          (
                            key: const ValueKey('task-record-off'),
                            icon: Icons.link_off,
                            label: 'Take off this task',
                            onTap: _takeOff,
                          ),
                        ],
                      ),
                      AnimatedRotation(
                        duration: const Duration(milliseconds: 140),
                        turns: _open ? .5 : 0,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ),
            if (_open) ...[
              Divider(height: 1, color: c.borderSubtle),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QueuedEditsBox(
                      area: EditArea.grid,
                      target: '$_table/$_rec',
                    ),
                    _fields(theme, c, fields, row, mayEdit),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                  child: TextButton(
                    key: ValueKey('task-record-all-$_rec'),
                    style: _linkStyle(context),
                    onPressed: _reading ? null : _all,
                    child: _reading
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: 'Opening the record',
                            ),
                          )
                        : const Text('Show all fields'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Two beside each other where there's room.
  Widget _fields(
    ThemeData theme,
    Clarity c,
    List<GridField> fields,
    GridRow row,
    bool mayEdit,
  ) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final two = box.maxWidth / scale >= 480;
      Widget field(GridField f) => _field(theme, c, f, row, mayEdit, scale);
      if (!two) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final f in fields) field(f)],
        );
      }
      return Column(
        children: [
          for (var i = 0; i < fields.length; i += 2)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field(fields[i])),
                const SizedBox(width: 16),
                Expanded(
                  child: i + 1 < fields.length
                      ? field(fields[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
        ],
      );
    },
  );

  Widget _field(
    ThemeData theme,
    Clarity c,
    GridField f,
    GridRow row,
    bool mayEdit,
    double scale,
  ) {
    final v = row[f];
    final edit = mayEdit && gridCanEdit(f);
    final tags = f.type.isChoice
        ? GridWords.choicesOf(f, v)
        : const <GridChoice>[];
    final text = _words.text(f, v).trim();
    final Widget value = f.type == GridType.checkbox
        ? Icon(
            v == true ? Icons.check_box : Icons.check_box_outline_blank,
            size: 20,
            color: v == true ? c.text : c.textMuted,
            semanticLabel: v == true ? 'Ticked' : 'Not ticked',
          )
        : tags.isNotEmpty
        ? Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [for (final t in tags) GridTag(t, wrap: true)],
          )
        : Text(
            text.isEmpty ? (edit ? 'Set' : '–') : GridWords.oneLine(text),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              color: text.isEmpty ? c.textMuted : null,
            ),
          );
    final line = ConstrainedBox(
      constraints: BoxConstraints(minHeight: gridTouch ? 42 : 34),
      child: Row(
        children: [
          SizedBox(
            width: 104 * scale.clamp(1, 1.4),
            child: Text(
              f.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Align(alignment: Alignment.centerLeft, child: value),
            ),
          ),
          if (edit && f.type != GridType.checkbox)
            Icon(Icons.expand_more, size: 16, color: c.textMuted),
        ],
      ),
    );
    if (!edit) {
      return KeyedSubtree(
        key: ValueKey('task-field-${f.id}-$_rec'),
        child: line,
      );
    }
    return Builder(
      builder: (cell) => Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('task-field-${f.id}-$_rec'),
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: () => _ask(cell, f),
          child: line,
        ),
      ),
    );
  }
}

/// The records a new task will be linked to, to take one off or find
/// another.
class NewTaskRecords extends StatelessWidget {
  const NewTaskRecords({
    super.key,
    required this.records,
    required this.enabled,
    required this.onChanged,
  });

  final List<TaskRecordRef> records;
  final bool enabled;
  final ValueChanged<List<TaskRecordRef>> onChanged;

  /// Finds one more; null: none was chosen.
  static Future<List<TaskRecordRef>?> pick(
    BuildContext context,
    List<TaskRecordRef> records,
  ) async {
    final picked = await pickGridRecord(
      context,
      without: {for (final r in records) (r.table, r.rec)},
    );
    if (picked == null) return null;
    return [
      ...records,
      TaskRecordRef(
        table: picked.table,
        rec: picked.rec,
        name: picked.name,
        tableName: picked.tableName,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in records)
          Row(
            key: ValueKey('report-record-${r.rec}'),
            children: [
              Icon(
                Icons.table_chart_outlined,
                size: 17,
                color: c.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: r.name.isEmpty ? 'No name' : r.name,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                    children: [
                      TextSpan(
                        text: '  ${r.tableName}',
                        style: TextStyle(
                          color: c.textMuted,
                          fontWeight: FontWeight.w400,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              IconButton(
                key: ValueKey('report-record-off-${r.rec}'),
                tooltip: 'Take it off',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: enabled
                    ? () => onChanged([
                        for (final x in records)
                          if (x != r) x,
                      ])
                    : null,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        if (records.length < maxTaskRecords)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('report-records-add'),
              onPressed: enabled
                  ? () async {
                      final now = await pick(context, records);
                      if (now != null) onChanged(now);
                    }
                  : null,
              icon: const Icon(Icons.add, size: 18),
              label: Text(
                records.isEmpty ? 'Link a record' : 'Link another record',
              ),
            ),
          ),
      ],
    );
  }
}
