import 'package:intl/intl.dart';

import 'grid_tables.dart';
import 'grid_view_config.dart';

/// What can be said about a whole column under the sheet, as in Airtable's
/// summary bar.
enum GridSum {
  filled('Filled'),
  empty('Empty'),
  percentFilled('Percent filled'),
  ticked('Ticked'),
  unticked('Unticked'),
  percentTicked('Percent ticked'),
  sum('Sum'),
  average('Average'),
  min('Min'),
  max('Max'),
  earliest('Earliest date'),
  latest('Latest date');

  const GridSum(this.label);
  final String label;

  /// What can be said of a [type] of column.
  static List<GridSum> of(GridType type) => switch (type) {
    GridType.checkbox => const [ticked, unticked, percentTicked],
    GridType.number || GridType.money => const [
      sum,
      average,
      min,
      max,
      filled,
      empty,
      percentFilled,
    ],
    GridType.date ||
    GridType.datetime => const [earliest, latest, filled, empty, percentFilled],
    _ => const [filled, empty, percentFilled],
  };

  static GridSum? named(Object? name) =>
      values.where((s) => s.name == name).firstOrNull;
}

final _count = NumberFormat.decimalPattern('en');

/// [sum] of column [f] over [rows], as it reads on screen.
String gridSummary(
  GridSum sum,
  GridField f,
  List<GridRow> rows,
  GridWords words,
) {
  final values = [
    for (final r in rows)
      if (r[f] case final v? when v != false) v,
  ];
  String share(int n) =>
      rows.isEmpty ? '0%' : '${(n * 100 / rows.length).round()}%';
  switch (sum) {
    case GridSum.filled || GridSum.ticked:
      return _count.format(values.length);
    case GridSum.empty || GridSum.unticked:
      return _count.format(rows.length - values.length);
    case GridSum.percentFilled || GridSum.percentTicked:
      return share(values.length);
    case GridSum.sum || GridSum.average || GridSum.min || GridSum.max:
      final numbers = values.whereType<num>().toList();
      if (numbers.isEmpty) return sum == GridSum.sum ? words.text(f, 0) : '—';
      final total = numbers.fold<num>(0, (a, b) => a + b);
      return words.text(f, switch (sum) {
        // Adding cents leaves crumbs (0.1 + 0.2).
        GridSum.sum => num.parse(total.toStringAsFixed(6)),
        GridSum.average => total / numbers.length,
        GridSum.min => numbers.reduce((a, b) => a < b ? a : b),
        _ => numbers.reduce((a, b) => a > b ? a : b),
      });
    case GridSum.earliest || GridSum.latest:
      if (values.isEmpty) return '—';
      final dates = [for (final v in values) '$v']..sort();
      return words.text(f, sum == GridSum.earliest ? dates.first : dates.last);
  }
}
