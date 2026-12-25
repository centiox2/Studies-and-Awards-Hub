import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import 'grid_editing.dart' show gridSay;

/// One of the totals of the cells picked: as it reads, and the plain
/// number to copy.
typedef GridTotal = ({String key, String label, String text, String plain});

/// What the picked cells of [rows] and [fields] come to: how many hold
/// something and, when there are numbers of one kind, their sum, average,
/// least and most. [mixed]: there are numbers, but of different kinds.
({List<GridTotal> totals, int cells, bool mixed}) gridTotals(
  List<GridRow> rows,
  List<GridField> fields,
  GridWords words,
) {
  var filled = 0;
  final numbers = <num>[];
  final kinds = <String>{};
  GridField? as;
  for (final f in fields) {
    for (final r in rows) {
      final v = r[f];
      if (v == null || v == false || v is List && v.isEmpty) continue;
      filled++;
      if (v is! num || !f.type.isNumber) continue;
      numbers.add(v);
      if (as == f) continue;
      // Shillings and dollars don't add up.
      kinds.add(f.type == GridType.money ? 'money ${f.currency}' : '');
      if (as == null || (f.precision ?? 0) > (as.precision ?? 0)) as = f;
    }
  }
  final count = NumberFormat.decimalPattern('en').format(filled);
  final totals = <GridTotal>[
    (key: 'count', label: 'Count', text: count, plain: '$filled'),
  ];
  if (as != null && kinds.length == 1) {
    final sum = numbers.fold<num>(0, (a, b) => a + b);
    void add(String key, String label, num v, [GridField? to]) {
      // Adding cents leaves crumbs (0.1 + 0.2).
      final n = num.parse(v.toStringAsFixed(6));
      totals.add((
        key: key,
        label: label,
        text: words.text(to ?? as!, n),
        plain: n == n.roundToDouble() ? '${n.round()}' : '$n',
      ));
    }

    add('sum', 'Sum', sum);
    add(
      'average',
      'Average',
      sum / numbers.length,
      // Between whole numbers: 2.5 isn't 3.
      GridField(
        id: as.id,
        name: as.name,
        type: as.type,
        options: {...as.options, 'precision': math.max(as.precision ?? 0, 2)},
      ),
    );
    add('min', 'Min', numbers.reduce(math.min));
    add('max', 'Max', numbers.reduce(math.max));
  }
  return (
    totals: totals,
    cells: rows.length * fields.length,
    mixed: kinds.length > 1,
  );
}

/// The totals of the cells picked, at the end of the line under the sheet
/// ([footer]), or in its place where there's no room for both. A click
/// copies one.
class GridTotalsBar extends StatefulWidget {
  const GridTotalsBar({
    super.key,
    required this.rows,
    required this.top,
    required this.bottom,
    required this.fields,
    required this.words,
    required this.footer,
  });

  /// The records as they show; those from [top] to [bottom] are picked.
  final List<GridRow> rows;
  final int top;
  final int bottom;
  final List<GridField> fields;
  final GridWords words;
  final Widget footer;

  @override
  State<GridTotalsBar> createState() => _GridTotalsBarState();
}

class _GridTotalsBarState extends State<GridTotalsBar> {
  late var _now = _work();

  ({List<GridTotal> totals, int cells, bool mixed}) _work() => gridTotals(
    widget.rows.sublist(widget.top, widget.bottom + 1),
    widget.fields,
    widget.words,
  );

  @override
  void didUpdateWidget(GridTotalsBar old) {
    super.didUpdateWidget(old);
    if (!identical(old.rows, widget.rows) ||
        old.top != widget.top ||
        old.bottom != widget.bottom ||
        !identical(old.words, widget.words) ||
        !listEquals(old.fields, widget.fields)) {
      _now = _work();
    }
  }

  void _copy(GridTotal t) {
    Clipboard.setData(ClipboardData(text: t.plain));
    gridSay(context, '${t.label} copied: ${t.plain}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final small = Dt.tab(theme.textTheme.bodySmall!);
    final number = NumberFormat.decimalPattern('en');
    final totals = Wrap(
      key: const ValueKey('grid-totals'),
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_now.mixed)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'Different kinds of numbers aren’t added up',
              style: small.copyWith(color: c.textMuted),
            ),
          ),
        for (final t in _now.totals)
          Tooltip(
            message: t.key == 'count'
                ? '${t.text} of the ${number.format(_now.cells)} cells picked '
                      'hold something. Click to copy'
                : 'Click to copy',
            child: TextButton(
              key: ValueKey('grid-total-${t.key}'),
              onPressed: () => _copy(t),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
              ),
              child: Text.rich(
                TextSpan(
                  text: '${t.label}  ',
                  style: small.copyWith(color: c.textMuted),
                  children: [
                    TextSpan(
                      text: t.text,
                      style: TextStyle(
                        color: c.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final room = MediaQuery.textScalerOf(context).scale(1000);
        if (box.maxWidth < room) {
          return Align(
            alignment: AlignmentDirectional.centerEnd,
            child: totals,
          );
        }
        return Row(
          children: [
            Expanded(child: widget.footer),
            const SizedBox(width: 12),
            totals,
          ],
        );
      },
    );
  }
}
