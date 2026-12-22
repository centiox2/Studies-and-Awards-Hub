import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/favourites_service.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';
import 'application_parts.dart';

/// The name column: always first and shown (Columns can't hide it).
const applicationsNameColumn = 'Student name';

/// Every application with every column, like the Airtable grid: sortable by
/// any column (tap its heading), scrolling sideways for the wide columns,
/// the columns shown and their order as arranged under Columns. Tap a row
/// for the details and history; while choosing, a tap chooses it.
/// Filtered by the page's filters (the same as the list's), shown above it.
class ApplicationsTable extends StatefulWidget {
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
  State<ApplicationsTable> createState() => _ApplicationsTableState();
}

class _Column {
  const _Column(this.label, this.width, this.sortKey, this.cell, this.copy);
  final String label;
  final double width;

  /// What the column sorts by (null: not sortable).
  final Comparable<Object>? Function(Application)? sortKey;
  final Widget Function(BuildContext, Application) cell;

  /// The cell as text, for Copy.
  final String Function(Application) copy;
}

String _date(DateTime? d) => d == null ? '' : DateFormat('d MMM y').format(d);

/// A date Excel and Sheets read as a date.
String _isoDate(DateTime? d) =>
    d == null ? '' : DateFormat('yyyy-MM-dd').format(d);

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

List<_Column> _shownColumns(ColumnLayout layout) {
  final all = _allColumns();
  final byLabel = {for (final c in all) c.label: c};
  return [
    for (final id in layout.visible([
      for (final c in all) c.label,
    ], pinned: applicationsNameColumn))
      byLabel[id]!,
  ];
}

/// The headings the table can show (the table's own order), for Columns.
List<String> applicationsTableColumns() => [
  for (final c in _allColumns()) c.label,
];

/// [chosen] as rows for Copy: the headings of the columns shown (as
/// arranged by [layout]), then a row each, in [chosen]'s order.
({List<String> headers, List<List<String>> rows}) applicationsTableCopy(
  List<Application> chosen, {
  ColumnLayout layout = ColumnLayout.standard,
}) {
  final columns = _shownColumns(layout);
  return (
    headers: [for (final c in columns) c.label],
    rows: [
      for (final a in chosen) [for (final c in columns) c.copy(a)],
    ],
  );
}

/// Airtable's order: by status (its groups), then the file's order.
List<Application> applicationsAirtableOrder(Iterable<Application> apps) =>
    [...apps]..sort((x, y) {
      final r = ApplicationRepository.statusRank(x.status)
          .compareTo(ApplicationRepository.statusRank(y.status));
      return r != 0 ? r : x.position.compareTo(y.position);
    });

class _ApplicationsTableState extends State<ApplicationsTable> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  /// The heading sorted by, and which way (null: Airtable's order).
  String? _sortColumn;
  bool _ascending = true;

  @override
  void initState() {
    super.initState();
    widget.order?.attach(ordered);
  }

  @override
  void didUpdateWidget(covariant ApplicationsTable old) {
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

  void _sortBy(String label) => setState(() {
    if (_sortColumn != label) {
      _sortColumn = label;
      _ascending = true;
    } else if (_ascending) {
      _ascending = false;
    } else {
      _sortColumn = null; // back to Airtable's order
    }
  });

  /// The applications in the order shown: Airtable's, or by the heading
  /// chosen; starred first when asked.
  List<Application> _sorted(List<_Column> columns) {
    var rows = applicationsAirtableOrder(widget.apps);
    final key = columns
        .where((c) => c.label == _sortColumn)
        .firstOrNull
        ?.sortKey;
    if (key != null) {
      // Stable, with empty cells always last.
      final indexed = rows.indexed.toList()
        ..sort((p, r) {
          final kp = key(p.$2), kr = key(r.$2);
          if (kp == null && kr == null) return p.$1.compareTo(r.$1);
          if (kp == null) return 1;
          if (kr == null) return -1;
          final c = _ascending ? kp.compareTo(kr) : kr.compareTo(kp);
          return c != 0 ? c : p.$1.compareTo(r.$1);
        });
      rows = [for (final e in indexed) e.$2];
    }
    if (widget.starredFirst) {
      rows = starredFirst(rows, widget.starred, (a) => a.key);
    }
    return rows;
  }

  /// The applications in the order the table shows them now.
  List<Application> ordered() => _sorted(_shownColumns(widget.layout));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = context.clarity;
    final muted = Dt.textMuted(theme);
    final scaler = MediaQuery.textScalerOf(context);
    final columns = _shownColumns(widget.layout);
    final choosing = widget.chosen != null;
    const numberWidth = 52.0;
    final starWidth = widget.stars ? 40.0 : 0.0;
    final width =
        numberWidth +
        starWidth +
        columns.fold<double>(0, (s, c) => s + c.width);
    final sortShown = columns.any((c) => c.label == _sortColumn);
    final rows = _sorted(columns);

    final toolbar = Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                rows.length == (widget.total ?? rows.length)
                    ? '${rows.length} rows'
                    : '${rows.length} of ${widget.total} rows',
                style: theme.textTheme.labelMedium?.copyWith(color: muted),
              ),
              if (sortShown)
                TextButton.icon(
                  onPressed: () => setState(() => _sortColumn = null),
                  icon: const Icon(Icons.sort, size: 16),
                  label: const Text('Airtable order'),
                ),
            ],
          ),
        ),
        if (widget.tools.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 8, children: widget.tools),
      ],
    );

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
          height: scaler.scale(24) + 20,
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
                  key: ValueKey('table-sort-${c.label}'),
                  onTap: c.sortKey == null ? null : () => _sortBy(c.label),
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

    final body = rows.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'No applications match.',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          )
        : Scrollbar(
            controller: _vertical,
            child: ListView.builder(
              controller: _vertical,
              itemExtent: scaler.scale(28) + 18,
              itemCount: rows.length,
              itemBuilder: (context, r) {
                final a = rows[r];
                final chosen = widget.chosen?.contains(a.key) ?? false;
                return Material(
                  key: ValueKey('applications-table-row-${a.key}'),
                  color: chosen ? colors.accentSoft : colors.surface,
                  child: InkWell(
                    onTap: choosing
                        ? () => widget.onChoose?.call(a)
                        : () => widget.onOpen(a),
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
                                  key: ValueKey(
                                    'applications-table-select-${a.key}',
                                  ),
                                  value: chosen,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (_) => widget.onChoose?.call(a),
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
                                  kind: FavouriteKind.application,
                                  id: a.key,
                                  what: a.student,
                                  size: 17,
                                ),
                              ),
                            ),
                          for (final c in columns)
                            cellBox(c.width, c.cell(context, a)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toolbar,
        const SizedBox(height: 10),
        Expanded(
          child: Container(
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
          ),
        ),
      ],
    );
  }
}
