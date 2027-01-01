import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_cells.dart';
import 'grid_day.dart';
import 'grid_editing.dart';
import 'grid_links.dart';
import '../../widgets/parts/fields.dart';

/// Puts one value in the same field of several records. True: it did.
Future<bool> showGridChange(
  BuildContext context, {
  required List<GridField> columns,
  required List<GridRow> rows,
  required GridEditing editing,
  required bool inAirtable,
}) async {
  final fields = [
    for (final f in columns)
      if (gridCanEdit(f) &&
          f.type != GridType.files &&
          (f.type != GridType.links || editing.opens(f.linkTable)))
        f,
  ];
  if (fields.isEmpty) {
    editing.say('None of the fields shown can be changed here.');
    return false;
  }
  if (rows.length > GridEditing.most) {
    editing.say(
      'That’s ${rows.length} records. Change up to ${GridEditing.most} at a '
      'time.',
    );
    return false;
  }
  final picked = await showAppDialog<(GridField, Object?)>(
    page: true,
    context: context,
    builder: (_) => _ChangeDialog(
      fields: fields,
      count: rows.length,
      editing: editing,
      inAirtable: inAirtable,
    ),
  );
  if (picked == null) return false;
  final (field, value) = picked;
  return editing.saveMany([
    for (final r in rows) (r, {field: value}),
  ]);
}

class _ChangeDialog extends StatefulWidget {
  const _ChangeDialog({
    required this.fields,
    required this.count,
    required this.editing,
    required this.inAirtable,
  });
  final List<GridField> fields;
  final int count;
  final GridEditing editing;
  final bool inAirtable;

  @override
  State<_ChangeDialog> createState() => _ChangeDialogState();
}

class _ChangeDialogState extends State<_ChangeDialog> {
  /// What is changed for several at once most: a choice.
  late GridField _field = widget.fields.firstWhere(
    (f) => f.type == GridType.choice,
    orElse: () => widget.fields.first,
  );
  late Object? _value = _first;

  /// They are to be emptied: asked for, never what an empty box means.
  bool _clear = false;
  final _text = TextEditingController();
  String? _error;

  Object? get _first => _field.type == GridType.checkbox ? true : null;

  bool get _none => _typed ? _text.text.trim().isEmpty : _value == null;

  /// Whether there is something to do yet.
  bool get _ready => _field.type == GridType.checkbox || _clear || !_none;

  bool get _typed => gridTyped(_field) || _field.type.isDate;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _to(GridField f) => setState(() {
    _field = f;
    _value = _first;
    _clear = false;
    _text.clear();
    _error = null;
  });

  void _toClear(bool on) => setState(() {
    _clear = on;
    if (!on) return;
    _value = null;
    _text.clear();
    _error = null;
  });

  void _save() {
    if (!_ready) return;
    var value = _value;
    if (_typed) {
      try {
        value = gridParse(_field, _text.text);
      } on FormatException catch (e) {
        return setState(() => _error = e.message);
      }
    }
    Navigator.pop(context, (_field, value));
  }

  Future<void> _pick() async {
    final f = _field;
    final picked = f.type == GridType.links
        ? await showGridLinks(context, f, _value, editing: widget.editing)
        : await showGridPick(context, f, _value);
    if (picked != null && mounted) {
      setState(() {
        _value = picked.value;
        if (!_none) _clear = false;
      });
    }
  }

  Future<void> _pickDay() async {
    final f = _field;
    final picked = await showGridDay(context, f, switch (_parsed) {
      final String s => DateTime.tryParse(s)?.toLocal(),
      _ => null,
    });
    if (picked == null || !mounted) return;
    final day = picked.day;
    setState(() {
      _error = null;
      if (day != null) _clear = false;
      _text.text = day == null
          ? ''
          : widget.editing.words.text(
              f,
              f.type == GridType.date ? gridDayCell(day) : gridTimeCell(day),
            );
    });
  }

  /// What is typed, when it can be read.
  Object? get _parsed {
    try {
      return gridParse(_field, _text.text);
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final f = _field;
    final records =
        '${widget.count} ${widget.count == 1 ? 'record' : 'records'}';
    final long = f.type == GridType.longText;

    final Widget value;
    if (_typed) {
      value = AppField(
        'New value',
        child: TextField(
          key: const ValueKey('grid-change-text'),
          controller: _text,
          keyboardType: gridKeyboard(f),
          minLines: long ? 3 : 1,
          maxLines: long ? 8 : 1,
          onChanged: (_) => setState(() {
            _error = null;
            if (!_none) _clear = false;
          }),
          onSubmitted: long ? null : (_) => _save(),
          decoration: InputDecoration(
            errorText: _error,
            errorMaxLines: 3,
            suffixIcon: f.type.isDate
                ? IconButton(
                    key: const ValueKey('grid-change-day'),
                    tooltip: 'Pick a day',
                    onPressed: _pickDay,
                    icon: Icon(gridTypeIcon(f.type), size: 17),
                  )
                : null,
          ),
        ),
      );
    } else if (f.type == GridType.checkbox) {
      value = Align(
        alignment: Alignment.centerLeft,
        child: SoftSegments<bool>(
          selected: _value == true,
          options: const [
            (true, 'Ticked', ValueKey('grid-change-on')),
            (false, 'Not ticked', ValueKey('grid-change-off')),
          ],
          onChanged: (on) => setState(() => _value = on ? true : null),
        ),
      );
    } else {
      value = InkWell(
        key: const ValueKey('grid-change-pick'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: _pick,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Dt.rSm),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _value == null
                    ? Text('Choose', style: TextStyle(color: c.textMuted))
                    : f.type.isChoice
                    ? Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final t in GridWords.choicesOf(f, _value))
                            GridTag(t, wrap: true),
                        ],
                      )
                    : Text(widget.editing.words.text(f, _value)),
              ),
              Icon(Icons.expand_more, size: 16, color: c.textMuted),
            ],
          ),
        ),
      );
    }

    return AppDialog(
      key: const ValueKey('grid-change-dialog'),
      title: Text('Change a field of $records'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Room for the label on the box's edge.
              const SizedBox(height: 6),
              AppField(
                'Field',
                child: AppSelect<int>(
                  key: const ValueKey('grid-change-field'),
                  value: f.id,
                  isExpanded: true,
                  menuMaxHeight: 420,
                  decoration: const InputDecoration(),
                  items: [
                    for (final f in widget.fields)
                      DropdownMenuItem(
                        value: f.id,
                        child: Row(
                          children: [
                            Icon(
                              gridTypeIcon(f.type),
                              size: 15,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                f.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    final to = widget.fields
                        .where((f) => f.id == id)
                        .firstOrNull;
                    if (to != null && to.id != f.id) _to(to);
                  },
                ),
              ),
              const SizedBox(height: 14),
              // Another field: a box of its own.
              KeyedSubtree(key: ValueKey(f.id), child: value),
              if (f.type != GridType.checkbox) ...[
                const SizedBox(height: 6),
                InkWell(
                  key: const ValueKey('grid-change-clear'),
                  borderRadius: BorderRadius.circular(Dt.rSm),
                  onTap: () => _toClear(!_clear),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _clear,
                        onChanged: (on) => _toClear(on ?? false),
                      ),
                      const Expanded(child: Text('Empty this field instead')),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                [
                  'It takes the place of what they hold now.',
                  if (widget.inAirtable) 'It is changed in Airtable too.',
                  'You can undo it.',
                ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-change-yes'),
          onPressed: _ready ? _save : null,
          child: Text(
            f.type == GridType.checkbox
                ? (_value == true ? 'Tick $records' : 'Untick $records')
                : _clear
                ? 'Empty $records'
                : 'Change $records',
          ),
        ),
      ],
    );
  }
}
