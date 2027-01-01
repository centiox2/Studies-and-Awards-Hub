import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/holidays.dart';
import '../../models/leave.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import 'leave_widgets.dart';
import '../../l10n/words.dart';

/// "Mary W." for a calendar day's small chips.
String leaveShortName(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '?';
  if (parts.length == 1) return parts.first;
  return '${parts.first} ${parts.last.characters.first}.';
}

/// A month of the team's approved leave: who is away on each day, and the
/// day picked spelled out underneath.
class LeaveMonthCalendar extends StatelessWidget {
  const LeaveMonthCalendar({
    super.key,
    required this.month,
    required this.today,
    required this.team,
    required this.selected,
    required this.onSelect,
    required this.onMonth,
    this.known = true,
    this.failed = false,
  });

  /// [month]'s leave has been read. Until then it doesn't say that nobody's
  /// away; [failed]: it couldn't be.
  final bool known;
  final bool failed;

  /// The first of the month shown.
  final DateTime month;
  final DateTime today;
  final List<LeaveRequest> team;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onMonth;

  List<LeaveRequest> _awayOn(DateTime day) => [
    for (final r in team)
      if (r.covers(day)) r,
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final thisMonth = DateTime(today.year, today.month);
    final first = DateTime(
      month.year,
      month.month,
      1 - (DateTime(month.year, month.month).weekday - 1),
    );
    final last = DateTime(month.year, month.month + 1, 0);
    final weeks = ((last.difference(first).inDays + 1) / 7).ceil();
    final away = _awayOn(selected);
    final inMonth = team
        .where((r) => r.overlaps(DateTime(month.year, month.month), last))
        .map((r) => r.userId)
        .toSet()
        .length;

    final nav = Row(
      children: [
        Expanded(
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('leave-month-back'),
                tooltip: 'Previous month',
                onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: Text(
                  DateFormat('MMMM y').format(month),
                  key: const ValueKey('leave-month'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('leave-month-next'),
                tooltip: 'Next month',
                onPressed: () => onMonth(DateTime(month.year, month.month + 1)),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        if (month != thisMonth)
          TextButton(
            onPressed: () {
              onMonth(thisMonth);
              onSelect(today);
            },
            child: const TrText('This month'),
          )
        else
          Text(
            !known
                ? ''
                : inMonth == 0
                ? 'Nobody away'
                : '$inMonth ${inMonth == 1 ? 'person' : 'people'} away',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        nav,
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, box) {
            final cellW = box.maxWidth / 7;
            final scale = MediaQuery.textScalerOf(context).scale(1);
            // Names fit in the day when it's wide enough; dots otherwise.
            final names = cellW >= 92 * scale;
            final cellH = names ? 100.0 * scale : 52.0 * scale;
            return Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Column(
                children: [
                  Container(
                    color: c.chrome,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        for (var i = 0; i < 7; i++)
                          Expanded(
                            child: Text(
                              DateFormat(names ? 'EEE' : 'EEEEE')
                                  .format(DateTime(2024, 1, 1 + i)),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: c.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (var w = 0; w < weeks; w++)
                    Container(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.borderSubtle)),
                      ),
                      height: cellH,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var d = 0; d < 7; d++)
                            Expanded(
                              child: _DayCell(
                                day: DateTime(
                                  first.year,
                                  first.month,
                                  first.day + w * 7 + d,
                                ),
                                month: month,
                                today: today,
                                selected: selected,
                                away: _awayOn(
                                  DateTime(
                                    first.year,
                                    first.month,
                                    first.day + w * 7 + d,
                                  ),
                                ),
                                names: names,
                                first: d == 0,
                                onTap: onSelect,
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
        const SizedBox(height: 18),
        Text(
          !known
              ? DateFormat('EEEE d MMMM').format(selected)
              : away.isEmpty
              ? 'Nobody’s away on ${DateFormat('EEEE d MMMM').format(selected)}'
              : 'Away on ${DateFormat('EEEE d MMMM').format(selected)}',
          key: const ValueKey('leave-day-heading'),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        if (!known)
          failed
              ? const InlineEmpty(
                  'This month couldn’t be read.',
                  icon: Icons.cloud_off_outlined,
                )
              : const Skeleton(lines: 2)
        else if (away.isEmpty)
          InlineEmpty(
            HolidayBook.nameOf(selected) != null
                ? '${HolidayBook.nameOf(selected)}: a public holiday.'
                : selected.weekday > DateTime.friday
                ? 'It’s the weekend.'
                : 'Everyone’s in, as far as approved leave goes.',
            icon: Icons.event_available_outlined,
          )
        else
          LeaveList(
            children: [
              for (final r in away)
                LeaveRow(
                  key: ValueKey('leave-away-${r.id}'),
                  request: r,
                  today: today,
                  showStatus: false,
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.month,
    required this.today,
    required this.selected,
    required this.away,
    required this.names,
    required this.first,
    required this.onTap,
  });

  final DateTime day;
  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final List<LeaveRequest> away;
  final bool names;
  final bool first;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final outside = day.month != month.month;
    final holiday = HolidayBook.nameOf(day);
    // Quiet, as a weekend is.
    final weekend = !HolidayBook.isWorkday(day);
    final isToday = day == today;
    final isSelected = day == selected;
    final shown = names
        ? away.take(holiday == null || away.length < 2 ? 2 : 1).toList()
        : const <LeaveRequest>[];
    final more = away.length - shown.length;
    final label = [DateFormat('EEEE d MMMM').format(day), ?holiday].join(', ');
    return Semantics(
      label: away.isEmpty
          ? label
          : '$label: ${away.map((r) => r.name).join(', ')} away',
      button: true,
      selected: isSelected,
      child: Material(
        color: weekend ? c.chrome.withValues(alpha: .6) : Colors.transparent,
        child: InkWell(
          key: ValueKey('leave-day-${day.year}-${day.month}-${day.day}'),
          onTap: () => onTap(day),
          child: Container(
            // The day picked: a ring inside the cell.
            foregroundDecoration: isSelected
                ? BoxDecoration(border: Border.all(color: c.accent, width: 1.5))
                : null,
            decoration: BoxDecoration(
              border: Border(
                left: first
                    ? BorderSide.none
                    : BorderSide(color: c.borderSubtle),
              ),
            ),
            padding: EdgeInsets.fromLTRB(names ? 6 : 2, 5, names ? 6 : 2, 4),
            child: Opacity(
              opacity: outside ? .45 : 1,
              child: Column(
                crossAxisAlignment: names
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: isToday
                        ? BoxDecoration(color: c.accent, shape: BoxShape.circle)
                        : null,
                    child: Text(
                      '${day.day}',
                      style: Dt.tab(theme.textTheme.labelMedium!).copyWith(
                        fontWeight: isToday || isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: isToday
                            ? c.onAccent
                            : weekend
                            ? c.textMuted
                            : c.text,
                      ),
                    ),
                  ),
                  if (names) ...[
                    if (holiday != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          holiday,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ),
                    for (final r in shown)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: _NameChip(request: r),
                      ),
                    if (more > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 3, left: 2),
                        child: Text(
                          '+$more more',
                          maxLines: 1,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ),
                  ] else if (away.isNotEmpty) ...[
                    const Spacer(),
                    _Count(away.length),
                  ] else if (holiday != null) ...[
                    const Spacer(),
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: c.textMuted,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NameChip extends StatelessWidget {
  const _NameChip({required this.request});

  final LeaveRequest request;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = leaveTypeColors(request.type, context.clarity);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Text(
        leaveShortName(request.name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: Dt.font,
          fontSize: AppText.smallest.fontSize,
          fontWeight: FontWeight.w500,
          color: fg,
          height: 1.35,
        ),
      ),
    );
  }
}

/// How many are away, on a narrow calendar.
class _Count extends StatelessWidget {
  const _Count(this.n);

  final int n;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: c.accentSoft,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Text(
        '$n',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: Dt.font,
          fontSize: AppText.smallest.fontSize,
          fontWeight: FontWeight.w600,
          color: c.accent,
          height: 1.4,
        ),
      ),
    );
  }
}
