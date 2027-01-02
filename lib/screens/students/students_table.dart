import 'package:flutter/material.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/favourites_service.dart';
import '../../services/students_service.dart';
import '../../widgets/sorted_table.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';
import '../../models/dates.dart';

/// The name column: always first and shown (Columns can't hide it).
const studentsNameColumn = 'Student name';

/// Student tracker as a grid, like Applications' Table: the students the
/// filters above leave, every column the signed-in person may see (as
/// arranged under Columns), sortable by any column (tap its heading),
/// scrolling both ways. Tap a row for the student; while choosing, a tap
/// chooses it.
class StudentsTable extends StatelessWidget {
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

  /// The height that shows [rows] rows without scrolling.
  static double heightFor(BuildContext context, int rows) =>
      SortedTable.heightFor(context, rows);

  @override
  Widget build(BuildContext context) {
    final now = today ?? DateTime.now();
    return SortedTable<Student>(
      key: const ValueKey('students-table'),
      listKey: const ValueKey('students-table-rows'),
      columns: sortedTableColumns(
        _allColumns(
          data,
          students,
          showContact: showContact,
          today: midnightOf(now),
        ),
        layout,
        pinned: studentsNameColumn,
      ),
      rows: students,
      idOf: (s) => s.id,
      sortKeyOf: (label) => ValueKey('students-table-sort-$label'),
      rowKeyOf: (s) => ValueKey('students-table-row-${s.id}'),
      selectKeyOf: (s) => ValueKey('students-table-select-${s.id}'),
      onOpen: onOpen,
      chosen: chosen,
      onChoose: onChoose,
      starred: starred,
      starredFirst: starredFirst,
      star: !stars
          ? null
          : (s) => StarButton(
              kind: FavouriteKind.client,
              id: s.id,
              what: s.name,
              size: 17,
            ),
      order: order,
    );
  }
}

typedef _Column = SortedColumn<Student>;

final _day = Dates.dayMonthYear;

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
              ? dateKey(s.date(col.name)!)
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
  return sortedTableCopy(
    sortedTableColumns(all, layout, pinned: studentsNameColumn),
    chosen,
  );
}
