import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../models/daily_report.dart' show dateKey;
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show quietOutline;
import 'grid_cells.dart';
import 'grid_editing.dart' show gridTouch;
import '../../l10n/words.dart';

final _monthTitle = DateFormat('MMMM y');
final _weekday = DateFormat('EEE');
final _dayTitle = DateFormat('EEEE d MMMM y');
final _clock = DateFormat('h:mm a');

/// The day of a date or time cell, in local time.
DateTime? gridCellDay(GridField f, Object? v) {
  final k = gridDay(f, v);
  return k == null ? null : DateTime(k ~/ 10000, k ~/ 100 % 100, k % 100);
}

/// [rows] by the day [by] says, a day's in order of time where there is
/// one; those without a date apart.
({Map<DateTime, List<GridRow>> days, List<GridRow> none}) gridByDay(
  GridField by,
  List<GridRow> rows,
) {
  final days = <DateTime, List<GridRow>>{};
  final none = <GridRow>[];
  for (final r in rows) {
    final d = gridCellDay(by, r[by]);
    d == null ? none.add(r) : (days[d] ??= []).add(r);
  }
  if (by.type == GridType.datetime) {
    for (final l in days.values) {
      final at = {for (final r in l) r: DateTime.parse('${r[by]}')};
      final place = {for (final (i, r) in l.indexed) r: i};
      l.sort((a, b) {
        final t = at[a]!.compareTo(at[b]!);
        return t != 0 ? t : place[a]!.compareTo(place[b]!);
      });
    }
  }
  return (days: days, none: none);
}

/// A new record's cell for [day]: a time column starts at 9 in the morning.
Object gridOnDay(GridField by, DateTime day) => by.type == GridType.datetime
    ? gridTimeCell(DateTime(day.year, day.month, day.day, 9))
    : gridDayCell(day);

/// The cell of a record moved to [day]: one with a time keeps it.
Object gridMoved(GridField by, Object? was, DateTime day) {
  final old = by.type == GridType.datetime
      ? DateTime.tryParse('$was')?.toLocal()
      : null;
  return old == null
      ? gridOnDay(by, day)
      : gridTimeCell(
          DateTime(
            day.year,
            day.month,
            day.day,
            old.hour,
            old.minute,
            old.second,
          ),
        );
}

/// The days a month's calendar shows, from Sunday as in Airtable.
List<DateTime> gridMonthDays(DateTime month) {
  final first = DateTime(month.year, month.month);
  final last = DateTime(month.year, month.month + 1, 0);
  final before = first.weekday % 7;
  final days = before + last.day + (6 - last.weekday % 7);
  return [
    for (var i = 0; i < days; i++)
      DateTime(month.year, month.month, 1 - before + i),
  ];
}

/// The table's records on the days of a month, Sunday first. Wide: a
/// calendar that fills the space, each record by its name. On a [phone]:
/// a small month with a mark on the days that have any, and the picked
/// day's records under it.
class GridCalendar extends StatefulWidget {
  const GridCalendar({
    super.key,
    required this.data,
    required this.rows,
    required this.by,
    required this.words,
    required this.onBy,
    required this.onOpen,
    this.onAdd,
    this.onMove,
    this.phone = false,
    this.footer,
  });

  final GridData data;

  /// The records of the view: searched, filtered and sorted.
  final List<GridRow> rows;

  /// The date column the days come from.
  final GridField by;
  final GridWords words;
  final ValueChanged<GridField> onBy;
  final ValueChanged<GridRow> onOpen;

  /// Adds a record on a day.
  final ValueChanged<DateTime>? onAdd;

  /// A record was dragged to another day (wide).
  final void Function(GridRow, DateTime)? onMove;
  final bool phone;

  /// Along the bottom (wide).
  final Widget? footer;

  @override
  State<GridCalendar> createState() => _GridCalendarState();
}

class _GridCalendarState extends State<GridCalendar> {
  static DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  late DateTime _month = DateTime(_today.year, _today.month);

  /// Phones: the day whose records are listed.
  late DateTime _picked = _today;

  ({Map<DateTime, List<GridRow>> days, List<GridRow> none})? _by;

  @override
  void didUpdateWidget(GridCalendar old) {
    super.didUpdateWidget(old);
    if (old.rows != widget.rows || old.by != widget.by) _by = null;
  }

  void _go(int months) => setState(() {
    _month = DateTime(_month.year, _month.month + months);
    _picked = _month.year == _today.year && _month.month == _today.month
        ? _today
        : _month;
  });

  void _goToday() => setState(() {
    _month = DateTime(_today.year, _today.month);
    _picked = _today;
  });

  /// The colours a record is shown in: those of its first choice column
  /// that says something, as people know it from the sheet.
  (Color, Color)? _colours(GridRow r) {
    for (final f in widget.data.fields) {
      if (f.type != GridType.choice) continue;
      final c = GridWords.choicesOf(f, r[f]).firstOrNull;
      if (c != null) return AirtableTags.exact(c.color);
    }
    return null;
  }

  String? _time(GridRow r) => widget.by.type != GridType.datetime
      ? null
      : switch (DateTime.tryParse('${r[widget.by]}')) {
          final d? => _clock.format(d.toLocal()),
          _ => null,
        };

  Future<void> _showDay(DateTime? day, List<GridRow> rows) async {
    final add = widget.onAdd;
    final picked = await showAppDialog<Object>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('grid-day-dialog'),
        title: Text(day == null ? 'Without a date' : _dayTitle.format(day)),
        content: SizedBox(
          width: 440,
          child: rows.isEmpty
              ? Text(
                  'No records this day.',
                  style: TextStyle(color: context.clarity.textMuted),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .55,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    itemBuilder: (context, i) => _line(
                      rows[i],
                      last: i == rows.length - 1,
                      onTap: () => Navigator.pop<Object>(context, rows[i]),
                    ),
                  ),
                ),
        ),
        actions: [
          if (day != null && add != null)
            TextButton.icon(
              key: const ValueKey('grid-day-add'),
              onPressed: () => Navigator.pop<Object>(context, day),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add record'),
            ),
          DismissButton('Close', onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
    if (!mounted) return;
    switch (picked) {
      case final GridRow r:
        widget.onOpen(r);
      case final DateTime d:
        add?.call(d);
    }
  }

  /// A record in a day's list: its name, then its time and choices.
  Widget _line(GridRow r, {required bool last, required VoidCallback onTap}) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final time = _time(r);
    final tags = [
      for (final f in widget.data.fields)
        if (f.type.isChoice) ...GridWords.choicesOf(f, r[f] ?? const []),
    ].take(3).toList();
    return InkWell(
      key: ValueKey('grid-day-${r.rec}'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(bottom: BorderSide(color: c.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.words.name(widget.data, r),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (time != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        time,
                        style: Dt.tab(theme.textTheme.bodySmall!)
                            .copyWith(color: c.textMuted),
                      ),
                    ),
                  if (tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [for (final t in tags) GridTag(t)],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final by = _by ??= gridByDay(widget.by, widget.rows);
    final days = gridMonthDays(_month);
    return widget.phone ? _small(by, days) : _wide(by, days);
  }

  // ---- The bar -----------------------------------------------------------------

  Widget _bar(List<GridRow> none) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final dates = [
      for (final f in widget.data.fields)
        if (f.type.isDate) f,
    ];
    final here = _month.year == _today.year && _month.month == _today.month;
    final count = NumberFormat.decimalPattern('en').format(none.length);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              key: const ValueKey('grid-cal-today'),
              style: quietOutline(theme).copyWith(
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 12),
                ),
                minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
              ),
              onPressed: here && _picked == _today ? null : _goToday,
              child: const TrText('Today'),
            ),
            const SizedBox(width: 4),
            IconButton(
              key: const ValueKey('grid-cal-prev'),
              tooltip: 'Month before',
              visualDensity: VisualDensity.compact,
              onPressed: () => _go(-1),
              icon: const Icon(Icons.chevron_left, size: 20),
            ),
            Flexible(
              child: Text(
                _monthTitle.format(_month),
                key: const ValueKey('grid-cal-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('grid-cal-next'),
              tooltip: 'Month after',
              visualDensity: VisualDensity.compact,
              onPressed: () => _go(1),
              icon: const Icon(Icons.chevron_right, size: 20),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (none.isNotEmpty)
              TextButton(
                key: const ValueKey('grid-cal-none'),
                style: TextButton.styleFrom(
                  foregroundColor: c.textSecondary,
                  textStyle: theme.textTheme.bodySmall,
                ),
                onPressed: () => _showDay(null, none),
                child: Text('$count without a date'),
              ),
            if (dates.length > 1)
              SizedBox(
                width: 220,
                child: AppSelect<int>(
                  key: const ValueKey('grid-cal-by'),
                  value: widget.by.id,
                  isExpanded: true,
                  isDense: true,
                  menuMaxHeight: 420,
                  items: [
                    for (final f in dates)
                      DropdownMenuItem(
                        value: f.id,
                        child: Text(f.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (id) {
                    final f = widget.data.fieldById[id];
                    if (f != null) widget.onBy(f);
                  },
                ),
              )
            else
              Text(
                'By ${widget.by.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
          ],
        ),
      ],
    );
  }

  Widget _weekdays(List<DateTime> days) => ColoredBox(
    color: context.clarity.chrome,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          for (final d in days.take(7))
            Expanded(
              child: Text(
                _weekday.format(d),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.clarity.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    ),
  );

  // ---- Wide --------------------------------------------------------------------

  Widget _wide(
    ({Map<DateTime, List<GridRow>> days, List<GridRow> none}) by,
    List<DateTime> days,
  ) {
    final c = context.clarity;
    final line = BorderSide(color: c.borderSubtle);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final weeks = days.length ~/ 7;
    return Column(
      key: const ValueKey('grid-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: _bar(by.none),
        ),
        DecoratedBox(
          decoration: BoxDecoration(border: Border(top: line)),
          child: _weekdays(days),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              // At least a day's number and two lines; then it scrolls.
              final height = math.max(
                box.maxHeight / weeks,
                (30 + 2 * _chipHeight) * scale + 10,
              );
              final fits = math.max(
                1,
                (height - 32 * scale - 6) ~/ (_chipHeight * scale),
              );
              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  children: [
                    for (var w = 0; w < weeks; w++)
                      SizedBox(
                        height: height,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, d)
                                in days.sublist(w * 7, w * 7 + 7).indexed)
                              Expanded(
                                child: _cell(
                                  d,
                                  by.days[d] ?? const [],
                                  fits: fits,
                                  scale: scale,
                                  last: i == 6,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (widget.footer != null)
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(border: Border(top: line)),
            child: widget.footer,
          ),
      ],
    );
  }

  /// A record's line in a day, the space under it included.
  static const _chipHeight = 24.0;

  Widget _number(DateTime d, {double size = 24}) {
    final c = context.clarity;
    final today = d == _today;
    return Container(
      constraints: BoxConstraints(minWidth: size, minHeight: size),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: today
          ? BoxDecoration(
              color: Dt.brandGold,
              borderRadius: BorderRadius.circular(size),
            )
          : null,
      // As wide as the number, not as the day.
      child: Center(
        widthFactor: 1,
        child: Text(
          '${d.day}',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontWeight: today ? FontWeight.w600 : FontWeight.w600,
            color: today
                ? Clarity.onGold
                : d.month == _month.month
                ? c.text
                : c.textMuted.withValues(alpha: .6),
          ),
        ),
      ),
    );
  }

  Widget _cell(
    DateTime d,
    List<GridRow> rows, {
    required int fits,
    required double scale,
    required bool last,
  }) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final line = BorderSide(color: c.borderSubtle);
    // More than fit: the last line says how many.
    final shown = rows.length <= fits ? rows : rows.take(fits - 1).toList();
    final more = rows.length - shown.length;
    final outside = d.weekday >= DateTime.saturday || d.month != _month.month;
    return DragTarget<GridRow>(
      onWillAcceptWithDetails: (_) => widget.onMove != null,
      onAcceptWithDetails: (r) {
        if (gridCellDay(widget.by, r.data[widget.by]) != d) {
          widget.onMove?.call(r.data, d);
        }
      },
      builder: (context, over, _) => Material(
        color: over.isNotEmpty
            ? c.selectedBg
            : outside
            ? c.chrome.withValues(alpha: .55)
            : Colors.transparent,
        child: InkWell(
          key: ValueKey('grid-cal-${dateKey(d)}'),
          onTap: () => _showDay(d, rows),
          child: Container(
            padding: const EdgeInsets.fromLTRB(5, 4, 5, 0),
            decoration: BoxDecoration(
              border: Border(top: line, right: last ? BorderSide.none : line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: 24 * scale, child: _number(d)),
                SizedBox(height: 3 * scale),
                for (final r in shown)
                  SizedBox(
                    height: _chipHeight * scale,
                    width: double.infinity,
                    child: _chip(r),
                  ),
                if (more > 0)
                  SizedBox(
                    height: _chipHeight * scale,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4, top: 2),
                      child: Text(
                        shown.isEmpty ? '${rows.length}' : '+$more more',
                        key: ValueKey('grid-cal-more-${dateKey(d)}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: c.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A record's line; dragged to another day with a mouse.
  Widget _chip(GridRow r) {
    final chip = _chipOf(r);
    if (widget.onMove == null || gridTouch) return chip;
    return LayoutBuilder(
      builder: (context, box) => Draggable<GridRow>(
        data: r,
        maxSimultaneousDrags: 1,
        feedback: SizedBox(
          width: box.maxWidth,
          height: box.maxHeight,
          child: Opacity(opacity: .9, child: chip),
        ),
        childWhenDragging: Opacity(opacity: .35, child: chip),
        child: chip,
      ),
    );
  }

  Widget _chipOf(GridRow r) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final (fill, text) = _colours(r) ?? (c.selectedBg, c.text);
    final name = widget.words.name(widget.data, r);
    final time = _time(r);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Tooltip(
        message: time == null ? name : '$time · $name',
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(5),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('grid-cal-rec-${r.rec}'),
            onTap: () => widget.onOpen(r),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.centerLeft,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---- Phones ------------------------------------------------------------------

  Widget _small(
    ({Map<DateTime, List<GridRow>> days, List<GridRow> none}) by,
    List<DateTime> days,
  ) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final rows = by.days[_picked] ?? const <GridRow>[];
    return Column(
      key: const ValueKey('grid-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bar(by.none),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(Dt.rLg),
            border: Border.all(color: c.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _weekdays(days),
              for (var w = 0; w < days.length; w += 7)
                Row(
                  children: [
                    for (final d in days.sublist(w, w + 7))
                      Expanded(
                        child: _smallDay(d, by.days[d]?.length ?? 0, scale),
                      ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                _dayTitle.format(_picked),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (widget.onAdd case final add?)
              TextButton.icon(
                key: const ValueKey('grid-day-add'),
                onPressed: () => add(_picked),
                icon: const Icon(Icons.add, size: 16),
                label: const TrText('Add'),
              ),
          ],
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No records this day.',
              style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
            ),
          ),
        for (final (i, r) in rows.indexed)
          _line(r, last: i == rows.length - 1, onTap: () => widget.onOpen(r)),
      ],
    );
  }

  Widget _smallDay(DateTime d, int n, double scale) {
    final c = context.clarity;
    final picked = d == _picked;
    return Semantics(
      button: true,
      selected: picked,
      label: n == 0
          ? _dayTitle.format(d)
          : '${_dayTitle.format(d)}, $n ${n == 1 ? 'record' : 'records'}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('grid-cal-${dateKey(d)}'),
        onTap: () => setState(() {
          _picked = d;
          // A day of the month beside this one shows that month.
          _month = DateTime(d.year, d.month);
        }),
        child: Container(
          height: 40 * scale + 8,
          color: picked ? c.selectedBg : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(height: 26 * scale, child: _number(d)),
              const SizedBox(height: 3),
              SizedBox.square(
                dimension: 5,
                child: n == 0
                    ? null
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
