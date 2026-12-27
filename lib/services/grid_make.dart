import 'dart:math' as math;

import 'package:excel/excel.dart' hide Border;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import 'cloud/cloud_api.dart' show CloudException;
import 'cloud/connection_error.dart';
import 'grid_edits.dart';
import 'grid_tables.dart';

/// Making new tables (docs/tables.md): what the person may do, reading rows
/// they paste or choose a file of, guessing what each column holds, and
/// sending it.

// ---- Who may do what ----------------------------------------------------------

/// What the person may do with a table they manage. [share]: give it to
/// others; [change]: rename and delete it (one that is only in the app).
typedef GridOwn = ({bool share, bool change});

class GridMaker {
  const GridMaker({this.make = false, this.tables = const {}});

  /// Whether they may make a table.
  final bool make;
  final Map<int, GridOwn> tables;

  bool share(int table) => tables[table]?.share ?? false;
  bool change(int table) => tables[table]?.change ?? false;

  factory GridMaker.fromJson(Map<String, Object?> j) => GridMaker(
    make: j['make'] == true,
    tables: {
      for (final t in j['tables'] as List? ?? const [])
        if (t is Map && t['id'] is num)
          (t['id'] as num).toInt(): (
            share: t['share'] == true,
            change: t['change'] == true,
          ),
    },
  );
}

/// Read when the Tables page is opened. Offline, or before the online
/// database knows of this: nothing more than before.
final gridMakerProvider = FutureProvider<GridMaker>((ref) async {
  final me = ref.watch(currentUserProvider.select((u) => u?.id));
  if (!ref.watch(accountsEnabledProvider) || me == null) {
    return const GridMaker();
  }
  try {
    return await ref.read(gridServiceProvider).mine();
  } catch (_) {
    return const GridMaker();
  }
}, retry: (_, _) => null);

/// What making a table came to. [table] null: Airtable didn't answer, so
/// ask again with the same reference.
typedef GridMade = ({int? table, bool airtable, List<String> leftOut});

extension GridMaking on GridService {
  Future<GridMaker> mine() async => GridMaker.fromJson(
    (await call('grid_tables_mine', {}) as Map).cast<String, Object?>(),
  );

  /// Makes a table called [name] with [fields], or those of [copyOf].
  /// [ref] stays the same when it's asked again, so there's never a second.
  Future<GridMade> makeTable({
    required String ref,
    required String name,
    List<Map<String, Object?>>? fields,
    int? copyOf,
    required bool airtable,
  }) async {
    final r = (await call('grid_table_make', {
      'p': {
        'ref': ref,
        'name': name,
        'fields': ?fields,
        'copy_of': ?copyOf,
        'where': airtable ? 'airtable' : 'app',
      },
    }) as Map).cast<String, Object?>();
    return (
      table: (r['table'] as num?)?.toInt(),
      airtable: r['source'] == 'airtable',
      leftOut: [for (final x in r['left_out'] as List? ?? const []) '$x'],
    );
  }

  /// Adds [rows] to [table], all or none.
  Future<void> addRows(int table, List<GridNewRow> rows) =>
      call('grid_rows_add', {
        'p_table': table,
        'p_rows': [
          for (final r in rows) {'rec': r.rec, 'cells': r.cells},
        ],
      });

  /// Renames, describes, deletes or puts back a table that is only in the app.
  Future<void> saveTable(
    int table, {
    String? name,
    String? description,
    bool? deleted,
  }) => call('grid_table_save', {
    'p': {
      'id': table,
      'name': ?name,
      'description': ?description,
      'archived': ?deleted,
    },
  });
}

/// A reference for a table being made: 16 letters and numbers.
String gridMakeRef([math.Random? random]) =>
    // Records' ids are made the same way.
    '${gridNewRecord(random).substring(3)}${gridNewRecord(random).substring(3, 5)}';

/// Whether [e] leaves open if what was sent arrived.
bool gridMayHaveArrived(Object e) =>
    isConnectionError(e) ||
    e is CloudException && (e.code == 'airtable_unsure' || e.code == 'slow');

// ---- Reading rows ----------------------------------------------------------------

/// Sheets of cells as words, by name. [formulas]: how many cells were a
/// formula whose answer the file doesn't hold.
typedef GridBook = ({Map<String, List<List<String>>> sheets, int formulas});

/// Rows copied from a spreadsheet, or typed with commas ([commas] false: a
/// comma is part of the words). One column copied has no tabs, so commas
/// only divide when every line has as many: “Doe, John” is one name.
List<List<String>> gridRowsOf(String text, {bool commas = true}) {
  if (text.contains('\t')) return _tidy(gridFromTsv(text));
  if (commas) {
    final rows = _tidy(gridFromCsv(text));
    if (rows.isEmpty || gridCommas(text)) return rows;
  }
  return _tidy([
    for (final line in text.split(RegExp(r'\r\n|\r|\n'))) [line],
  ]);
}

/// Whether [text] has no tabs, and commas (or semicolons) that make the
/// same number of cells on every line.
bool gridCommas(String text) {
  if (text.contains('\t')) return false;
  final widths = {
    for (final r in gridFromCsv(text))
      if (r.any((v) => v.trim().isNotEmpty)) r.length,
  };
  return widths.length == 1 && widths.single > 1;
}

/// The rows of a CSV or text file, however many cells each line has.
List<List<String>> gridRowsOfFile(String text) =>
    _tidy(text.contains('\t') ? gridFromTsv(text) : gridFromCsv(text));

/// The rows of a CSV file: commas, semicolons or tabs between the cells,
/// whichever the first line has most of; quotes round a cell that has them
/// in it.
List<List<String>> gridFromCsv(String text) {
  var t = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // The mark some programs put at the start of a file.
  if (t.startsWith('\uFEFF')) t = t.substring(1);
  final counts = {',': 0, ';': 0, '\t': 0};
  var quoted = false;
  for (var i = 0; i < t.length && (quoted || t[i] != '\n'); i++) {
    if (t[i] == '"') quoted = !quoted;
    if (!quoted && counts.containsKey(t[i])) counts[t[i]] = counts[t[i]]! + 1;
  }
  var between = ',';
  for (final e in counts.entries) {
    if (e.value > counts[between]!) between = e.key;
  }
  final rows = <List<String>>[[]];
  final cell = StringBuffer();
  quoted = false;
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
    } else if (ch == '"' && cell.isEmpty) {
      quoted = true;
    } else if (ch == between || ch == '\n') {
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

/// The sheets of an Excel file that have something in them.
GridBook gridFromExcel(List<int> bytes) {
  final book = Excel.decodeBytes(bytes);
  var formulas = 0;
  String two(int n) => '$n'.padLeft(2, '0');
  String word(Data? cell) {
    final v = cell?.value;
    switch (v) {
      case null:
        return '';
      case FormulaCellValue():
        formulas++;
        return '';
      case TextCellValue():
        return '${v.value}';
      case IntCellValue():
        return '${v.value}';
      case DoubleCellValue():
        return v.value == v.value.roundToDouble() && v.value.abs() < 1e15
            ? '${v.value.toInt()}'
            : '${v.value}';
      case BoolCellValue():
        return v.value ? 'Yes' : 'No';
      case DateCellValue():
        return gridDayCell(DateTime(v.year, v.month, v.day));
      case DateTimeCellValue():
        final day = gridDayCell(DateTime(v.year, v.month, v.day));
        return v.hour == 0 && v.minute == 0 && v.second == 0
            ? day
            : '${day}T${two(v.hour)}:${two(v.minute)}:${two(v.second)}';
      case TimeCellValue():
        return '${two(v.hour)}:${two(v.minute)}';
    }
  }

  return (
    sheets: {
      for (final MapEntry(:key, value: sheet) in book.tables.entries)
        if (_tidy([
              for (final r in sheet.rows) [for (final c in r) word(c)],
            ])
            case final rows when rows.isNotEmpty)
          key: rows,
    },
    formulas: formulas,
  );
}

/// Without empty lines and columns, every row as long as the longest.
List<List<String>> _tidy(List<List<String>> rows) {
  final full = [
    for (final r in rows)
      if (r.any((c) => c.trim().isNotEmpty)) r,
  ];
  final wide = full.fold(0, (n, r) => math.max(n, r.length));
  final used = [
    for (var x = 0; x < wide; x++)
      if (full.any((r) => x < r.length && r[x].trim().isNotEmpty)) x,
  ];
  return [
    for (final r in full)
      [for (final x in used) x < r.length ? r[x].trim() : ''],
  ];
}

// ---- What the columns hold -------------------------------------------------------

/// The kinds a field of a new table can be. Files are put in it once it's
/// there, and links and people need more than a name.
const gridMakeTypes = [
  GridType.text,
  GridType.longText,
  GridType.number,
  GridType.money,
  GridType.date,
  GridType.datetime,
  GridType.checkbox,
  GridType.choice,
  GridType.choices,
  GridType.email,
  GridType.phone,
];

/// A field of the table being made. [values]: what the rows hold for it.
class GridDraftField {
  GridDraftField(
    this.name,
    this.type, {
    this.options = const [],
    this.values = const [],
    this.use = true,
  });

  String name;
  GridType type;

  /// The options it starts with, when there are no rows to take them from.
  final List<String> options;
  final List<String> values;

  /// Whether it goes in the table.
  bool use;

  /// The options of a select: those given, or the ones in the rows.
  List<String> get choices => values.isEmpty
      ? options
      : _choices[type == GridType.choices] ??= _listed();
  final _choices = <bool, List<String>>{};

  List<String> _listed() {
    final seen = <String, String>{};
    for (final v in values) {
      for (final part
          in type == GridType.choices ? v.split(',') : <String>[v]) {
        final t = part.trim();
        if (t.isNotEmpty) seen.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    return seen.values.toList();
  }

  /// Whether its rows can be a select: not a list without end.
  bool get mayChoose =>
      choices.isNotEmpty &&
      choices.length <= 200 &&
      choices.every((c) => c.length <= 200);

  int get _precision {
    var most = 0;
    for (final v in values) {
      final dot = RegExp(r'\.(\d+)\s*$').firstMatch(v);
      if (dot != null) most = math.max(most, dot[1]!.length);
    }
    return math.min(most, 7);
  }

  /// The words before an amount ("KSh").
  String get currency {
    for (final v in values) {
      final m = _money.firstMatch(v);
      if (m != null) return m[1]!.trim();
    }
    return 'KSh';
  }

  Map<String, Object?> toJson() => {
    'name': name.trim(),
    'type': type.code,
    if (type.isChoice)
      'choices': [
        for (final (i, c) in choices.indexed)
          {'name': c, 'color': gridNextColour(i)},
      ],
    if (type.isNumber) 'precision': _precision,
    if (type == GridType.money) 'currency': currency,
  };

  /// The field as it will be, to try the rows against.
  GridField get _trial => GridField(
    id: 0,
    name: name,
    type: type,
    options: {
      ...toJson(),
      'choices': [
        for (final c in type.isChoice ? choices : const <String>[])
          {'id': c, 'name': c},
      ],
    },
  );

  /// How many of its values don't fit what it holds: those are left out.
  int get misfits => _misfits[type] ??= _count();
  final _misfits = <GridType, int>{};

  int _count() {
    if (gridTyped(_trial) && !type.isNumber || values.isEmpty) return 0;
    final f = _trial;
    var n = 0;
    for (final v in values) {
      if (v.isNotEmpty && _parsed(f, v) == null && !_unticked(f, v)) n++;
    }
    return n;
  }
}

final _money = RegExp(
  r'^\s*(KSh|KES|USD|GBP|EUR|AUD|CAD|[$£€])\.?\s?-?[\d,\s]+(\.\d+)?\s*$',
  caseSensitive: false,
);
final _email = RegExp(r'^[^\s@,;]+@[^\s@,;]+\.[^\s@,;]+$');
final _phone = RegExp(r'^(\+|0)[\d\s().-]{6,18}$');
const _yesNo = {'yes', 'no', 'true', 'false'};

Object? _parsed(GridField f, String v) {
  try {
    return gridParse(f, v);
  } on FormatException {
    return null;
  }
}

bool _unticked(GridField f, String v) =>
    f.type == GridType.checkbox &&
    const {'no', 'false', '0'}.contains(v.trim().toLowerCase());

/// What a column with [values] in it holds, as far as they tell.
GridType gridGuess(List<String> values) {
  final full = [
    for (final v in values)
      if (v.trim().isNotEmpty) v.trim(),
  ];
  if (full.isEmpty) return GridType.text;
  bool all(bool Function(String v) test) => full.every(test);
  GridField f(GridType t) => GridField(id: 0, name: '', type: t);
  if (all((v) => _yesNo.contains(v.toLowerCase()))) return GridType.checkbox;
  if (all(_email.hasMatch)) return GridType.email;
  if (all(_phone.hasMatch)) return GridType.phone;
  if (all(_money.hasMatch)) return GridType.money;
  // Not a number someone goes by: those keep their zeros and their length.
  if (all(
    (v) =>
        !RegExp(r'^0\d').hasMatch(v) &&
        v.replaceAll(RegExp(r'\D'), '').length <= 12 &&
        _parsed(f(GridType.number), v) != null,
  )) {
    return GridType.number;
  }
  if (all((v) => _parsed(f(GridType.date), v) != null)) {
    return full.any((v) => RegExp(r'\d[T ]\d{1,2}:\d\d').hasMatch(v))
        ? GridType.datetime
        : GridType.date;
  }
  if (full.any((v) => v.length > 120 || v.contains('\n'))) {
    return GridType.longText;
  }
  final kinds = {for (final v in full) v.toLowerCase()}.length;
  if (full.length >= 4 && kinds <= 12 && kinds * 2 <= full.length) {
    return GridType.choice;
  }
  return GridType.text;
}

/// The fields [rows] would make. [headed]: the first row has their names.
List<GridDraftField> gridDraft(
  List<List<String>> rows, {
  required bool headed,
}) {
  if (rows.isEmpty) return [];
  final body = headed ? rows.skip(1).toList() : rows;
  final taken = <String>{};
  return [
    for (var x = 0; x < rows.first.length; x++)
      () {
        var name = headed
            ? rows.first[x].replaceAll(RegExp(r'\s+'), ' ').trim()
            : '';
        if (name.isEmpty) name = x == 0 ? 'Name' : 'Field ${x + 1}';
        if (name.length > 190) name = name.substring(0, 190);
        // Two columns called the same: the second gets a number.
        final base = name;
        for (var n = 2; !taken.add(name.toLowerCase()); n++) {
          name = '$base $n';
        }
        final values = [for (final r in body) r[x]];
        return GridDraftField(
          name,
          x == 0 ? GridType.text : gridGuess(values),
          values: values,
        );
      }(),
  ];
}

/// Whether the first row looks like names: words, all different, and
/// something under them.
bool gridHeaded(List<List<String>> rows) =>
    rows.length > 1 &&
    rows.first.every((c) => c.length <= 100) &&
    rows.first.where((c) => c.isNotEmpty).length * 2 > rows.first.length &&
    {for (final c in rows.first) c.toLowerCase()}.length == rows.first.length &&
    !rows.first.any(
      (c) =>
          c.isNotEmpty &&
          const {
            GridType.number,
            GridType.date,
            GridType.datetime,
            GridType.money,
            GridType.email,
            GridType.phone,
          }.contains(gridGuess([c])),
    );

/// The fields a blank table starts with.
List<GridDraftField> gridBlank() => [
  GridDraftField('Name', GridType.text),
  GridDraftField(
    'Status',
    GridType.choice,
    options: ['To do', 'In progress', 'Done'],
  ),
  GridDraftField('Date', GridType.date),
  GridDraftField('Notes', GridType.longText),
];

// ---- The rows, as records ----------------------------------------------------------

/// The most rows taken at once: more is a lot of calls to Airtable.
int gridMakeRows({required bool airtable}) => airtable ? 1000 : 5000;

typedef GridNewRow = ({String rec, Map<String, Object?> cells});

/// The rows of [drafts] as records of the table made from them, whose
/// [fields] are in the same order. A cell that doesn't fit is left empty.
List<GridNewRow> gridNewRows(
  List<GridDraftField> drafts,
  List<GridField> fields, {
  required int most,
}) {
  final byName = {for (final f in fields) f.name.trim().toLowerCase(): f};
  final pairs = [
    for (final d in drafts)
      if (byName[d.name.trim().toLowerCase()] case final f?) (d, f),
  ];
  final n = pairs.fold(0, (n, p) => math.max(n, p.$1.values.length));
  return [
    for (var i = 0; i < math.min(n, most); i++)
      if ({
            for (final (d, f) in pairs)
              if (i < d.values.length) f.key: ?_parsed(f, d.values[i]),
          }
          case final cells when cells.isNotEmpty)
        (rec: gridNewRecord(), cells: cells),
  ];
}
