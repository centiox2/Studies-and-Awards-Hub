import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart' show CloudException;
import '../../services/cloud/connection_error.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/grid_words.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/undo_snack.dart';
import 'grid_cells.dart';
import 'grid_day.dart';
import 'grid_files.dart';
import 'grid_import_dialog.dart' show gridWhen;
import 'grid_links.dart';
import 'grid_undo.dart';

/// Above the line under a sheet, where the buttons for ticked records are
/// (two lines of them on a phone).
EdgeInsets _aboveFooter(BuildContext context) => EdgeInsets.fromLTRB(
  15,
  5,
  15,
  MediaQuery.sizeOf(context).width < 600 ? 112 : 64,
);

/// Says [text] at the bottom of a table.
void gridSay(BuildContext context, String text) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text(text), margin: _aboveFooter(context)));

/// Changing the records of one table: asks for a value where one isn't
/// typed, saves it, says what went wrong, and undoes the last change.
/// Shared by the sheet, the cards and the record.
class GridEditing {
  GridEditing(this._state, this._ref, this.table);

  /// The page of the table: messages and questions show over it.
  final State _state;
  final WidgetRef _ref;
  final int table;

  GridWords get words => _ref.read(gridWordsProvider(table));

  /// The same for the records of [other], from the same page.
  GridEditing of(int other) =>
      other == table ? this : GridEditing(_state, _ref, other);

  /// What was done here, to take back and to do again.
  GridUndo get history => _ref.read(gridUndoProvider(table));

  /// What was copied last from a sheet, to paste choices and links as they
  /// are and not as words.
  static ({String text, List<List<(GridField, Object?)>> cells})? _copied;

  /// The most records changed in one go.
  static const most = 200;

  GridDataNotifier get _data => _ref.read(gridDataProvider(table).notifier);
  GridData? get _now => gridDataShown(_ref.read(gridDataProvider(table)));

  void say(String text) {
    if (!_state.mounted) return;
    // What was said before, and what still waited to be: no longer so.
    ScaffoldMessenger.of(_state.context).clearSnackBars();
    gridSay(_state.context, text);
  }

  /// Asks before doing something. False: not.
  Future<bool> sure(String title, String text, String yes) async =>
      _state.mounted &&
      (await showAppDialog<bool>(
            context: _state.context,
            builder: (context) => AlertDialog(
              key: const ValueKey('grid-sure'),
              title: Text(title),
              content: SizedBox(width: 380, child: Text(text)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: const ValueKey('grid-sure-yes'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(yes),
                ),
              ],
            ),
          ) ??
          false);

  /// Whether the records of [other] are open to the person.
  bool opens(int? other) => (_ref.read(gridTablesProvider).value ?? const [])
      .any((t) => t.id == other);

  /// The same, for what may end after the page is closed (another table
  /// was opened).
  void Function(String text) _speaker() {
    final messenger = ScaffoldMessenger.of(_state.context);
    final margin = _aboveFooter(_state.context);
    return (text) {
      if (!messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text), margin: margin));
    };
  }

  void _failed(Object e) {
    if (!_state.mounted) return;
    say(describeGridError(e));
    // What's there now: the record or a column may be gone.
    _data.refresh().ignore();
  }

  String _label(
    GridData data,
    GridRow row,
    Iterable<GridField> fields, [
    GridWords? named,
  ]) {
    final names = fields.map((f) => f.name).toList();
    final what = names.length > 2
        ? '${names.length} cells'
        : names.join(' and ');
    return '$what · ${(named ?? words).name(data, row)}';
  }

  /// Puts [to] in the cells of [row]; an empty cell is null. [row] is the
  /// record as the person saw it when they started (or [seen], for the
  /// cells in it), so what someone else changed since isn't lost.
  Future<void> save(
    GridRow row,
    Map<GridField, Object?> to, {
    Map<GridField, Object?> seen = const {},
    GridDid did = GridDid.now,
  }) async {
    final data = _state.mounted ? _now : null;
    final now = data?.rowByRec[row.rec];
    // Closed, or the record has just been deleted.
    if (data == null || now == null) return;
    final changed = {
      for (final MapEntry(key: f, :value) in to.entries)
        if (!gridSameCell(now[f], value)) f: value,
    };
    if (changed.isEmpty) return;
    final label = _label(data, now, changed.keys);
    final back = GridBefore(
      row.rec,
      {for (final f in changed.keys) f.key: now[f]},
      {for (final MapEntry(key: f, :value) in changed.entries) f.key: value},
    );
    final step = GridCellsStep(label)..parts.add(back);
    final history = this.history..add(step, did);
    final tell = _speaker();
    try {
      final saved = await _data.change(
        row.rec,
        {for (final MapEntry(key: f, :value) in changed.entries) f.key: value},
        label: label,
        shown: {
          for (final f in changed.keys)
            f.key: seen.containsKey(f) ? seen[f] : row[f],
        },
      );
      back.kept(saved);
      if (!saved.waiting) _linked(changed.keys);
      if (saved.clashes.isEmpty) return;
      if (back.cells.isEmpty) history.forget(step);
      if (_state.mounted) await _clash(row, changed, saved.clashes, did);
    } catch (e) {
      history.forget(step);
      if (!_state.mounted) return tell('$label: ${describeGridError(e)}');
      _failed(e);
    }
  }

  /// Changes several records in one go. Cells someone else changed first
  /// are left as they are, and it says how many. False: too many.
  Future<bool> saveMany(
    List<(GridRow, Map<GridField, Object?>)> changes, {
    Map<String, Map<String, Object?>> seen = const {},
    GridDid did = GridDid.now,
  }) async {
    final data = _state.mounted ? _now : null;
    if (data == null) return true;
    final todo = <(GridRow, Map<GridField, Object?>)>[];
    for (final (row, to) in changes) {
      final now = data.rowByRec[row.rec];
      if (now == null) continue;
      final changed = {
        for (final MapEntry(key: f, :value) in to.entries)
          if (!gridSameCell(now[f], value)) f: value,
      };
      if (changed.isNotEmpty) todo.add((row, changed));
    }
    if (todo.isEmpty) return true;
    if (todo.length > most) {
      say('That’s ${todo.length} records. Change up to $most at a time.');
      return false;
    }
    if (todo.length == 1) {
      final (row, to) = todo.single;
      final was = seen[row.rec];
      await save(
        row,
        to,
        did: did,
        seen: {
          for (final f in to.keys)
            if (was != null && was.containsKey(f.key)) f: was[f.key],
        },
      );
      return true;
    }
    final step = GridCellsStep('${todo.length} records');
    final history = this.history
      ..add(step, did)
      ..started(step);
    // Goes on when another table is opened meanwhile.
    final table = _data, words = this.words, tell = _speaker();
    final me = table.person;
    bool stop() => history.stopping(step) || table.person != me;
    if (data.fromAirtable && todo.length > 10) {
      say('Saving ${todo.length} records in Airtable…');
    }
    var clashes = 0, done = 0, waiting = 0;
    Object? wrong;
    // A few at a time: if Airtable or the server stops answering, the rest
    // isn't tried.
    for (var i = 0; i < todo.length && wrong == null && !stop(); i += 10) {
      await Future.wait([
        for (final (row, to) in todo.skip(i).take(10))
          () async {
            final now = table.shown?.rowByRec[row.rec];
            if (now == null) return;
            final back = GridBefore(
              row.rec,
              {for (final f in to.keys) f.key: now[f]},
              {for (final e in to.entries) e.key.key: e.value},
            );
            try {
              final saved = await table.change(
                row.rec,
                {for (final e in to.entries) e.key.key: e.value},
                label: _label(data, now, to.keys, words),
                shown: {
                  for (final f in to.keys) f.key: row[f],
                  ...?seen[row.rec],
                },
              );
              back.kept(saved);
              if (back.cells.isNotEmpty) step.parts.add(back);
              if (saved.clashes.isNotEmpty) clashes++;
              if (saved.waiting) waiting++;
              done++;
            } catch (e) {
              wrong ??= e;
            }
          }(),
      ]);
    }
    if (step.parts.isEmpty) history.forget(step);
    final stopped = history.ended(step);
    _linked({for (final (_, to) in todo) ...to.keys});
    // Being put back, or someone else is signed in now.
    if (stopped || table.person != me) return true;
    if (wrong case final e?) {
      table.refresh().ignore();
      tell(
        '$done of ${todo.length} records were saved. ${describeGridError(e)}',
      );
    } else if (clashes > 0) {
      tell(
        '$clashes ${clashes == 1 ? 'record was' : 'records were'} left as '
        'someone else had just changed ${clashes == 1 ? 'it' : 'them'}.',
      );
    } else if (waiting > 0 && data.fromAirtable && todo.length > 10) {
      tell(
        '$waiting of ${todo.length} records are kept on this device and '
        'sent when Airtable can be reached.',
      );
    } else if (data.fromAirtable && todo.length > 10) {
      tell('Saved ${todo.length} records');
    }
    return true;
  }

  /// Links were changed: the records at their other end were too.
  void _linked(Iterable<GridField> fields) {
    if (!_state.mounted) return;
    for (final to in {for (final f in fields) ?f.linkTable}) {
      final other = gridDataProvider(to);
      if (_ref.exists(other)) {
        _ref.read(other.notifier).refreshAfter().ignore();
      }
    }
  }

  /// Someone else changed the same cells first: which to keep.
  Future<void> _clash(
    GridRow row,
    Map<GridField, Object?> mine,
    Map<String, Object?> theirs,
    GridDid did,
  ) async {
    final fields = [
      for (final f in mine.keys)
        if (theirs.containsKey(f.key)) f,
    ];
    if (fields.isEmpty) return;
    final use = await askGridClash(_state.context, words, fields, mine, theirs);
    if (use != true) return;
    await save(
      row,
      {for (final f in fields) f: mine[f]},
      seen: {for (final f in fields) f: theirs[f.key]},
      did: did,
    );
  }

  /// Takes the last change back. What it was, or null.
  Future<String?> undo() => _back(again: false);

  /// Does what was last taken back again. What it was, or null.
  Future<String?> redo() => _back(again: true);

  Future<String?> _back({required bool again}) async {
    final history = this.history;
    final last = again ? history.next : history.last;
    if (last == null) {
      say(again ? 'Nothing to redo' : 'Nothing to undo');
      return null;
    }
    if (history.going(last) case final going?) {
      // Still being sent: no more of it, then what was.
      history.stop(last);
      say('Stopping, and putting back what was changed…');
      await going;
      if (!_state.mounted) return null;
      if (last is GridCellsStep && last.parts.isEmpty) {
        // None of it had been saved.
        ScaffoldMessenger.of(_state.context).clearSnackBars();
        return null;
      }
      // Pressed twice: put back once.
      if (!history.has(last)) return null;
    }
    history.forget(last);
    final did = again ? GridDid.redone : GridDid.undone;
    switch (last) {
      case GridAddedStep(inAirtable: true):
        say(
          'A new record can’t be taken back here. Delete it in Airtable, and '
          'it goes from here too.',
        );
        return null;
      case GridAddedStep(:final rec):
        await _deleted(last, {rec: 'New record'}, on: !again, did: did);
      case GridDeletedStep(:final names):
        await _deleted(last, names, on: again, did: did);
      case GridCellsStep(:final parts):
        final data = _now;
        if (data == null) return null;
        final byKey = {for (final f in data.fields) f.key: f};
        final back = [
          for (final b in parts)
            if (data.rowByRec[b.rec] case final row?)
              (
                row,
                {
                  for (final MapEntry(:key, :value) in b.cells.entries)
                    ?byKey[key]: value,
                },
              ),
        ];
        if (back.isEmpty) {
          say('That record is gone');
          return null;
        }
        // Against what the change left there: what someone else did since
        // isn't written over.
        await saveMany(
          back,
          seen: {for (final b in parts) b.rec: b.after},
          did: did,
        );
    }
    return last.label;
  }

  /// Deletes the records of [names] ([on]) or puts them back, as [step]
  /// taken back or done again.
  Future<void> _deleted(
    GridStep step,
    Map<String, String> names, {
    required bool on,
    required GridDid did,
  }) async {
    final data = _now;
    if (data == null) return;
    // What the message about deleting them offers was just done.
    ScaffoldMessenger.of(_state.context).clearSnackBars();
    final history = this.history, table = _data;
    final todo = [
      for (final rec in names.keys)
        if (data.rowByRec.containsKey(rec) == on) rec,
    ];
    if (todo.isEmpty) {
      return say(on ? 'That record is gone' : 'That record is back already');
    }
    history.add(step, did);
    Object? wrong;
    await Future.wait([
      for (final rec in todo)
        table
            .delete(
              rec,
              label: '${on ? 'Delete' : 'Put back'} · ${names[rec]}',
              on: on,
            )
            .then<void>((_) {}, onError: (Object e) => wrong ??= e),
    ]);
    if (wrong case final e?) {
      history.forget(step);
      _failed(e);
    }
  }

  // ---- Copying and pasting -----------------------------------------------------

  /// Copies the cells of [fields] in [rows].
  void copy(List<GridRow> rows, List<GridField> fields) {
    final words = this.words;
    String cell(GridField f, Object? v) => words.text(f, v);
    final text = rows.length == 1 && fields.length == 1
        ? cell(fields.single, rows.single[fields.single])
        : gridTsv([
            for (final r in rows) [for (final f in fields) cell(f, r[f])],
          ]);
    _copied = (
      text: text,
      cells: [
        for (final r in rows) [for (final f in fields) (f, r[f])],
      ],
    );
    Clipboard.setData(ClipboardData(text: text));
  }

  /// [row] as text, a line for each field that isn't empty.
  String recordText(GridRow row) {
    final words = this.words;
    return [
      for (final f in _now?.fields ?? const <GridField>[])
        if (words.text(f, row[f]).trim() case final t when t.isNotEmpty)
          '${f.name}: $t',
    ].join('\n');
  }

  /// Pastes into the cells from the first of [rows] and [fields] on. The
  /// first [high] rows and [wide] columns of them are the ones picked: what
  /// was copied is repeated to fill them.
  Future<void> paste(
    List<GridRow> rows,
    List<GridField> fields, {
    int high = 1,
    int wide = 1,
  }) async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !_state.mounted || rows.isEmpty || fields.isEmpty) {
      return;
    }
    final last = _copied;
    // Windows may hand the same text back with other line ends.
    String plain(String t) => t.replaceAll('\r\n', '\n');
    final own = last != null && plain(last.text) == plain(text)
        ? last.cells
        : null;
    final List<List<(GridField?, Object?)>> from;
    if (own != null) {
      from = own;
    } else if (high == 1 &&
        wide == 1 &&
        fields.first.type == GridType.longText &&
        !text.contains('\t')) {
      // Several lines, into a cell made for them.
      final List<List<(GridField?, Object?)>> whole = [
        [
          (
            null,
            text.replaceAll('\r\n', '\n').replaceFirst(RegExp(r'\n$'), ''),
          ),
        ],
      ];
      final cells = gridFromTsv(text);
      if (cells.length == 1) {
        // One cell of a spreadsheet, in quotes for the lines in it.
        final one = cells.single.single;
        from = one.contains(RegExp('[\n"]'))
            ? [
                [(null, one)],
              ]
            : whole;
      } else if (rows.length > 1 && RegExp(r'\n$').hasMatch(text)) {
        // Cells down a spreadsheet end like this, and so may a letter.
        final apart = await _pasteApart(cells.length);
        if (apart == null || !_state.mounted) return;
        from = apart
            ? [
                for (final r in cells) [for (final c in r) (null, c)],
              ]
            : whole;
      } else {
        from = whole;
      }
    } else {
      from = [
        for (final r in gridFromTsv(text)) [for (final c in r) (null, c)],
      ];
    }
    final fromWide = from.fold(0, (n, r) => math.max(n, r.length));
    if (fromWide == 0) return;
    // A whole number of times: filled with it.
    final down = high % from.length == 0 ? high : from.length;
    final across = wide % fromWide == 0 ? wide : fromWide;
    final single = down == 1 && across == 1;
    var refused = 0;
    String? why;
    final changes = <(GridRow, Map<GridField, Object?>)>[];
    for (var y = 0; y < math.min(down, rows.length); y++) {
      final to = <GridField, Object?>{};
      final line = from[y % from.length];
      for (var x = 0; x < math.min(across, fields.length); x++) {
        if (x % fromWide >= line.length) continue;
        final f = fields[x];
        final (of, v) = line[x % fromWide];
        try {
          to[f] = _pasted(f, of, v);
        } on FormatException catch (e) {
          refused++;
          why ??= e.message;
        }
      }
      if (to.isNotEmpty) changes.add((rows[y], to));
    }
    if (single && refused > 0) return say(why!);
    if (!await saveMany(changes) || !_state.mounted) return;
    final over = down - rows.length;
    if (refused > 0 || over > 0) {
      say(
        [
          if (refused > 0)
            '$refused ${refused == 1 ? 'cell was' : 'cells were'} left as '
                '${refused == 1 ? 'it was' : 'they were'}: $why',
          if (over > 0)
            'There weren’t enough records for the last $over '
                '${over == 1 ? 'row' : 'rows'}.',
        ].join(' '),
      );
    }
  }

  /// Whether [lines] pasted lines go to a record each. Null: don't paste.
  Future<bool?> _pasteApart(int lines) => showAppDialog<bool>(
    context: _state.context,
    builder: (context) => AlertDialog(
      key: const ValueKey('grid-paste-apart'),
      title: Text('Paste $lines lines'),
      content: const Text(
        'Cells copied down a spreadsheet go in a record each. The lines of a '
        'note belong together in this one.',
      ),
      actions: [
        TextButton(
          key: const ValueKey('grid-paste-together'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('All in this cell'),
        ),
        FilledButton(
          key: const ValueKey('grid-paste-each'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('One per record'),
        ),
      ],
    ),
  );

  /// [v], copied from a cell of [of] (none: text from elsewhere), for [f].
  Object? _pasted(GridField f, GridField? of, Object? v) {
    if (!gridCanEdit(f) || f.type == GridType.files) {
      throw const FormatException('This can’t be pasted into.');
    }
    if (of == null) return gridParse(f, '${v ?? ''}');
    if (v == null) return null;
    if (of.id == f.id ||
        of.type == f.type &&
            (f.type == GridType.links
                ? of.linkTable == f.linkTable
                : !f.type.isChoice)) {
      // One link where only one goes.
      return f.type == GridType.links && f.single && v is List && v.length > 1
          ? [v.first]
          : v;
    }
    return gridParse(
      f,
      // Days and numbers as they're kept; anything else as it reads (a
      // choice is kept by its id).
      (f.type.isNumber || f.type.isDate) && (of.type.isNumber || of.type.isDate)
          ? '$v'
          : words.text(of, v),
    );
  }

  bool _adding = false;

  /// Adds a record holding [cells] and returns its id: it shows at once.
  /// One that goes to Airtable is made there first; null: it couldn't be.
  Future<String?> add([Map<GridField, Object?> cells = const {}]) async {
    final values = {
      for (final MapEntry(key: f, :value) in cells.entries) f.key: ?value,
    };
    if (_now?.fromAirtable ?? false) return _addInAirtable(values);
    final rec = gridNewRecord();
    final step = GridAddedStep(rec);
    final history = this.history..add(step, GridDid.now);
    final tell = _speaker();
    unawaited(
      _data
          .add(rec, values, label: 'New record')
          .then<void>(
            (_) {},
            onError: (Object e) {
              history.forget(step);
              if (!_state.mounted) {
                return tell('New record: ${describeGridError(e)}');
              }
              _failed(e);
            },
          ),
    );
    return rec;
  }

  /// Whether a record can be added from its name alone.
  bool get mayAddNamed => switch (_now) {
    GridData(mayEdit: true, nameField: final f?) =>
      gridTyped(f) && gridCanEdit(f),
    _ => false,
  };

  /// Adds a record called [name] and returns its id once it can be linked
  /// to. Throws when it can't.
  Future<String> addNamed(String name) async {
    final data = _now!, history = this.history, table = _data;
    final f = data.nameField!;
    final cells = {f.key: gridParse(f, name)};
    if (data.fromAirtable) {
      final rec = await table.addOnline(cells);
      history.add(GridAddedStep(rec, inAirtable: true), GridDid.now);
      return rec;
    }
    final rec = gridNewRecord();
    await table.add(rec, cells, label: 'New record');
    history.add(GridAddedStep(rec), GridDid.now);
    return rec;
  }

  Future<String?> _addInAirtable(Map<String, Object?> values) async {
    // Pressed twice: one record.
    if (_adding) return null;
    _adding = true;
    say('Adding a record in Airtable…');
    try {
      final history = this.history;
      final rec = await _data.addOnline(values);
      history.add(GridAddedStep(rec, inAirtable: true), GridDid.now);
      if (!_state.mounted) return null;
      ScaffoldMessenger.of(_state.context).clearSnackBars();
      return rec;
    } catch (e) {
      if (isConnectionError(e)) {
        say(
          'No answer. A record is added in Airtable too, so that needs the '
          'internet. Refresh before you try again.',
        );
      } else {
        _failed(e);
      }
      return null;
    } finally {
      _adding = false;
    }
  }

  /// Adds a record with what [row] holds. Its id, or null.
  Future<String?> duplicate(GridRow row) {
    final open = _ref.read(gridTablesProvider).value ?? const [];
    return add({
      for (final f in _now?.fields ?? const <GridField>[])
        if (gridCanEdit(f) &&
            f.type != GridType.files &&
            (f.type != GridType.links || open.any((t) => t.id == f.linkTable)))
          f: row[f],
    });
  }

  /// Deletes several records, after asking. False: not.
  Future<bool> deleteMany(List<GridRow> rows) async {
    if (rows.length == 1) {
      unawaited(delete(rows.single));
      return true;
    }
    if (rows.length > most) {
      say('That’s ${rows.length} records. Delete up to $most at a time.');
      return false;
    }
    final yes = await showAppDialog<bool>(
      context: _state.context,
      builder: (context) => AlertDialog(
        key: const ValueKey('grid-delete-many'),
        title: Text('Delete ${rows.length} records?'),
        content: const Text(
          'They can be put back from ··· › Recently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('grid-delete-many-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    final data = _state.mounted ? _now : null;
    if (yes != true || data == null) return false;
    Object? wrong;
    final tell = _speaker();
    final history = this.history;
    final names = {for (final r in rows) r.rec: words.name(data, r)};
    final gone = <String, String>{};
    await Future.wait([
      for (final MapEntry(key: rec, value: name) in names.entries)
        _data
            .delete(rec, label: 'Delete · $name')
            .then<void>(
              (_) => gone[rec] = name,
              onError: (Object e) => wrong ??= e,
            ),
    ]);
    if (gone.isNotEmpty) history.add(GridDeletedStep(gone), GridDid.now);
    if (!_state.mounted) {
      if (wrong case final e?) tell('Not deleted: ${describeGridError(e)}');
      return true;
    }
    if (wrong case final e?) {
      _failed(e);
    } else {
      say('Deleted ${rows.length} records');
    }
    return true;
  }

  Future<void> delete(GridRow row) async {
    final data = _now;
    if (data == null) return;
    final name = words.name(data, row);
    final step = GridDeletedStep({row.rec: name});
    final history = this.history..add(step, GridDid.now);
    // Shown first: it goes from the table at once too.
    showUndoSnack(_state.context, 'Deleted “$name”', () {
      // Put back another way already: once is enough.
      if (!_state.mounted || !history.forget(step)) return;
      unawaited(_deleted(step, step.names, on: false, did: GridDid.undone));
    }, margin: _aboveFooter(_state.context));
    final tell = _speaker();
    try {
      await _data.delete(row.rec, label: 'Delete · $name');
    } catch (e) {
      history.forget(step);
      if (!_state.mounted) {
        return tell('“$name” wasn’t deleted: ${describeGridError(e)}');
      }
      _failed(e);
    }
  }

  /// Why a record of a table that's in Airtable too isn't deleted here.
  void tellDelete(BuildContext context) => unawaited(
    showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('grid-delete-there'),
        title: const Text('Delete it in Airtable'),
        content: const SizedBox(
          width: 380,
          child: Text(
            'The records of this table are deleted in Airtable, so none is '
            'lost by mistake while both are in use. Deleted there, it goes '
            'from here within minutes.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );

  /// Puts a deleted record back. False: it couldn't be.
  Future<bool> restore(String rec, String name) async {
    if (!_state.mounted) return false;
    try {
      await _data.delete(rec, label: 'Put back · $name', on: false);
      return true;
    } catch (e) {
      _failed(e);
      return false;
    }
  }

  /// Adds [name] to what [f] can be, or brings back the one called that.
  /// Throws when it can't.
  Future<GridChoice> addChoice(GridField f, String name) async {
    GridChoice? named(GridField? f) => f?.choices.values
        .where(
          (o) => !o.gone && o.name.trim().toLowerCase() == name.toLowerCase(),
        )
        .firstOrNull;
    final now = _now?.fieldById[f.id] ?? f;
    await _ref.read(gridServiceProvider).saveField(table, {
      'id': f.id,
      ...gridChoicesJson(now, [
        for (final o in now.choices.values)
          if (!o.gone) (id: o.id, name: o.name, color: o.color),
        (id: null, name: name, color: gridNextColour(now.choices.length)),
      ]),
    });
    await _data.refreshAfter();
    final added = named(_now?.fieldById[f.id]);
    if (added == null) throw CloudException('unknown_choice');
    return added;
  }

  /// Changes a cell that isn't typed in place: ticks a box, or asks (by
  /// the cell at [near], on a computer). [typed]: the letter it began with.
  Future<void> ask(
    BuildContext context,
    GridRow row,
    GridField f, {
    Rect? near,
    String? typed,
  }) async {
    final v = row[f];
    if (f.locked && f.type != GridType.files) {
      say(describeGridError(CloudException('airtable_only')));
      return;
    }
    switch (f.type) {
      case GridType.files:
        await showGridFiles(context, field: f, rec: row.rec, editing: this);
      case GridType.links:
        if (!opens(f.linkTable)) {
          say(describeGridError(CloudException('link_not_allowed')));
          return;
        }
        final picked = await showGridLinks(
          context,
          f,
          v,
          editing: this,
          find: typed,
        );
        if (picked != null) await save(row, {f: picked.value});
      case GridType.people:
        say('This can’t be changed here yet.');
      default:
        final to = await askGridValue(
          context,
          f,
          v,
          near: near,
          typed: typed,
          onAdd: _now?.mayManage ?? false ? (name) => addChoice(f, name) : null,
        );
        if (to != null) await save(row, {f: to.value});
    }
  }
}

/// Someone else changed [fields] first: [theirs], or [mine]? True: mine.
Future<bool?> askGridClash(
  BuildContext context,
  GridWords words,
  List<GridField> fields,
  Map<GridField, Object?> mine,
  Map<String, Object?> theirs,
) => showAppDialog<bool>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    String say(GridField f, Object? v) {
      final t = f.type == GridType.checkbox
          ? (v == true ? 'Ticked' : 'Not ticked')
          : words.text(f, v).trim();
      return t.isEmpty ? 'Empty' : t;
    }

    return AlertDialog(
      key: const ValueKey('grid-clash'),
      title: const Text('Someone else changed this'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'It was changed while you were working on it, so yours '
                'hasn’t been saved yet.',
                style: TextStyle(color: c.textSecondary),
              ),
              for (final f in fields) ...[
                const SizedBox(height: 14),
                Text(f.name, style: theme.textTheme.titleSmall),
                for (final (who, v) in [
                  ('Theirs', theirs[f.key]),
                  ('Yours', mine[f]),
                ])
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text.rich(
                      TextSpan(
                        text: '$who  ',
                        style: TextStyle(color: c.textMuted),
                        children: [
                          TextSpan(
                            text: say(f, v),
                            style: TextStyle(color: c.text),
                          ),
                        ],
                      ),
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('grid-clash-theirs'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep theirs'),
        ),
        FilledButton(
          key: const ValueKey('grid-clash-mine'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Use mine'),
        ),
      ],
    );
  },
);

/// Asks what a cell of [f] that holds [v] should be (a tick box just turns
/// over): by the cell at [near], or in a dialog of its own. Null: closed
/// without an answer. [typed]: the letter it began with; [onAdd] adds an
/// option that isn't there yet. Not for files, links and people.
Future<({Object? value})?> askGridValue(
  BuildContext context,
  GridField f,
  Object? v, {
  Rect? near,
  String? typed,
  Future<GridChoice> Function(String name)? onAdd,
}) async {
  switch (f.type) {
    case GridType.checkbox:
      return (value: v == true ? null : true);
    case GridType.choice || GridType.choices:
      return showGridPick(context, f, v, near: near, find: typed, onAdd: onAdd);
    case GridType.date || GridType.datetime:
      final old = DateTime.tryParse('${v ?? ''}')?.toLocal();
      final picked = await showGridDay(context, f, old, near: near);
      if (picked == null) return null;
      final day = picked.day;
      if (day == null) return (value: null);
      if (f.type == GridType.date) return (value: gridDayCell(day));
      if (picked.now) return (value: gridTimeCell(day));
      if (!context.mounted) return null;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(old ?? DateTime(2000, 1, 1, 9)),
        helpText: f.name,
      );
      if (time == null) return null;
      return (
        value: gridTimeCell(
          DateTime(day.year, day.month, day.day, time.hour, time.minute),
        ),
      );
    default:
      return showAppDialog<_Picked>(
        context: context,
        // A slip outside it doesn't lose what was written.
        barrierDismissible: false,
        builder: (_) => _TextDialog(field: f, value: v, typed: typed),
      );
  }
}

/// An answer, which may be "empty".
typedef _Picked = ({Object? value});

/// The options of [f], to pick from: by the cell at [near], or a dialog of
/// its own. Null when closed without picking. [onAdd] adds an option that
/// isn't there yet (managers). [find]: typed already, to look for.
Future<({Object? value})?> showGridPick(
  BuildContext context,
  GridField f,
  Object? value, {
  Rect? near,
  String? find,
  Future<GridChoice> Function(String name)? onAdd,
}) {
  if (near == null) {
    return showAppDialog<_Picked>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(f.name),
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        content: SizedBox(
          width: 380,
          child: _PickList(field: f, value: value, find: find, onAdd: onAdd),
        ),
      ),
    );
  }
  return showGridNear<_Picked>(
    context,
    near: near,
    builder: (_) => Padding(
      padding: const EdgeInsets.all(8),
      child: _PickList(field: f, value: value, find: find, onAdd: onAdd),
    ),
  );
}

/// [builder]'s contents just under [near] (a cell, a button), over the
/// page: a click beside it closes it.
Future<T?> showGridNear<T>(
  BuildContext context, {
  required Rect near,
  required WidgetBuilder builder,
  double width = 280,
  double height = 380,
}) {
  // The dialog is laid out inside the status bar and such.
  final inset = MediaQueryData.fromView(View.of(context)).padding;
  final cell = near.shift(-Offset(inset.left, inset.top));
  return showAppDialog<T>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (context) {
      final c = context.clarity;
      final theme = Theme.of(context);
      return CustomSingleChildLayout(
        delegate: _Near(
          cell,
          MediaQuery.viewInsetsOf(context).bottom,
          Size(width, height),
        ),
        child: Material(
          color: c.surfaceRaised,
          elevation: theme.popupMenuTheme.elevation ?? 8,
          shadowColor: theme.popupMenuTheme.shadowColor,
          surfaceTintColor: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rMd),
            side: BorderSide(color: c.border),
          ),
          child: builder(context),
        ),
      );
    },
  );
}

/// Just under [cell], or over it when there's more room there.
class _Near extends SingleChildLayoutDelegate {
  const _Near(this.cell, this.keyboard, this.size);
  final Rect cell;
  final double keyboard;

  /// How wide (at least) and high (at most) it is.
  final Size size;

  static const _edge = 8.0;

  bool _under(Size size) {
    final below = size.height - keyboard - cell.bottom;
    return below >= 280 || below >= cell.top;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final all = constraints.biggest;
    final room = _under(all) ? all.height - keyboard - cell.bottom : cell.top;
    return BoxConstraints.loose(
      Size(
        math.min(math.max(cell.width, size.width), all.width - _edge * 2),
        math.min(size.height, math.max(120, room - _edge)),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    cell.left.clamp(_edge, math.max(_edge, size.width - child.width - _edge)),
    (_under(size) ? cell.bottom + 2 : cell.top - child.height - 2).clamp(
      0.0,
      math.max(0.0, size.height - child.height),
    ),
  );

  @override
  bool shouldRelayout(_Near old) =>
      old.cell != cell || old.keyboard != keyboard || old.size != size;
}

class _PickList extends StatefulWidget {
  const _PickList({
    required this.field,
    required this.value,
    this.find,
    this.onAdd,
  });
  final GridField field;
  final Object? value;
  final String? find;
  final Future<GridChoice> Function(String name)? onAdd;

  @override
  State<_PickList> createState() => _PickListState();
}

class _PickListState extends State<_PickList> {
  late final _find = TextEditingController(text: widget.find)
    ..selection = TextSelection.collapsed(offset: widget.find?.length ?? 0);
  late final bool _many = widget.field.type == GridType.choices;

  /// In the order they were picked, as Airtable keeps them.
  late final List<String> _chosen = [
    for (final v in switch (widget.value) {
      null => const [],
      final List l => l,
      final v => [v],
    })
      '$v',
  ];

  /// Added from here.
  final _added = <GridChoice>[];
  bool _adding = false;
  String? _error;

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _add(String name) async {
    if (_adding) return;
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final o = await widget.onAdd!(name);
      if (!mounted) return;
      setState(() => _added.add(o));
      _find.clear();
      _pick(o);
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _close(Object? value) => Navigator.pop<_Picked>(context, (value: value));

  void _done() => _close(_chosen.isEmpty ? null : [..._chosen]);

  void _pick(GridChoice o) {
    if (!_many) return _close(o.id);
    setState(
      () => _chosen.contains(o.id) ? _chosen.remove(o.id) : _chosen.add(o.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final find = _find.text.trim().toLowerCase();
    final all = [
      for (final o in widget.field.choices.values)
        if ((!o.gone || _chosen.contains(o.id)) &&
            !_added.any((a) => a.id == o.id))
          o,
      ..._added,
    ];
    final typed = _find.text.trim();
    final mayAdd =
        widget.onAdd != null &&
        typed.isNotEmpty &&
        typed.length <= 200 &&
        !all.any((o) => o.name.trim().toLowerCase() == find);
    final shown = [
      for (final o in all)
        if (o.name.toLowerCase().contains(find)) o,
    ];
    final list = Column(
      key: const ValueKey('grid-pick'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A short list on a phone needs no keyboard over it.
        if (all.length > 8 || !gridTouch || widget.onAdd != null) ...[
          TextField(
            key: const ValueKey('grid-pick-find'),
            controller: _find,
            autofocus: all.length > 8 || !gridTouch,
            // Enter picks, and the next one can be typed.
            onEditingComplete: () {},
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) {
              // Enter takes the first one found.
              if (find.isNotEmpty && shown.isNotEmpty) {
                _pick(shown.first);
                _find.clear();
              } else if (mayAdd) {
                _add(typed);
              } else if (_many) {
                _done();
              }
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: widget.onAdd == null
                  ? 'Find an option'
                  : 'Find or add an option',
              prefixIcon: const Icon(Icons.search, size: 18),
            ),
          ),
          const SizedBox(height: 6),
        ],
        Flexible(
          child: shown.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    all.isEmpty ? 'No options yet' : 'No option like that',
                    style: TextStyle(color: c.textMuted),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final o = shown[i];
                    final on = _chosen.contains(o.id);
                    return InkWell(
                      key: ValueKey('grid-pick-${o.id}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => _pick(o),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: Dt.menuRow,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: GridTag(o),
                                ),
                              ),
                              if (on)
                                Icon(Icons.check, size: 16, color: c.accent),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (mayAdd)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('grid-pick-add'),
              onPressed: _adding ? null : () => _add(typed),
              icon: const Icon(Icons.add, size: 16),
              label: Text(
                'Add “$typed”',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: c.negativeFg),
            ),
          ),
        if (_many || widget.value != null) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            children: [
              if (_chosen.isNotEmpty)
                TextButton(
                  key: const ValueKey('grid-pick-clear'),
                  onPressed: () =>
                      _many ? setState(_chosen.clear) : _close(null),
                  child: const Text('Clear'),
                ),
              if (_many)
                FilledButton(
                  key: const ValueKey('grid-pick-done'),
                  onPressed: _done,
                  child: const Text('Done'),
                ),
            ],
          ),
        ],
      ],
    );
    return _many ? GridKeepPicks(onKeep: _done, child: list) : list;
  }
}

/// A list several are picked from: a click beside it (or going back) keeps
/// what was picked, and Escape doesn't.
class GridKeepPicks extends StatelessWidget {
  const GridKeepPicks({super.key, required this.onKeep, required this.child});

  /// Closes it with what was picked.
  final VoidCallback onKeep;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (gone, _) {
      if (!gone) onKeep();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: child,
    ),
  );
}

/// Typing a cell in a window of its own: long text, and any text on a
/// touch screen, where the keyboard would cover the sheet.
class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.field, required this.value, this.typed});
  final GridField field;
  final Object? value;

  /// In place of what it holds.
  final String? typed;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(
    text: widget.typed ?? gridEditText(widget.field, widget.value),
  );
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    try {
      final v = gridParse(widget.field, _text.text);
      Navigator.pop<_Picked>(context, (value: v));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final long = widget.field.type == GridType.longText;
    return AlertDialog(
      key: const ValueKey('grid-text-dialog'),
      title: Text(widget.field.name),
      content: SizedBox(
        width: long ? 520 : 380,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _save,
          },
          child: TextField(
            key: const ValueKey('grid-text'),
            controller: _text,
            autofocus: true,
            // The letters typed after the first go on from it.
            selectAllOnFocus: false,
            minLines: long ? 6 : 1,
            maxLines: long ? 14 : 1,
            keyboardType: gridKeyboard(widget.field),
            onSubmitted: long ? null : (_) => _save(),
            decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('grid-text-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Fingers, not a pointer and a keyboard.
bool get gridTouch =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// On a computer, in another window: what's half typed here waits.
bool get gridAway =>
    !gridTouch &&
    switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => false,
      _ => true,
    };

/// The keyboard a phone shows for [f].
TextInputType gridKeyboard(GridField f) => switch (f.type) {
  GridType.longText => TextInputType.multiline,
  GridType.number || GridType.money => const TextInputType.numberWithOptions(
    signed: true,
    decimal: true,
  ),
  GridType.email => TextInputType.emailAddress,
  GridType.phone => TextInputType.phone,
  _ => TextInputType.text,
};

/// A cell typed in place on a record: saved when it's left, by Enter, or
/// with the record closing.
class GridTextBox extends StatefulWidget {
  const GridTextBox({
    super.key,
    required this.field,
    required this.value,
    required this.onSave,
    required this.say,
  });

  final GridField field;
  final Object? value;

  /// The new value, and what the cell held when it was started on.
  final void Function(Object? value, Object? from) onSave;

  /// Says that what was typed doesn't fit.
  final ValueChanged<String> say;

  @override
  State<GridTextBox> createState() => _GridTextBoxState();
}

class _GridTextBoxState extends State<GridTextBox> {
  /// What the box started with, to know whether it was changed.
  late String _was = gridEditText(widget.field, widget.value);
  late Object? _from = widget.value;
  late final _text = TextEditingController(text: _was);
  final _focus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && !gridAway) _save();
    });
  }

  @override
  void didUpdateWidget(GridTextBox old) {
    super.didUpdateWidget(old);
    final now = gridEditText(widget.field, widget.value);
    // Changed elsewhere: shown, unless this is being typed in.
    if (now != _was && (_text.text == _was || !_focus.hasFocus)) {
      _was = now;
      _from = widget.value;
      _text.text = now;
      _error = null;
    }
  }

  void _save() {
    if (_text.text == _was) return;
    try {
      final v = gridParse(widget.field, _text.text);
      widget.onSave(v, _from);
      _was = _text.text;
      _from = v;
      if (mounted) setState(() => _error = null);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    final typed = _text.text, field = widget.field, from = _from;
    final save = widget.onSave, say = widget.say;
    if (typed != _was) {
      // Closed while typing: saved all the same, once it's closed.
      scheduleMicrotask(() {
        try {
          save(gridParse(field, typed), from);
        } on FormatException catch (e) {
          say('${field.name} wasn’t saved: ${e.message}');
        }
      });
    }
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final long = widget.field.type == GridType.longText;
    return TextField(
      controller: _text,
      focusNode: _focus,
      minLines: long ? 2 : 1,
      maxLines: long ? 12 : 1,
      keyboardType: gridKeyboard(widget.field),
      onSubmitted: long ? null : (_) => _save(),
      decoration: InputDecoration(
        isDense: true,
        errorText: _error,
        errorMaxLines: 3,
      ),
    );
  }
}

/// Records deleted from a table, to put back.
Future<void> showGridDeleted(
  BuildContext context,
  GridData data,
  GridEditing editing,
) => showAppDialog<void>(
  context: context,
  builder: (_) => _DeletedDialog(data: data, editing: editing),
);

class _DeletedDialog extends ConsumerStatefulWidget {
  const _DeletedDialog({required this.data, required this.editing});
  final GridData data;
  final GridEditing editing;

  @override
  ConsumerState<_DeletedDialog> createState() => _DeletedDialogState();
}

class _DeletedDialogState extends ConsumerState<_DeletedDialog> {
  List<(GridRow, DateTime)>? _rows;
  Object? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final rows = await ref
          .read(gridServiceProvider)
          .deleted(widget.editing.table);
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _back(GridRow r) async {
    setState(() => _busy.add(r.rec));
    final done = await widget.editing.restore(
      r.rec,
      widget.editing.words.name(widget.data, r),
    );
    if (!mounted) return;
    setState(() {
      _busy.remove(r.rec);
      if (done) _rows?.removeWhere((x) => x.$1.rec == r.rec);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final rows = _rows;
    return AlertDialog(
      key: const ValueKey('grid-deleted-dialog'),
      title: const Text('Recently deleted'),
      content: SizedBox(
        width: 440,
        child: _error != null
            ? PanelEmpty(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn’t read the deleted records',
                message: describeGridError(_error!),
                actions: [('Try again', _load)],
              )
            : rows == null
            ? const Skeleton(lines: 4)
            : rows.isEmpty
            ? const PanelEmpty(
                icon: Icons.delete_outline,
                title: 'Nothing deleted',
                message: 'Records deleted from this table show here.',
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final (r, at) = rows[i];
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      border: i == 0
                          ? null
                          : Border(top: BorderSide(color: c.borderSubtle)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.editing.words.name(widget.data, r),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium,
                              ),
                              Text(
                                gridWhen(at),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          key: ValueKey('grid-restore-${r.rec}'),
                          onPressed: _busy.contains(r.rec)
                              ? null
                              : () => _back(r),
                          child: const Text('Put back'),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
