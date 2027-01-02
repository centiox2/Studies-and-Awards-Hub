import 'dart:convert';
import 'dart:math';

import 'package:intl/intl.dart';

import '../database/fast_dates.dart' show midnightOf;
import '../design/airtable_tags.dart';
import 'edit_queue.dart' show QueuedEdit, EditArea;
import 'grid_tables.dart';

/// Changing records (docs/tables.md, T4): what may be changed, reading what
/// was typed, and laying changes not yet online over the table.

/// Whether cells of [f] can be changed in the app. People come with
/// columns made in the app.
bool gridCanEdit(GridField f) => f.type != GridType.people && !f.locked;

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
          // With its dot too: “Ksh. 5,000” isn't .5000.
          RegExp('${RegExp.escape(f.currency)}\\.?', caseSensitive: false),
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
      // With a time (copied from a date and time): its day here.
      final d = _day(t) ?? _moment(t);
      if (d == null) throw FormatException('“$t” isn’t a date.');
      return gridDayCell(d);
    case GridType.datetime:
      final d = _day(t) ?? _moment(t);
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

/// A day with a time, "2026-12-22T21:00:00Z" or "December 22, 2026 9:00 PM",
/// in this device's time.
DateTime? _moment(String t) {
  if (RegExp(r'^\d{4}-\d{2}-\d{2}[Tt ]\d').hasMatch(t)) {
    // There is no 2026-02-31, whatever the time.
    return _day(t.substring(0, 10)) == null
        ? null
        : DateTime.tryParse(t)?.toLocal();
  }
  try {
    return DateFormat('MMMM d, y h:mm a').parseLoose(t);
  } on FormatException {
    return null;
  }
}

String? _option(GridField f, String name) {
  final find = name.toLowerCase();
  for (final c in f.choices.values) {
    if (!c.gone && c.name.trim().toLowerCase() == find) return c.id;
  }
  return null;
}

final _numbers = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2}|\d{4})$');

/// 2026-12-22, December 22, 2026, 22/12/2026, 22.12.26 (the day first),
/// today, tomorrow or yesterday.
DateTime? _day(String t) {
  final now = DateTime.now();
  switch (t.toLowerCase()) {
    case 'today':
      return midnightOf(now);
    case 'tomorrow':
      return DateTime(now.year, now.month, now.day + 1);
    case 'yesterday':
      return DateTime(now.year, now.month, now.day - 1);
  }
  if (_numbers.firstMatch(t) case final m?) {
    final d = int.parse(m[1]!), month = int.parse(m[2]!);
    var y = int.parse(m[3]!);
    if (m[3]!.length == 2) {
      // "26" is 2026, and "98" (a birthday) 1998.
      y += 2000;
      if (y > now.year + 20) y -= 100;
    }
    final day = DateTime(y, month, d);
    // There is no 31/02.
    return day.day == d && day.month == month && y >= 1900 && y <= 2200
        ? day
        : null;
  }
  for (final pattern in const [
    'yyyy-MM-dd',
    'MMMM d, y',
    'MMM d, y',
    'd MMMM y',
    'd MMM y',
  ]) {
    try {
      final d = DateFormat(pattern).parseStrict(t);
      // "22 Dec 26" would be the year 26.
      if (d.year >= 1900 && d.year <= 2200) return d;
    } on FormatException {
      continue;
    }
  }
  return null;
}

final _formula = RegExp(r'^\s*[=+@-]');
final _plainNumber = RegExp(r'^\s*[+-][\d\s().,-]*$');

/// Cells as text that Excel, Sheets and Airtable paste as cells. One that
/// would start a formula there gets a ' in front, as in the app's other
/// copies (a phone number or an amount doesn't).
String gridTsv(List<List<String>> rows) => [
  for (final r in rows) [for (final cell in r) _tsvCell(cell)].join('\t'),
].join('\n');

String _tsvCell(String cell) {
  final t = _formula.hasMatch(cell) && !_plainNumber.hasMatch(cell)
      ? "'$cell"
      : cell;
  return t.contains(RegExp(r'[\t\n\r]')) || t.startsWith('"')
      ? '"${t.replaceAll('"', '""')}"'
      : t;
}

/// The cells in text copied from a table: a line per row, tabs between, a
/// cell with line breaks in quotes.
List<List<String>> gridFromTsv(String text) {
  final rows = <List<String>>[[]];
  final cell = StringBuffer();
  var quoted = false;
  final t = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      // Spreadsheets end with a new line.
      .replaceFirst(RegExp(r'\n$'), '');
  // A quote that's never closed is only a quote.
  bool closes(int from) =>
      RegExp(r'^(?:[^"]|"")*"(?=[\t\n]|$)').hasMatch(t.substring(from));
  for (var i = 0; i < t.length; i++) {
    final ch = t[i];
    if (quoted) {
      if (ch != '"') {
        cell.write(ch);
      } else if (i + 1 < t.length && t[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (ch == '"' && cell.isEmpty && closes(i + 1)) {
      quoted = true;
    } else if (ch == '\t' || ch == '\n') {
      rows.last.add(cell.toString());
      cell.clear();
      if (ch == '\n') rows.add([]);
    } else {
      cell.write(ch);
    }
  }
  rows.last.add(cell.toString());
  return rows;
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
