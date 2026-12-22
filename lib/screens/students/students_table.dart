import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/favourites_service.dart';
import '../../services/students_service.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';

/// The name column: always first and shown (Columns can't hide it).
const studentsNameColumn = 'Student name';

/// Student tracker as a grid, like Applications' Table: the students the
/// filters above leave, every column the signed-in person may see (as
/// arranged under Columns), sortable by any column (tap its heading),
/// scrolling both ways. Tap a row for the student; while choosing, a tap
/// chooses it.
class StudentsTable extends StatefulWidget {
  const StudentsTable({
    super.key,
    required this.students,
    required this.data,
    required this.showContact,
    required this.onOpen,
    this.today,
    this.layout = ColumnLayout.standard,
    this.chosen,
    this.onChoose,
    this.starred = const {},
    this.starredFirst = false,
    this.stars = false,
    this.order,
  });

  /// Answers with the rows in the order shown, for the page's Copy.
  final TableOrder<Student>? order;

  /// In the order chosen above (Sort by); a heading sorts on top of it.
  final List<Student> students;
  final StudentsData data;
  final bool showContact;
  final ValueChanged<Student> onOpen;

  /// For tests: what "today" is for the 30-day flag.
  final DateTime? today;

  /// Which columns show, in what order.
  final ColumnLayout layout;

  /// The students chosen (null: not choosing): a box on each row.
  final Set<String>? chosen;
  final ValueChanged<Student>? onChoose;

  /// The starred students' ids; with [starredFirst] they come first
  /// (after any heading's sort).
  final Set<String> starred;
  final bool starredFirst;

  /// A star on each row (stars can be kept).
  final bool stars;

  static double _rowHeight(TextScaler s) => s.scale(28) + 18;
  static double _headerHeight(TextScaler s) => s.scale(24) + 20;

  /// The height that shows [rows] rows without scrolling (the heading, the
  /// rows, the sideways scrollbar and the edges).
  static double heightFor(BuildContext context, int rows) {
    final s = MediaQuery.textScalerOf(context);
    return _headerHeight(s) + rows * _rowHeight(s) + 14;
  }

  @override
  State<StudentsTable> createState() => _StudentsTableState();
}

class _Column {
  const _Column(this.label, this.width, this.sortKey, this.cell, this.copy);
  final String label;
  final double width;
  final Comparable<Object>? Function(Student) sortKey;
  final Widget Function(BuildContext, Student) cell;

  /// The cell as text, for Copy.
  final String Function(Student) copy;
}

final _day = DateFormat('d MMM y');
final _isoDay = DateFormat('yyyy-MM-dd');

Comparable<Object>? _text(String s) => s.isEmpty ? null : s.toLowerCase();

/// Every column the table can show for [students], in the table's own
/// order.
List<_Column> _allColumns(
  StudentsData data,
  List<Student> students, {
  required bool showContact,
  required DateTime today,
}) {
  (Color, Color) colour(String column, String value) =>
      AirtableTags.named(data.columnByName[column]?.choices[value], value);
  Widget text(String s, {int lines = 1, bool muted = false}) => Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return Text(
        s,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: muted ? Dt.textMuted(theme) : theme.colorScheme.onSurface,
        ),
      );
    },
  );
  Widget tag(String column, String s, {String? shown}) => s.isEmpty
      ? const SizedBox()
      : Align(
          alignment: Alignment.centerLeft,
          child: TagChip(shown ?? s, colour(column, s), dense: true),
        );
  bool sees(Student s, String column) => s.full || data.shared.contains(column);
  String contact(Student s) => s.unassigned
      ? ''
      : s.finished
      ? 'Finished'
      : s.visa
      ? '${s.contactName} · visa'
      : s.contactName;

  final anyFull = students.any((s) => s.full);
  final extra = [
    for (final col in data.columns)
      if (!Student.basic.contains(col.name) &&
          !col.isNotes &&
          (data.shared.contains(col.name) || anyFull))
        col,
  ];
  final notes = data.columns.any(
    (c) => c.isNotes && (data.shared.contains(c.name) || anyFull),
  );

  return [
    _Column(
      studentsNameColumn,
      210,
      (s) => _text(s.name),
      (c, s) => Text(
        s.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(c).textTheme.bodyMedium
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
      (s) => s.name,
    ),
    _Column(
      'Status',
      220,
      (s) =>
          s.status.isEmpty ? null : '${s.stage.index}${s.status.toLowerCase()}',
      (c, s) => tag(Student.statusColumn, s.status),
      (s) => s.status,
    ),
    _Column(
      'Department',
      150,
      (s) => _text(s.department),
      (c, s) => tag(Student.departmentColumn, s.department),
      (s) => s.department,
    ),
    if (showContact)
      _Column(
        'Contact person',
        140,
        (s) => s.unassigned || s.finished ? null : _text(s.contactName),
        (c, s) => s.unassigned
            ? text('No contact person', muted: true)
            : s.finished
            ? text('Finished', muted: true)
            : tag(Student.contactColumn, s.poc, shown: contact(s)),
        contact,
      ),
    if (notes)
      _Column(
        'Latest note',
        360,
        (s) => s.noteDate?.millisecondsSinceEpoch,
        (c, s) => Row(
          children: [
            if (data.quiet(s, today)) ...[
              Tooltip(
                message: 'No note in $studentFollowUpDays days',
                child: Icon(
                  Icons.schedule,
                  key: ValueKey('students-table-quiet-${s.id}'),
                  size: 15,
                  color: c.clarity.warningFg,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(child: text(s.latestNote, lines: 2, muted: true)),
          ],
        ),
        (s) => s.latestNote,
      ),
    for (final col in extra)
      if (col.isDate)
        _Column(
          col.name,
          118,
          (s) => sees(s, col.name)
              ? s.date(col.name)?.millisecondsSinceEpoch
              : null,
          (c, s) => text(
            sees(s, col.name) && s.date(col.name) != null
                ? _day.format(s.date(col.name)!)
                : '',
          ),
          // A date Excel and Sheets read as a date.
          (s) => sees(s, col.name) && s.date(col.name) != null
              ? _isoDay.format(s.date(col.name)!)
              : '',
        )
      else if (col.isCheck)
        _Column(
          col.name,
          96,
          (s) => sees(s, col.name) && s.checked(col.name) ? 0 : null,
          (c, s) => sees(s, col.name) && s.checked(col.name)
              ? const Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(Icons.check, size: 16),
                )
              : const SizedBox(),
          (s) => sees(s, col.name) && s.checked(col.name) ? 'Yes' : '',
        )
      else
        _Column(
          col.name,
          170,
          (s) => sees(s, col.name) ? _text(s.text(col.name)) : null,
          (c, s) => col.choices.isNotEmpty && sees(s, col.name)
              ? tag(col.name, s.text(col.name))
              : text(sees(s, col.name) ? s.text(col.name) : '', lines: 2),
          (s) => sees(s, col.name) ? s.text(col.name) : '',
        ),
  ];
}

/// The headings the table can show for [students] (the table's own
/// order), for Columns.
List<String> studentsTableColumns(
  StudentsData data,
  List<Student> students, {
  required bool showContact,
}) => [
  for (final c in _allColumns(
    data,
    students,
    showContact: showContact,
    today: DateTime.now(),
  ))
    c.label,
];

/// [chosen] as rows for Copy: the headings of the columns shown (as
/// arranged by [layout]), then a row each, in [chosen]'s order. [shown]
/// is everything the table lists (it decides which columns there are).
({List<String> headers, List<List<String>> rows}) studentsTableCopy(
  StudentsData data, {
  required List<Student> shown,
  required List<Student> chosen,
  required bool showContact,
  ColumnLayout layout = ColumnLayout.standard,
}) {
  final all = _allColumns(
    data,
    shown,
    showContact: showContact,
    today: DateTime.now(),
  );
  final byLabel = {for (final c in all) c.label: c};
  final columns = [
    for (final id in layout.visible([
      for (final c in all) c.label,
    ], pinned: studentsNameColumn))
      byLabel[id]!,
  ];
  return (
    headers: [for (final c in columns) c.label],
    rows: [
      for (final s in chosen) [for (final c in columns) c.copy(s)],
    ],
  );
}

class _StudentsTableState extends State<StudentsTable> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  /// The heading sorted by, and which way (null: the order above).
  String? _sortColumn;
  bool _ascending = true;

  @override
  void initState() {
    super.initState();
    widget.order?.attach(ordered);
  }

  @override
  void didUpdateWidget(covariant StudentsTable old) {
    super.didUpdateWidget(old);
    if (old.order != widget.order) {
      old.order?.detach(ordered);
      widget.order?.attach(ordered);
    }
  }

  @override
  void dispose() {
    widget.order?.detach(ordered);
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  /// [StudentsTable.students] in the order the table shows them: by the
  /// heading chosen, then starred first when asked.
  List<Student> _sorted(List<_Column> columns) {
    var rows = [...widget.students];
    final sorted = columns.where((c) => c.label == _sortColumn).firstOrNull;
    if (sorted != null) {
      // Stable, with empty cells always last.
      final indexed = rows.indexed.toList()
        ..sort((p, r) {
          final kp = sorted.sortKey(p.$2), kr = sorted.sortKey(r.$2);
          if (kp == null && kr == null) return p.$1.compareTo(r.$1);
          if (kp == null) return 1;
          if (kr == null) return -1;
          final c = _ascending ? kp.compareTo(kr) : kr.compareTo(kp);
          return c != 0 ? c : p.$1.compareTo(r.$1);
        });
      rows = [for (final e in indexed) e.$2];
    }
    if (widget.starredFirst) {
      rows = starredFirst(rows, widget.starred, (s) => s.id);
    }
    return rows;
  }

  /// The students in the order the table shows them now.
  List<Student> ordered() => _sorted(_shownColumns());

  /// The columns shown, as arranged under Columns.
  List<_Column> _shownColumns() {
    final now = widget.today ?? DateTime.now();
    final all = _allColumns(
      widget.data,
      widget.students,
      showContact: widget.showContact,
      today: DateTime(now.year, now.month, now.day),
    );
    final byLabel = {for (final c in all) c.label: c};
    return [
      for (final id in widget.layout.visible([
        for (final c in all) c.label,
      ], pinned: studentsNameColumn))
        byLabel[id]!,
    ];
  }

  void _sortBy(String label) => setState(() {
    if (_sortColumn != label) {
      _sortColumn = label;
      _ascending = true;
    } else if (_ascending) {
      _ascending = false;
    } else {
      _sortColumn = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = context.clarity;
    final muted = Dt.textMuted(theme);
    final scaler = MediaQuery.textScalerOf(context);
    final columns = _shownColumns();
    final choosing = widget.chosen != null;
    // The row number, or the box that chooses it.
    const numberWidth = 52.0;
    final starWidth = widget.stars ? 40.0 : 0.0;
    final width =
        numberWidth +
        starWidth +
        columns.fold<double>(0, (s, c) => s + c.width);

    final rows = _sorted(columns);

    Widget cellBox(double w, Widget child) => SizedBox(
      width: w,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    );

    final header = Material(
      color: colors.neutralBg,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: SizedBox(
          height: StudentsTable._headerHeight(scaler),
          child: Row(
            children: [
              cellBox(
                numberWidth,
                choosing
                    ? const SizedBox()
                    : Text(
                        '#',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                        ),
                      ),
              ),
              if (widget.stars)
                SizedBox(
                  width: starWidth,
                  child: Icon(Icons.star_border, size: 15, color: muted),
                ),
              for (final c in columns)
                InkWell(
                  key: ValueKey('students-table-sort-${c.label}'),
                  onTap: () => _sortBy(c.label),
                  child: Ink(
                    color: _sortColumn == c.label ? colors.accentSoft : null,
                    child: cellBox(
                      c.width,
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              c.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (_sortColumn == c.label)
                            Icon(
                              _ascending
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward,
                              size: 13,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final body = Scrollbar(
      controller: _vertical,
      child: ListView.builder(
        key: const ValueKey('students-table-rows'),
        controller: _vertical,
        itemExtent: StudentsTable._rowHeight(scaler),
        itemCount: rows.length,
        itemBuilder: (context, r) {
          final s = rows[r];
          final chosen = widget.chosen?.contains(s.id) ?? false;
          return Material(
            key: ValueKey('students-table-row-${s.id}'),
            color: chosen ? colors.accentSoft : colors.surface,
            child: InkWell(
              onTap: choosing
                  ? () => widget.onChoose?.call(s)
                  : () => widget.onOpen(s),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: colors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    if (choosing)
                      SizedBox(
                        width: numberWidth,
                        child: Center(
                          child: Checkbox(
                            key: ValueKey('students-table-select-${s.id}'),
                            value: chosen,
                            visualDensity: VisualDensity.compact,
                            onChanged: (_) => widget.onChoose?.call(s),
                          ),
                        ),
                      )
                    else
                      cellBox(
                        numberWidth,
                        Text(
                          '${r + 1}',
                          style: Dt.tab(theme.textTheme.labelSmall!)
                              .copyWith(color: muted),
                        ),
                      ),
                    if (widget.stars)
                      SizedBox(
                        width: starWidth,
                        child: Center(
                          child: StarButton(
                            kind: FavouriteKind.client,
                            id: s.id,
                            what: s.name,
                            size: 17,
                          ),
                        ),
                      ),
                    for (final c in columns)
                      cellBox(c.width, c.cell(context, s)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    return Container(
      key: const ValueKey('students-table'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Scrollbar(
        controller: _horizontal,
        thumbVisibility: true,
        notificationPredicate: (n) => n.depth == 0,
        child: SingleChildScrollView(
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              children: [
                header,
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
