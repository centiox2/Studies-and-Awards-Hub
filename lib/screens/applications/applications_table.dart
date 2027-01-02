import 'package:flutter/material.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/favourites_service.dart';
import '../../widgets/sorted_table.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';
import 'application_parts.dart';
import '../../models/dates.dart';

/// The name column: always first and shown (Columns can't hide it).
const applicationsNameColumn = 'Student name';

/// Every application with every column, like the Airtable grid: sortable by
/// any column (tap its heading), scrolling sideways for the wide columns,
/// the columns shown and their order as arranged under Columns. Tap a row
/// for the details and history; while choosing, a tap chooses it.
/// Filtered by the page's filters (the same as the list's), shown above it.
class ApplicationsTable extends StatelessWidget {
  const ApplicationsTable({
    super.key,
    required this.apps,
    required this.onOpen,
    this.total,
    this.layout = ColumnLayout.standard,
    this.tools = const [],
    this.chosen,
    this.onChoose,
    this.starred = const {},
    this.starredFirst = false,
    this.stars = false,
    this.order,
  });

  /// Answers with the rows in the order shown, for the page's Copy.
  final TableOrder<Application>? order;

  /// The applications the filters let through.
  final List<Application> apps;
  final ValueChanged<Application> onOpen;

  /// How many there are before filtering (null: [apps] is all of them).
  final int? total;

  /// Which columns show, in what order.
  final ColumnLayout layout;

  /// Buttons at the right of the line over the table (Columns, Select).
  final List<Widget> tools;

  /// The applications chosen, by key (null: not choosing).
  final Set<String>? chosen;
  final ValueChanged<Application>? onChoose;

  /// The starred applications' keys; with [starredFirst] they come first
  /// (after any heading's sort).
  final Set<String> starred;
  final bool starredFirst;

  /// A star on each row (stars can be kept).
  final bool stars;

  @override
  Widget build(BuildContext context) => SortedTable<Application>(
    columns: _shownColumns(layout),
    rows: applicationsAirtableOrder(apps),
    idOf: (a) => a.key,
    sortKeyOf: (label) => ValueKey('table-sort-$label'),
    rowKeyOf: (a) => ValueKey('applications-table-row-${a.key}'),
    selectKeyOf: (a) => ValueKey('applications-table-select-${a.key}'),
    onOpen: onOpen,
    empty: 'No applications match.',
    above: _toolbar,
    chosen: chosen,
    onChoose: onChoose,
    starred: starred,
    starredFirst: starredFirst,
    star: !stars
        ? null
        : (a) => StarButton(
            kind: FavouriteKind.application,
            id: a.key,
            what: a.student,
            size: 17,
          ),
    order: order,
  );

  Widget _toolbar(BuildContext context, int rows, VoidCallback? unsort) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                rows == (total ?? rows) ? '$rows rows' : '$rows of $total rows',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: Dt.textMuted(theme),
                ),
              ),
              if (unsort != null)
                TextButton.icon(
                  onPressed: unsort,
                  icon: const Icon(Icons.sort, size: 16),
                  label: const Text('Airtable order'),
                ),
            ],
          ),
        ),
        if (tools.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: tools),
      ],
    );
  }
}

typedef _Column = SortedColumn<Application>;

String _date(DateTime? d) => d == null ? '' : Dates.dayMonthYear.format(d);

/// A date Excel and Sheets read as a date.
String _isoDate(DateTime? d) => d == null ? '' : dateKey(d);

Comparable<Object>? _dateKey(DateTime? d) => d?.millisecondsSinceEpoch;

Comparable<Object>? _text(String s) => s.isEmpty ? null : s.toLowerCase();

/// Every column, in the table's own order.
List<_Column> _allColumns() {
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
  Widget tag(String s, (Color, Color) colors) => Align(
    alignment: Alignment.centerLeft,
    child: TagChip(s, colors, dense: true),
  );

  return [
    _Column(
      applicationsNameColumn,
      210,
      (a) => _text(a.student),
      (c, a) => Text(
        a.student,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: applicationNameStyle(Theme.of(c)),
      ),
      (a) => a.student,
    ),
    _Column(
      'RTO name',
      170,
      (a) => _text(a.rto),
      (c, a) => tag(a.rto, AirtableTags.rto(a.rto)),
      (a) => a.rto,
    ),
    _Column(
      'Country',
      120,
      (a) => _text(a.country),
      (c, a) => tag(a.country, AirtableTags.country(a.country)),
      (a) => a.country,
    ),
    _Column(
      'Doc submit date',
      118,
      (a) => _dateKey(a.docDate),
      (c, a) => text(_date(a.docDate)),
      (a) => _isoDate(a.docDate),
    ),
    _Column(
      'App submitted date',
      118,
      (a) => _dateKey(a.appDate),
      (c, a) => text(_date(a.appDate)),
      (a) => _isoDate(a.appDate),
    ),
    _Column(
      'Offer letter received date',
      118,
      (a) => _dateKey(a.offerDate),
      (c, a) => text(_date(a.offerDate)),
      (a) => _isoDate(a.offerDate),
    ),
    _Column(
      'COE / CAS issue date',
      118,
      (a) => _dateKey(a.coeDate),
      (c, a) => text(_date(a.coeDate)),
      (a) => _isoDate(a.coeDate),
    ),
    _Column(
      'Status',
      240,
      (a) => ApplicationRepository.statusRank(a.status),
      (c, a) => tag(a.status, AirtableTags.status(a.status)),
      (a) => a.status,
    ),
    _Column(
      'Assignee',
      110,
      (a) => _text(a.assignee),
      (c, a) => tag(a.assignee, AirtableTags.assignee(a.assignee)),
      (a) => a.assignee,
    ),
    _Column(
      'To do list',
      380,
      (a) => _text(a.todo),
      (c, a) => text(a.todo.replaceAll(RegExp(r'\s*\n\s*'), ' · '), lines: 2),
      (a) => a.todo,
    ),
    _Column(
      'Follow up update',
      240,
      (a) => _text(a.followUp),
      (c, a) => text(a.followUp, lines: 2, muted: true),
      (a) => a.followUp,
    ),
  ];
}

List<_Column> _shownColumns(ColumnLayout layout) =>
    sortedTableColumns(_allColumns(), layout, pinned: applicationsNameColumn);

/// The headings the table can show (the table's own order), for Columns.
List<String> applicationsTableColumns() => [
  for (final c in _allColumns()) c.label,
];

/// [chosen] as rows for Copy: the headings of the columns shown (as
/// arranged by [layout]), then a row each, in [chosen]'s order.
({List<String> headers, List<List<String>> rows}) applicationsTableCopy(
  List<Application> chosen, {
  ColumnLayout layout = ColumnLayout.standard,
}) => sortedTableCopy(_shownColumns(layout), chosen);

/// Airtable's order: by status (its groups), then the file's order.
List<Application> applicationsAirtableOrder(Iterable<Application> apps) =>
    [...apps]..sort((x, y) {
      final r = ApplicationRepository.statusRank(x.status)
          .compareTo(ApplicationRepository.statusRank(y.status));
      return r != 0 ? r : x.position.compareTo(y.position);
    });
