import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_cells.dart';
import 'grid_editing.dart' show showGridNear;
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/fields.dart';

/// What a tool's panel does with a change: shown at once, as in Airtable.
/// None (phones): a page of its own, with Apply.
typedef GridLive = ({Rect near, ValueChanged<GridViewConfig> onChanged});

Future<GridViewConfig?> _tool(
  BuildContext context,
  GridLive? live,
  double width,
  Widget Function(ValueChanged<GridViewConfig>? live) build,
) => live == null
    ? showAppDialog<GridViewConfig>(
        page: true,
        context: context,
        builder: (_) => build(null),
      )
    : showGridNear<GridViewConfig>(
        context,
        near: live.near,
        width: width,
        height: 620,
        builder: (_) => build(live.onChanged),
      );

/// The Filter tool: which records to show, with a new filter on [add]
/// started. Null when cancelled, or when it was [live].
Future<GridViewConfig?> showGridFilters(
  BuildContext context,
  GridData data,
  GridViewConfig config, {
  GridField? add,
  GridLive? live,
}) => _tool(
  context,
  live,
  660,
  (live) => _FilterDialog(data: data, config: config, add: add, live: live),
);

/// The Sort tool: the order of the records.
Future<GridViewConfig?> showGridSorting(
  BuildContext context,
  GridData data,
  GridViewConfig config, {
  GridLive? live,
}) => _tool(
  context,
  live,
  520,
  (live) => _SortDialog(data: data, config: config, live: live),
);

/// The Group tool: what to group the records by.
Future<GridViewConfig?> showGridGrouping(
  BuildContext context,
  GridData data,
  GridViewConfig config, {
  GridLive? live,
}) => _tool(
  context,
  live,
  380,
  (live) => _GroupDialog(data: data, config: config, live: live),
);

/// The Hide fields tool: which columns show, and in what order.
Future<void> showGridHide(
  BuildContext context,
  GridData data,
  GridViewConfig config, {
  required GridLive live,
}) => _tool(
  context,
  live,
  330,
  (live) => _HidePanel(data: data, config: config, live: live!),
);

/// A tool as a dialog with Apply, or (live) as a panel under its button.
Widget _toolFrame(
  BuildContext context, {
  required String name,
  required String title,
  required double width,
  required Widget body,
  required bool live,
  required VoidCallback onApply,
}) {
  if (live) {
    return Padding(
      key: ValueKey('grid-$name-dialog'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: context.clarity.textSecondary),
          ),
          const SizedBox(height: 10),
          Flexible(child: SingleChildScrollView(child: body)),
        ],
      ),
    );
  }
  return AppDialog(
    key: ValueKey('grid-$name-dialog'),
    title: Text(title),
    content: SizedBox(
      width: width,
      child: SingleChildScrollView(child: body),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      FilledButton(
        key: ValueKey('grid-$name-apply'),
        onPressed: onApply,
        child: const TrText('Apply'),
      ),
    ],
  );
}

/// Whether records can be grouped by [f].
bool gridCanGroup(GridField f) => switch (f.type) {
  GridType.longText || GridType.files || GridType.links => false,
  _ => true,
};

/// The two orders of a column, in Airtable's words.
(String, String) gridSortWays(GridField f) => switch (f.type) {
  GridType.number ||
  GridType.money ||
  GridType.date ||
  GridType.datetime => ('1 → 9', '9 → 1'),
  GridType.checkbox => ('Unticked first', 'Ticked first'),
  GridType.choice || GridType.choices => ('First → Last', 'Last → First'),
  GridType.files => ('Fewest first', 'Most first'),
  _ => ('A → Z', 'Z → A'),
};

/// A column, for an [AppSelect].
DropdownMenuItem<int?> _fieldItem(BuildContext context, GridField f) =>
    DropdownMenuItem(
      value: f.id,
      child: Row(
        children: [
          Icon(
            gridTypeIcon(f.type),
            size: 15,
            color: context.clarity.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(f.name, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );

class _Draft {
  _Draft(this.field, this.op, Object? value) {
    if (value is List) {
      choices = {for (final v in value) '$v'};
    } else if (value != null) {
      text.text = '$value';
    }
  }
  GridField field;
  GridOp op;
  final text = TextEditingController();
  Set<String> choices = {};

  GridFilter get filter => GridFilter(
    field.id,
    op,
    op.alone
        ? null
        : op == GridOp.anyOf || op == GridOp.noneOf
        ? choices.toList()
        : text.text.trim(),
  );
}

class _FilterDialog extends StatefulWidget {
  const _FilterDialog({
    required this.data,
    required this.config,
    this.add,
    this.live,
  });
  final GridData data;
  final GridViewConfig config;
  final GridField? add;
  final ValueChanged<GridViewConfig>? live;

  @override
  State<_FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<_FilterDialog> {
  late bool _any = widget.config.matchAny;
  late final List<_Draft> _drafts = [
    for (final f in widget.config.filters)
      if (widget.data.fieldById[f.field] case final field?)
        if (GridOp.of(field.type).contains(f.op)) _Draft(field, f.op, f.value),
  ];

  /// Removed ones, let go of with the dialog (their boxes may still be
  /// on screen this frame).
  final _removed = <_Draft>[];

  @override
  void initState() {
    super.initState();
    if (widget.add case final f? when _drafts.length < 20) {
      _drafts.add(_Draft(f, GridOp.of(f.type).first, null));
    }
    if (_drafts.isEmpty) _add();
  }

  Timer? _soon;

  /// Changes something, and shows the records so at once when live.
  void _set(VoidCallback change) {
    setState(change);
    _soon?.cancel();
    _soon = null;
    widget.live?.call(_result);
  }

  /// Typed: once the typing pauses.
  void _typed() {
    if (widget.live == null) return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 250), () {
      _soon = null;
      if (mounted) widget.live?.call(_result);
    });
  }

  @override
  void dispose() {
    if (_soon != null) {
      // Closed right after typing: that counts too.
      _soon!.cancel();
      final live = widget.live, last = _result;
      scheduleMicrotask(() => live?.call(last));
    }
    for (final d in [..._drafts, ..._removed]) {
      d.text.dispose();
    }
    super.dispose();
  }

  void _add() {
    final fields = widget.data.fields;
    // What people filter by most: the first choice column
    // not filtered yet.
    final f =
        fields
            .where(
              (f) =>
                  f.type == GridType.choice &&
                  !_drafts.any((d) => d.field == f),
            )
            .firstOrNull ??
        fields.first;
    _drafts.add(_Draft(f, GridOp.of(f.type).first, null));
  }

  Future<void> _pickDay(_Draft d) async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(d.text.text) ?? now,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (day == null || !mounted) return;
    _set(() => d.text.text = DateFormat('yyyy-MM-dd').format(day));
  }

  Future<void> _pickChoices(_Draft d) async {
    final picked = await showAppDialog<Set<String>>(
      page: true,
      context: context,
      builder: (_) => _ChoicesDialog(field: d.field, chosen: d.choices),
    );
    if (picked != null && mounted) _set(() => d.choices = picked);
  }

  Widget _value(_Draft d) {
    final theme = Theme.of(context);
    final c = context.clarity;
    switch (d.op) {
      case GridOp.anyOf || GridOp.noneOf:
        final names = [for (final id in d.choices) ?d.field.choices[id]?.name];
        return OutlinedButton(
          key: const ValueKey('grid-filter-choices'),
          onPressed: () => _pickChoices(d),
          style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
          child: Text(
            names.isEmpty
                ? 'Choose…'
                : names.length <= 2
                ? names.join(', ')
                : '${names.first} and ${names.length - 1} more',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case GridOp.on || GridOp.before || GridOp.after:
        final day = DateTime.tryParse(d.text.text);
        return OutlinedButton.icon(
          key: const ValueKey('grid-filter-day'),
          onPressed: () => _pickDay(d),
          style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
          icon: const Icon(Icons.calendar_today_outlined, size: 15),
          label: Text(
            day == null ? 'Choose a day…' : DateFormat('d MMM y').format(day),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case _:
        final days = d.op == GridOp.lastDays || d.op == GridOp.nextDays;
        final number = days || d.field.type.isNumber;
        return TextField(
          key: const ValueKey('grid-filter-text'),
          controller: d.text,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : null,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            isDense: true,
            hintText: number ? '0' : 'Text',
            suffixText: days ? 'days' : null,
            suffixStyle: TextStyle(color: c.textMuted),
          ),
          onChanged: (_) => _typed(),
          onSubmitted: (_) => _apply(),
        );
    }
  }

  GridViewConfig get _result => widget.config.copyWith(
    filters: [
      for (final d in _drafts)
        if (d.filter.complete) d.filter,
    ],
    matchAny: _any,
  );

  void _apply() =>
      widget.live == null ? Navigator.pop(context, _result) : _set(() {});

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;

    Widget row(_Draft d) {
      final field = AppSelect<int?>(
        key: const ValueKey('grid-filter-field'),
        value: d.field.id,
        isExpanded: true,
        isDense: true,
        menuMaxHeight: 420,
        decoration: const InputDecoration(isDense: true),
        items: [for (final f in widget.data.fields) _fieldItem(context, f)],
        onChanged: (id) => _set(() {
          final f = widget.data.fieldById[id];
          if (f == null) return;
          final kept = GridOp.of(f.type).contains(d.op) && !f.type.isChoice;
          d.field = f;
          if (!kept) {
            d.op = GridOp.of(f.type).first;
            d.text.clear();
          }
          d.choices = {};
        }),
      );
      final op = AppSelect<GridOp>(
        key: const ValueKey('grid-filter-op'),
        value: d.op,
        isExpanded: true,
        isDense: true,
        decoration: const InputDecoration(isDense: true),
        items: [
          for (final o in GridOp.of(d.field.type))
            DropdownMenuItem(value: o, child: Text(o.label)),
        ],
        onChanged: (o) => _set(() {
          // A day isn't a number of days.
          final was = d.op;
          bool days(GridOp x) => x == GridOp.lastDays || x == GridOp.nextDays;
          if (days(was) != days(o!)) d.text.clear();
          d.op = o;
        }),
      );
      final value = d.op.alone ? null : _value(d);
      final remove = IconButton(
        key: const ValueKey('grid-filter-remove'),
        tooltip: 'Remove this filter',
        onPressed: () => _set(() {
          _drafts.remove(d);
          _removed.add(d);
        }),
        icon: Icon(Icons.close, size: 18, color: c.textMuted),
      );
      return Container(
        key: ObjectKey(d),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: c.neutralBg.withValues(alpha: .5),
          border: Border.all(color: c.borderSubtle),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: phone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: field),
                      remove,
                    ],
                  ),
                  const SizedBox(height: 8),
                  op,
                  if (value != null) ...[const SizedBox(height: 8), value],
                ],
              )
            : Row(
                children: [
                  Expanded(flex: 5, child: field),
                  const SizedBox(width: 8),
                  Expanded(flex: 4, child: op),
                  const SizedBox(width: 8),
                  Expanded(flex: 5, child: value ?? const SizedBox()),
                  remove,
                ],
              ),
      );
    }

    return _toolFrame(
      context,
      name: 'filter',
      title: widget.live == null
          ? 'Filter'
          : 'In this view, show records where',
      width: 660,
      live: widget.live != null,
      onApply: _apply,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_drafts.length > 1) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SoftSegments<bool>(
                  selected: _any,
                  options: const [
                    (false, 'Match all', ValueKey('grid-filter-all')),
                    (true, 'Match any', ValueKey('grid-filter-any')),
                  ],
                  onChanged: (v) => _set(() => _any = v),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          for (final d in _drafts) row(d),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                key: const ValueKey('grid-filter-add'),
                onPressed: _drafts.length >= 20 ? null : () => setState(_add),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add a filter'),
              ),
              if (_drafts.isNotEmpty)
                TextButton(
                  key: const ValueKey('grid-filter-clear'),
                  onPressed: () => _set(() {
                    _removed.addAll(_drafts);
                    _drafts.clear();
                  }),
                  child: const Text('Clear all'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Which options of a choice column, found by name.
class _ChoicesDialog extends StatefulWidget {
  const _ChoicesDialog({required this.field, required this.chosen});
  final GridField field;
  final Set<String> chosen;

  @override
  State<_ChoicesDialog> createState() => _ChoicesDialogState();
}

class _ChoicesDialogState extends State<_ChoicesDialog> {
  late final _chosen = {...widget.chosen};
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final find = _search.text.trim().toLowerCase();
    final all = widget.field.choices.values.toList();
    final shown = [
      for (final o in all)
        if (o.name.toLowerCase().contains(find)) o,
    ];
    final height = MediaQuery.sizeOf(context).height;
    return AppDialog(
      key: const ValueKey('grid-choices-dialog'),
      title: Text(widget.field.name),
      content: SizedBox(
        width: 380,
        height: (all.length * 40.0 + 70).clamp(160.0, height * .55),
        child: Column(
          children: [
            if (all.length > 8) ...[
              SearchField(
                key: const ValueKey('grid-choices-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                hint: 'Find',
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: ListView(
                children: [
                  if (shown.isEmpty && all.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Nothing by that name',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: context.clarity.textMuted),
                      ),
                    ),
                  for (final o in shown)
                    InkWell(
                      key: ValueKey('grid-choice-${o.id}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => setState(
                        () => _chosen.contains(o.id)
                            ? _chosen.remove(o.id)
                            : _chosen.add(o.id),
                      ),
                      child: Row(
                        children: [
                          ExcludeFocus(
                            child: Checkbox(
                              value: _chosen.contains(o.id),
                              visualDensity: VisualDensity.compact,
                              onChanged: (_) => setState(
                                () => _chosen.contains(o.id)
                                    ? _chosen.remove(o.id)
                                    : _chosen.add(o.id),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(child: GridTag(o)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-choices-done'),
          onPressed: () => Navigator.pop(context, _chosen),
          child: Text(_chosen.isEmpty ? 'Done' : 'Choose ${_chosen.length}'),
        ),
      ],
    );
  }
}

class _SortDialog extends StatefulWidget {
  const _SortDialog({required this.data, required this.config, this.live});
  final GridData data;
  final GridViewConfig config;
  final ValueChanged<GridViewConfig>? live;

  @override
  State<_SortDialog> createState() => _SortDialogState();
}

class _SortDialogState extends State<_SortDialog> {
  static const _most = 5;

  late final List<GridSort> _sorts = [
    for (final s in widget.config.sorts)
      if (widget.data.fieldById.containsKey(s.field)) s,
  ];

  GridViewConfig get _result => widget.config.copyWith(sorts: [..._sorts]);

  void _set(VoidCallback change) {
    setState(change);
    widget.live?.call(_result);
  }

  @override
  Widget build(BuildContext context) {
    final fields = widget.data.fields;
    final phone = MediaQuery.sizeOf(context).width < 600;

    Widget row(int i) {
      final s = i < _sorts.length ? _sorts[i] : null;
      final f = widget.data.fieldById[s?.field];
      final column = AppField(
        i == 0 ? 'Sort by' : 'Then by',
        child: AppSelect<int?>(
          key: ValueKey('grid-sort-field-$i'),
          value: s?.field,
          isExpanded: true,
          isDense: true,
          menuMaxHeight: 420,
          decoration: InputDecoration(isDense: true),
          items: [
            DropdownMenuItem<int?>(
              value: null,
              child: Text(i == 0 ? 'The table’s own order' : 'Nothing'),
            ),
            for (final f in fields)
              if (f.id == s?.field || !_sorts.any((x) => x.field == f.id))
                _fieldItem(context, f),
          ],
          onChanged: (id) => _set(() {
            if (id == null) {
              if (s != null) _sorts.removeAt(i);
            } else if (s == null) {
              _sorts.add(GridSort(id));
            } else {
              _sorts[i] = GridSort(id, descending: s.descending);
            }
          }),
        ),
      );
      final ways = f == null ? null : gridSortWays(f);
      final way = ways == null
          ? null
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SoftSegments<bool>(
                selected: s!.descending,
                options: [
                  (false, ways.$1, ValueKey('grid-sort-up-$i')),
                  (true, ways.$2, ValueKey('grid-sort-down-$i')),
                ],
                onChanged: (v) =>
                    _set(() => _sorts[i] = GridSort(s.field, descending: v)),
              ),
            );
      return Padding(
        // The next line's select starts afresh when one is taken out.
        key: ValueKey('grid-sort-$i-${s?.field}'),
        padding: const EdgeInsets.only(bottom: 12),
        child: phone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  column,
                  if (way != null) ...[const SizedBox(height: 8), way],
                ],
              )
            : Row(
                children: [
                  Expanded(child: column),
                  const SizedBox(width: 10),
                  SizedBox(width: 230, child: way),
                ],
              ),
      );
    }

    return _toolFrame(
      context,
      name: 'sort',
      title: widget.live != null && widget.config.group != null
          ? 'Sort within groups'
          : 'Sort',
      width: 520,
      live: widget.live != null,
      onApply: () => Navigator.pop(context, _result),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Room for the label on the box's edge.
          const SizedBox(height: 6),
          for (var i = 0; i <= _sorts.length && i < _most; i++) row(i),
          if (_sorts.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('grid-sort-clear'),
                onPressed: () => _set(_sorts.clear),
                child: const Text('Clear all'),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupDialog extends StatefulWidget {
  const _GroupDialog({required this.data, required this.config, this.live});
  final GridData data;
  final GridViewConfig config;
  final ValueChanged<GridViewConfig>? live;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late int? _group = widget.data.fieldById.containsKey(widget.config.group)
      ? widget.config.group
      : null;
  late bool _descending = _group != null && widget.config.groupDescending;

  GridViewConfig get _result =>
      widget.config.copyWith(group: () => _group, groupDescending: _descending);

  void _set(VoidCallback change) {
    setState(change);
    widget.live?.call(_result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final ways = switch (widget.data.fieldById[_group]) {
      final f? => gridSortWays(f),
      null => null,
    };
    return _toolFrame(
      context,
      name: 'group',
      title: 'Group',
      width: 420,
      live: widget.live != null,
      onApply: () => Navigator.pop(context, _result),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Room for the label on the box's edge.
          const SizedBox(height: 6),
          AppField(
            'Group by',
            child: AppSelect<int?>(
              key: const ValueKey('grid-group-field'),
              value: _group,
              isExpanded: true,
              isDense: true,
              menuMaxHeight: 420,
              decoration: const InputDecoration(isDense: true),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('No groups'),
                ),
                for (final f in widget.data.fields)
                  if (gridCanGroup(f)) _fieldItem(context, f),
              ],
              onChanged: (id) => _set(() {
                if (id != _group) _descending = false;
                _group = id;
              }),
            ),
          ),
          if (ways != null) ...[
            const SizedBox(height: 14),
            AppField(
              'Order',
              child: AppSelect<bool>(
                key: const ValueKey('grid-group-way'),
                value: _descending,
                isExpanded: true,
                isDense: true,
                decoration: const InputDecoration(isDense: true),
                items: [
                  DropdownMenuItem(value: false, child: Text(ways.$1)),
                  DropdownMenuItem(value: true, child: Text(ways.$2)),
                ],
                onChanged: (v) => _set(() => _descending = v ?? false),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            phone
                ? 'Each group gets its own heading.'
                : 'Each group gets a heading you can fold away.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.clarity.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// The columns, each with a switch and a handle to drag it by.
class _HidePanel extends StatefulWidget {
  const _HidePanel({
    required this.data,
    required this.config,
    required this.live,
  });
  final GridData data;
  final GridViewConfig config;
  final ValueChanged<GridViewConfig> live;

  @override
  State<_HidePanel> createState() => _HidePanelState();
}

class _HidePanelState extends State<_HidePanel> {
  late GridViewConfig _config = widget.config;
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  void _set(GridViewConfig next) {
    setState(() => _config = next);
    widget.live(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // The name always shows, first.
    final all = _config
        .columns(widget.data.fields, withHidden: true)
        .skip(1)
        .toList();
    final find = _find.text.trim().toLowerCase();
    final shown = [
      for (final f in all)
        if (f.name.toLowerCase().contains(find)) f,
    ];

    Widget row(GridField f, int i) {
      final on = !_config.hidden.contains(f.id);
      void flip() => _set(
        _config.copyWith(
          hidden: on
              ? {..._config.hidden, f.id}
              : ({..._config.hidden}..remove(f.id)),
        ),
      );
      return Material(
        key: ValueKey('grid-hide-${f.id}'),
        color: Colors.transparent,
        child: InkWell(
          onTap: flip,
          borderRadius: BorderRadius.circular(Dt.rSm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Row(
              children: [
                const SizedBox(width: 4),
                SizedBox(
                  width: 38,
                  height: 26,
                  child: FittedBox(
                    child: ExcludeFocus(
                      child: Switch(value: on, onChanged: (_) => flip()),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  f.sensitive ? Icons.lock_outline : gridTypeIcon(f.type),
                  size: 15,
                  color: c.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: AppText.cell.fontSize,
                      color: on ? c.text : c.textMuted,
                    ),
                  ),
                ),
                if (find.isEmpty)
                  ReorderableDragStartListener(
                    index: i,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.drag_indicator,
                          size: 16,
                          color: c.textMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      key: const ValueKey('grid-hide-panel'),
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SearchField(
            key: const ValueKey('grid-hide-find'),
            controller: _find,
            onChanged: (_) => setState(() {}),
            hint: 'Find a field',
          ),
          const SizedBox(height: 8),
          Flexible(
            child: shown.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'No field like that',
                      style: TextStyle(color: c.textMuted),
                    ),
                  )
                : ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    itemCount: shown.length,
                    itemBuilder: (_, i) => row(shown[i], i),
                    onReorderItem: (from, to) {
                      final order = [for (final f in all) f.id];
                      order.insert(to, order.removeAt(from));
                      _set(
                        _config.copyWith(
                          order: [widget.data.fields.first.id, ...order],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('grid-hide-all'),
                  onPressed: () => _set(
                    _config.copyWith(hidden: {for (final f in all) f.id}),
                  ),
                  child: const Text('Hide all'),
                ),
              ),
              Expanded(
                child: TextButton(
                  key: const ValueKey('grid-show-all'),
                  onPressed: () => _set(_config.copyWith(hidden: const {})),
                  child: const Text('Show all'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A view's name, and whether everyone has it.
typedef GridViewName = ({String name, bool shared});

/// Asks what to call a view. [mayShare]: managers can give it to everyone.
Future<GridViewName?> showGridViewName(
  BuildContext context, {
  String name = '',
  bool shared = false,
  required bool mayShare,
}) => showAppDialog<GridViewName>(
  context: context,
  builder: (_) =>
      _ViewNameDialog(name: name, shared: shared, mayShare: mayShare),
);

class _ViewNameDialog extends StatefulWidget {
  const _ViewNameDialog({
    required this.name,
    required this.shared,
    required this.mayShare,
  });
  final String name;
  final bool shared;
  final bool mayShare;

  @override
  State<_ViewNameDialog> createState() => _ViewNameDialogState();
}

class _ViewNameDialogState extends State<_ViewNameDialog> {
  late final _name = TextEditingController(text: widget.name);
  late bool _shared = widget.shared;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, (name: name, shared: _shared));
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    key: const ValueKey('grid-view-dialog'),
    title: Text(widget.name.isEmpty ? 'Save this view' : 'Change the view'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppField(
            'Name',
            child: TextField(
              key: const ValueKey('grid-view-name'),
              controller: _name,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(
                hintText: 'Awaiting offer letters',
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
          ),
          if (widget.mayShare) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('grid-view-shared'),
              contentPadding: EdgeInsets.zero,
              title: const Text('For everyone'),
              subtitle: const Text('Everyone who sees this table has the view'),
              value: _shared,
              onChanged: (v) => setState(() => _shared = v),
            ),
          ],
        ],
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      FilledButton(
        key: const ValueKey('grid-view-save'),
        onPressed: _name.text.trim().isEmpty ? null : _save,
        child: const TrText('Save'),
      ),
    ],
  );
}
