import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/students_service.dart';

/// Student tracker as a grid, like Applications' Table: the students the
/// filters above leave, every column the signed-in person may see,
/// sortable by any column (tap its heading), scrolling both ways. Tap a
/// row for the student.
class StudentsTable extends StatefulWidget {
  const StudentsTable({
    super.key,
    required this.students,
    required this.data,
    required this.showContact,
    required this.onOpen,
    this.today,
  });

  /// In the order chosen above (Sort by); a heading sorts on top of it.
  final List<Student> students;
  final StudentsData data;
  final bool showContact;
  final ValueChanged<Student> onOpen;

  /// For tests: what "today" is for the 30-day flag.
  final DateTime? today;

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
  const _Column(this.label, this.width, this.sortKey, this.cell);
  final String label;
  final double width;
  final Comparable<Object>? Function(Student) sortKey;
  final Widget Function(BuildContext, Student) cell;
}

class _StudentsTableState extends State<StudentsTable> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  /// The heading sorted by, and which way (null: the order above).
  String? _sortColumn;
  bool _ascending = true;

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  static final _day = DateFormat('d MMM y');

  static Comparable<Object>? _text(String s) =>
      s.isEmpty ? null : s.toLowerCase();

  List<_Column> _columns(DateTime today) {
    final data = widget.data;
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
    bool sees(Student s, String column) =>
        s.full || data.shared.contains(column);

    final extra = [
      for (final col in data.columns)
        if (!Student.basic.contains(col.name) &&
            !col.isNotes &&
            (data.shared.contains(col.name) ||
                widget.students.any((s) => s.full)))
          col,
    ];
    final notes = data.columns.any(
      (c) =>
          c.isNotes &&
          (data.shared.contains(c.name) || widget.students.any((s) => s.full)),
    );

    return [
      _Column(
        'Student name',
        210,
        (s) => _text(s.name),
        (c, s) => Text(
          s.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(c).textTheme.bodyMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      _Column(
        'Status',
        220,
        (s) => s.status.isEmpty
            ? null
            : '${s.stage.index}${s.status.toLowerCase()}',
        (c, s) => tag(Student.statusColumn, s.status),
      ),
      _Column(
        'Department',
        150,
        (s) => _text(s.department),
        (c, s) => tag(Student.departmentColumn, s.department),
      ),
      if (widget.showContact)
        _Column(
          'Contact person',
          140,
          (s) => s.unassigned || s.finished ? null : _text(s.contactName),
          (c, s) => s.unassigned
              ? text('No contact person', muted: true)
              : s.finished
              ? text('Finished', muted: true)
              : tag(
                  Student.contactColumn,
                  s.poc,
                  shown: s.visa ? '${s.contactName} · visa' : s.contactName,
                ),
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
          )
        else
          _Column(
            col.name,
            170,
            (s) => sees(s, col.name) ? _text(s.text(col.name)) : null,
            (c, s) => col.choices.isNotEmpty && sees(s, col.name)
                ? tag(col.name, s.text(col.name))
                : text(sees(s, col.name) ? s.text(col.name) : '', lines: 2),
          ),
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
    final now = widget.today ?? DateTime.now();
    final columns = _columns(DateTime(now.year, now.month, now.day));
    const numberWidth = 52.0;
    final width = numberWidth + columns.fold<double>(0, (s, c) => s + c.width);

    final rows = [...widget.students];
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
      rows
        ..clear()
        ..addAll(indexed.map((e) => e.$2));
    }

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
                Text(
                  '#',
                  style: theme.textTheme.labelSmall?.copyWith(color: muted),
                ),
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
          return Material(
            key: ValueKey('students-table-row-${s.id}'),
            color: colors.surface,
            child: InkWell(
              onTap: () => widget.onOpen(s),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: colors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    cellBox(
                      numberWidth,
                      Text(
                        '${r + 1}',
                        style: Dt.tab(theme.textTheme.labelSmall!)
                            .copyWith(color: muted),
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
