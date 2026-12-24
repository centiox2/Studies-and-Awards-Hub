import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_cells.dart';

/// The Filter dialog: which records to show, with a new filter on [add]
/// started. Null when cancelled.
Future<GridViewConfig?> showGridFilters(
  BuildContext context,
  GridData data,
  GridViewConfig config, {
  GridField? add,
}) => showAppDialog<GridViewConfig>(
  context: context,
  builder: (_) => _FilterDialog(data: data, config: config, add: add),
);

/// The Sort dialog: the order of the records. Null when cancelled.
Future<GridViewConfig?> showGridSorting(
  BuildContext context,
  GridData data,
  GridViewConfig config,
) => showAppDialog<GridViewConfig>(
  context: context,
  builder: (_) => _SortDialog(data: data, config: config),
);

/// The Group dialog: what to group the records by. Null when cancelled.
Future<GridViewConfig?> showGridGrouping(
  BuildContext context,
  GridData data,
  GridViewConfig config,
) => showAppDialog<GridViewConfig>(
  context: context,
  builder: (_) => _GroupDialog(data: data, config: config),
);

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
  const _FilterDialog({required this.data, required this.config, this.add});
  final GridData data;
  final GridViewConfig config;
  final GridField? add;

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

  @override
  void dispose() {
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
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 20),
    );
    if (day == null || !mounted) return;
    setState(() => d.text.text = DateFormat('yyyy-MM-dd').format(day));
  }

  Future<void> _pickChoices(_Draft d) async {
    final picked = await showAppDialog<Set<String>>(
      context: context,
      builder: (_) => _ChoicesDialog(field: d.field, chosen: d.choices),
    );
    if (picked != null && mounted) setState(() => d.choices = picked);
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
            day == null ? 'Choose a day…' : DateFormat('MMMM d, y').format(day),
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
          onSubmitted: (_) => _apply(),
        );
    }
  }

  void _apply() => Navigator.pop(
    context,
    widget.config.copyWith(
      filters: [
        for (final d in _drafts)
          if (d.filter.complete) d.filter,
      ],
      matchAny: _any,
    ),
  );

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
        onChanged: (id) => setState(() {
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
        onChanged: (o) => setState(() {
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
        onPressed: () => setState(() {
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

    return AlertDialog(
      key: const ValueKey('grid-filter-dialog'),
      title: const Text('Filter'),
      content: SizedBox(
        width: 660,
        child: SingleChildScrollView(
          child: Column(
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
                      onChanged: (v) => setState(() => _any = v),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              for (final d in _drafts) row(d),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('grid-filter-add'),
                  onPressed: _drafts.length >= 20 ? null : () => setState(_add),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add a filter'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('grid-filter-apply'),
          onPressed: _apply,
          child: const Text('Apply'),
        ),
      ],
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
    return AlertDialog(
      key: const ValueKey('grid-choices-dialog'),
      title: Text(widget.field.name),
      content: SizedBox(
        width: 380,
        height: (all.length * 40.0 + 70).clamp(160.0, height * .55),
        child: Column(
          children: [
            if (all.length > 8) ...[
              TextField(
                key: const ValueKey('grid-choices-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Find',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: ListView(
                children: [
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
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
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
  const _SortDialog({required this.data, required this.config});
  final GridData data;
  final GridViewConfig config;

  @override
  State<_SortDialog> createState() => _SortDialogState();
}

class _SortDialogState extends State<_SortDialog> {
  static const _most = 5;

  late final List<GridSort> _sorts = [
    for (final s in widget.config.sorts)
      if (widget.data.fieldById.containsKey(s.field)) s,
  ];

  @override
  Widget build(BuildContext context) {
    final fields = widget.data.fields;
    final phone = MediaQuery.sizeOf(context).width < 600;

    Widget row(int i) {
      final s = i < _sorts.length ? _sorts[i] : null;
      final f = widget.data.fieldById[s?.field];
      final column = AppSelect<int?>(
        key: ValueKey('grid-sort-field-$i'),
        value: s?.field,
        isExpanded: true,
        isDense: true,
        menuMaxHeight: 420,
        decoration: InputDecoration(
          isDense: true,
          labelText: i == 0 ? 'Sort by' : 'Then by',
        ),
        items: [
          DropdownMenuItem<int?>(
            value: null,
            child: Text(i == 0 ? 'The table’s own order' : 'Nothing'),
          ),
          for (final f in fields)
            if (f.id == s?.field || !_sorts.any((x) => x.field == f.id))
              _fieldItem(context, f),
        ],
        onChanged: (id) => setState(() {
          if (id == null) {
            if (s != null) _sorts.removeAt(i);
          } else if (s == null) {
            _sorts.add(GridSort(id));
          } else {
            _sorts[i] = GridSort(id, descending: s.descending);
          }
        }),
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
                onChanged: (v) => setState(
                  () => _sorts[i] = GridSort(s.field, descending: v),
                ),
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

    return AlertDialog(
      key: const ValueKey('grid-sort-dialog'),
      title: const Text('Sort'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Room for the label on the box's edge.
              const SizedBox(height: 6),
              for (var i = 0; i <= _sorts.length && i < _most; i++) row(i),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('grid-sort-apply'),
          onPressed: () => Navigator.pop(
            context,
            widget.config.copyWith(sorts: [..._sorts]),
          ),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _GroupDialog extends StatefulWidget {
  const _GroupDialog({required this.data, required this.config});
  final GridData data;
  final GridViewConfig config;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late int? _group = widget.data.fieldById.containsKey(widget.config.group)
      ? widget.config.group
      : null;
  late bool _descending = _group != null && widget.config.groupDescending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final ways = switch (widget.data.fieldById[_group]) {
      final f? => gridSortWays(f),
      null => null,
    };
    return AlertDialog(
      key: const ValueKey('grid-group-dialog'),
      title: const Text('Group'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Room for the label on the box's edge.
              const SizedBox(height: 6),
              AppSelect<int?>(
                key: const ValueKey('grid-group-field'),
                value: _group,
                isExpanded: true,
                isDense: true,
                menuMaxHeight: 420,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Group by',
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('No groups'),
                  ),
                  for (final f in widget.data.fields)
                    if (gridCanGroup(f)) _fieldItem(context, f),
                ],
                onChanged: (id) => setState(() {
                  if (id != _group) _descending = false;
                  _group = id;
                }),
              ),
              if (ways != null) ...[
                const SizedBox(height: 14),
                AppSelect<bool>(
                  key: const ValueKey('grid-group-way'),
                  value: _descending,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Order',
                  ),
                  items: [
                    DropdownMenuItem(value: false, child: Text(ways.$1)),
                    DropdownMenuItem(value: true, child: Text(ways.$2)),
                  ],
                  onChanged: (v) => setState(() => _descending = v ?? false),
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
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('grid-group-apply'),
          onPressed: () => Navigator.pop(
            context,
            widget.config.copyWith(
              group: () => _group,
              groupDescending: _descending,
            ),
          ),
          child: const Text('Apply'),
        ),
      ],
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
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('grid-view-dialog'),
    title: Text(widget.name.isEmpty ? 'Save this view' : 'Change the view'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('grid-view-name'),
            controller: _name,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'Awaiting offer letters',
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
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
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('grid-view-save'),
        onPressed: _name.text.trim().isEmpty ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}
