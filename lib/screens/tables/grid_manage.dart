import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import 'grid_cells.dart';
import 'grid_import_dialog.dart' show gridWhen;
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

/// Managing a table's fields (docs/tables.md, T6): adding, renaming and
/// ordering them, their options, who sees them, taking one away and
/// putting it back. For those who manage the table; while Airtable is in
/// charge of it, only adding one (there too) and who sees a field.

/// A kind of field, in Airtable's words.
String gridTypeName(GridType t) => switch (t) {
  GridType.text => 'Short text',
  GridType.longText => 'Long text',
  GridType.number => 'Number',
  GridType.money => 'Money',
  GridType.date => 'Date',
  GridType.datetime => 'Date and time',
  GridType.checkbox => 'Tick box',
  GridType.choice => 'Single select',
  GridType.choices => 'Multiple select',
  GridType.email => 'Email',
  GridType.phone => 'Phone number',
  GridType.people => 'People',
  GridType.files => 'Files',
  GridType.links => 'Linked records',
};

/// The kinds that can be added here: those whose cells can be filled in.
const _newTypes = [
  GridType.text,
  GridType.longText,
  GridType.choice,
  GridType.choices,
  GridType.date,
  GridType.datetime,
  GridType.checkbox,
  GridType.number,
  GridType.money,
  GridType.email,
  GridType.phone,
  GridType.files,
  GridType.links,
];

/// All the fields of [table].
Future<void> showGridFields(BuildContext context, int table) =>
    showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _FieldsDialog(table: table),
    );

/// Changes [field] of [table], or adds one.
Future<void> showGridField(
  BuildContext context,
  int table, {
  GridField? field,
}) => showAppDialog<void>(
  page: true,
  context: context,
  // A slip outside it doesn't lose what was filled in.
  barrierDismissible: false,
  builder: (_) => _FieldDialog(table: table, field: field),
);

int _filled(GridData? data, GridField f) =>
    data?.rows.where((r) => r[f] != null).length ?? 0;

String _records(int n) => n == 1 ? '1 record' : '$n records';

/// Asks, then takes [field] away. True when it went.
Future<bool> deleteGridField(
  BuildContext context,
  WidgetRef ref,
  int table,
  GridField field,
) async {
  final n = _filled(gridDataShown(ref.read(gridDataProvider(table))), field);
  final service = ref.read(gridServiceProvider);
  final data = ref.read(gridDataProvider(table).notifier);
  final gone = await showAppDialog<bool>(
    context: context,
    builder: (_) => _DeleteDialog(
      field: field,
      filled: n,
      run: () => service.saveField(table, {'id': field.id, 'deleted': true}),
    ),
  );
  if (gone != true) return false;
  data.refreshAfter().ignore();
  return true;
}

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({
    required this.field,
    required this.filled,
    required this.run,
  });
  final GridField field;
  final int filled;
  final Future<void> Function() run;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.run();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeGridError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    key: const ValueKey('grid-field-delete-dialog'),
    title: Text('Delete “${widget.field.name}”?'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.filled == 0 ? 'Nothing is filled in here.' : '${_records(widget.filled)} '
                        '${widget.filled == 1 ? 'has' : 'have'} something in it.'} '
              'It goes for everyone, and can be put back with what was in it '
              'from Fields, Deleted.',
            ),
            if (_error != null) _ErrorLine(_error!),
          ],
        ),
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      FilledButton(
        key: const ValueKey('grid-field-delete-yes'),
        onPressed: _busy ? null : _delete,
        child: WorkingWords(_busy, const TrText('Delete')),
      ),
    ],
  );
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(
      text,
      key: const ValueKey('grid-manage-error'),
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: context.clarity.negativeFg),
    ),
  );
}

// ---- All the fields ------------------------------------------------------------

class _FieldsDialog extends ConsumerStatefulWidget {
  const _FieldsDialog({required this.table});
  final int table;

  @override
  ConsumerState<_FieldsDialog> createState() => _FieldsDialogState();
}

class _FieldsDialogState extends ConsumerState<_FieldsDialog> {
  /// The order just dragged to, until the online database has it.
  List<int>? _order;
  int _saving = 0;
  Future<void> _line = Future.value();
  String? _error;

  Future<void> _move(List<GridField> rest, int from, int to) async {
    final ids = [for (final f in rest) f.id];
    ids.insert(to, ids.removeAt(from));
    setState(() {
      _order = ids;
      _saving++;
      _error = null;
    });
    final service = ref.read(gridServiceProvider);
    final data = ref.read(gridDataProvider(widget.table).notifier);
    // One after the other: the last one dragged is the order that stays.
    final turn = _line.then((_) async {
      await service.orderFields(widget.table, ids);
      await data.refreshAfter();
    });
    _line = turn.then<void>((_) {}, onError: (_) {});
    try {
      await turn;
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) {
        setState(() {
          if (--_saving == 0) _order = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final async = ref.watch(gridDataProvider(widget.table));
    final data = gridDataShown(async);
    final height = MediaQuery.sizeOf(context).height;
    final fields = data?.fields ?? const <GridField>[];
    final may = data?.mayManage ?? false;
    final order = _order;
    final rest = fields.skip(1).toList();
    if (order != null) {
      final at = {for (final (i, id) in order.indexed) id: i};
      rest.sort(
        (a, b) =>
            (at[a.id] ?? order.length).compareTo(at[b.id] ?? order.length),
      );
    }

    Widget row(GridField f, {bool first = false, Widget? handle}) => Material(
      key: ValueKey('grid-field-row-${f.id}'),
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('grid-field-edit-${f.id}'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: first && !may
            ? null
            : () => showGridField(context, widget.table, field: f),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          child: Row(
            children: [
              Icon(gridTypeIcon(f.type), size: 17, color: c.textMuted),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                      Text(
                        first
                            ? '${gridTypeName(f.type)} · names the records'
                            : gridTypeName(f.type),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (f.sensitive)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Tooltip(
                    message: 'Only managers see it',
                    child: Icon(
                      Icons.lock_outline,
                      size: 16,
                      color: c.textMuted,
                    ),
                  ),
                ),
              SizedBox(width: 40, child: handle),
            ],
          ),
        ),
      ),
    );

    return AppDialog(
      key: const ValueKey('grid-fields-dialog'),
      title: const Text('Fields'),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      content: SizedBox(
        width: 460,
        height: (height * .62).clamp(240.0, 600.0),
        // One whose tab isn't open is read first.
        child: data == null && async.isLoading
            ? const SingleChildScrollView(child: Skeleton(lines: 6))
            : data == null && async.hasError
            ? PanelEmpty(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn’t open this table',
                message: describeGridError(async.error!),
              )
            : fields.isEmpty
            ? const PanelEmpty(
                icon: Icons.table_chart_outlined,
                title: 'This table isn’t open to you any more',
              )
            : ReorderableListView.builder(
                key: const ValueKey('grid-fields-list'),
                buildDefaultDragHandles: false,
                header: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      may
                          ? 'Press a field to change it, and drag its handle '
                                'to move it. This is the table’s own order: a '
                                'view arranged another way stays as it is.'
                          : 'This table is in Airtable too. A field you add '
                                'here is added there as well; names, options '
                                'and deleting are changed there. Press a '
                                'field to choose who sees it.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                    if (_error != null) _ErrorLine(_error!),
                    const SizedBox(height: 8),
                    row(fields.first, first: true),
                  ],
                ),
                itemCount: rest.length,
                onReorderItem: (from, to) => _move(rest, from, to),
                itemBuilder: (context, i) => row(
                  rest[i],
                  handle: may
                      ? ReorderableDragStartListener(
                          index: i,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: SizedBox(
                              key: ValueKey('grid-field-drag-${rest[i].id}'),
                              height: 44,
                              child: Icon(
                                Icons.drag_indicator,
                                size: 18,
                                color: c.textMuted,
                                semanticLabel: 'Move ${rest[i].name}',
                              ),
                            ),
                          ),
                        )
                      : Icon(Icons.chevron_right, size: 18, color: c.textMuted),
                ),
              ),
      ),
      actions: [
        if (may) ...[
          TextButton(
            key: const ValueKey('grid-fields-deleted'),
            onPressed: () => showAppDialog<void>(
              page: true,
              context: context,
              builder: (_) => _DeletedFieldsDialog(table: widget.table),
            ),
            child: const Text('Deleted'),
          ),
        ],
        if (data?.mayAddFields ?? false)
          TextButton.icon(
            key: const ValueKey('grid-fields-add'),
            onPressed: () => showGridField(context, widget.table),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add a field'),
          ),
        DismissButton(
          'Close',
          key: const ValueKey('grid-fields-close'),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

// ---- One field -----------------------------------------------------------------

class _Option {
  _Option({this.id, String name = '', required this.color, this.records = 0})
    : was = name,
      text = TextEditingController(text: name);

  /// Null: new.
  final String? id;

  /// Its name before.
  final String was;
  final TextEditingController text;
  final focus = FocusNode();
  String color;

  /// How many records have it.
  final int records;

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _FieldDialog extends ConsumerStatefulWidget {
  const _FieldDialog({required this.table, this.field});
  final int table;
  final GridField? field;

  @override
  ConsumerState<_FieldDialog> createState() => _FieldDialogState();
}

class _FieldDialogState extends ConsumerState<_FieldDialog> {
  late final GridField? _field = widget.field;
  late final _name = TextEditingController(text: _field?.name);
  late final _currency = TextEditingController(text: _field?.currency ?? 'KSh');
  final _scroll = ScrollController();

  late GridType _type = _field?.type ?? GridType.text;
  late int? _precision = widget.field == null ? 0 : widget.field!.precision;
  late bool _sensitive = _field?.sensitive ?? false;

  /// The table a new link column leads to.
  int? _linkTo;

  final _options = <_Option>[];

  /// Taken out, let go of with the dialog (their boxes may still be on
  /// screen this frame).
  final _removed = <_Option>[];

  bool _busy = false;
  String? _error;

  /// The first field, which is always there for everyone.
  late final bool _first;

  /// The table is in Airtable too: a new field is made there first.
  late final bool _shared;

  /// One Airtable is in charge of: only who sees it.
  bool get _airtable => _shared && _field != null;

  @override
  void initState() {
    super.initState();
    final data = gridDataShown(ref.read(gridDataProvider(widget.table)));
    final f = _field;
    _first = f != null && data?.fields.firstOrNull?.id == f.id;
    _shared = data?.fromAirtable ?? true;
    if (f == null || !f.type.isChoice) return;
    final used = <String, int>{};
    for (final r in data?.rows ?? const <GridRow>[]) {
      final v = r[f];
      for (final id in v is List ? v : [?v]) {
        used.update('$id', (n) => n + 1, ifAbsent: () => 1);
      }
    }
    _options.addAll([
      for (final o in f.choices.values)
        if (!o.gone)
          _Option(
            id: o.id,
            name: o.name,
            color: o.color,
            records: used[o.id] ?? 0,
          ),
    ]);
  }

  @override
  void dispose() {
    _name.dispose();
    _currency.dispose();
    _scroll.dispose();
    for (final o in [..._options, ..._removed]) {
      o.dispose();
    }
    super.dispose();
  }

  /// The tables a column can link to. Someone else's practice copy may be
  /// gone tomorrow: only this one's own. Airtable links to its own tables,
  /// and gives the other one a field too, so the person must manage both.
  List<GridTable> get _tables => [
    for (final t in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
      if (!t.archived &&
          (t.practiceOf == null || t.id == widget.table) &&
          (!_shared || t.fromAirtable && t.level >= 3))
        t,
  ];

  void _addOption() {
    final o = _Option(color: gridNextColour(_options.length));
    setState(() => _options.add(o));
    // Laid out first, then in view, then typed in.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_options.contains(o)) return;
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
        o.focus.requestFocus();
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _sortOptions() => setState(
    () => _options.sort(
      (a, b) => a.text.text.trim().toLowerCase().compareTo(
        b.text.text.trim().toLowerCase(),
      ),
    ),
  );

  /// The options to save: a new one left empty was never filled in.
  List<_Option> get _kept => [
    for (final o in _options)
      if (o.id != null || o.text.text.trim().isNotEmpty) o,
  ];

  /// What's wrong with the options, in words.
  String? _wrongOptions(List<_Option> kept) {
    final seen = <String, _Option>{};
    for (final o in kept) {
      final name = o.text.text.trim();
      if (name.isEmpty) return 'Give “${o.was}” a name, or take it away.';
      final other = seen[name.toLowerCase()];
      // Two that were already called the same may stay so.
      if (other != null &&
          (o.id == null ||
              other.id == null ||
              name != o.was.trim() ||
              other.text.text.trim() != other.was.trim())) {
        return 'There are two options called “$name”.';
      }
      seen[name.toLowerCase()] = o;
    }
    return null;
  }

  bool _sameOptions(List<_Option> kept) {
    final before = [
      for (final o in _field?.choices.values ?? const <GridChoice>[])
        if (!o.gone) o,
    ];
    if (before.length != kept.length) return false;
    for (final (i, o) in kept.indexed) {
      final b = before[i];
      if (b.id != o.id ||
          b.color != o.color ||
          b.name.trim() != o.text.text.trim()) {
        return false;
      }
    }
    return true;
  }

  Future<void> _save() async {
    if (_busy) return;
    final f = _field;
    final name = _name.text.trim();
    final kept = _kept;
    if (name.isEmpty) {
      setState(() => _error = 'Give the field a name.');
      return;
    }
    if (f == null && _type == GridType.links && _linkTo == null) {
      setState(() => _error = 'Choose the table to link to.');
      return;
    }
    final wrong = !_type.isChoice || _airtable
        ? null
        : _shared && kept.isEmpty
        ? 'Add at least one option.'
        : _wrongOptions(kept);
    if (wrong != null) {
      setState(() => _error = wrong);
      return;
    }
    final p = <String, Object?>{
      if (f == null) 'type': _type.code,
      if (!_airtable) ...{
        if (name != f?.name) 'name': name,
        if (_type.isChoice && (f == null || !_sameOptions(kept)))
          ...gridChoicesJson(f, [
            for (final o in kept) (id: o.id, name: o.text.text, color: o.color),
          ]),
        if (_type.isNumber && _precision != null && _precision != f?.precision)
          'precision': _precision,
        if (_type == GridType.money && _currency.text.trim() != f?.currency)
          'currency': _currency.text.trim(),
        if (f == null && _type == GridType.links) 'table': _linkTo,
      },
      if (!_first && _sensitive != (f?.sensitive ?? false))
        'sensitive': _sensitive,
    };
    if (p.isEmpty) return Navigator.pop(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final data = ref.read(gridDataProvider(widget.table).notifier);
    try {
      final service = ref.read(gridServiceProvider);
      if (f == null && _shared) {
        await service.addField(widget.table, p);
      } else {
        await service.saveField(widget.table, {'id': ?f?.id, ...p});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeGridError(e);
      });
      return;
    }
    try {
      await data.refreshAfter();
    } catch (_) {
      // Saved; the table shows it when it's next read.
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final gone = await deleteGridField(context, ref, widget.table, _field!);
    if (gone && mounted) Navigator.pop(context);
  }

  Widget _option(int i) {
    final c = context.clarity;
    final o = _options[i];
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      key: ObjectKey(o),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: i,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: SizedBox(
                width: 28,
                height: 40,
                child: Icon(
                  Icons.drag_indicator,
                  size: 18,
                  color: c.textMuted,
                  semanticLabel: 'Move this option',
                ),
              ),
            ),
          ),
          _ColourButton(
            key: ValueKey('grid-option-colour-$i'),
            colour: o.color,
            onPicked: (v) => setState(() => o.color = v),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              key: ValueKey('grid-option-$i'),
              controller: o.text,
              focusNode: o.focus,
              style: Theme.of(context).textTheme.bodyMedium,
              inputFormatters: [LengthLimitingTextInputFormatter(200)],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Option',
                // A phone needs the room for the name.
                contentPadding: phone
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 12)
                    : null,
                suffixText: o.records == 0 || phone ? null : '${o.records}',
                suffixStyle: TextStyle(color: c.textMuted),
              ),
              // Enter: on to the next one, as in Airtable.
              onEditingComplete: () {
                if (i + 1 < _options.length) {
                  _options[i + 1].focus.requestFocus();
                } else if (o.text.text.trim().isNotEmpty) {
                  _addOption();
                }
              },
            ),
          ),
          IconButton(
            key: ValueKey('grid-option-remove-$i'),
            tooltip: o.records == 0
                ? 'Take this option away'
                : 'Take it away: ${_records(o.records)} '
                      '${o.records == 1 ? 'keeps' : 'keep'} it',
            onPressed: () => setState(() {
              _options.removeAt(i);
              _removed.add(o);
            }),
            icon: Icon(Icons.close, size: 18, color: c.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final f = _field;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final options = _type.isChoice && !_airtable;

    final top = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Room for the label on the box's edge.
        const SizedBox(height: 6),
        if (_airtable)
          Text(
            '${f?.name ?? ''} · ${gridTypeName(_type)}',
            style: theme.textTheme.titleSmall,
          )
        else ...[
          AppField(
            'Name',
            child: TextField(
              key: const ValueKey('grid-field-name'),
              controller: _name,
              autofocus: f == null,
              inputFormatters: [LengthLimitingTextInputFormatter(200)],
              decoration: const InputDecoration(),
              onSubmitted: options ? null : (_) => _save(),
            ),
          ),
          const SizedBox(height: 14),
          if (f == null)
            AppField(
              'What it holds',
              child: AppSelect<GridType>(
                key: const ValueKey('grid-field-type'),
                value: _type,
                isExpanded: true,
                isDense: true,
                menuMaxHeight: 420,
                decoration: const InputDecoration(),
                items: [
                  for (final t in _newTypes)
                    DropdownMenuItem(
                      value: t,
                      child: Row(
                        children: [
                          Icon(gridTypeIcon(t), size: 16, color: c.textMuted),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              gridTypeName(t),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: (t) => setState(() {
                  _type = t!;
                  _error = null;
                }),
              ),
            )
          else
            Row(
              children: [
                Icon(gridTypeIcon(_type), size: 16, color: c.textMuted),
                const SizedBox(width: 8),
                Expanded(child: Text(gridTypeName(_type), style: muted)),
              ],
            ),
          if (f == null) ...[
            const SizedBox(height: 6),
            Text(
              [
                if (_shared) 'The field is added in Airtable too.',
                'What it holds can’t be changed once it’s added.',
                if (_shared && _type == GridType.files)
                  'Files are put in it in Airtable.',
              ].join(' '),
              style: muted,
            ),
            if (_type == GridType.links) ...[
              const SizedBox(height: 14),
              AppField(
                'Links to',
                child: AppSelect<int?>(
                  key: const ValueKey('grid-field-table'),
                  value: _linkTo,
                  isExpanded: true,
                  isDense: true,
                  menuMaxHeight: 420,
                  decoration: const InputDecoration(),
                  items: [
                    for (final t in _tables)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text(t.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (t) => setState(() {
                    _linkTo = t;
                    _error = null;
                  }),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _shared
                    ? 'The other table gets a field for these links as well, '
                          'which everyone who sees that table can see.'
                    : 'The links show in this table only.',
                style: muted,
              ),
            ],
          ],
        ],
        if (_type.isNumber && !_airtable) ...[
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_type == GridType.money) ...[
                Expanded(
                  child: AppField(
                    'Currency',
                    child: TextField(
                      key: const ValueKey('grid-field-currency'),
                      controller: _currency,
                      inputFormatters: [LengthLimitingTextInputFormatter(8)],
                      decoration: const InputDecoration(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: AppField(
                  'Decimals',
                  child: AppSelect<int?>(
                    key: const ValueKey('grid-field-decimals'),
                    value: _precision,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(),
                    items: [
                      // As it came: however many each number has.
                      if (f != null && f.precision == null)
                        const DropdownMenuItem(
                          value: null,
                          child: Text('As typed'),
                        ),
                      for (var n = 0; n <= math.max(4, f?.precision ?? 0); n++)
                        DropdownMenuItem(
                          value: n,
                          child: Text(n == 0 ? '1' : '1.${'0' * n}'),
                        ),
                    ],
                    onChanged: (n) => setState(() => _precision = n),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (options) ...[
          const SizedBox(height: 16),
          Text('Options', style: theme.textTheme.titleSmall),
          if (_options.any((o) => o.records > 0))
            Text(
              MediaQuery.sizeOf(context).width < 600
                  ? 'Records keep an option that is taken away.'
                  : 'The number is how many records have it. They keep an '
                        'option that is taken away.',
              style: muted,
            ),
          const SizedBox(height: 8),
        ],
      ],
    );

    final bottom = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (options)
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const ValueKey('grid-option-add'),
                onPressed: _options.length >= 1000 ? null : _addOption,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add an option'),
              ),
              if (_options.length > 1)
                TextButton.icon(
                  key: const ValueKey('grid-option-sort'),
                  onPressed: _sortOptions,
                  icon: const Icon(Icons.sort_by_alpha, size: 16),
                  label: const Text('Put in order A to Z'),
                ),
            ],
          ),
        if (!_first) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            key: const ValueKey('grid-field-sensitive'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Only managers see it'),
            subtitle: const Text(
              'People who can view or edit the table don’t get this field at '
              'all.',
            ),
            value: _sensitive,
            onChanged: (v) => setState(() => _sensitive = v),
          ),
        ],
      ],
    );

    final Size(:width, :height) = MediaQuery.sizeOf(context);
    final phone = width < 600;
    return AppDialog(
      key: const ValueKey('grid-field-dialog'),
      title: Text(
        f == null
            ? 'Add a field'
            : _airtable
            ? 'Who sees this field'
            : 'Edit field',
      ),
      content: SizedBox(
        width: 460,
        height: options
            ? math.min(
                height * .62,
                // A phone's lines wrap: the switch at the end stays in view.
                MediaQuery.textScalerOf(context).scale(phone ? 390 : 265) +
                    _options.length * 48,
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: options
                  ? ReorderableListView.builder(
                      key: const ValueKey('grid-options'),
                      scrollController: _scroll,
                      buildDefaultDragHandles: false,
                      header: top,
                      footer: bottom,
                      itemCount: _options.length,
                      onReorderItem: (from, to) => setState(
                        () => _options.insert(to, _options.removeAt(from)),
                      ),
                      itemBuilder: (context, i) => _option(i),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [top, bottom],
                      ),
                    ),
            ),
            if (_error != null) _ErrorLine(_error!),
          ],
        ),
      ),
      actions: [
        if (f != null && !_first && !_airtable)
          TextButton(
            key: const ValueKey('grid-field-delete'),
            onPressed: _busy ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: c.negativeFg),
            child: const Text('Delete field'),
          ),
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-field-save'),
          onPressed: _busy ? null : _save,
          child: WorkingWords(_busy, Text(f == null ? 'Add' : 'Save')),
        ),
      ],
    );
  }
}

/// An option's colour, and Airtable's forty to pick from.
class _ColourButton extends StatelessWidget {
  const _ColourButton({
    super.key,
    required this.colour,
    required this.onPicked,
  });
  final String colour;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return PopupMenuButton<String>(
      tooltip: 'Colour: ${AirtableTags.colourName(colour)}',
      position: PopupMenuPosition.under,
      onSelected: onPicked,
      constraints: const BoxConstraints(maxWidth: 356),
      itemBuilder: (_) => [_Colours(colour: colour)],
      child: SizedBox(
        width: 36,
        height: 40,
        child: Center(
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: AirtableTags.exact(colour).$1,
              shape: BoxShape.circle,
              border: Border.all(color: c.borderSubtle),
            ),
            child: Icon(
              Icons.expand_more,
              size: 15,
              color: AirtableTags.exact(colour).$2,
            ),
          ),
        ),
      ),
    );
  }
}

class _Colours extends PopupMenuEntry<String> {
  const _Colours({required this.colour});
  final String colour;

  @override
  double get height => 150;

  @override
  bool represents(String? value) => value == colour;

  @override
  State<_Colours> createState() => _ColoursState();
}

class _ColoursState extends State<_Colours> {
  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: SizedBox(
        width: 340,
        child: GridView.count(
          // Ten colours, each in four strengths.
          crossAxisCount: 10,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final name in AirtableTags.colours)
              Tooltip(
                message: AirtableTags.colourName(name),
                child: InkWell(
                  key: ValueKey('grid-colour-$name'),
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(context, name),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AirtableTags.exact(name).$1,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.borderSubtle),
                      ),
                      child: name == widget.colour
                          ? Icon(
                              Icons.check,
                              size: 15,
                              color: AirtableTags.exact(name).$2,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- Fields taken away ---------------------------------------------------------

class _DeletedFieldsDialog extends ConsumerStatefulWidget {
  const _DeletedFieldsDialog({required this.table});
  final int table;

  @override
  ConsumerState<_DeletedFieldsDialog> createState() =>
      _DeletedFieldsDialogState();
}

class _DeletedFieldsDialogState extends ConsumerState<_DeletedFieldsDialog> {
  List<GridDeletedField>? _fields;
  Object? _error;
  String? _failed;
  final _busy = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final fields = await ref
          .read(gridServiceProvider)
          .deletedFields(widget.table);
      if (mounted) setState(() => _fields = fields);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _back(GridField f) async {
    setState(() {
      _busy.add(f.id);
      _failed = null;
    });
    final data = ref.read(gridDataProvider(widget.table).notifier);
    try {
      await ref.read(gridServiceProvider).saveField(widget.table, {
        'id': f.id,
        'deleted': false,
      });
      data.refreshAfter().ignore();
      if (mounted) {
        setState(() => _fields?.removeWhere((x) => x.field.id == f.id));
      }
    } catch (e) {
      if (mounted) setState(() => _failed = describeGridError(e));
    } finally {
      if (mounted) setState(() => _busy.remove(f.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final fields = _fields;
    return AppDialog(
      key: const ValueKey('grid-fields-deleted-dialog'),
      title: const Text('Deleted fields'),
      content: SizedBox(
        width: 440,
        child: _error != null
            ? PanelEmpty(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn’t read the deleted fields',
                message: describeGridError(_error!),
                actions: [('Try again', _load)],
              )
            : fields == null
            ? const Skeleton(lines: 4)
            : fields.isEmpty
            ? const PanelEmpty(
                icon: Icons.delete_outline,
                title: 'Nothing deleted',
                message: 'Fields deleted from this table show here.',
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  if (_failed != null) _ErrorLine(_failed!),
                  for (final (i, d) in fields.indexed)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        border: i == 0
                            ? null
                            : Border(top: BorderSide(color: c.borderSubtle)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            gridTypeIcon(d.field.type),
                            size: 17,
                            color: c.textMuted,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  d.field.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                Text(
                                  '${gridWhen(d.at)} · filled in for '
                                  '${_records(d.records)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            key: ValueKey('grid-field-back-${d.field.id}'),
                            onPressed: _busy.contains(d.field.id)
                                ? null
                                : () => _back(d.field),
                            child: const Text('Put back'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
