import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_cells.dart';

/// Everything in one record of [table], and its history.
Future<void> showGridRecord(
  BuildContext context, {
  required int table,
  required String rec,
  required GridWords words,
}) => showDetails<void>(
  context: context,
  builder: (_) => _RecordDialog(table: table, rec: rec, words: words),
);

class _RecordDialog extends ConsumerStatefulWidget {
  const _RecordDialog({
    required this.table,
    required this.rec,
    required this.words,
  });
  final int table;
  final String rec;
  final GridWords words;

  @override
  ConsumerState<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends ConsumerState<_RecordDialog> {
  bool _history = false;
  bool _showEmpty = false;

  List<GridChange>? _changes;
  Object? _error;
  bool _loading = false;

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref
          .read(gridServiceProvider)
          .history(widget.table, widget.rec);
      if (mounted) setState(() => _changes = list);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    // The newest: a refresh behind the dialog shows here too.
    final data = gridDataShown(ref.watch(gridDataProvider(widget.table)));
    final row = data?.rowByRec[widget.rec];

    final Widget body;
    if (data == null || row == null) {
      body = const PanelEmpty(
        icon: Icons.delete_outline,
        title: 'This record isn’t in the table any more',
        message: 'It was deleted, or the table is no longer open to you.',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SoftSegments<bool>(
              selected: _history,
              options: const [
                (false, 'Details', ValueKey('grid-record-details')),
                (true, 'History', ValueKey('grid-record-history')),
              ],
              onChanged: (v) {
                setState(() => _history = v);
                if (v && _changes == null) _load();
              },
            ),
          ),
          const SizedBox(height: 14),
          if (_history)
            _historyList(theme, c, data)
          else
            ..._details(theme, c, data, row, phone),
        ],
      );
    }
    return AlertDialog(
      key: const ValueKey('grid-record-dialog'),
      title: Text(
        data == null || row == null ? 'Record' : widget.words.name(data, row),
      ),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      content: SizedBox(width: 560, child: SingleChildScrollView(child: body)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  List<Widget> _details(
    ThemeData theme,
    Clarity c,
    GridData data,
    GridRow row,
    bool phone,
  ) {
    // The name is the title.
    final fields = data.fields.skip(1).toList();
    final filled = [
      for (final f in fields)
        if (row[f] != null) f,
    ];
    final empty = fields.length - filled.length;
    return [
      for (final f in _showEmpty ? fields : filled)
        _field(theme, c, f, row[f], phone),
      if (empty > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('grid-record-empty'),
            onPressed: () => setState(() => _showEmpty = !_showEmpty),
            child: Text(
              _showEmpty
                  ? 'Hide empty columns'
                  : 'Show $empty empty ${empty == 1 ? 'column' : 'columns'}',
            ),
          ),
        ),
    ];
  }

  Widget _field(
    ThemeData theme,
    Clarity c,
    GridField f,
    Object? v,
    bool phone,
  ) {
    final label = Row(
      children: [
        Icon(
          f.sensitive ? Icons.lock_outline : gridTypeIcon(f.type),
          size: 15,
          color: c.textMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            f.name,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ),
      ],
    );
    final value = _value(theme, c, f, v);
    final stacked = phone || f.type == GridType.longText;
    return Container(
      key: ValueKey('grid-record-field-${f.id}'),
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                const SizedBox(height: 4),
                Padding(padding: const EdgeInsets.only(left: 23), child: value),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: label),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Align(alignment: Alignment.centerLeft, child: value),
                ),
              ],
            ),
    );
  }

  Widget _value(ThemeData theme, Clarity c, GridField f, Object? v) {
    if (v == null) {
      return Text('—', style: TextStyle(color: c.textMuted));
    }
    if (f.type.isChoice) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final t in GridWords.choicesOf(f, v)) GridTag(t, wrap: true),
        ],
      );
    }
    if (f.type == GridType.files && v is List) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final x in v)
            if (x is Map)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(Icons.attach_file, size: 15, color: c.textMuted),
                    const SizedBox(width: 6),
                    Flexible(child: Text('${x['name'] ?? 'File'}')),
                  ],
                ),
              ),
          Text(
            'The files themselves are still in Airtable.',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      );
    }
    final text = widget.words.text(f, v);
    return SelectableText(text, style: theme.textTheme.bodyMedium);
  }

  Widget _historyList(ThemeData theme, Clarity c, GridData data) {
    final list = _changes;
    if (list == null) {
      return _error == null
          ? const Skeleton(lines: 4)
          : PanelEmpty(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t read the history',
              message: describeGridError(_error!),
              actions: [('Try again', _load)],
            );
    }
    if (list.isEmpty) {
      return const PanelEmpty(
        icon: Icons.history,
        title: 'No changes yet',
        message: 'Changes since the table was copied into the app show here.',
      );
    }
    final when = DateFormat('d MMM y, h:mm a');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final h in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: h.who.isEmpty ? 'Someone' : h.who,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    children: [
                      TextSpan(
                        text: switch (h.action) {
                          'added' => ' added this record',
                          'deleted' => ' deleted this record',
                          'restored' => ' put this record back',
                          _ => ' made a change',
                        },
                        style: const TextStyle(fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  when.format(h.at),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
                if (h.action == 'changed')
                  for (final f in data.fields)
                    if (h.before.containsKey(f.key) ||
                        h.after.containsKey(f.key))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: _change(theme, c, f, h),
                      ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _change(ThemeData theme, Clarity c, GridField f, GridChange h) {
    String say(Object? v) => v == null
        ? 'empty'
        : f.type == GridType.checkbox
        ? 'ticked'
        : widget.words.text(f, v);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.neutralBg.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${f.name}: ',
              style: TextStyle(color: c.textMuted),
            ),
            TextSpan(
              text: say(h.before[f.key]),
              style: TextStyle(
                color: c.textMuted,
                decoration: h.before[f.key] == null
                    ? null
                    : TextDecoration.lineThrough,
              ),
            ),
            const TextSpan(text: '  →  '),
            TextSpan(text: say(h.after[f.key])),
          ],
        ),
        style: theme.textTheme.bodySmall?.copyWith(color: c.text),
      ),
    );
  }
}
