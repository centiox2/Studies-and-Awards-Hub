import 'package:flutter/material.dart';

import '../../services/grid_tables.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import 'grid_editing.dart' show showGridNear;
import '../../l10n/words.dart';

/// Which day goes in a cell of [f]: a small calendar by the cell at [near],
/// or in a dialog of its own. [day] null empties the cell; [now] is this
/// moment, for a column that keeps the time too. Null: closed without
/// picking.
Future<({DateTime? day, bool now})?> showGridDay(
  BuildContext context,
  GridField f,
  DateTime? day, {
  Rect? near,
}) => near == null
    ? showAppDialog(
        context: context,
        builder: (_) => AppDialog(
          title: Text(f.name),
          contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
          content: SizedBox(
            width: 320,
            child: _DayPanel(field: f, day: day),
          ),
        ),
      )
    : showGridNear(
        context,
        near: near,
        width: 320,
        height: 450,
        builder: (_) => Padding(
          padding: const EdgeInsets.all(8),
          child: _DayPanel(field: f, day: day),
        ),
      );

class _DayPanel extends StatelessWidget {
  const _DayPanel({required this.field, required this.day});
  final GridField field;
  final DateTime? day;

  static final _first = DateTime(1900), _last = DateTime(2200);

  /// The years are being picked from: that's not the day yet.
  static bool _years(BuildContext context) {
    var found = false;
    void look(Element e) {
      if (e.widget is YearPicker) found = true;
      if (!found) e.visitChildren(look);
    }

    (context as Element).visitChildren(look);
    return found;
  }

  @override
  Widget build(BuildContext context) {
    final old = day;
    void pick(DateTime? day, {bool now = false}) =>
        Navigator.pop(context, (day: day, now: now));
    final time = field.type == GridType.datetime;
    return SingleChildScrollView(
      key: const ValueKey('grid-day'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CalendarDatePicker(
            initialDate:
                old == null || old.isBefore(_first) || old.isAfter(_last)
                ? null
                : old,
            firstDate: _first,
            lastDate: _last,
            onDateChanged: (d) {
              if (!_years(context)) pick(d);
            },
          ),
          Row(
            children: [
              TextButton(
                key: const ValueKey('grid-day-today'),
                onPressed: () => pick(DateTime.now(), now: true),
                child: Text(time ? 'Now' : 'Today'),
              ),
              const Spacer(),
              if (old != null)
                TextButton(
                  key: const ValueKey('grid-day-clear'),
                  onPressed: () => pick(null),
                  child: const TrText('Clear'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
