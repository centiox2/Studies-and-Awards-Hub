import 'dart:convert';

import 'package:intl/intl.dart';

import 'grid_tables.dart';

/// How a table is shown: which records, in what order, grouped by what,
/// and which columns. Columns are named by their id, so renaming one
/// changes nothing here.

/// What a filter asks of a cell.
enum GridOp {
  contains('contains'),
  notContains('doesn’t contain'),
  equals('is'),
  notEquals('is not'),
  atLeast('is at least'),
  atMost('is at most'),
  anyOf('is any of'),
  noneOf('is none of'),
  on('is on'),
  before('is before'),
  after('is after'),
  lastDays('is in the last'),
  nextDays('is in the next'),
  thisMonth('is this month'),
  ticked('is ticked'),
  notTicked('is not ticked'),
  empty('is empty'),
  notEmpty('is not empty');

  const GridOp(this.label);
  final String label;

  /// Needs nothing more to be said.
  bool get alone => switch (this) {
    thisMonth || ticked || notTicked || empty || notEmpty => true,
    _ => false,
  };

  /// What can be asked of a [type] of column, the usual one first.
  static List<GridOp> of(GridType type) => switch (type) {
    GridType.text || GridType.longText || GridType.email || GridType.phone =>
      const [contains, notContains, equals, notEquals, empty, notEmpty],
    GridType.number || GridType.money => const [
      equals,
      notEquals,
      atLeast,
      atMost,
      empty,
      notEmpty,
    ],
    GridType.date || GridType.datetime => const [
      on,
      before,
      after,
      lastDays,
      nextDays,
      thisMonth,
      empty,
      notEmpty,
    ],
    GridType.checkbox => const [ticked, notTicked],
    GridType.choice ||
    GridType.choices => const [anyOf, noneOf, empty, notEmpty],
    GridType.people ||
    GridType.links ||
    GridType.files => const [contains, notContains, empty, notEmpty],
  };
}

/// One condition: [value] is text, a number, a day ("2026-12-22"), a
/// number of days, or a list of choice ids.
class GridFilter {
  const GridFilter(this.field, this.op, [this.value]);
  final int field;
  final GridOp op;
  final Object? value;

  /// Says something: one half filled in is left out of the filtering.
  bool get complete => switch (value) {
    _ when op.alone => true,
    null => false,
    final String s => s.trim().isNotEmpty,
    final List l => l.isNotEmpty,
    _ => true,
  };

  Map<String, Object?> toJson() => {
    'field': field,
    'op': op.name,
    if (!op.alone) 'value': ?value,
  };

  static GridFilter? fromJson(Object? j) {
    if (j is! Map || j['field'] is! num) return null;
    final op = GridOp.values.where((o) => o.name == j['op']).firstOrNull;
    return op == null
        ? null
        : GridFilter((j['field'] as num).toInt(), op, j['value']);
  }
}

class GridSort {
  const GridSort(this.field, {this.descending = false});
  final int field;
  final bool descending;

  Map<String, Object?> toJson() => {
    'field': field,
    if (descending) 'descending': true,
  };

  static GridSort? fromJson(Object? j) => j is Map && j['field'] is num
      ? GridSort(
          (j['field'] as num).toInt(),
          descending: j['descending'] == true,
        )
      : null;
}

/// How high the rows are, with Airtable's names for them.
enum GridRowHeight {
  short('Short', 1),
  medium('Medium', 2),
  tall('Tall', 4),
  extra('Extra tall', 6);

  const GridRowHeight(this.label, this.lines);
  final String label;

  /// Lines of text that fit.
  final int lines;
}

class GridViewConfig {
  const GridViewConfig({
    this.filters = const [],
    this.matchAny = false,
    this.sorts = const [],
    this.group,
    this.groupDescending = false,
    this.color,
    this.order = const [],
    this.hidden = const {},
    this.widths = const {},
    this.summary = const {},
    this.height = GridRowHeight.short,
    this.calendar,
    this.board,
    this.boardCards,
    this.boardHideEmpty = false,
  });

  static const standard = GridViewConfig();

  final List<GridFilter> filters;

  /// Any one filter is enough; otherwise a record must meet them all.
  final bool matchAny;
  final List<GridSort> sorts;

  /// The column the records are grouped by.
  final int? group;

  /// The groups the other way round, the empty one last.
  final bool groupDescending;

  /// The choice column each record takes its colour from.
  final int? color;

  /// The columns as arranged, and the ones hidden.
  final List<int> order;
  final Set<int> hidden;

  /// The columns someone made wider or narrower.
  final Map<int, double> widths;

  /// What is said under a column (GridSum's name).
  final Map<int, String> summary;
  final GridRowHeight height;

  /// Shown as a calendar, by this date column.
  final int? calendar;

  /// Shown as a board, by this choice column (a calendar comes first).
  final int? board;

  /// The columns its cards say; null: the first few of the view.
  final List<int>? boardCards;

  /// The board leaves out columns without records.
  final bool boardHideEmpty;

  GridViewConfig copyWith({
    List<GridFilter>? filters,
    bool? matchAny,
    List<GridSort>? sorts,
    int? Function()? group,
    bool? groupDescending,
    int? Function()? color,
    List<int>? order,
    Set<int>? hidden,
    Map<int, double>? widths,
    Map<int, String>? summary,
    GridRowHeight? height,
    int? Function()? calendar,
    int? Function()? board,
    List<int>? boardCards,
    bool? boardHideEmpty,
  }) => GridViewConfig(
    filters: filters ?? this.filters,
    matchAny: matchAny ?? this.matchAny,
    sorts: sorts ?? this.sorts,
    group: group == null ? this.group : group(),
    // Another column starts the usual way.
    groupDescending:
        groupDescending ??
        ((group == null || group() == this.group) && this.groupDescending),
    color: color == null ? this.color : color(),
    order: order ?? this.order,
    hidden: hidden ?? this.hidden,
    widths: widths ?? this.widths,
    summary: summary ?? this.summary,
    height: height ?? this.height,
    calendar: calendar == null ? this.calendar : calendar(),
    board: board == null ? this.board : board(),
    boardCards: boardCards ?? this.boardCards,
    boardHideEmpty: boardHideEmpty ?? this.boardHideEmpty,
  );

  Map<String, Object?> toJson() => {
    if (filters.isNotEmpty) 'filters': [for (final f in filters) f.toJson()],
    if (matchAny && filters.length > 1) 'any': true,
    if (sorts.isNotEmpty) 'sorts': [for (final s in sorts) s.toJson()],
    'group': ?group,
    if (group != null && groupDescending) 'groupDescending': true,
    'color': ?color,
    if (order.isNotEmpty) 'order': order,
    if (hidden.isNotEmpty) 'hidden': hidden.toList()..sort(),
    if (widths.isNotEmpty)
      'widths': {
        for (final id in widths.keys.toList()..sort())
          '$id': widths[id]!.round(),
      },
    if (summary.isNotEmpty)
      'summary': {
        for (final id in summary.keys.toList()..sort()) '$id': summary[id],
      },
    if (height != GridRowHeight.short) 'height': height.name,
    'calendar': ?calendar,
    'board': ?board,
    'boardCards': ?boardCards,
    if (boardHideEmpty) 'boardHideEmpty': true,
  };

  factory GridViewConfig.fromJson(Map<String, Object?> j) {
    List<Object?> list(String k) => j[k] is List ? j[k]! as List : const [];
    return GridViewConfig(
      filters: list('filters').map(GridFilter.fromJson).nonNulls.toList(),
      matchAny: j['any'] == true,
      sorts: list('sorts').map(GridSort.fromJson).nonNulls.toList(),
      group: (j['group'] is num) ? (j['group']! as num).toInt() : null,
      groupDescending: j['groupDescending'] == true,
      color: (j['color'] is num) ? (j['color']! as num).toInt() : null,
      order: [
        for (final o in list('order'))
          if (o is num) o.toInt(),
      ],
      hidden: {
        for (final h in list('hidden'))
          if (h is num) h.toInt(),
      },
      widths: {
        if (j['widths'] case final Map w)
          for (final MapEntry(:key, :value) in w.entries)
            if ((int.tryParse('$key'), value) case (final int id, final num n))
              id: n.toDouble().clamp(gridMinWidth, gridMaxWidth),
      },
      summary: {
        if (j['summary'] case final Map s)
          for (final MapEntry(:key, :value) in s.entries)
            if ((int.tryParse('$key'), value) case (
              final int id,
              final String name,
            ))
              id: name,
      },
      height: GridRowHeight.values.firstWhere(
        (h) => h.name == j['height'],
        orElse: () => GridRowHeight.short,
      ),
      calendar: (j['calendar'] is num) ? (j['calendar']! as num).toInt() : null,
      board: (j['board'] is num) ? (j['board']! as num).toInt() : null,
      boardCards: j['boardCards'] is List
          ? [
              for (final f in list('boardCards'))
                if (f is num) f.toInt(),
            ]
          : null,
      boardHideEmpty: j['boardHideEmpty'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GridViewConfig && other._encoded == _encoded;

  @override
  int get hashCode => _encoded.hashCode;

  String get _encoded => jsonEncode(toJson());

  /// [fields] as this view shows them: the first (the record's name)
  /// always first and shown, new ones after the one they follow.
  List<GridField> columns(List<GridField> fields, {bool withHidden = false}) {
    if (fields.isEmpty) return const [];
    final byId = {for (final f in fields) f.id: f};
    final name = fields.first;
    final out = <GridField>[];
    for (final id in order) {
      final f = byId[id];
      if (f != null && f != name && !out.contains(f)) out.add(f);
    }
    for (final (i, f) in fields.indexed) {
      if (f == name || out.contains(f)) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = out.indexOf(fields[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      out.insert(at, f);
    }
    return [
      name,
      for (final f in out)
        if (withHidden || !hidden.contains(f.id)) f,
    ];
  }
}

/// How narrow and wide a column can be made.
const gridMinWidth = 60.0;
const gridMaxWidth = 900.0;

// ---- Cells as words ---------------------------------------------------------

/// Turns a table's cells into words. [people]: names by account; [links]:
/// what records are called, by their table and id.
class GridWords {
  const GridWords({this.people = const {}, this.links = const {}});
  final Map<int, String> people;
  final Map<int, Map<String, String>> links;

  /// The records a link cell holds, with what they're called. Null when
  /// their table isn't read (yet, or it isn't open to this person). One
  /// that was deleted is left out.
  List<({String rec, String name})>? linked(GridField f, Object? v) {
    final names = links[f.linkTable];
    if (names == null) return null;
    return [
      for (final r in v is List ? v : const [])
        if (names['$r'] case final name?) (rec: '$r', name: name),
    ];
  }

  // As the office's tables read in Airtable.
  static final _day = DateFormat('MMMM d, y');
  static final _time = DateFormat('MMMM d, y h:mm a');

  /// [v] of column [f] as it reads on screen ('' for an empty cell).
  String text(GridField f, Object? v) {
    if (v == null) return '';
    switch (f.type) {
      case GridType.number:
        return v is num ? _number(f, v) : '$v';
      case GridType.money:
        if (v is! num) return '$v';
        final n = _number(f, v.abs());
        final c = f.currency.isEmpty
            ? n
            : f.currency.length > 1
            ? '${f.currency} $n'
            : '${f.currency}$n';
        return v < 0 ? '−$c' : c;
      case GridType.date:
        final d = DateTime.tryParse('$v');
        return d == null ? '$v' : _day.format(d);
      case GridType.datetime:
        final d = DateTime.tryParse('$v');
        return d == null ? '$v' : _time.format(d.toLocal());
      case GridType.checkbox:
        return v == true ? 'Yes' : '';
      case GridType.choice || GridType.choices:
        return [for (final c in choicesOf(f, v)) c.name].join(', ');
      case GridType.people:
        return [
          for (final p in v is List ? v : [v])
            people[(p as num?)?.toInt()] ?? 'Someone who left',
        ].join(', ');
      case GridType.files:
        return [
          for (final x in v is List ? v : const [])
            if (x is Map) '${x['name'] ?? 'File'}',
        ].join(', ');
      case GridType.links:
        if (linked(f, v) case final known?) {
          return [for (final r in known) r.name].join(', ');
        }
        final n = v is List ? v.length : 1;
        return n == 1 ? '1 linked record' : '$n linked records';
      default:
        return '$v';
    }
  }

  /// By how many decimals they show: making one is slow, and every number
  /// on screen needs one.
  static final _numbers = <int?, NumberFormat>{};

  static NumberFormat _numberFormat(int? digits) {
    final format = NumberFormat.decimalPattern('en');
    if (digits == null) {
      format.maximumFractionDigits = 6;
    } else {
      format
        ..minimumFractionDigits = digits
        ..maximumFractionDigits = digits;
    }
    return format;
  }

  static String _number(GridField f, num v) =>
      (_numbers[f.precision] ??= _numberFormat(f.precision)).format(v);

  /// The options a cell holds (one it no longer knows is left out).
  static List<GridChoice> choicesOf(GridField f, Object? v) => [
    for (final id in v is List ? v : [v]) ?f.choices['$id'],
  ];

  static final _lineBreak = RegExp(r'\s*\n\s*');

  /// [text] on one line.
  static String oneLine(String text) => text.replaceAll(_lineBreak, ' ');

  /// The record's name.
  String name(GridData data, GridRow r) {
    final f = data.nameField;
    final t = f == null ? '' : text(f, r[f]).trim();
    return t.isEmpty ? 'No name' : oneLine(t);
  }
}

/// A date or time cell's day as a number (20261222), in local time.
int? gridDay(GridField f, Object? v) {
  if (v == null) return null;
  final d = DateTime.tryParse('$v');
  if (d == null) return null;
  return _dayKey(f.type == GridType.datetime ? d.toLocal() : d);
}

int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

// ---- Which records, in what order --------------------------------------------

/// Whether [row] meets [filter] ([today]: the day "last 7 days" is from).
bool gridMatches(
  GridField f,
  GridFilter filter,
  GridRow row,
  GridWords words,
  DateTime today,
) {
  final v = row[f];
  final want = filter.value;
  switch (filter.op) {
    case GridOp.empty:
      return v == null;
    case GridOp.notEmpty:
      return v != null;
    case GridOp.ticked:
      return v == true;
    case GridOp.notTicked:
      return v != true;
    case GridOp.contains || GridOp.notContains:
      final has = words
          .text(f, v)
          .toLowerCase()
          .contains('$want'.trim().toLowerCase());
      return has == (filter.op == GridOp.contains);
    case GridOp.equals || GridOp.notEquals:
      final bool same;
      if (f.type.isNumber) {
        same = v is num && v == _num(want);
      } else {
        same =
            words.text(f, v).trim().toLowerCase() ==
            '$want'.trim().toLowerCase();
      }
      return same == (filter.op == GridOp.equals);
    case GridOp.atLeast || GridOp.atMost:
      final n = _num(want);
      if (v is! num || n == null) return false;
      return filter.op == GridOp.atLeast ? v >= n : v <= n;
    case GridOp.anyOf || GridOp.noneOf:
      final ids = {
        for (final x in want is List ? want : [want]) '$x',
      };
      final has = (v is List ? v : [?v]).any((x) => ids.contains('$x'));
      return has == (filter.op == GridOp.anyOf);
    case GridOp.on || GridOp.before || GridOp.after:
      final day = gridDay(f, v);
      final d = DateTime.tryParse('$want');
      if (day == null || d == null) return false;
      final at = _dayKey(d);
      return switch (filter.op) {
        GridOp.on => day == at,
        GridOp.before => day < at,
        _ => day > at,
      };
    case GridOp.lastDays || GridOp.nextDays:
      final day = gridDay(f, v);
      final n = _num(want)?.toInt();
      if (day == null || n == null) return false;
      final other = _dayKey(
        DateTime(
          today.year,
          today.month,
          today.day + (filter.op == GridOp.lastDays ? -n : n),
        ),
      );
      final now = _dayKey(today);
      return filter.op == GridOp.lastDays
          ? day >= other && day <= now
          : day >= now && day <= other;
    case GridOp.thisMonth:
      final day = gridDay(f, v);
      return day != null && day ~/ 100 == _dayKey(today) ~/ 100;
  }
}

num? _num(Object? v) =>
    v is num ? v : num.tryParse('$v'.replaceAll(',', '').trim());

/// What a cell sorts by (null: empty, which comes first, as in Airtable).
Comparable<Object>? _sortKey(GridField f, Object? v, GridWords words) {
  if (v == null) return null;
  switch (f.type) {
    case GridType.number || GridType.money:
      return v is num ? v : null;
    case GridType.date || GridType.datetime:
      return '$v';
    case GridType.checkbox:
      return v == true ? 0 : null;
    case GridType.choice || GridType.choices:
      // The column's own order, as Airtable sorts choices.
      return f.choiceOrder['${v is List ? v.firstOrNull : v}'];
    case GridType.files:
      return v is List ? v.length : null;
    default:
      final t = words.text(f, v).trim().toLowerCase();
      return t.isEmpty ? null : t;
  }
}

/// The records under one value of the column grouped by.
class GridGroup {
  const GridGroup(this.key, this.label, this.choice, this.rows);

  /// '' for those with nothing in the column.
  final String key;
  final String label;

  /// The option, for its colour (choice columns).
  final GridChoice? choice;
  final List<GridRow> rows;
}

/// [data]'s records as [config] shows them, with [search]'s words
/// somewhere in each. Grouped when the view groups them.
({List<GridRow> rows, List<GridGroup>? groups}) gridShown(
  GridData data,
  GridViewConfig config, {
  String search = '',
  GridWords words = const GridWords(),
  DateTime? today,
}) {
  final day = today ?? DateTime.now();
  final filters = [
    for (final f in config.filters)
      if (f.complete)
        if (data.fieldById[f.field] case final field?)
          // One made for another type of column says nothing here.
          if (GridOp.of(field.type).contains(f.op)) (field, f),
  ];
  final terms = gridSearchTerms(search);
  if (terms.isEmpty) _searched[data] = null;
  var rows = [
    for (final r in data.rows)
      if (filters.isEmpty ||
          (config.matchAny
              ? filters.any((f) => gridMatches(f.$1, f.$2, r, words, day))
              : filters.every((f) => gridMatches(f.$1, f.$2, r, words, day))))
        if (terms.isEmpty || _hasAll(data, r, terms, words)) r,
  ];

  final groupBy = data.fieldById[config.group];
  final sorts = [
    for (final s in config.sorts)
      if (data.fieldById[s.field] case final f?) (f, s.descending),
  ];
  if (sorts.isNotEmpty) {
    final keyed = [
      for (final (i, r) in rows.indexed)
        (i, r, [for (final (f, _) in sorts) _sortKey(f, r[f], words)]),
    ];
    keyed.sort((a, b) {
      for (final (i, (_, descending)) in sorts.indexed) {
        final x = a.$3[i], y = b.$3[i];
        if (x == null && y == null) continue;
        final c = x == null
            ? -1
            : y == null
            ? 1
            : x.compareTo(y);
        if (c != 0) return descending ? -c : c;
      }
      return a.$1.compareTo(b.$1);
    });
    rows = [for (final k in keyed) k.$2];
  }
  if (groupBy == null) return (rows: rows, groups: null);

  final byKey = <String, List<GridRow>>{};
  for (final r in rows) {
    final v = r[groupBy];
    byKey.putIfAbsent(v == null ? '' : jsonEncode(v), () => []).add(r);
  }
  final groups = <(Comparable<Object>?, GridGroup)>[
    for (final MapEntry(:key, value: list) in byKey.entries)
      (
        _sortKey(groupBy, list.first[groupBy], words),
        GridGroup(
          key,
          key.isEmpty ? '(Empty)' : words.text(groupBy, list.first[groupBy]),
          groupBy.type == GridType.choice
              ? GridWords.choicesOf(groupBy, list.first[groupBy]).firstOrNull
              : null,
          list,
        ),
      ),
  ];
  final indexed = groups.indexed.toList()
    ..sort((a, b) {
      final x = a.$2.$1, y = b.$2.$1;
      final c = x == null
          ? (y == null ? 0 : -1)
          : y == null
          ? 1
          : x.compareTo(y);
      if (c == 0) return a.$1.compareTo(b.$1);
      return config.groupDescending ? -c : c;
    });
  final ordered = [for (final (_, (_, g)) in indexed) g];
  return (rows: [for (final g in ordered) ...g.rows], groups: ordered);
}

/// The words looked for: all of them are in each record found.
List<String> gridSearchTerms(String search) => [
  for (final t in search.toLowerCase().split(RegExp(r'\s+')))
    if (t.isNotEmpty) t,
];

/// Whether a cell shows one of [terms].
bool gridCellHas(GridField f, Object? v, List<String> terms, GridWords words) {
  if (v == null || terms.isEmpty || f.type == GridType.checkbox) return false;
  final text = words.text(f, v).toLowerCase();
  return terms.any(text.contains);
}

/// How many of [rows] were found by a column that isn't among [shown].
int gridFoundHidden(
  List<GridRow> rows,
  List<GridField> shown,
  List<String> terms,
  GridWords words, {
  required GridData data,
}) {
  if (terms.isEmpty) return 0;
  final ids = {for (final f in shown) f.id};
  final at = [
    for (final (i, f) in data.fields.indexed)
      if (ids.contains(f.id)) i,
  ];
  return rows.where((r) {
    final texts = _searchable(data, r, words);
    return !terms.every((t) => at.any((i) => texts[i].contains(t)));
  }).length;
}

/// The cells of [rows] that hold one of [terms]: record by record as they
/// show, each from left to right. With [each], only the first of a record.
List<(String, int)> gridFoundCells(
  List<GridRow> rows,
  List<GridField> shown,
  List<String> terms,
  GridWords words, {
  required GridData data,
  bool each = false,
}) {
  if (terms.isEmpty) return const [];
  final at = {for (final (i, f) in data.fields.indexed) f.id: i};
  final found = <(String, int)>[];
  for (final r in rows) {
    final texts = _searchable(data, r, words);
    for (final f in shown) {
      final text = texts[at[f.id]!];
      if (text.isEmpty || !terms.any(text.contains)) continue;
      found.add((r.rec, f.id));
      if (each) break;
    }
  }
  return found;
}

/// What the cells of the tables searched now say, so each letter typed
/// doesn't make the words of every cell again. Gone with the search, or
/// with the table.
final _searched = Expando<(GridWords, Map<GridRow, List<String>>)>();

/// The words of [r]'s cells in small letters, in the order of the columns
/// ('' for what isn't searched).
List<String> _searchable(GridData data, GridRow r, GridWords words) {
  var kept = _searched[data];
  if (kept == null || !identical(kept.$1, words)) {
    _searched[data] = kept = (words, Map.identity());
  }
  return kept.$2[r] ??= [
    for (final f in data.fields)
      if (r[f] case final v? when f.type != GridType.checkbox)
        words.text(f, v).toLowerCase()
      else
        '',
  ];
}

bool _hasAll(GridData data, GridRow r, List<String> terms, GridWords words) {
  final texts = _searchable(data, r, words);
  return terms.every((t) => texts.any((x) => x.contains(t)));
}
