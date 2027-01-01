import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/holidays.dart';
import '../../models/staff.dart';
import '../../repositories/client_count_repository.dart';
import '../../services/export_actions.dart';
import '../../services/leave_service.dart';
import '../../services/print_views.dart';
import '../../state/app_state.dart';
import '../../widgets/app_page_header.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/numeric_field.dart';
import '../../widgets/panels.dart';
import '../../widgets/phone_bits.dart';
import '../history/change_history_dialog.dart';
import '../leave/leave_screen.dart' show showLeaveDialog;
import '../reports/reports_screen.dart' show showStaffProfile;
import 'day_off_dialog.dart';
import 'future_day_guard.dart';
import 'new_week_dialog.dart';
import 'time_off_dialog.dart';
import '../../widgets/app_select.dart';
import '../../l10n/words.dart';
import '../../widgets/section_tabs.dart';
import '../../widgets/parts/fields.dart';

/// "Now" for the tracker's today column (tests set it).
@visibleForTesting
DateTime Function() trackerClock = DateTime.now;

class WeeklyTrackerScreen extends ConsumerStatefulWidget {
  const WeeklyTrackerScreen({super.key, this.initialWeekId});

  final int? initialWeekId;

  @override
  ConsumerState<WeeklyTrackerScreen> createState() =>
      _WeeklyTrackerScreenState();
}

class _WeeklyTrackerScreenState extends ConsumerState<WeeklyTrackerScreen> {
  int? _selectedDayId;

  @override
  void initState() {
    super.initState();
    if (widget.initialWeekId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(currentWeekIdProvider.notifier).set(widget.initialWeekId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final stored = ref.watch(currentWeekProvider);
    // Approved leave counts as off, as a day off does (read online; not
    // stored as days off).
    final data = stored == null
        ? null
        : weekWithLeave(
            stored,
            ref.watch(weekLeaveProvider(stored.week.startDate)).value ??
                const [],
          );

    if (data == null) {
      return EmptyState(
        icon: Icons.calendar_today,
        title: 'No week selected',
        message: 'Create a new week or open one from Past weeks.',
        actionLabel: 'New week',
        onAction: () => showNewWeekDialog(context, ref),
      );
    }

    // Keep the full week visible on a wide viewport; switch to the focused
    // one-day layout on phones and narrow tablets.
    final isDesktop = MediaQuery.sizeOf(context).width >= 920;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: isDesktop
              ? _EditorialBoard(data: data)
              : _MobileWeekView(
                  data: data,
                  selectedDayId: _selectedDayId,
                  onSelectDay: (id) => setState(() => _selectedDayId = id),
                ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- header ----

/// Opens the week starting [monday] if it exists; otherwise offers to start
/// it through the New week dialog. Browsing never creates weeks by itself —
/// empty weeks made by accident cluttered History and Reports.
Future<void> openOrOfferWeek(
  BuildContext context,
  WidgetRef ref,
  DateTime monday,
) async {
  final existing = ref.read(weekRepositoryProvider).findByStartDate(monday);
  if (existing != null) {
    ref.read(currentWeekIdProvider.notifier).set(existing.id);
    return;
  }
  await showNewWeekDialog(context, ref, initialMonday: monday);
}

/// [data] with the staff on approved [leave] marked off on those days.
/// Someone with numbers already on a day of leave (sick leave put in
/// afterwards, say) keeps their cells, so the numbers stay visible and the
/// totals still add up.
CurrentWeekData weekWithLeave(CurrentWeekData data, List<LeaveRequest> leave) {
  if (leave.isEmpty) return data;
  final byDay = leaveStaffByDay(leave, data.days.map((d) => d.day.date));
  return CurrentWeekData(
    week: data.week,
    days: [
      for (final d in data.days)
        d.withOff({
          for (final id
              in byDay[LeaveService.isoDay(d.day.date)] ?? const <int>{})
            if (d.countFor(id).total == 0) id,
        }),
    ],
    totals: data.totals,
    staffTotals: data.staffTotals,
    notes: data.notes,
  );
}

/// Whether [staffId] is on approved leave on [day] (of the week starting
/// [monday]).
bool onLeaveOn(WidgetRef ref, DateTime monday, DateTime day, int staffId) =>
    (ref.read(weekLeaveProvider(monday)).value ?? const <LeaveRequest>[]).any(
      (r) => r.staffId == staffId && r.covers(day),
    );

/// "Leave" in the tracker's header: the team's leave calendar, asking for
/// leave and approving it. Only with a personal account.
class LeaveButton extends ConsumerWidget {
  const LeaveButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(leaveAvailableProvider)) return const SizedBox.shrink();
    return OutlinedButton.icon(
      key: const ValueKey('tracker-leave'),
      onPressed: () => showLeaveDialog(context),
      icon: const Icon(Icons.luggage_outlined, size: 16),
      label: const TrText('Leave'),
    );
  }
}

// ---------------------------------------------------------------- board -----

/// The desktop "editorial board": compact serif header, then the full
/// staff × day grid — sized to fit the viewport so names and every cell are
/// visible (and editable) without scrolling — with a pinned DAY TOTAL footer
/// and the analytics rail (by day / most clients / client mix) on the right.
class _EditorialBoard extends ConsumerStatefulWidget {
  const _EditorialBoard({required this.data});

  final CurrentWeekData data;

  @override
  ConsumerState<_EditorialBoard> createState() => _EditorialBoardState();
}

class _EditorialBoardState extends ConsumerState<_EditorialBoard> {
  final Map<String, FocusNode> _focusNodes = {};

  // Explicit controllers: the board has two vertical scrollables (staff rows
  // + analytics rail) and they must not fight over the primary one.
  final _rowsController = ScrollController();

  FocusNode _nodeFor(int staffId, int dayIndex, bool isNew) {
    final key = '$staffId-$dayIndex-${isNew ? 'n' : 'e'}';
    return _focusNodes.putIfAbsent(key, FocusNode.new);
  }

  FocusNode _nextAfter(int staffId, int dayIndex, bool isNew) {
    if (!isNew) return _nodeFor(staffId, dayIndex + 1, true);
    return _nodeFor(staffId, dayIndex, false);
  }

  /// Built rows by staff id, with the signature they were built from.
  final Map<int, (String, Widget)> _rows = {};

  /// The row for [staff]. Typing one number used to rebuild all 140 cells
  /// on the board; now only the row whose numbers changed is rebuilt — the
  /// others are returned as the identical widget, which Flutter skips.
  Widget _rowFor(
    CurrentWeekData data,
    NamedClientCount staff, {
    required double rowHeight,
    required double fieldHeight,
    required double fieldFontSize,
  }) {
    final now = trackerClock();
    final leaveDays = {
      for (final d in data.days)
        if (d.isOff(staff.staffId) &&
            onLeaveOn(ref, data.week.startDate, d.day.date, staff.staffId))
          d.day.id,
    };
    final sig = StringBuffer()
      ..write(staff.staffName)
      ..write('|leave:${leaveDays.join(',')}')
      ..write('|${data.week.id}|${ref.read(showZerosProvider)}')
      ..write('|$rowHeight|$fieldHeight|$fieldFontSize')
      ..write('|${now.year}-${now.month}-${now.day}');
    for (final d in data.days) {
      final c = d.countFor(staff.staffId);
      sig.write(
        '|${d.day.id}:${c.newClients}:${c.existingClients}'
        ':${d.isOff(staff.staffId)}:${d.isHoliday}:${c.updatedBy}'
        ':${c.id == 0 ? '' : c.updatedAt.millisecondsSinceEpoch ~/ 60000}',
      );
    }
    final key = sig.toString();
    final cached = _rows[staff.staffId];
    if (cached != null && cached.$1 == key) return cached.$2;
    final row = _BoardStaffRow(
      key: // Per week: a cell keeping the cursor across a week switch would
          // otherwise keep showing (and saving into) the other week's number.
          ValueKey('staff-${data.week.id}-${staff.staffId}'),
      data: data,
      staff: staff,
      leaveDays: leaveDays,
      nodeFor: _nodeFor,
      nextAfter: _nextAfter,
      rowHeight: rowHeight,
      fieldHeight: fieldHeight,
      fieldFontSize: fieldFontSize,
    );
    _rows[staff.staffId] = (key, row);
    return row;
  }

  @override
  void initState() {
    super.initState();
    // Open ready to type: the cursor goes to today's first "New" cell (the
    // first person working today) when this week contains today.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final days = widget.data.days;
      final now = trackerClock();
      final todayIndex = days.indexWhere((d) => _sameDay(d.day.date, now));
      if (todayIndex < 0) return;
      final today = days[todayIndex];
      final first = today.rows.where((r) => !today.isOff(r.staffId));
      if (first.isEmpty) return;
      _nodeFor(first.first.staffId, todayIndex, true).requestFocus();
    });
  }

  @override
  void dispose() {
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _rowsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final theme = Theme.of(context);
    final now = trackerClock();
    // Rows are cached; rebuild them when zeros are shown or hidden.
    ref.watch(showZerosProvider);
    ref.watch(weekLeaveProvider(data.week.startDate));

    final thisMonday = _mondayOf(now);
    final onThisWeek = data.week.startDate == thisMonday;
    // Arrows step between weeks that exist; past the newest one, "next"
    // offers to start the following week instead of silently creating it.
    final weeks = ref.read(weekRepositoryProvider);
    final previousWeek = weeks.adjacentWeek(
      data.week.startDate,
      forward: false,
    );
    final nextWeek = weeks.adjacentWeek(data.week.startDate, forward: true);

    final hPad = clarityHPad(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _boardMaxWidth),
              child: Row(
                children: [
                  _RoundIconButton(
                    icon: Icons.chevron_left,
                    tooltip: previousWeek == null
                        ? 'No earlier weeks'
                        : 'Previous week',
                    onPressed: previousWeek == null
                        ? null
                        : () => ref
                              .read(currentWeekIdProvider.notifier)
                              .set(previousWeek.id),
                  ),
                  const SizedBox(width: 8),
                  WeekRangeButton(
                    prefix: 'Week ${isoWeekNumber(data.week.startDate)} · ',
                  ),
                  const SizedBox(width: 8),
                  _RoundIconButton(
                    icon: Icons.chevron_right,
                    tooltip: nextWeek == null
                        ? 'Start next week…'
                        : 'Next week',
                    onPressed: nextWeek == null
                        ? () => openOrOfferWeek(
                            context,
                            ref,
                            data.week.startDate.add(const Duration(days: 7)),
                          )
                        : () => ref
                              .read(currentWeekIdProvider.notifier)
                              .set(nextWeek.id),
                  ),
                  if (!onThisWeek) ...[
                    const SizedBox(width: 10),
                    TextButton(
                      onPressed: () =>
                          openOrOfferWeek(context, ref, thisMonday),
                      child: const Text('Go to this week'),
                    ),
                  ],
                  const Spacer(),
                  const LeaveButton(),
                  const SizedBox(width: 8),
                  const _ShowZerosToggle(),
                  _WeekMenu(week: data.week),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _boardMaxWidth),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const headerH = 58.0;
                    const footerH = _footerHeight + 1;
                    // Give the entry grid the available width on ordinary
                    // laptop screens. The analytics rail moves below it until
                    // there is enough room for both without compressing cells.
                    final staffCount = data.days.isEmpty
                        ? 0
                        : data.days.first.rows.length;
                    // Fit the board to the viewport: split the rows region
                    // between the staff and size the fields to match. Below the
                    // 34px floor the rows scroll instead of becoming cramped.
                    final rowsH = (constraints.maxHeight - headerH - footerH)
                        .clamp(0.0, double.infinity)
                        .toDouble();
                    final rowHeight =
                        (staffCount == 0 ? 42.0 : rowsH / staffCount)
                            .clamp(34.0, 48.0)
                            .toDouble();
                    final fieldHeight = (rowHeight - 6)
                        .clamp(26.0, 34.0)
                        .toDouble();
                    const fieldFontSize = 13.0;
                    final board = Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        border: Border.all(color: theme.colorScheme.outline),
                        borderRadius: BorderRadius.circular(Dt.rMd),
                      ),
                      child: _BoardTable(
                        data: data,
                        rowFor: _rowFor,
                        rowsController: _rowsController,
                        rowHeight: rowHeight,
                        fieldHeight: fieldHeight,
                        fieldFontSize: fieldFontSize,
                        needsScroll:
                            staffCount > 0 && rowsH / staffCount < 34.0,
                      ),
                    );
                    final rail = _AnalyticsRail(data: data, now: now);

                    // The board fills the page; the summary cards sit below
                    // it (scroll down), three side by side when wide.
                    return ListView(
                      key: const ValueKey('tracker-page'),
                      children: [
                        SizedBox(height: constraints.maxHeight, child: board),
                        const SizedBox(height: Dt.gap),
                        rail,
                        const SizedBox(height: Dt.gap),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Wraps a day label so clicking it opens "Who's off?" for that day (mark
/// individual staff off, or the whole team as a holiday).
class _DayOffButton extends StatelessWidget {
  const _DayOffButton({required this.day, required this.child});

  final DayWithCounts day;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message:
          '${DateFormat('EEEE').format(day.day.date)}: add a note, mark '
          'staff off or set a holiday',
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => showDayOffDialog(context, dayId: day.day.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: child,
        ),
      ),
    );
  }
}

/// What follows a day's label: a "Holiday" badge when the whole team is
/// off, "2 off" when some are, otherwise a faint calendar icon hinting that
/// the label opens the time-off editor.
class _DayOffStatus extends StatelessWidget {
  const _DayOffStatus({required this.day, this.note});

  final DayWithCounts day;

  /// The day's note, shown as an icon with the text on hover.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final status = _status(context);
    if (note == null) return status;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        status,
        const SizedBox(width: 4),
        Tooltip(
          message: note!,
          child: Icon(
            Icons.sticky_note_2_outlined,
            size: 13,
            color: Dt.textMuted(Theme.of(context)),
          ),
        ),
      ],
    );
  }

  Widget _status(BuildContext context) {
    final theme = Theme.of(context);
    final name = HolidayBook.nameOf(day.day.date);
    if (day.isHoliday || name != null) {
      final badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(Dt.rPill),
        ),
        child: TrText(
          'Holiday',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: AppText.smallest.fontSize,
            fontWeight: FontWeight.w600,
            color: Dt.textMuted(theme),
          ),
        ),
      );
      return name == null ? badge : Tooltip(message: name, child: badge);
    }
    final off = day.rows.where((r) => day.isOff(r.staffId)).length;
    if (off > 0) {
      return Text(
        '$off off',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: AppText.smallest.fontSize,
          color: Dt.textMuted(theme),
        ),
      );
    }
    return Icon(
      Icons.event_busy_outlined,
      size: 13,
      color: Dt.textFaint(theme),
    );
  }
}

/// Scroll behavior for the analytics rail, which intentionally has no painted
/// scrollbar because the values are aligned against the panel's right edge.
/// The tracker's "⋯" menu: week-level actions.
class _WeekMenu extends ConsumerWidget {
  const _WeekMenu({required this.week});

  final Week week;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<_WeekAction>(
      tooltip: 'More',
      icon: const Icon(Icons.more_horiz, size: 18),
      position: PopupMenuPosition.under,
      onSelected: (a) => _runWeekAction(context, ref, week, a),
      itemBuilder: (_) => [
        for (final a in _WeekAction.values)
          PopupMenuItem(
            height: Dt.menuRow,
            value: a,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(a.icon, size: 18),
              title: Text(a.label),
            ),
          ),
      ],
    );
  }
}

/// What can be done with a whole week.
enum _WeekAction {
  copyOff('Copy last week’s time off', Icons.event_repeat_outlined),
  export('Export this week to Excel', Icons.download_outlined),
  printable('Printable week (PDF)', Icons.print_outlined),
  changes('Change history (this and past weeks)', Icons.manage_history);

  const _WeekAction(this.label, this.icon);

  final String label;
  final IconData icon;
}

Future<void> _runWeekAction(
  BuildContext context,
  WidgetRef ref,
  Week week,
  _WeekAction action,
) async {
  switch (action) {
    case _WeekAction.copyOff:
      final marked = ref
          .read(appActionsProvider)
          .copyPreviousWeekTimeOff(week.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            marked == 0
                ? 'Nothing to copy — no new time off from last week.'
                : 'Copied $marked ${marked == 1 ? 'day' : 'days'} '
                      'off from last week.',
          ),
        ),
      );
    case _WeekAction.export:
      await exportWeekToFile(context, ref, week);
    case _WeekAction.printable:
      final report = ref
          .read(reportRepositoryProvider)
          .report(week.startDate, week.endDate);
      await savePrintable(
        context,
        fileName: 'week_${DateFormat('yyyy_MM_dd').format(week.startDate)}',
        build: (fonts) => weekToPdf(report, fonts: fonts),
      );
    case _WeekAction.changes:
      await showChangeHistory(
        context,
        weekId: week.id,
        title: 'Changes this week',
      );
  }
}

/// Phones and narrow tablets: who's off, leave, and what the week's own
/// menu has on a wide screen.
class _MobileWeekMenu extends ConsumerWidget {
  const _MobileWeekMenu({required this.week, required this.dayId});

  final Week week;
  final int dayId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PhoneMoreMenu(
    key: const ValueKey('tracker-more'),
    items: [
      (
        key: const ValueKey('tracker-day-off'),
        icon: Icons.event_busy_outlined,
        label: 'Who’s off this day',
        onTap: () => showDayOffDialog(context, dayId: dayId),
      ),
      if (ref.watch(leaveAvailableProvider))
        (
          key: const ValueKey('tracker-leave'),
          icon: Icons.luggage_outlined,
          label: 'Leave',
          onTap: () => showLeaveDialog(context),
        ),
      for (final a in _WeekAction.values)
        (
          key: ValueKey('tracker-${a.name}'),
          icon: a.icon,
          label: a.label,
          onTap: () => _runWeekAction(context, ref, week, a),
        ),
    ],
  );
}

/// Small round hairline icon button (the chevron pair in the header).
class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;

  /// Null disables the button (e.g. no earlier week to go to).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(30, 30),
          maximumSize: const Size(30, 30),
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
        ),
        child: Icon(icon, size: 16),
      ),
    );
  }
}

/// Pill toggle in the board header for the per-week "show zeros" preference.
/// When on, zero values are drawn as `0` instead of the blank en-dash
/// placeholder.
class _ShowZerosToggle extends ConsumerWidget {
  const _ShowZerosToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final showZeros = ref.watch(showZerosProvider);
    // A display preference of this device only: no sync, nothing saved
    // online (see showZerosProvider).
    return Tooltip(
      message: showZeros
          ? 'Empty cells show 0. Untick to show a dash.'
          : 'Empty cells show a dash. Tick to show 0.',
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        key: const ValueKey('show-zeros'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => ref.read(appActionsProvider).toggleShowZeros(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: SizedBox.square(
                  dimension: 20,
                  child: Checkbox(
                    value: showZeros,
                    onChanged: (_) {},
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Show zeros',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.clarity.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- table -----

/// Grid geometry shared by header / rows / footer. Day columns flex.
const double _nameWidth = 168;
const double _totalWidth = 72;
const double _footerHeight = 54;

/// The accent's soft tint behind today's column (Clarity).
/// "Entered by Tori · Mon 16 Nov, 14:03" for a cell's hover ('' when
/// nothing was entered).
String countEditedLabel(ClientCount count) {
  if (count.id == 0) return '';
  final at = DateFormat('EEE d MMM, HH:mm').format(count.updatedAt);
  final by = count.updatedBy;
  return by == null || by.isEmpty ? 'Last changed $at' : 'Entered by $by · $at';
}

Color _todayTint(ThemeData theme) =>
    Clarity.of(theme).accentSoft
        .withValues(alpha: theme.brightness == Brightness.dark ? 0.10 : 0.7);

DateTime _mondayOf(DateTime d) {
  final day = DateTime(d.year, d.month, d.day);
  return day.subtract(Duration(days: day.weekday - 1));
}

/// The board is wider than the reading cap — the mockup runs it at 1440.
const double _boardMaxWidth = 1440;

class _BoardTable extends ConsumerWidget {
  const _BoardTable({
    required this.data,
    required this.rowFor,
    required this.rowsController,
    required this.rowHeight,
    required this.fieldHeight,
    required this.fieldFontSize,
    required this.needsScroll,
  });

  final CurrentWeekData data;

  /// Supplies each staff row (cached by the board; see `_rowFor`).
  final Widget Function(
    CurrentWeekData data,
    NamedClientCount staff, {
    required double rowHeight,
    required double fieldHeight,
    required double fieldFontSize,
  })
  rowFor;
  final ScrollController rowsController;
  final double rowHeight;
  final double fieldHeight;
  final double fieldFontSize;

  /// True when the team is too long for the viewport even at the 34px
  /// minimum row height — rows scroll as before.
  final bool needsScroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = this.data;
    final theme = Theme.of(context);
    final now = trackerClock();
    final staffRows = data.days.isEmpty
        ? const <NamedClientCount>[]
        : data.days.first.rows;
    final border = BorderSide(color: theme.colorScheme.outline);

    // ---- pinned day header ---------------------------------------------
    Widget dayHeaderCell(DayWithCounts d) {
      final isToday = _sameDay(d.day.date, now);
      // Dimmed only for days to come; a finished week just asks first.
      final locked =
          isFutureDay(d.day.date) && isDayGuarded(ref, d.day.id, d.day.date);
      Widget sub(String label, Color dot) => Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            MeaningDot(dot, size: 6),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _subLabel(theme),
              ),
            ),
          ],
        ),
      );
      final emptyToday = isToday
          ? d.rows.where((r) => !d.isOff(r.staffId) && r.total == 0).length
          : 0;
      return Expanded(
        child: Container(
          key: isToday ? const ValueKey('tracker-today-column') : null,
          decoration: BoxDecoration(
            border: Border(
              left: border,
              top: isToday
                  ? BorderSide(color: context.clarity.accent, width: 3)
                  : BorderSide.none,
            ),
            color: isToday ? _todayTint(theme) : null,
          ),
          padding: EdgeInsets.fromLTRB(4, isToday ? 2 : 5, 4, 8),
          child: Column(
            children: [
              _DayOffButton(
                day: d,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: locked
                            ? 'Upcoming day — you’ll be asked before '
                                  'numbers go in'
                            : '',
                        child: Text(
                          '${DateFormat('EEE').format(d.day.date)} '
                          '${d.day.date.day}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: locked ? Dt.textFaint(theme) : null,
                          ),
                        ),
                      ),
                    ),
                    if (isToday) ...[
                      const SizedBox(width: 6),
                      // Narrow columns: "Today" gives way first (the
                      // column is tinted and marked on top anyway).
                      Flexible(
                        child: TrText(
                          'Today',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          softWrap: false,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: context.clarity.accent,
                          ),
                        ),
                      ),
                      if (emptyToday > 0) ...[
                        const SizedBox(width: 5),
                        Tooltip(
                          message:
                              '$emptyToday ${emptyToday == 1 ? 'person has' : 'people have'} '
                              'nothing entered yet today (marked in yellow)',
                          child: Container(
                            key: const ValueKey('tracker-today-empty'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: context.clarity.warningBg,
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            child: Text(
                              '$emptyToday',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: context.clarity.warningFg,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(width: 6),
                    _DayOffStatus(day: d, note: data.notes[d.day.id]),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  sub('New', Dt.newGreen(theme.brightness)),
                  sub('Existing', Dt.existingBlue(theme.brightness)),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final headerRow = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _nameWidth,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Dt.s16, 0, 0, 9),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: TrText('Staff', style: _subLabel(theme)),
                  ),
                ),
              ),
              for (final d in data.days) dayHeaderCell(d),
              Container(
                width: _totalWidth,
                decoration: BoxDecoration(border: Border(left: border)),
                padding: const EdgeInsets.only(bottom: 9),
                alignment: Alignment.bottomCenter,
                child: Text('Week', style: _subLabel(theme)),
              ),
            ],
          ),
        ),
        Container(height: 1, color: theme.colorScheme.outline),
      ],
    );

    // ---- pinned totals footer -------------------------------------------
    Widget dayFooterCell(DayWithCounts d) {
      final isToday = _sameDay(d.day.date, now);
      // Time-off marks: only staff actually working count here.
      final working = d.workingRows;
      final n = working.fold<int>(0, (a, r) => a + r.newClients);
      final e = working.fold<int>(0, (a, r) => a + r.existingClients);
      final logged = working.any((r) => r.total > 0);
      final small = Dt.tab(theme.textTheme.labelSmall!).copyWith(
        fontSize: AppText.smallest.fontSize,
        color: Dt.textMuted(theme),
      );
      return Expanded(
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: border),
            color: isToday ? _todayTint(theme) : null,
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedValueText(
                logged ? '${n + e}' : '–',
                style: Dt.tab(theme.textTheme.titleSmall!).copyWith(
                  fontWeight: FontWeight.w600,
                  color: logged ? null : Dt.textFaint(theme),
                ),
              ),
              if (logged) ...[
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$n new',
                        style: TextStyle(color: Dt.newGreen(theme.brightness)),
                      ),
                      const TextSpan(text: '  ·  '),
                      TextSpan(
                        text: '$e existing',
                        style: TextStyle(
                          color: Dt.existingBlue(theme.brightness),
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final weekLogged = data.totals.total > 0;
    final footerRow = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(height: 1, color: theme.colorScheme.outline),
        SizedBox(
          height: _footerHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _nameWidth,
                child: Padding(
                  padding: const EdgeInsets.only(left: Dt.s16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Day total',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              for (final d in data.days) dayFooterCell(d),
              Container(
                key: const ValueKey('week-total'),
                width: _totalWidth,
                decoration: BoxDecoration(border: Border(left: border)),
                alignment: Alignment.center,
                child: AnimatedValueText(
                  weekLogged ? '${data.totals.total}' : '–',
                  style: Dt.tab(theme.textTheme.titleMedium!).copyWith(
                    fontWeight: FontWeight.w600,
                    color: weekLogged ? null : Dt.textFaint(theme),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    // ---- layout: pinned header / rows / pinned footer -------------------
    Widget staffRow(int i) => Container(
      // In the scroll branch rows need a fixed height; in the fit branch
      // the row is wrapped in Expanded below and fills the REAL available
      // space (the rowHeight estimate only sizes the input fields).
      height: needsScroll ? rowHeight : null,
      // Hairlines between rows guide the eye across ten fields per person.
      decoration: i == staffRows.length - 1
          ? null
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.colorScheme.outline.withValues(alpha: 0.6),
                ),
              ),
            ),
      child: rowFor(
        data,
        staffRows[i],
        rowHeight: rowHeight,
        fieldHeight: fieldHeight,
        fieldFontSize: fieldFontSize,
      ),
    );

    final rowsBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (needsScroll)
          for (var i = 0; i < staffRows.length; i++) staffRow(i)
        else
          for (var i = 0; i < staffRows.length; i++)
            Expanded(child: staffRow(i)),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        headerRow,
        Expanded(
          child: needsScroll
              ? Scrollbar(
                  controller: rowsController,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: rowsController,
                    child: rowsBlock,
                  ),
                )
              : rowsBlock,
        ),
        footerRow,
      ],
    );
  }

  TextStyle _subLabel(ThemeData theme) =>
      (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
        fontSize: AppText.smallest.fontSize,
        fontWeight: FontWeight.w500,
        color: Dt.textMuted(theme),
      );
}

/// One staff row: name + 5 day cell-pairs + serif weekly TOTAL.
class _BoardStaffRow extends ConsumerWidget {
  const _BoardStaffRow({
    super.key,
    required this.data,
    required this.staff,
    this.leaveDays = const {},
    required this.nodeFor,
    required this.nextAfter,
    required this.rowHeight,
    required this.fieldHeight,
    required this.fieldFontSize,
  });

  final CurrentWeekData data;
  final NamedClientCount staff;

  /// The days (ids) this person is on approved leave.
  final Set<int> leaveDays;
  final FocusNode Function(int, int, bool) nodeFor;
  final FocusNode Function(int, int, bool) nextAfter;
  final double rowHeight;
  final double fieldHeight;
  final double fieldFontSize;

  /// One day's pair of boxes: today's column tinted, today's still empty
  /// in yellow, and who entered the numbers on hover.
  Widget _cellShell(
    BuildContext context, {
    required DayWithCounts day,
    required ClientCount count,
    required bool isToday,
    required BorderSide border,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final empty = isToday && count.total == 0;
    final c = context.clarity;
    return Tooltip(
      message: empty ? 'Nothing entered yet today' : countEditedLabel(count),
      waitDuration: const Duration(milliseconds: 600),
      child: Container(
        key: empty ? ValueKey('tracker-empty-${count.staffId}') : null,
        decoration: BoxDecoration(
          border: Border(left: border),
          color: empty
              ? c.warningBg.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.35 : 0.8,
                )
              : isToday
              ? _todayTint(theme)
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.read(appActionsProvider);
    final theme = Theme.of(context);
    final border = BorderSide(color: theme.colorScheme.outline);
    final dark = theme.brightness == Brightness.dark;
    final now = trackerClock();

    final offDayLabels = <String>[
      for (final d in data.days)
        if (d.isOff(staff.staffId)) DateFormat('EEE').format(d.day.date),
    ];
    final isOffSomewhere = offDayLabels.isNotEmpty;

    // Weekly total counts only the days this staff member is working.
    var weekN = 0, weekE = 0;
    for (final d in data.days) {
      if (d.isOff(staff.staffId)) continue;
      final c = d.countFor(staff.staffId);
      weekN += c.newClients;
      weekE += c.existingClients;
    }

    return SizedBox(
      height: rowHeight,
      child: Row(
        children: [
          SizedBox(
            width: _nameWidth,
            child: Tooltip(
              message: 'Tap to set time off',
              waitDuration: const Duration(milliseconds: 500),
              child: InkWell(
                onTap: () => showTimeOffDialog(
                  context,
                  ref,
                  staffId: staff.staffId,
                  staffName: staff.staffName,
                ),
                child: Padding(
                  padding: const EdgeInsets.only(left: Dt.s16, right: Dt.s8),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          staff.staffName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: isOffSomewhere
                                ? Dt.textMuted(theme)
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      if (ref.watch(linkedStaffProvider)?.id ==
                          staff.staffId) ...[
                        const SizedBox(width: 6),
                        const YouTag(),
                      ],
                      if (isOffSomewhere) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: leaveDays.isEmpty
                              ? 'Off: ${offDayLabels.join(" · ")}'
                              : 'Off: ${offDayLabels.join(" · ")} '
                                    '(${leaveDays.length} on leave)',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(Dt.rSm),
                              color: theme.colorScheme.surfaceContainerHighest
                                  .withValues(alpha: dark ? 0.9 : 1),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.event_busy,
                                  size: 11,
                                  color: Dt.textMuted(theme),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '${offDayLabels.length}',
                                  style: Dt.tab(AppText.smallest)
                                      .copyWith(color: Dt.textMuted(theme)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          for (var i = 0; i < data.days.length; i++)
            Expanded(
              child: data.days[i].isOff(staff.staffId)
                  ? Container(
                      decoration: BoxDecoration(
                        border: Border(left: border),
                        color: _sameDay(data.days[i].day.date, now)
                            ? _todayTint(theme)
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: leaveDays.contains(data.days[i].day.id)
                          ? OnLeaveMark(
                              key: ValueKey(
                                'tracker-on-leave-${staff.staffId}-$i',
                              ),
                            )
                          : Text(
                              data.days[i].isHoliday ? 'Holiday' : 'Off',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Dt.textMuted(theme),
                              ),
                            ),
                    )
                  : _cellShell(
                      context,
                      day: data.days[i],
                      count: data.days[i].countFor(staff.staffId),
                      isToday: _sameDay(data.days[i].day.date, now),
                      border: border,
                      child: Row(
                        children: [
                          for (final isNew in [true, false])
                            Expanded(
                              child: NumericField(
                                plusOne: PlusOne.onHover,
                                value: isNew
                                    ? data.days[i]
                                          .countFor(staff.staffId)
                                          .newClients
                                    : data.days[i]
                                          .countFor(staff.staffId)
                                          .existingClients,
                                focusNode: nodeFor(staff.staffId, i, isNew),
                                nextFocusNode: nextAfter(
                                  staff.staffId,
                                  i,
                                  isNew,
                                ),
                                width: double.infinity,
                                height: fieldHeight,
                                fontSize: fieldFontSize,
                                accent: isNew
                                    ? Dt.newGreen(theme.brightness)
                                    : Dt.existingBlue(theme.brightness),
                                valueColor: isNew
                                    ? Dt.newGreenBright(theme.brightness)
                                    : Dt.existingBlueBright(theme.brightness),
                                showZero: ref.watch(showZerosProvider),
                                placeholder: '–',
                                dimGuarded: isFutureDay(data.days[i].day.date),
                                confirmEdit:
                                    isDayGuarded(
                                      ref,
                                      data.days[i].day.id,
                                      data.days[i].day.date,
                                    )
                                    ? () => confirmFutureDayEdit(
                                        context,
                                        ref,
                                        dayId: data.days[i].day.id,
                                        date: data.days[i].day.date,
                                      )
                                    : null,
                                onClear: () => actions.undoCount(
                                  data.days[i].day.id,
                                  staff.staffId,
                                  isNew,
                                ),
                                onChanged: (v) => actions.saveCount(
                                  dayId: data.days[i].day.id,
                                  staffId: staff.staffId,
                                  newClients: isNew
                                      ? v
                                      : data.days[i]
                                            .countFor(staff.staffId)
                                            .newClients,
                                  existingClients: isNew
                                      ? data.days[i]
                                            .countFor(staff.staffId)
                                            .existingClients
                                      : v,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          Container(
            width: _totalWidth,
            decoration: BoxDecoration(border: Border(left: border)),
            alignment: Alignment.center,
            child: Text(
              weekN + weekE == 0 ? '–' : '${weekN + weekE}',
              style: Dt.tab(theme.textTheme.bodyMedium!).copyWith(
                fontWeight: FontWeight.w600,
                color: weekN + weekE == 0 ? Dt.textFaint(theme) : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- rail ------

/// The week's analytics as panels — This week, By day, Most clients, Client
/// mix. [stacked] puts them in one column (the narrow rail beside the board
/// on very wide screens); otherwise they sit side by side under the board.
class _AnalyticsRail extends ConsumerWidget {
  const _AnalyticsRail({required this.data, required this.now});

  final CurrentWeekData data;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final staffRows = data.days.isEmpty
        ? const <NamedClientCount>[]
        : data.days.first.rows;

    // Weekly totals per staff (off days contribute nothing), most first.
    int effectiveTotal(NamedClientCount row) => data.days.fold<int>(
      0,
      (a, d) => a + (d.isOff(row.staffId) ? 0 : d.countFor(row.staffId).total),
    );
    final leaders = <({int id, String name, int total})>[
      for (final row in staffRows)
        (id: row.staffId, name: row.staffName, total: effectiveTotal(row)),
    ]..sort((a, b) => b.total.compareTo(a.total));
    final top5 = leaders.where((l) => l.total > 0).take(5).toList();
    final topTotal = top5.isEmpty ? 0 : top5.first.total;

    DayWithCounts? bestDay;
    var bestTotal = 0;
    for (final d in data.days) {
      final t = d.workingRows.fold<int>(0, (a, r) => a + r.total);
      if (t > bestTotal) {
        bestTotal = t;
        bestDay = d;
      }
    }
    final spanText = data.days.isEmpty
        ? '–'
        : '${DateFormat('d MMM').format(data.days.first.day.date)} – '
              '${DateFormat('d MMM yyyy').format(data.days.last.day.date)}';
    final offMarks = data.days.fold<int>(0, (a, d) => a + d.offStaffIds.length);
    final muted = Dt.textMuted(theme);

    final facts = AppPanel(
      title: 'This week',
      icon: Icons.info_outline,
      child: Column(
        children: [
          _FactRow(label: 'Spanning', value: spanText),
          _FactRow(label: 'Staff on board', value: '${staffRows.length}'),
          _FactRow(
            label: 'Staff days off',
            value: offMarks == 0 ? '–' : '$offMarks',
          ),
          _FactRow(
            label: 'Best day',
            value: bestDay == null
                ? '–'
                : '${DateFormat('EEEE').format(bestDay.day.date)} · $bestTotal',
            last: true,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Client mix',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ),
          ),
          _MixBar(
            newCount: data.totals.newClients,
            existingCount: data.totals.existingClients,
          ),
        ],
      ),
    );

    final chart = AppPanel(
      title: 'By day',
      icon: Icons.bar_chart,
      trailingWidget: const NewExistingLegend(),
      child: StackedDayChart(
        height: 150,
        days: [
          for (final d in data.days)
            ChartDay(
              date: d.day.date,
              newClients: d.workingRows.fold<int>(
                0,
                (a, r) => a + r.newClients,
              ),
              existingClients: d.workingRows.fold<int>(
                0,
                (a, r) => a + r.existingClients,
              ),
              offCount: d.offStaffIds.length,
              isHoliday: d.isHoliday,
            ),
        ],
      ),
    );

    final leaderPanel = AppPanel(
      title: 'Most clients this week',
      icon: Icons.emoji_events_outlined,
      child: top5.isEmpty
          ? _RailNote('No numbers yet this week.', color: muted)
          : Column(
              children: [
                for (var i = 0; i < top5.length; i++)
                  _LeaderRow(
                    key: ValueKey('leader-${top5[i].id}'),
                    onTap: () => showStaffProfile(context, top5[i].id),
                    rank: i + 1,
                    name: top5[i].name,
                    total: top5[i].total,
                    fraction: top5[i].total / topTotal,
                    last: i == top5.length - 1,
                  ),
              ],
            ),
    );

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        facts,
        const SizedBox(height: Dt.gap),
        chart,
        const SizedBox(height: Dt.gap),
        leaderPanel,
      ],
    );
    // Under the board: three cards side by side when there's room.
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 900) return column;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: facts),
            const SizedBox(width: Dt.gap),
            Expanded(child: chart),
            const SizedBox(width: Dt.gap),
            Expanded(child: leaderPanel),
          ],
        );
      },
    );
  }
}

/// One label/value line of the week facts (hairline separators).
class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value, this.last = false});

  final String label;
  final String value;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
      decoration: last
          ? null
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.colorScheme.outline.withValues(alpha: 0.6),
                ),
              ),
            ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: Dt.textMuted(theme),
              ),
            ),
          ),
          const SizedBox(width: Dt.s12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Dt.tab(theme.textTheme.bodyMedium!)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rank, name, a bar scaled to the top performer, and the total.
class _LeaderRow extends StatelessWidget {
  const _LeaderRow({
    super.key,
    required this.onTap,
    required this.rank,
    required this.name,
    required this.total,
    required this.fraction,
    required this.last,
  });

  final int rank;
  final String name;
  final int total;
  final double fraction;
  final bool last;

  /// Opens this person's record.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        decoration: last
            ? null
            : BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outline.withValues(alpha: 0.6),
                  ),
                ),
              ),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: Text(
                '$rank',
                style: Dt.tab(theme.textTheme.labelSmall!)
                    .copyWith(color: Dt.textFaint(theme)),
              ),
            ),
            SizedBox(
              width: 96,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SizedBox(
                  height: 6,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Dt.rMark),
                    child: Stack(
                      children: [
                        Container(
                          color: scheme.onSurface.withValues(alpha: 0.08),
                        ),
                        FractionallySizedBox(
                          widthFactor: fraction.clamp(0.0, 1.0),
                          child: Container(
                            color: scheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Text(
              '$total',
              style: Dt.tab(theme.textTheme.bodyMedium!)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// New vs existing as one split bar (2px gap), with counts and shares
/// written out so the split never relies on colour alone.
class _MixBar extends StatelessWidget {
  const _MixBar({required this.newCount, required this.existingCount});

  final int newCount;
  final int existingCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = newCount + existingCount;
    if (total == 0) {
      return _RailNote('No clients logged yet.', color: Dt.textMuted(theme));
    }
    final newPct = (newCount * 100 / total).round();
    Widget label(String text, Color dot) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: Dt.tab(theme.textTheme.labelSmall!)
              .copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 10,
            child: Row(
              children: [
                if (newCount > 0)
                  Expanded(
                    flex: newCount,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Dt.newGreen(theme.brightness),
                        borderRadius: BorderRadius.horizontal(
                          left: const Radius.circular(Dt.rTag),
                          right: Radius.circular(existingCount == 0 ? 4 : 0),
                        ),
                      ),
                    ),
                  ),
                if (newCount > 0 && existingCount > 0) const SizedBox(width: 2),
                if (existingCount > 0)
                  Expanded(
                    flex: existingCount,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Dt.existingBlue(theme.brightness),
                        borderRadius: BorderRadius.horizontal(
                          right: const Radius.circular(Dt.rTag),
                          left: Radius.circular(newCount == 0 ? 4 : 0),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              label('$newCount new · $newPct%', Dt.newGreen(theme.brightness)),
              label(
                '$existingCount existing · ${100 - newPct}%',
                Dt.existingBlue(theme.brightness),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RailNote extends StatelessWidget {
  const _RailNote(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
    ),
  );
}

// ---------------------------------------------------------------- mobile ----

class _MobileWeekView extends StatefulWidget {
  const _MobileWeekView({
    required this.data,
    required this.selectedDayId,
    required this.onSelectDay,
  });

  final CurrentWeekData data;
  final int? selectedDayId;
  final ValueChanged<int> onSelectDay;

  @override
  State<_MobileWeekView> createState() => _MobileWeekViewState();
}

class _MobileWeekViewState extends State<_MobileWeekView> {
  int? _resolvedDayId;

  @override
  Widget build(BuildContext context) {
    final days = widget.data.days;
    if (days.isEmpty) {
      return const Center(child: Text('This week has no days.'));
    }
    final theme = Theme.of(context);
    final today = trackerClock();
    final todayEntry = days
        .where((d) => _sameDay(d.day.date, today))
        .toList()
        .firstOrNull;

    // A day picked in another week isn't in this one: today, then Monday.
    int? inWeek(int? id) =>
        id != null && days.any((d) => d.day.id == id) ? id : null;
    final selectedId =
        inWeek(widget.selectedDayId) ??
        inWeek(_resolvedDayId) ??
        todayEntry?.day.id ??
        days.first.day.id;
    final index = days.indexWhere((d) => d.day.id == selectedId);
    final day = days[index];
    final pad = clarityHPad(context);
    final narrowTextLayout =
        MediaQuery.sizeOf(context).width - 2 * pad <
        MediaQuery.textScalerOf(context).scale(180);
    void selectDay(int next) {
      final id = days[next].day.id;
      setState(() => _resolvedDayId = id);
      widget.onSelectDay(id);
    }

    final date = Text(
      MediaQuery.sizeOf(context).width < 600
          ? DateFormat('EEEE d MMM').format(day.day.date)
          : '${DateFormat('EEEE').format(day.day.date)} · ${DateFormat('d MMMM y').format(day.day.date)}',
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    final off = day.rows.where((r) => day.isOff(r.staffId)).length;
    final about = Text(
      [
        '${day.workingRows.length} staff',
        if (day.isHoliday) 'Holiday' else if (off > 0) '$off off',
      ].join(' · '),
      style: theme.textTheme.bodySmall?.copyWith(color: Dt.textMuted(theme)),
    );
    // Who's off, leave and the week's own actions, behind one button.
    final more = _MobileWeekMenu(week: widget.data.week, dayId: day.day.id);

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            pad,
            narrowTextLayout ? Dt.s12 : SectionTabs.top,
            pad,
            Dt.s4,
          ),
          child: narrowTextLayout
              ? AppField(
                  'Day',
                  child: AppSelect<int>(
                    key: ValueKey(day.day.id),
                    value: index,
                    isExpanded: true,
                    decoration: const InputDecoration(),
                    items: [
                      for (final (i, entry) in days.indexed)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            DateFormat('EEEE').format(entry.day.date),
                          ),
                        ),
                    ],
                    onChanged: (next) {
                      if (next != null) selectDay(next);
                    },
                  ),
                )
              : UnderlineTabs<int>(
                  tabs: [
                    for (final (i, d) in days.indexed)
                      (i, DateFormat('EEE').format(d.day.date)),
                  ],
                  selected: index,
                  onChanged: selectDay,
                ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, Dt.s12, pad, Dt.s32),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [date, const SizedBox(height: 2), about],
                    ),
                  ),
                  more,
                ],
              ),
              if (widget.data.notes[day.day.id] case final note?) ...[
                const SizedBox(height: Dt.s4),
                Row(
                  children: [
                    Icon(
                      Icons.sticky_note_2_outlined,
                      size: 14,
                      color: Dt.textMuted(theme),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        note,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Dt.textMuted(theme),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: Dt.s12),
              // One card: column headings once, then a row per person.
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: context.clarity.surface,
                  borderRadius: BorderRadius.circular(Dt.rLg),
                  border: Border.all(color: context.clarity.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MobileHeadings(stacked: narrowTextLayout),
                    for (final (i, row) in day.rows.indexed) ...[
                      if (i > 0)
                        Divider(height: 1, color: context.clarity.border),
                      _MobileStaffRow(
                        key: ValueKey('mobile-${day.day.id}-${row.staffId}'),
                        day: day,
                        row: row,
                        stacked: narrowTextLayout,
                        showZero: true,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Dt.s8),
              Text(
                'Tap a name to mark time off. Tap + to add one.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Dt.textMuted(theme),
                ),
              ),
              const SizedBox(height: Dt.s8),
              _daySummaryCard(context, day),
            ],
          ),
        ),
      ],
    );
  }

  Widget _daySummaryCard(BuildContext context, DayWithCounts day) {
    final theme = Theme.of(context);
    final working = day.workingRows;
    final n = working.fold<int>(0, (a, r) => a + r.newClients);
    final e = working.fold<int>(0, (a, r) => a + r.existingClients);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Dt.s16),
      decoration: BoxDecoration(
        color: context.clarity.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: context.clarity.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _sum(
              context,
              'New total',
              '$n',
              Dt.newGreen(theme.brightness),
            ),
          ),
          Expanded(
            child: _sum(
              context,
              'Existing total',
              '$e',
              Dt.existingBlue(theme.brightness),
            ),
          ),
          Expanded(child: _sum(context, 'Day total', '${n + e}', null)),
        ],
      ),
    );
  }

  Widget _sum(BuildContext context, String label, String value, Color? color) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(label, textAlign: TextAlign.center, style: microLabel(theme)),
        const SizedBox(height: Dt.s4),
        Text(
          value,
          style: Dt.tab(theme.textTheme.titleLarge!)
              .copyWith(fontWeight: FontWeight.w600, color: color),
        ),
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// One compact labelled count field used by the mobile staff row.
class InlineCountPair extends StatelessWidget {
  const InlineCountPair({
    super.key,
    required this.isNew,
    required this.newClients,
    required this.existingClients,
    required this.showZero,
    required this.actions,
    required this.day,
    required this.row,
    required this.newColor,
    required this.newColorBright,
    required this.existingColor,
    required this.existingColorBright,
    required this.context,
    required this.theme,
    this.confirmEdit,
  });

  /// Set while the day is a locked future day (see [NumericField]).
  final Future<bool> Function()? confirmEdit;

  final bool isNew;
  final int newClients;
  final int existingClients;
  final bool showZero;
  final AppActions actions;
  final DayWithCounts day;
  final NamedClientCount row;
  final Color newColor;
  final Color newColorBright;
  final Color existingColor;
  final Color existingColorBright;
  final BuildContext context;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final accent = isNew ? newColor : existingColor;
    final bright = isNew ? newColorBright : existingColorBright;
    final v = isNew ? newClients : existingClients;

    return NumericField(
      value: v,
      showZero: showZero,
      plusOne: PlusOne.always,
      // Room for the number plus the always-visible "+"; tall enough to tap.
      width: _mobileFieldWidth,
      height: 44,
      plusSize: 44,
      fontSize: AppText.title.fontSize!,
      accent: accent,
      valueColor: bright,
      placeholder: '–',
      confirmEdit: confirmEdit,
      dimGuarded: isFutureDay(day.day.date),
      onClear: () => actions.undoCount(day.day.id, row.staffId, isNew),
      onChanged: (nv) => actions.saveCount(
        dayId: day.day.id,
        staffId: row.staffId,
        newClients: isNew ? nv : newClients,
        existingClients: isNew ? existingClients : nv,
      ),
    );
  }
}

// The number, then a "+" of 44 by 44.
const _mobileFieldWidth = 88.0;

/// "Staff · New · Existing · Total" over the phone list.
class _MobileHeadings extends StatelessWidget {
  const _MobileHeadings({required this.stacked});

  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget head(String text, double width, {Color? dot}) => SizedBox(
      width: width,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[MeaningDot(dot), const SizedBox(width: 4)],
            Text(text, style: microLabel(theme)),
          ],
        ),
      ),
    );
    // (No fill: it would cover the card's corners.)
    return Container(
      padding: const EdgeInsets.fromLTRB(Dt.s16, 10, Dt.s12, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.clarity.border)),
      ),
      child: Row(
        children: [
          if (stacked)
            const Spacer()
          else
            Expanded(child: TrText('Staff', style: microLabel(theme))),
          head('New', _mobileFieldWidth, dot: Dt.newGreen(theme.brightness)),
          const SizedBox(width: Dt.s8),
          head(
            'Existing',
            _mobileFieldWidth,
            dot: Dt.existingBlue(theme.brightness),
          ),
        ],
      ),
    );
  }
}

class _MobileStaffRow extends ConsumerWidget {
  const _MobileStaffRow({
    super.key,
    required this.day,
    required this.row,
    required this.showZero,
    required this.stacked,
  });

  final DayWithCounts day;
  final NamedClientCount row;
  final bool showZero;
  final bool stacked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A display preference of this device (not of the week).
    final showZero = ref.watch(showZerosProvider) && this.showZero;
    final actions = ref.read(appActionsProvider);
    final theme = Theme.of(context);
    final isOff = day.isOff(row.staffId);
    final monday = DateTime(
      day.day.date.year,
      day.day.date.month,
      day.day.date.day - day.day.date.weekday + 1,
    );
    ref.watch(weekLeaveProvider(monday));
    final onLeave = isOff && onLeaveOn(ref, monday, day.day.date, row.staffId);
    final confirmEdit = isDayGuarded(ref, day.day.id, day.day.date)
        ? () => confirmFutureDayEdit(
            context,
            ref,
            dayId: day.day.id,
            date: day.day.date,
          )
        : null;

    final name = InkWell(
      onTap: () => showTimeOffDialog(
        context,
        ref,
        staffId: row.staffId,
        staffName: row.staffName,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    row.staffName,
                    maxLines: stacked ? null : 2,
                    overflow: stacked ? null : TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: isOff
                          ? Dt.textMuted(theme)
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (ref.watch(linkedStaffProvider)?.id == row.staffId) ...[
                  const SizedBox(width: 6),
                  const YouTag(),
                ],
              ],
            ),
            if (!isOff && row.total > 0)
              Text(
                '${row.total} ${row.total == 1 ? 'client' : 'clients'}',
                style: Dt.tab(theme.textTheme.bodySmall!)
                    .copyWith(color: Dt.textMuted(theme)),
              ),
          ],
        ),
      ),
    );
    final counts = <Widget>[
      if (isOff)
        SizedBox(
          width: _mobileFieldWidth * 2 + Dt.s8,
          height: 44,
          child: Center(
            child: onLeave
                ? OnLeaveMark(key: ValueKey('tracker-on-leave-${row.staffId}'))
                : Text(
                    'Off this day',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                      color: Dt.textMuted(theme),
                    ),
                  ),
          ),
        )
      else ...[
        InlineCountPair(
          isNew: true,
          newClients: row.newClients,
          existingClients: row.existingClients,
          showZero: showZero,
          actions: actions,
          day: day,
          row: row,
          newColor: Dt.newGreen(theme.brightness),
          newColorBright: Dt.newGreenBright(theme.brightness),
          existingColor: Dt.existingBlue(theme.brightness),
          existingColorBright: Dt.existingBlueBright(theme.brightness),
          context: context,
          theme: theme,
          confirmEdit: confirmEdit,
        ),
        const SizedBox(width: Dt.s8),
        InlineCountPair(
          isNew: false,
          newClients: row.newClients,
          existingClients: row.existingClients,
          showZero: showZero,
          actions: actions,
          day: day,
          row: row,
          newColor: Dt.newGreen(theme.brightness),
          newColorBright: Dt.newGreenBright(theme.brightness),
          existingColor: Dt.existingBlue(theme.brightness),
          existingColorBright: Dt.existingBlueBright(theme.brightness),
          context: context,
          theme: theme,
          confirmEdit: confirmEdit,
        ),
      ],
    ];
    final now = trackerClock();
    final emptyToday = !isOff && row.total == 0 && _sameDay(day.day.date, now);
    return Container(
      key: emptyToday ? ValueKey('tracker-empty-${row.staffId}') : null,
      color: emptyToday
          ? context.clarity.warningBg.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.35 : 0.8,
            )
          : null,
      padding: const EdgeInsets.fromLTRB(Dt.s16, 6, Dt.s12, 6),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                name,
                const SizedBox(height: Dt.s4),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: counts),
              ],
            )
          : Row(
              children: [
                Expanded(child: name),
                const SizedBox(width: Dt.s8),
                ...counts,
              ],
            ),
    );
  }
}

/// "On leave" in a cell: approved leave, shown as off.
class OnLeaveMark extends StatelessWidget {
  const OnLeaveMark({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Tooltip(
      message: 'On approved leave',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: c.accentSoft,
          borderRadius: BorderRadius.circular(Dt.rTag),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.luggage_outlined, size: 11, color: c.accent),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                'On leave',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: Dt.font,
                  fontSize: AppText.smallest.fontSize,
                  fontWeight: FontWeight.w600,
                  color: c.accent,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- helpers ---

/// ISO-8601 week number (the spreadsheet's "Week 41" convention).
/// Counted from the week's Thursday, so days around New Year land in the
/// right year's week (Fri 1 Jan 2027 is week 53 of 2026, never week 0).
int isoWeekNumber(DateTime date) {
  final day = DateTime.utc(date.year, date.month, date.day);
  final thursday = day.add(Duration(days: DateTime.thursday - day.weekday));
  final ordinal = thursday.difference(DateTime.utc(thursday.year)).inDays;
  return ordinal ~/ 7 + 1;
}
