import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../state/app_state.dart';
import 'motion.dart';

/// Which columns of a table show and in what order, as someone arranged
/// them (Columns). Empty: the table's own order, everything shown.
///
/// Columns are named by their heading. A column the table gains later
/// (a new one in Airtable) shows in its own place among the others; one
/// it loses is simply left out.
class ColumnLayout {
  const ColumnLayout({this.order = const [], this.hidden = const {}});

  /// The arranged order (may name columns the table no longer has).
  final List<String> order;
  final Set<String> hidden;

  static const standard = ColumnLayout();

  bool get isStandard => order.isEmpty && hidden.isEmpty;

  /// Every column of [columns] (the table's own order) in this order:
  /// [pinned] first, the arranged ones next, new ones after the column
  /// they follow in the table's order.
  List<String> arrange(List<String> columns, {required String pinned}) {
    final known = columns.toSet();
    final out = <String>[];
    for (final id in order) {
      if (known.contains(id) && id != pinned && !out.contains(id)) out.add(id);
    }
    for (final (i, id) in columns.indexed) {
      if (id == pinned || out.contains(id)) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = out.indexOf(columns[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      out.insert(at, id);
    }
    return [if (known.contains(pinned)) pinned, ...out];
  }

  /// The columns shown, in order. [pinned] (the name) always shows, so
  /// there's never an empty table.
  List<String> visible(List<String> columns, {required String pinned}) => [
    for (final id in arrange(columns, pinned: pinned))
      if (id == pinned || !hidden.contains(id)) id,
  ];

  String encode() => jsonEncode({'order': order, 'hidden': hidden.toList()});

  static ColumnLayout decode(String? raw) {
    if (raw == null || raw.isEmpty) return standard;
    try {
      final j = jsonDecode(raw) as Map;
      return ColumnLayout(
        order: [for (final o in (j['order'] as List? ?? const [])) '$o'],
        hidden: {for (final h in (j['hidden'] as List? ?? const [])) '$h'},
      );
    } catch (_) {
      return standard;
    }
  }
}

/// A table's column layout ([table]: "students", "applications"), kept on
/// this device for the person signed in (another person on the same
/// computer has their own). There's no per-person settings store online
/// yet, so it doesn't follow them to other devices.
final columnLayoutProvider =
    NotifierProvider.family<ColumnLayoutNotifier, ColumnLayout, String>(
      ColumnLayoutNotifier.new,
    );

class ColumnLayoutNotifier extends Notifier<ColumnLayout> {
  ColumnLayoutNotifier(this.table);
  final String table;

  late String _key;

  @override
  ColumnLayout build() {
    final user = ref.watch(currentUserProvider.select((u) => u?.id));
    _key = 'columns.$table.${user == null ? 'device' : 'user.$user'}';
    try {
      return ColumnLayout.decode(ref.read(uiPrefProvider).get(_key));
    } catch (_) {
      return ColumnLayout.standard; // No database (some tests).
    }
  }

  void set(ColumnLayout layout) {
    state = layout;
    try {
      final prefs = ref.read(uiPrefProvider);
      layout.isStandard ? prefs.remove(_key) : prefs.set(_key, layout.encode());
    } catch (_) {
      // Kept while the app is open.
    }
  }

  void reset() => set(ColumnLayout.standard);
}

/// The Columns button over a table.
class ColumnsButton extends StatelessWidget {
  const ColumnsButton({
    super.key,
    required this.onPressed,
    this.changed = false,
  });

  final VoidCallback onPressed;

  /// Arranged differently from the table's own: a dot says so.
  final bool changed;

  @override
  Widget build(BuildContext context) => Badge(
    isLabelVisible: changed,
    smallSize: 7,
    // Inside the button's corner, not floating off it.
    offset: const Offset(-6, 6),
    backgroundColor: context.clarity.accent,
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.view_column_outlined, size: 16),
      label: const Text('Columns'),
    ),
  );
}

/// Show, hide and reorder a table's [columns] (the table's own order).
/// [pinned] (the name) stays first and shown. Returns the new layout, or
/// null when cancelled.
Future<ColumnLayout?> showColumnChooser(
  BuildContext context, {
  required String title,
  required List<String> columns,
  required String pinned,
  required ColumnLayout layout,
}) => showAppDialog<ColumnLayout>(
  context: context,
  builder: (_) => _ColumnChooser(
    title: title,
    columns: columns,
    pinned: pinned,
    layout: layout,
  ),
);

class _ColumnChooser extends StatefulWidget {
  const _ColumnChooser({
    required this.title,
    required this.columns,
    required this.pinned,
    required this.layout,
  });

  final String title;
  final List<String> columns;
  final String pinned;
  final ColumnLayout layout;

  @override
  State<_ColumnChooser> createState() => _ColumnChooserState();
}

class _ColumnChooserState extends State<_ColumnChooser> {
  /// Every column but the pinned one, in order.
  late List<String> _order;
  late Set<String> _hidden;

  /// What this started from (the standard one after Reset).
  late ColumnLayout _base;

  @override
  void initState() {
    super.initState();
    _from(widget.layout);
  }

  void _from(ColumnLayout l) {
    _base = l;
    _order = [
      for (final id in l.arrange(widget.columns, pinned: widget.pinned))
        if (id != widget.pinned) id,
    ];
    _hidden = {
      for (final h in l.hidden)
        if (_order.contains(h)) h,
    };
  }

  ColumnLayout get _result {
    final standard = [
      for (final id in widget.columns)
        if (id != widget.pinned) id,
    ];
    // Columns the table doesn't have just now (another tab's, or extra
    // Airtable ones no row shows) keep how they were arranged.
    final here = widget.columns.toSet();
    final before = _base;
    final order = [..._order];
    for (final (i, id) in before.order.indexed) {
      if (here.contains(id) || order.contains(id)) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = order.indexOf(before.order[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      order.insert(at, id);
    }
    final hidden = {
      ..._hidden,
      for (final h in before.hidden)
        if (!here.contains(h)) h,
    };
    final sameOrder =
        standard.length == order.length &&
        [for (var i = 0; i < order.length; i++) standard[i] == order[i]]
            .every((x) => x);
    return ColumnLayout(order: sameOrder ? const [] : order, hidden: hidden);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final shown = 1 + _order.where((id) => !_hidden.contains(id)).length;
    final total = 1 + _order.length;
    final height = MediaQuery.sizeOf(context).height;

    Widget row({
      required String id,
      required bool on,
      ValueChanged<bool?>? onChanged,
      Widget? handle,
      Widget? lead,
    }) => Container(
      height: 44,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: Checkbox(
              key: ValueKey('columns-check-$id'),
              value: on,
              onChanged: onChanged,
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              id,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: on ? c.text : c.textMuted,
              ),
            ),
          ),
          ?lead,
          SizedBox(width: 40, child: handle),
        ],
      ),
    );

    return AlertDialog(
      key: const ValueKey('columns-dialog'),
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      content: SizedBox(
        width: 400,
        height: (height * 0.6).clamp(260.0, 560.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Untick a column to hide it; drag its handle to move it. '
              '$shown of $total shown.',
              key: const ValueKey('columns-count'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: 10),
            // The name: always first and shown.
            row(
              id: widget.pinned,
              on: true,
              lead: Tooltip(
                message: 'Always first',
                child: Icon(Icons.lock_outline, size: 16, color: c.textMuted),
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                key: const ValueKey('columns-list'),
                buildDefaultDragHandles: false,
                itemCount: _order.length,
                // [to] already allows for the row taken out.
                onReorderItem: (from, to) =>
                    setState(() => _order.insert(to, _order.removeAt(from))),
                itemBuilder: (context, i) {
                  final id = _order[i];
                  return Material(
                    key: ValueKey('columns-row-$id'),
                    color: Colors.transparent,
                    child: row(
                      id: id,
                      on: !_hidden.contains(id),
                      onChanged: (v) => setState(
                        () => v == true ? _hidden.remove(id) : _hidden.add(id),
                      ),
                      handle: ReorderableDragStartListener(
                        index: i,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: Tooltip(
                            message: 'Drag to move',
                            child: Icon(
                              Icons.drag_indicator,
                              key: ValueKey('columns-drag-$id'),
                              size: 20,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          key: const ValueKey('columns-reset'),
          onPressed: () => setState(() => _from(ColumnLayout.standard)),
          icon: const Icon(Icons.restart_alt, size: 16),
          label: const Text('Reset to default'),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('columns-apply'),
              onPressed: () => Navigator.pop(context, _result),
              child: const Text('Apply'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Lets a page ask its table for the rows in the order shown (a heading
/// may have sorted them), for Copy. The table answers while it's on
/// screen; null otherwise.
class TableOrder<T> {
  List<T> Function()? _read;

  List<T>? call() => _read?.call();

  /// For the table: [read] answers from now on (null: no longer).
  void attach(List<T> Function()? read) => _read = read;

  /// For the table: stops answering, if [read] still does.
  void detach(List<T> Function() read) {
    if (_read == read) _read = null;
  }
}
