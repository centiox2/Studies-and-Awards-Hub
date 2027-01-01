import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart' show CloudException;
import '../../services/grid_make.dart';
import '../../services/grid_tables.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_cells.dart' show gridTypeIcon;
import 'grid_manage.dart' show gridTypeName;
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';
import '../../services/usage/usage.dart';

/// Makes a new table and returns its id, with something to say about it.
/// Null when none was made. [from]: what it starts from, which can still be
/// changed there.
Future<({int table, String said})?> showGridMake(
  BuildContext context, {
  GridMakeFrom from = GridMakeFrom.blank,
}) => Usage.form(
  'table',
  () => showAppDialog<({int table, String said})>(
    page: true,
    context: context,
    // A slip outside it doesn't lose what was filled in.
    barrierDismissible: false,
    builder: (_) => _MakeDialog(from),
  ),
);

/// What a new table starts from: nothing, rows pasted or read from a file,
/// or another table's fields.
enum GridMakeFrom { blank, rows, copy }

enum _Stage {
  /// Being filled in.
  fill,

  /// Airtable didn't say whether the table was made.
  unsure,

  /// It's there, and its rows are being added.
  rows,
}

/// What Airtable may refuse a table for: it can still be made in the app.
const _refusals = {
  'airtable_table_denied',
  'airtable_table_refused',
  'airtable_budget',
  'airtable_limit',
  'airtable_unreachable',
  'no_airtable_token',
};

class _MakeDialog extends ConsumerStatefulWidget {
  const _MakeDialog(this.from);
  final GridMakeFrom from;

  @override
  ConsumerState<_MakeDialog> createState() => _MakeDialogState();
}

class _MakeDialogState extends ConsumerState<_MakeDialog> {
  final _name = TextEditingController();
  final _paste = TextEditingController();

  /// Stays the same however often it's asked, so there's never a second
  /// table. A new one when it was refused and something is changed.
  String _ref = gridMakeRef();

  late GridMakeFrom _from = widget.from;
  final List<GridDraftField> _blank = gridBlank();
  int? _copyOf;

  /// Rows pasted or read from a file.
  GridBook? _book;
  String? _file;
  String? _sheet;
  bool _headed = true;

  /// Pasted: commas divide the cells.
  bool _commas = true;
  List<GridDraftField> _read = [];
  int _rowCount = 0;

  _Stage _stage = _Stage.fill;
  bool _busy = false;
  bool _airtable = true;

  /// Airtable said no: only in the app is offered.
  bool _refused = false;
  String? _error;

  /// The table once it's made, and its rows still to be added.
  int? _table;
  bool _madeInAirtable = false;
  List<String> _leftOut = const [];
  List<GridNewRow> _todo = const [];
  int _added = 0, _all = 0;

  /// The rows just sent may have arrived.
  bool _maybe = false;
  int _skipped = 0;

  static final _number = NumberFormat.decimalPattern('en');

  @override
  void dispose() {
    _name.dispose();
    _paste.dispose();
    super.dispose();
  }

  List<GridDraftField> get _drafts =>
      _from == GridMakeFrom.rows ? _read : _blank;

  // ---- Rows ----------------------------------------------------------------------

  void _use(List<List<String>> rows, {bool? headed}) {
    setState(() {
      _headed = headed ?? gridHeaded(rows);
      _read = gridDraft(rows, headed: _headed);
      _rowCount = math.max(0, rows.length - (_headed ? 1 : 0));
      _error = rows.isEmpty ? 'There is nothing in it.' : null;
    });
  }

  List<List<String>> get _rows => _book != null
      ? _book!.sheets[_sheet] ?? const []
      : gridRowsOf(_paste.text, commas: _commas);

  void _pasted(String text) {
    _book = null;
    _file = null;
    if (text.trim().isEmpty) {
      setState(() => _read = []);
    } else {
      _use(_rows);
    }
  }

  Future<void> _choose() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv', 'tsv', 'txt'],
        withData: true,
        dialogTitle: 'Choose an Excel or CSV file',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The file chooser didn’t open. Try again.');
      }
      return;
    }
    final file = picked?.files.firstOrNull;
    final bytes = file?.bytes;
    if (file == null || bytes == null || !mounted) return;
    if (bytes.length > 15 * 1024 * 1024) {
      setState(() => _error = 'That file is too big. Up to 15 MB can be read.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final GridBook book;
      if (file.name.toLowerCase().endsWith('.xlsx')) {
        // Away from the screen: a big one takes a while.
        book = await compute(gridFromExcel, bytes);
      } else {
        final rows = gridRowsOfFile(
          // From Excel on Windows it may not be Unicode.
          _utf8(bytes) ?? latin1.decode(bytes),
        );
        book = (sheets: {if (rows.isNotEmpty) file.name: rows}, formulas: 0);
      }
      if (!mounted) return;
      _paste.clear();
      _book = book;
      _file = file.name;
      _sheet = book.sheets.keys.firstOrNull;
      _use(_rows);
      if (_name.text.trim().isEmpty) {
        _name.text = file.name.replaceFirst(RegExp(r'\.[^.]*$'), '');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'This file couldn’t be read. An old .xls file has to be saved '
              'as .xlsx first.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String? _utf8(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }

  /// [d] names the records: it goes first, and is text.
  void _nameBy(GridDraftField d) => setState(() {
    _read
      ..remove(d)
      ..insert(0, d);
    d
      ..type = GridType.text
      ..use = true;
  });

  // ---- Making it -------------------------------------------------------------------

  /// What still stops it, in words.
  String? get _wrong {
    if (_name.text.trim().isEmpty) return 'Give the table a name.';
    if (_from == GridMakeFrom.copy) {
      return _copyOf == null ? 'Choose the table to copy.' : null;
    }
    final fields = [
      for (final d in _drafts)
        if (d.use) d,
    ];
    if (fields.isEmpty) return 'Paste some rows, or choose a file.';
    if (fields.any((d) => d.name.trim().isEmpty)) {
      return 'Give every field a name.';
    }
    if (fields.length > 200) return 'A table can have up to 200 fields.';
    final names = <String>{};
    for (final d in fields) {
      if (!names.add(d.name.trim().toLowerCase())) {
        return 'Two fields are called “${d.name.trim()}”.';
      }
      if (d.type.isChoice && !d.mayChoose) {
        return '“${d.name.trim()}” can’t be a select: it has '
            '${d.choices.isEmpty ? 'no options' : 'too many different values'}.';
      }
    }
    return null;
  }

  Future<void> _make({bool? airtable}) async {
    if (_busy) return;
    final wrong = _wrong;
    if (wrong != null) {
      setState(() => _error = wrong);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _airtable = airtable ?? _airtable;
      _busy = true;
      _error = null;
      _refused = false;
    });
    try {
      final made = await ref
          .read(gridServiceProvider)
          .makeTable(
            ref: _ref,
            name: _name.text.trim(),
            fields: _from == GridMakeFrom.copy
                ? null
                : [
                    for (final d in _drafts)
                      if (d.use) d.toJson(),
                  ],
            copyOf: _from == GridMakeFrom.copy ? _copyOf : null,
            airtable: _airtable,
          );
      if (!mounted) return;
      if (made.table case final table?) {
        _table = table;
        _madeInAirtable = made.airtable;
        _leftOut = made.leftOut;
        await _fill();
      } else {
        setState(() {
          _stage = _Stage.unsure;
          _busy = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (gridMayHaveArrived(e)) {
        // The same reference again finds it, wherever it stopped.
        setState(() {
          _stage = _Stage.unsure;
          _busy = false;
        });
        return;
      }
      setState(() {
        _busy = false;
        _stage = _Stage.fill;
        _error = describeGridError(e);
        _refused =
            _airtable && e is CloudException && _refusals.contains(e.code);
        // Nothing was made: changed, it's another table.
        _ref = gridMakeRef();
      });
    }
  }

  /// The table is there: its rows, if it has any.
  Future<void> _fill() async {
    ref.invalidate(gridMakerProvider);
    unawaited(ref.read(gridTablesProvider.notifier).refresh());
    if (_from != GridMakeFrom.rows) return _done();
    setState(() {
      _stage = _Stage.rows;
      _busy = true;
      _error = null;
    });
    try {
      final data = await ref.read(gridServiceProvider).read(_table!);
      if (!mounted) return;
      _todo = gridNewRows(
        [
          for (final d in _read)
            if (d.use) d,
        ],
        data.fields,
        most: gridMakeRows(airtable: _madeInAirtable),
      );
      _all = _todo.length;
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeGridError(e);
        });
      }
      return;
    }
    await _send();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
      _maybe = false;
    });
    final at = _madeInAirtable ? 10 : 100;
    final service = ref.read(gridServiceProvider);
    while (_todo.isNotEmpty) {
      final some = _todo.take(at).toList();
      try {
        await service.addRows(_table!, some);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = describeGridError(e);
          // In the app, the same rows sent twice are added once.
          _maybe = _madeInAirtable && gridMayHaveArrived(e);
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _todo = _todo.skip(at).toList();
        _added += some.length;
      });
    }
    await _done();
  }

  /// On without the ones that may have arrived.
  void _skip() {
    _skipped += math.min(10, _todo.length);
    _todo = _todo.skip(10).toList();
    unawaited(_send());
  }

  Future<void> _done() async {
    // The page can only open a table it knows of.
    await ref.read(gridTablesProvider.notifier).refresh();
    ref.invalidate(gridDataProvider(_table!));
    if (!mounted) return;
    Navigator.pop(context, (
      table: _table!,
      said: [
        '“${_name.text.trim()}” is ready.',
        if (_added > 0)
          '${_number.format(_added)} ${_added == 1 ? 'record' : 'records'} '
              'added.',
        if (_skipped > 0) '$_skipped to check.',
        if (_todo.isNotEmpty)
          '${_number.format(_todo.length)} not added.'
        else if (_from == GridMakeFrom.rows && _all == 0 && _rowCount > 0)
          'Its rows weren’t added.',
        if (_leftOut.isNotEmpty) 'Not copied: ${_leftOut.join(', ')}.',
      ].join(' '),
    ));
  }

  /// Something here would be lost by closing.
  bool get _filled =>
      _name.text.trim().isNotEmpty ||
      _paste.text.trim().isNotEmpty ||
      _book != null;

  Future<void> _close() async {
    if (_busy) return;
    // The table is there: closing opens it, and says what isn't in it.
    if (_stage == _Stage.rows) return _done();
    if (_stage == _Stage.fill && _filled) {
      final sure = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: const Text('Leave without making the table?'),
          content: const Text('What you filled in here is lost.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Stay'),
            ),
            FilledButton(
              key: const ValueKey('grid-make-leave'),
              onPressed: () => Navigator.pop(context, true),
              child: const TrText('Leave'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  // ---- What it looks like ----------------------------------------------------------

  Widget _note(IconData icon, String text, {Key? key, bool warn = false}) {
    final c = context.clarity;
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: warn ? c.warningBg : c.neutralBg,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: warn ? c.warningFg : c.textSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: warn ? c.warningFg : c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(int i, GridDraftField d) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final rows = _from == GridMakeFrom.rows;
    final name = TextFormField(
      key: ValueKey((d, 'name')),
      initialValue: d.name,
      enabled: d.use,
      inputFormatters: [LengthLimitingTextInputFormatter(200)],
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Name of the field',
        semanticCounterText: '',
        contentPadding: phone
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 12)
            : null,
      ),
      onChanged: (v) => setState(() {
        d.name = v;
        _error = null;
      }),
    );
    final type = i == 0
        // It names the records.
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              'Names the records',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          )
        : AppSelect<GridType>(
            key: ValueKey('grid-make-type-$i'),
            value: d.type,
            isExpanded: true,
            isDense: true,
            menuMaxHeight: 420,
            decoration: const InputDecoration(isDense: true),
            items: [
              for (final t in gridMakeTypes)
                if (!t.isChoice ||
                    t == d.type ||
                    d.options.isNotEmpty ||
                    d.values.any((v) => v.isNotEmpty))
                  DropdownMenuItem(
                    value: t,
                    child: Row(
                      children: [
                        Icon(gridTypeIcon(t), size: 15, color: c.textMuted),
                        const SizedBox(width: 8),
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
            onChanged: d.use
                ? (t) => setState(() {
                    d.type = t!;
                    _error = null;
                  })
                : null,
          );
    final misfits = d.use ? d.misfits : 0;
    final about = [
      if (misfits > 0)
        '$misfits ${misfits == 1 ? 'value doesn’t' : 'values don’t'} fit and '
            'will be left empty.',
      if (d.use && !rows && d.type.isChoice) d.choices.join(', '),
    ].join(' ');
    return Padding(
      key: ObjectKey(d),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 5,
                child: phone
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [name, const SizedBox(height: 6), type],
                      )
                    : name,
              ),
              if (!phone) ...[
                const SizedBox(width: 8),
                Expanded(flex: 4, child: type),
              ],
              SizedBox(
                width: 48,
                child: i == 0
                    ? null
                    : rows
                    ? Checkbox(
                        key: ValueKey('grid-make-use-$i'),
                        value: d.use,
                        semanticLabel: 'Take this field',
                        onChanged: (v) => setState(() {
                          d.use = v!;
                          _error = null;
                        }),
                      )
                    : IconButton(
                        key: ValueKey('grid-make-remove-$i'),
                        tooltip: 'Leave this field out',
                        onPressed: () => setState(() {
                          _blank.remove(d);
                          _error = null;
                        }),
                        icon: Icon(Icons.close, size: 18, color: c.textMuted),
                      ),
              ),
            ],
          ),
          if (about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 48, 0),
              child: Text(
                about,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: misfits > 0 ? c.warningFg : c.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _fromRows(ThemeData theme, Clarity c) {
    final most = gridMakeRows(airtable: _airtable);
    final formulas = _book?.formulas ?? 0;
    return [
      if (_file == null)
        TextField(
          key: const ValueKey('grid-make-paste'),
          controller: _paste,
          minLines: 3,
          maxLines: 5,
          style: theme.textTheme.bodySmall,
          decoration: const InputDecoration(
            hintText: 'Paste cells copied from Excel or Google Sheets here',
          ),
          onChanged: _pasted,
        ),
      const SizedBox(height: 8),
      Row(
        children: [
          OutlinedButton.icon(
            key: const ValueKey('grid-make-file'),
            onPressed: _busy ? null : _choose,
            icon: const Icon(Icons.upload_file_outlined, size: 17),
            label: Text(_file == null ? 'Choose a file' : 'Another file'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _file ?? 'Excel or CSV',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ),
          if (_file != null)
            IconButton(
              tooltip: 'Paste rows instead',
              onPressed: () => setState(() {
                _book = null;
                _file = null;
                _read = [];
              }),
              icon: Icon(Icons.close, size: 18, color: c.textMuted),
            ),
        ],
      ),
      if (_book case final book? when book.sheets.length > 1) ...[
        const SizedBox(height: 12),
        AppField(
          'Sheet',
          child: AppSelect<String>(
            key: const ValueKey('grid-make-sheet'),
            value: _sheet,
            isExpanded: true,
            isDense: true,
            decoration: const InputDecoration(),
            items: [
              for (final s in book.sheets.keys)
                DropdownMenuItem(
                  value: s,
                  child: Text(s, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (s) {
              _sheet = s;
              _use(_rows);
            },
          ),
        ),
      ],
      if (_read.isNotEmpty) ...[
        SwitchListTile(
          key: const ValueKey('grid-make-headed'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('The first row has the names of the fields'),
          value: _headed,
          onChanged: (v) => _use(_rows, headed: v),
        ),
        if (_book == null && gridCommas(_paste.text))
          SwitchListTile(
            key: const ValueKey('grid-make-commas'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Commas divide the fields'),
            value: _commas,
            onChanged: (v) {
              _commas = v;
              _use(_rows);
            },
          ),
        if (_read.length > 1) ...[
          const SizedBox(height: 6),
          AppField(
            'Records are named by',
            child: AppSelect<GridDraftField>(
              key: const ValueKey('grid-make-name-by'),
              value: _read.first,
              isExpanded: true,
              isDense: true,
              menuMaxHeight: 420,
              decoration: const InputDecoration(),
              items: [
                for (final d in _read)
                  DropdownMenuItem(
                    value: d,
                    child: Text(d.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (d) => _nameBy(d!),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          '${_number.format(_rowCount)} '
          '${_rowCount == 1 ? 'record' : 'records'}',
          key: const ValueKey('grid-make-count'),
          style: theme.textTheme.titleSmall,
        ),
        if (_rowCount > most || formulas > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _note(
              Icons.info_outline,
              [
                if (_rowCount > most)
                  'Only the first ${_number.format(most)} are added.',
                if (formulas > 0)
                  '${_number.format(formulas)} cells hold a formula and are '
                      'left empty. Paste the cells instead to get their '
                      'answers.',
              ].join(' '),
              warn: true,
            ),
          ),
        const SizedBox(height: 10),
      ],
    ];
  }

  List<Widget> _form(ThemeData theme, Clarity c) {
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final tables = [
      for (final t
          in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
        if (!t.archived) t,
    ];
    return [
      const SizedBox(height: 6),
      AppField(
        'Name of the table',
        child: TextField(
          key: const ValueKey('grid-make-name'),
          controller: _name,
          autofocus: true,
          inputFormatters: [LengthLimitingTextInputFormatter(80)],
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(),
          onChanged: (_) => setState(() => _error = null),
        ),
      ),
      const SizedBox(height: 16),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SoftSegments<GridMakeFrom>(
          options: [
            const (GridMakeFrom.blank, 'Blank', ValueKey('grid-make-blank')),
            const (GridMakeFrom.rows, 'From rows', ValueKey('grid-make-rows')),
            if (tables.isNotEmpty)
              const (
                GridMakeFrom.copy,
                'Like another',
                ValueKey('grid-make-copy'),
              ),
          ],
          selected: _from,
          onChanged: (v) => setState(() {
            _from = v;
            _error = null;
            _refused = false;
          }),
        ),
      ),
      const SizedBox(height: 12),
      _note(
        Icons.info_outline,
        'The table is made in Airtable too, so everyone who can open our '
        'Airtable base sees it there. In the app, only you and the admins see '
        'it until it’s shared.',
        key: const ValueKey('grid-make-airtable'),
      ),
      const SizedBox(height: 14),
      if (_from == GridMakeFrom.rows) ..._fromRows(theme, c),
      if (_from == GridMakeFrom.copy) ...[
        AppField(
          'Table to take the fields from',
          child: AppSelect<int?>(
            key: const ValueKey('grid-make-copy-of'),
            value: _copyOf,
            isExpanded: true,
            isDense: true,
            menuMaxHeight: 420,
            decoration: const InputDecoration(),
            items: [
              const DropdownMenuItem(child: Text('Choose a table')),
              for (final t in tables)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(t.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (t) => setState(() {
              _copyOf = t;
              _error = null;
            }),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Its fields and their options, without the records. Links to other '
          'records, people, and fields you don’t see are left out.',
          style: muted,
        ),
      ] else if (_drafts.isNotEmpty) ...[
        if (_from == GridMakeFrom.blank) ...[
          Text('Fields', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
        ],
        for (final (i, d) in _drafts.indexed) _field(i, d),
        if (_from == GridMakeFrom.blank) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('grid-make-add-field'),
              onPressed: () =>
                  setState(() => _blank.add(GridDraftField('', GridType.text))),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add a field'),
            ),
          ),
          Text(
            'More selects, files and links can be added once the table is there.',
            style: muted,
          ),
        ],
      ],
    ];
  }

  List<Widget> _progress(ThemeData theme, Clarity c) => [
    Text(
      _error == null ? 'Adding the records…' : 'Not all records were added',
      style: theme.textTheme.titleSmall,
    ),
    const SizedBox(height: 12),
    LinearProgressIndicator(
      value: _all == 0 ? null : (_all - _todo.length) / _all,
    ),
    const SizedBox(height: 8),
    Text(
      _all == 0
          ? 'The table is there.'
          : '${_number.format(_added)} of ${_number.format(_all)} added',
      key: const ValueKey('grid-make-progress'),
      style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
    ),
    if (_maybe) ...[
      const SizedBox(height: 14),
      _note(
        Icons.help_outline,
        'Airtable didn’t answer about the next ${math.min(10, _todo.length)}, '
        'so they may be there already. Go on without them and look for them '
        'in the table afterwards, or send them again.',
        warn: true,
        key: const ValueKey('grid-make-maybe'),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final rows = _stage == _Stage.rows, unsure = _stage == _Stage.unsure;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: AppDialog(
        key: const ValueKey('grid-make-dialog'),
        title: const Text('New table'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows
                        ? _progress(theme, c)
                        : unsure
                        ? [
                            _note(
                              Icons.help_outline,
                              'No answer yet, so “${_name.text.trim()}” may or '
                              'may not be made. Wait half a minute, then check '
                              'again: it’s never made twice. If you close '
                              'this and it was made, it shows up here within '
                              'the hour.',
                              key: const ValueKey('grid-make-unsure'),
                              warn: true,
                            ),
                          ]
                        : _form(theme, c),
                  ),
                ),
              ),
              if (_error case final error? when !_maybe)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    key: const ValueKey('grid-make-error'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.negativeFg,
                    ),
                  ),
                ),
              if (_refused)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                      key: const ValueKey('grid-make-app'),
                      onPressed: _busy ? null : () => _make(airtable: false),
                      child: const Text('Make it only in the app for now'),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (rows)
            TextButton(
              key: const ValueKey('grid-make-open'),
              onPressed: _busy ? null : _done,
              child: const Text('Open the table'),
            )
          else
            TextButton(
              key: const ValueKey('grid-make-cancel'),
              onPressed: _busy ? null : _close,
              child: Text(unsure ? 'Close' : 'Cancel'),
            ),
          if (_maybe)
            TextButton(
              key: const ValueKey('grid-make-skip'),
              onPressed: _busy ? null : _skip,
              child: const Text('Go on without them'),
            ),
          FilledButton(
            key: const ValueKey('grid-make-go'),
            onPressed: _busy
                ? null
                : rows
                ? (_all == 0 ? _fill : _send)
                : () => _make(airtable: unsure ? _airtable : true),
            child: Text(
              _busy
                  ? (rows ? 'Adding…' : 'One moment…')
                  : rows
                  ? 'Send them again'
                  : unsure
                  ? 'Check again'
                  : 'Create table',
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Renaming, deleting and putting back -------------------------------------------

/// Renames [table], which is only in the app. What to say, or null.
Future<String?> renameGridTable(BuildContext context, GridTable table) async {
  final done = await showAppDialog<bool>(
    context: context,
    builder: (_) => _NameDialog(table: table),
  );
  return done == true ? 'Table renamed' : null;
}

/// What [table] is for, which is only in the app. What to say, or null.
Future<String?> describeGridTable(BuildContext context, GridTable table) async {
  final done = await showAppDialog<bool>(
    context: context,
    builder: (_) => _NameDialog(table: table, describe: true),
  );
  return done == true ? 'Description saved' : null;
}

/// Deletes [table], which is only in the app, after asking. What to say, or
/// null when it's still there.
Future<String?> deleteGridTable(
  BuildContext context,
  WidgetRef ref,
  GridTable table,
) async {
  final yes = await showAppDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      key: const ValueKey('grid-table-delete'),
      title: Text('Delete “${table.name}”?'),
      content: SizedBox(
        width: 400,
        child: Text(
          'The table and its ${_countOf(table.records)} go for everyone. An '
          'admin can put it back.',
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-table-delete-yes'),
          onPressed: () => Navigator.pop(context, true),
          child: const TrText('Delete'),
        ),
      ],
    ),
  );
  if (yes != true) return null;
  try {
    await ref.read(gridServiceProvider).saveTable(table.id, deleted: true);
  } catch (e) {
    return describeGridError(e);
  }
  await ref.read(gridTablesProvider.notifier).refresh();
  return '“${table.name}” deleted';
}

String _countOf(int n) =>
    '${NumberFormat.decimalPattern('en').format(n)} '
    '${n == 1 ? 'record' : 'records'}';

class _NameDialog extends ConsumerStatefulWidget {
  const _NameDialog({
    required this.table,
    this.back = false,
    this.describe = false,
  });
  final GridTable table;

  /// Putting it back under another name.
  final bool back;

  /// What it's for, not its name.
  final bool describe;

  @override
  ConsumerState<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends ConsumerState<_NameDialog> {
  late final _name = TextEditingController(text: _was);
  bool _busy = false;
  String get _was =>
      widget.describe ? widget.table.description : widget.table.name;

  late String? _error = widget.back
      ? 'Another table has its name now. Give it another one.'
      : null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name == _was && !widget.back) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(gridServiceProvider)
          .saveTable(
            widget.table.id,
            name: widget.describe ? null : name,
            description: widget.describe ? name : null,
            deleted: widget.back ? false : null,
          );
      await ref.read(gridTablesProvider.notifier).refresh();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeGridError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    key: const ValueKey('grid-table-rename'),
    title: Text(
      widget.back
          ? 'Put the table back'
          : widget.describe
          ? 'What this table is for'
          : 'Rename the table',
    ),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppField(
            widget.describe ? 'Description' : 'Name',
            child: TextField(
              key: const ValueKey('grid-table-name'),
              controller: _name,
              autofocus: true,
              minLines: widget.describe ? 3 : null,
              maxLines: widget.describe ? 6 : 1,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [
                LengthLimitingTextInputFormatter(widget.describe ? 1000 : 80),
              ],
              decoration: widget.describe
                  ? const InputDecoration(
                      helperText: 'Everyone who can open the table sees it.',
                    )
                  : const InputDecoration(),
              onSubmitted: widget.describe ? null : (_) => _save(),
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                error,
                key: const ValueKey('grid-table-error'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: context.clarity.negativeFg),
              ),
            ),
        ],
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      FilledButton(
        key: const ValueKey('grid-table-save'),
        onPressed: _busy ? null : _save,
        child: WorkingWords(_busy, Text(widget.back ? 'Put back' : 'Save')),
      ),
    ],
  );
}

/// The tables that were deleted in the app (admins), to put back.
Future<void> showGridDeletedTables(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => const _DeletedTables(),
);

/// Those of [tables] that were deleted here.
List<GridTable> gridDeletedTables(List<GridTable> tables, GridMaker mine) => [
  for (final t in tables)
    if (t.archived && mine.change(t.id)) t,
];

class _DeletedTables extends ConsumerStatefulWidget {
  const _DeletedTables();

  @override
  ConsumerState<_DeletedTables> createState() => _DeletedTablesState();
}

class _DeletedTablesState extends ConsumerState<_DeletedTables> {
  int? _busy;
  String? _error;

  Future<void> _back(GridTable t) async {
    setState(() {
      _busy = t.id;
      _error = null;
    });
    try {
      await ref.read(gridServiceProvider).saveTable(t.id, deleted: false);
      await ref.read(gridTablesProvider.notifier).refresh();
    } on CloudException catch (e) {
      if (!mounted) return;
      if (e.code == 'table_name_taken' || e.code == 'name_not_allowed') {
        await showAppDialog<bool>(
          context: context,
          builder: (_) => _NameDialog(table: t, back: true),
        );
      } else {
        _error = describeGridError(e);
      }
    } catch (e) {
      _error = describeGridError(e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final gone = gridDeletedTables(
      ref.watch(gridTablesProvider).value ?? const [],
      ref.watch(gridMakerProvider).value ?? const GridMaker(),
    );
    return AppDialog(
      key: const ValueKey('grid-deleted-tables'),
      title: const Text('Deleted tables'),
      content: SizedBox(
        width: 440,
        child: gone.isEmpty
            ? const PanelEmpty(
                icon: Icons.restore_from_trash_outlined,
                title: 'None',
                message: 'Tables deleted in the app show here.',
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final t in gone)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                  Text(
                                    _countOf(t.records),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: c.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              key: ValueKey('grid-table-back-${t.id}'),
                              onPressed: _busy == null ? () => _back(t) : null,
                              child: const Text('Put back'),
                            ),
                          ],
                        ),
                      ),
                    if (_error case final error?)
                      Text(
                        error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.negativeFg,
                        ),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
