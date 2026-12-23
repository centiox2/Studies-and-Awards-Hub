import 'dart:convert';
import 'dart:math';

import 'package:intl/intl.dart';

import '../design/airtable_tags.dart';
import 'edit_queue.dart' show QueuedEdit, EditArea;
import 'grid_tables.dart';

/// Changing records (docs/tables.md, T4): what may be changed, reading what
/// was typed, and laying changes not yet online over the table.

/// Whether cells of [f] can be changed in the app. Files and links come
/// with their own step; people with columns made in the app.
bool gridCanEdit(GridField f) => switch (f.type) {
  GridType.files || GridType.links || GridType.people => false,
  _ => true,
};

/// Whether [f] is changed by typing.
bool gridTyped(GridField f) => switch (f.type) {
  GridType.text ||
  GridType.longText ||
  GridType.number ||
  GridType.money ||
  GridType.email ||
  GridType.phone => true,
  _ => false,
};

/// [v] as it's typed: a number without its currency or commas.
String gridEditText(GridField f, Object? v) => switch (v) {
  null => '',
  final double n when n == n.roundToDouble() && n.abs() < 1e15 =>
    '${n.toInt()}',
  _ => '$v',
};

/// An id for a new record, of Airtable's shape. Chosen here, so one sent
/// twice (a lost connection) is added once.
String gridNewRecord([Random? random]) {
  const letters =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final r = random ?? Random.secure();
  return 'rec${[for (var i = 0; i < 14; i++) letters[r.nextInt(62)]].join()}';
}

/// A day as a cell keeps it.
String gridDayCell(DateTime d) =>
    '${'${d.year}'.padLeft(4, '0')}-${'${d.month}'.padLeft(2, '0')}-'
    '${'${d.day}'.padLeft(2, '0')}';

/// A moment as a cell keeps it.
String gridTimeCell(DateTime d) =>
    '${d.toUtc().toIso8601String().split('.').first}Z';

/// What was typed or pasted into a cell of [f], as the cell keeps it (null:
/// empty). Throws a [FormatException], in words, for what doesn't fit.
Object? gridParse(GridField f, String typed) {
  final t = typed.trim();
  if (t.isEmpty) return null;
  switch (f.type) {
    case GridType.number || GridType.money:
      var s = t.replaceAll('−', '-');
      if (f.currency.isNotEmpty) {
        s = s.replaceFirst(
          RegExp(RegExp.escape(f.currency), caseSensitive: false),
          '',
        );
      }
      final n = num.tryParse(s.replaceAll(RegExp(r'[,\s]'), ''));
      if (n == null || !n.isFinite) {
        throw FormatException('“$t” isn’t a number.');
      }
      return n;
    case GridType.checkbox:
      return switch (t.toLowerCase()) {
        'yes' || 'true' || 'ticked' || '1' || 'x' || '✓' => true,
        'no' || 'false' || '0' => null,
        _ => throw FormatException('“$t” isn’t yes or no.'),
      };
    case GridType.date:
      final d = _day(t);
      if (d == null) throw FormatException('“$t” isn’t a date.');
      return gridDayCell(d);
    case GridType.datetime:
      DateTime? d = RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(t)
          ? DateTime.tryParse(t)
          : null;
      try {
        d ??= DateFormat('MMMM d, y h:mm a').parseLoose(t);
      } on FormatException {
        d = _day(t);
      }
      if (d == null) throw FormatException('“$t” isn’t a date and time.');
      return gridTimeCell(d);
    case GridType.choice:
      return _option(f, t) ??
          (throw FormatException('“$t” isn’t one of ${f.name}’s choices.'));
    case GridType.choices:
      if (_option(f, t) case final id?) return [id];
      return [
        for (final part in t.split(','))
          if (part.trim().isNotEmpty)
            _option(f, part.trim()) ??
                (throw FormatException(
                  '“${part.trim()}” isn’t one of ${f.name}’s choices.',
                )),
      ];
    case GridType.files || GridType.links || GridType.people:
      throw const FormatException('This can’t be typed in.');
    default:
      return typed;
  }
}

String? _option(GridField f, String name) {
  final find = name.toLowerCase();
  for (final c in f.choices.values) {
    if (!c.gone && c.name.trim().toLowerCase() == find) return c.id;
  }
  return null;
}

/// 2026-12-22, December 22, 2026 or 22/12/2026 (the day first).
DateTime? _day(String t) {
  for (final pattern in const [
    'yyyy-MM-dd',
    'MMMM d, y',
    'MMM d, y',
    'd MMMM y',
    'd MMM y',
    'd/M/yyyy',
  ]) {
    try {
      final d = DateFormat(pattern).parseStrict(t);
      // "22/12/26" would be the year 26.
      if (d.year >= 1900 && d.year <= 2200) return d;
    } on FormatException {
      continue;
    }
  }
  return null;
}

/// Whether two cells hold the same (an unticked box is an empty one).
bool gridSameCell(Object? a, Object? b) =>
    jsonEncode(a == false ? null : a) == jsonEncode(b == false ? null : b);

/// A change on its way to the online database, or waiting on this device.
class GridEdit {
  const GridEdit.save(this.rec, this.cells) : added = false, deleted = false;
  const GridEdit.add(this.rec, this.cells) : added = true, deleted = false;
  const GridEdit.delete(this.rec)
    : cells = const {},
      added = false,
      deleted = true;

  final String rec;

  /// The new values by the column's key; null empties the cell.
  final Map<String, Object?> cells;
  final bool added;
  final bool deleted;

  /// [q] when it's a change to a record of [table] that still waits: one
  /// that was refused isn't shown as if it were there.
  static GridEdit? of(QueuedEdit q, int table) {
    final p = q.params;
    if (q.area != EditArea.grid || q.error != null || p['p_table'] != table) {
      return null;
    }
    final rec = '${p['p_rec']}';
    return switch (q.rpc) {
      'grid_save' => GridEdit.save(rec, {
        for (final MapEntry(:key, :value) in (p['p_changes'] as Map).entries)
          '$key': (value as Map)['to'],
      }),
      'grid_add' => GridEdit.add(
        rec,
        (p['p_cells'] as Map).cast<String, Object?>(),
      ),
      'grid_delete' when p['p_on'] == true => GridEdit.delete(rec),
      _ => null,
    };
  }
}

/// [data] as it will be once [edits] are saved, in their order.
GridData gridWithEdits(GridData data, List<GridEdit> edits) {
  if (edits.isEmpty) return data;
  final rows = {for (final r in data.rows) r.rec: r};
  for (final e in edits) {
    if (e.deleted) {
      rows.remove(e.rec);
      continue;
    }
    final row = rows[e.rec];
    if (row == null) {
      if (!e.added) continue;
      final last = rows.isEmpty ? 0.0 : rows.values.last.position;
      rows[e.rec] = GridRow(
        rec: e.rec,
        position: last + 1,
        cells: {
          for (final MapEntry(:key, :value) in e.cells.entries) key: ?value,
        },
      );
    } else if (!e.added) {
      final cells = {...row.cells, ...e.cells}
        ..removeWhere((_, v) => v == null);
      rows[e.rec] = row.withCells(cells);
    }
  }
  return data.withRows(rows.values.toList());
}

// ---- Columns and choices (T6) --------------------------------------------------

/// An option as someone left it; one without an [id] is new.
typedef GridChoiceDraft = ({String? id, String name, String color});

/// The colour the [n]th option gets, as Airtable gives them.
String gridNextColour(int n) {
  final pale = [
    for (final c in AirtableTags.colours)
      if (c.endsWith('Light2')) c,
  ];
  return pale[n % pale.length];
}

/// What tells the online database that the options of [f] (none: a new
/// column) are now [drafts]. A new one called as one taken away before
/// brings that one back, with the records that still have it. One added by
/// someone else since [f] was read stays.
Map<String, Object?> gridChoicesJson(
  GridField? f,
  List<GridChoiceDraft> drafts,
) {
  String same(String name) => name.trim().toLowerCase();
  final gone = {
    for (final o in f?.choices.values ?? const <GridChoice>[])
      if (o.gone) same(o.name): o.id,
  };
  return {
    'choices': [
      for (final d in drafts)
        {
          'id': ?(d.id ?? gone.remove(same(d.name))),
          'name': d.name.trim(),
          'color': d.color,
        },
    ],
    if (f != null) 'seen': f.choices.keys.toList(),
  };
}
