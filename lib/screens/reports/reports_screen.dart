import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

import '../../widgets/parts/parts.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show today;
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../repositories/report_repository.dart';
import '../../repositories/revenue_repository.dart';
import '../../models/holidays.dart';
import '../../services/app_links.dart';
import '../../services/export_actions.dart';
import '../../services/print_views.dart';
import '../../services/report_export.dart';
import '../../services/table_export.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/card_board.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/clarity.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/section_tabs.dart';
import '../applications/applications_quick_view.dart' show FirstFew;
import '../applications/applications_screen.dart'
    show ApplicationUpdateRow, openApplicationByKey, showApplicationDetails;
import '../../services/student_history.dart';
import '../../services/students_checks.dart';
import '../../services/students_service.dart';
import '../dashboard/overview_cards.dart' show rankCounts, destinationCountry;
import '../news/country_flag.dart';
import 'staff_work.dart';
import '../../services/favourites_service.dart';
import '../../widgets/star_button.dart';
import '../../l10n/words.dart';

part 'quick_view.dart';
part 'report_charts.dart';
part 'report_trends.dart';
part 'staff_profile.dart';
part 'compare_periods.dart';
part 'daily_summary.dart';
part 'period_reports.dart';
part 'trend_outlook.dart';
part 'students_report.dart';

enum ReportPeriod { day, week, month, year, custom }

/// A starred report, for the menu: "Students report", "Revenue · Month".
/// Null for one this version doesn't know.
String? reportFavouriteLabel(String ref) {
  final parts = ref.split('|');
  final view = SectionTab.reports
      .where((v) => v.name == parts.first)
      .firstOrNull;
  if (view == null) return null;
  final period = parts.length > 1
      ? ReportPeriod.values.where((p) => p.name == parts[1]).firstOrNull
      : null;
  if (period == null) return '${view.label} report';
  final p = period.name;
  return '${view.label} · ${p[0].toUpperCase()}${p.substring(1)}';
}

/// Who saw how many clients, for a day, a week or a month. Open to anyone
/// without signing in (read-only); the admin also gets "Edit in tracker".
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  /// The report open: clients (the period report), applications, students,
  /// revenue, longer-term trends or a comparison. "What's going on now" is
  /// the Overview, the first tab.
  // Remembered on this device (Settings-free): the page reopens as left.
  late SectionTab _viewSaved = ref
      .read(uiPrefProvider)
      .pick('reports.view', SectionTab.reports, SectionTab.details);
  SectionTab get _view => _viewSaved;
  set _view(SectionTab v) {
    _viewSaved = v;
    ref.read(uiPrefProvider).set('reports.view', v.name);
  }

  // Remembered on this device (Settings-free): the page reopens as left.
  late ReportPeriod _periodSaved = ref
      .read(uiPrefProvider)
      .pick('reports.period', ReportPeriod.values, ReportPeriod.week);
  // A custom period needs its dates; without them, the week.
  ReportPeriod get _period =>
      _periodSaved == ReportPeriod.custom && _customSaved == null
      ? ReportPeriod.week
      : _periodSaved;
  set _period(ReportPeriod v) {
    _periodSaved = v;
    ref.read(uiPrefProvider).set('reports.period', v.name);
  }

  /// The dates of a custom period, remembered on this device too.
  late (DateTime, DateTime)? _customSaved = _readCustom();
  (DateTime, DateTime)? _readCustom() {
    final parts = (ref.read(uiPrefProvider).get('reports.custom') ?? '').split(
      '|',
    );
    if (parts.length != 2) return null;
    final from = DateTime.tryParse(parts[0]), to = DateTime.tryParse(parts[1]);
    if (from == null || to == null || to.isBefore(from)) return null;
    return (from, to);
  }

  set _custom((DateTime, DateTime) v) {
    _customSaved = v;
    final f = DateFormat('yyyy-MM-dd');
    ref
        .read(uiPrefProvider)
        .set('reports.custom', '${f.format(v.$1)}|${f.format(v.$2)}');
  }

  /// Asks for the dates of a custom period; keeps the current period if
  /// the picker is closed without choosing.
  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final current = _customSaved ?? _range;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: today,
      initialDateRange: DateTimeRange(
        start: current.$1.isAfter(today) ? today : current.$1,
        end: current.$2.isAfter(today) ? today : current.$2,
      ),
      helpText: 'Report dates',
      saveText: 'Show',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _custom = (
        DateTime(picked.start.year, picked.start.month, picked.start.day),
        DateTime(picked.end.year, picked.end.month, picked.end.day),
      );
      _period = ReportPeriod.custom;
    });
  }

  /// How many days the custom period covers.
  int get _customDays {
    final (from, to) = _range;
    return to.difference(from).inDays + 1;
  }

  /// Compare with the same period a year earlier instead of the one before.
  bool _vsLastYear = false;
  DateTime _anchor = _lastWeekday(DateTime.now());

  @override
  void initState() {
    super.initState();
    // Opened from History's "View report": show that week in Details.
    final requested = ref.read(reportWeekRequestProvider);
    if (requested != null) _openWeek(requested);
    final starred = ref.read(reportViewRequestProvider);
    if (starred != null) _openStarred(starred);
  }

  /// Opens a starred report (its part and, for those with one, period).
  void _openStarred(String starred) {
    final parts = starred.split('|');
    final view = SectionTab.reports
        .where((v) => v.name == parts.first)
        .firstOrNull;
    if (view != null) _view = view;
    if (parts.length > 1) {
      final p = ReportPeriod.values.where((p) => p.name == parts[1]);
      if (p.isNotEmpty && p.first != ReportPeriod.custom) _period = p.first;
    }
    // Cleared after the build, so the request is only acted on once.
    Future.microtask(() {
      if (mounted) ref.read(reportViewRequestProvider.notifier).set(null);
    });
  }

  void _openWeek(DateTime day) {
    _view = SectionTab.details;
    _period = ReportPeriod.week;
    _anchor = day;
    // Cleared after the build, so the request is only acted on once.
    Future.microtask(() {
      if (mounted) ref.read(reportWeekRequestProvider.notifier).set(null);
    });
  }

  /// Money and applications come in on any day, so their week runs to
  /// Sunday; client numbers are tracked Monday to Friday.
  bool get _wholeWeek =>
      _view == SectionTab.revenue || _view == SectionTab.applications;

  (DateTime, DateTime) get _range {
    final a = DateTime(_anchor.year, _anchor.month, _anchor.day);
    return switch (_period) {
      ReportPeriod.day => (a, a),
      ReportPeriod.week => (
        a.subtract(Duration(days: a.weekday - 1)),
        a.subtract(Duration(days: a.weekday - (_wholeWeek ? 7 : 5))),
      ),
      ReportPeriod.month => (
        DateTime(a.year, a.month, 1),
        DateTime(a.year, a.month + 1, 0),
      ),
      ReportPeriod.year => (DateTime(a.year, 1, 1), DateTime(a.year, 12, 31)),
      ReportPeriod.custom => _customSaved!,
    };
  }

  void _step(int delta) => setState(() {
    _anchor = switch (_period) {
      ReportPeriod.day => _stepWeekday(_anchor, delta),
      ReportPeriod.week => _anchor.add(Duration(days: 7 * delta)),
      ReportPeriod.month => DateTime(_anchor.year, _anchor.month + delta, 1),
      ReportPeriod.year => DateTime(_anchor.year + delta, 1, 1),
      ReportPeriod.custom => _anchor,
    };
    // A custom period steps by its own length.
    if (_period == ReportPeriod.custom) {
      final (from, to) = _customSaved!;
      final shift = Duration(days: _customDays * delta);
      _custom = (
        DateTime(from.year, from.month, from.day + shift.inDays),
        DateTime(to.year, to.month, to.day + shift.inDays),
      );
    }
  });

  bool get _isCurrent {
    final (from, to) = _range;
    final today = DateTime.now();
    final t = DateTime(today.year, today.month, today.day);
    return !t.isBefore(from) && !t.isAfter(to) ||
        (_period == ReportPeriod.day && _sameDay(_anchor, _lastWeekday(t)));
  }

  /// The period before, for comparisons ([previousReportRange]).
  (DateTime, DateTime) get _previousRange => previousReportRange(
    _period,
    _range,
    today: today(),
    vsLastYear: _vsLastYear,
    customDays: _customDays,
  );

  String get _previousLabel => _vsLastYear
      ? switch (_period) {
          ReportPeriod.day => 'same day last year',
          ReportPeriod.week => 'same week last year',
          ReportPeriod.month => 'same month last year',
          ReportPeriod.year => 'last year',
          ReportPeriod.custom => 'same dates last year',
        }
      : switch (_period) {
          ReportPeriod.day => 'previous day',
          // (Looking back at October, "last month" would mean September.)
          ReportPeriod.week => _isCurrent ? 'last week' : 'the week before',
          ReportPeriod.month => _isCurrent ? 'last month' : 'the month before',
          ReportPeriod.year => _isCurrent ? 'last year' : 'the year before',
          ReportPeriod.custom => 'the $_customDays days before',
        };

  /// Phones: "28 Dec – 1 Jan"; what it is stands beside it.
  String get _shortLabel {
    final (from, to) = _range;
    final year = to.year == DateTime.now().year ? '' : ' y';
    return switch (_period) {
      ReportPeriod.day => DateFormat('EEE d MMM$year').format(from),
      ReportPeriod.week =>
        '${DateFormat('d MMM').format(from)} – '
            '${DateFormat('d MMM').format(to)}',
      _ => _label,
    };
  }

  String get _label {
    final (from, to) = _range;
    return switch (_period) {
      ReportPeriod.day => DateFormat('EEEE d MMMM y').format(from),
      ReportPeriod.week =>
        'Week of ${DateFormat('d MMM').format(from)} – '
            '${DateFormat('d MMM y').format(to)}',
      ReportPeriod.month => DateFormat('MMMM y').format(from),
      ReportPeriod.year => DateFormat('y').format(from),
      ReportPeriod.custom =>
        _sameDay(from, to)
            ? DateFormat('EEEE d MMMM y').format(from)
            : '${DateFormat(from.year == to.year ? 'd MMM' : 'd MMM y').format(from)}'
                  ' – ${DateFormat('d MMM y').format(to)}',
    };
  }

  @override
  Widget build(BuildContext context) {
    // The page may already be open in the background when History asks
    // for a week.
    ref.listen(reportWeekRequestProvider, (_, day) {
      if (day != null) setState(() => _openWeek(day));
    });
    final report = ref.watch(reportProvider(_range));
    final previous = ref.watch(reportProvider(_previousRange));
    // Admin and admin team can jump from a report to edit its week.
    final isAdmin = ref.watch(canEditProvider);
    final theme = Theme.of(context);
    final oneDay =
        _period == ReportPeriod.day ||
        (_period == ReportPeriod.custom && _customDays == 1);
    final ranged = !oneDay && report.days.isNotEmpty;
    // A year, or custom dates over two months: by month rather than day.
    final yearly =
        _period == ReportPeriod.year ||
        (_period == ReportPeriod.custom && _customDays > 63);
    final prior = previous.days.isEmpty ? null : previous;

    // Only the parts this person may see.
    final views = ref.watch(sectionTabsProvider(AppTab.reports));
    // Reports already open: a starred one picked from the menu.
    ref.listen(reportViewRequestProvider, (_, next) {
      if (next != null) setState(() => _openStarred(next));
    });
    final view = views.contains(_view) ? _view : SectionTab.details;
    final periodic =
        view == SectionTab.details ||
        view == SectionTab.applications ||
        view == SectionTab.revenue;
    // What a star here keeps: the part, and its period (not custom dates).
    final starRef = !periodic
        ? view.name
        : _period == ReportPeriod.custom
        ? null
        : '${view.name}|${_period.name}';

    return LayoutBuilder(
      builder: (context, viewport) {
        final compact = viewport.maxWidth < 760;
        final phone = MediaQuery.sizeOf(context).width < 600;
        final pad = clarityHPad(context);
        final toolbar = _Toolbar(
          period: _period,
          label: _label,
          shortLabel: _shortLabel,
          isCurrent: _isCurrent,
          lastUpdated: report.lastUpdated,
          onPeriod: (p) => p == ReportPeriod.custom
              ? _pickCustom()
              : setState(() => _period = p),
          onPickCustom: _pickCustom,
          vsLastYear: _vsLastYear,
          onVsLastYear: (v) => setState(() => _vsLastYear = v),
          onStep: _step,
          onToday: () => setState(() {
            _anchor = _lastWeekday(DateTime.now());
            // Custom dates move to end today, keeping their length.
            if (_period == ReportPeriod.custom) {
              final now = DateTime.now();
              final t = DateTime(now.year, now.month, now.day);
              _custom = (DateTime(t.year, t.month, t.day - _customDays + 1), t);
            }
          }),
          editWeekId:
              isAdmin &&
                  view == SectionTab.details &&
                  (_period == ReportPeriod.day || _period == ReportPeriod.week)
              ? report.days.firstOrNull?.weekId
              : null,
          report: report,
          previous: prior,
          forClients: view == SectionTab.details,
          onSideBySide: () {
            final f = DateFormat('yyyy-MM-dd');
            final (a, b) = (_range, _previousRange);
            ref
                .read(uiPrefProvider)
                .set(
                  'reports.compare',
                  [a.$1, a.$2, b.$1, b.$2].map(f.format).join('|'),
                );
            setState(() => _view = SectionTab.compare);
          },
        );
        final kpis = _Kpis(
          target: ref.watch(dailyTargetProvider),
          report: report,
          previous: prior,
          against: _previousLabel,
          period: oneDay ? ReportPeriod.day : _period,
          compact: compact,
          withTotal: !phone,
        );
        final chart = _Panel(
          title: yearly ? 'Clients by month' : 'Clients by day',
          icon: Icons.bar_chart,
          trailingWidget: const _Legend(),
          child: yearly
              ? _BucketBars(
                  buckets: report.months,
                  label: (m) => DateFormat('MMM').format(m),
                  tooltip: (m) => DateFormat('MMMM y').format(m),
                )
              : _DayBars(days: report.days),
        );
        final body = ListView(
          // Another report starts at its top.
          key: ValueKey('report-${view.name}'),
          padding: EdgeInsets.fromLTRB(pad, phone ? 4 : 16, pad, 28),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (periodic) ...[
                      toolbar,
                      SizedBox(height: phone ? 4 : 14),
                    ],
                    if (view == SectionTab.students)
                      _StudentsReport(
                        key: const ValueKey('students-report'),
                        compact: compact,
                      )
                    else if (view == SectionTab.trends)
                      _TrendsView(
                        key: const ValueKey('trends'),
                        compact: compact,
                      )
                    else if (view == SectionTab.compare)
                      _CompareView(
                        key: const ValueKey('compare'),
                        compact: compact,
                      )
                    else if (view == SectionTab.applications)
                      _ApplicationsReport(
                        key: const ValueKey('applications-report'),
                        from: _range.$1,
                        to: _range.$2,
                        previousFrom: _previousRange.$1,
                        previousTo: _previousRange.$2,
                        against: _previousLabel,
                        compact: compact,
                      )
                    else if (view == SectionTab.revenue)
                      _RevenueReport(
                        key: const ValueKey('revenue-report'),
                        from: _range.$1,
                        to: _range.$2,
                        previousFrom: _previousRange.$1,
                        previousTo: _previousRange.$2,
                        against: _previousLabel,
                        period: oneDay ? ReportPeriod.day : _period,
                        compact: compact,
                      )
                    else ...[
                      if (phone)
                        _MainFigure(
                          report: report,
                          previous: prior,
                          against: _previousLabel,
                        )
                      else
                        kpis,
                      // Phones: one answer and its chart first.
                      if (phone) ...[
                        if (ranged) ...[const SizedBox(height: 12), chart],
                        const SizedBox(height: 12),
                        kpis,
                      ],
                      const SizedBox(height: 12),
                      CardBoard(
                        boardKey: 'reports.clients',
                        // Wide tables: moved up and down.
                        maxColumns: 1,
                        cards: [
                          if (ranged && !phone) BoardCard('chart', chart),
                          BoardCard(
                            'staff',
                            _Panel(
                              title: 'Clients by staff',
                              icon: Icons.groups_outlined,
                              trailing: report.days.isEmpty
                                  ? null
                                  : '${report.staffWithClients} of '
                                        '${report.staff.length} saw clients',
                              child: report.days.isEmpty
                                  ? _Empty(period: _period)
                                  : _StaffTable(
                                      report: report,
                                      previous: prior,
                                      against: _previousLabel,
                                      compact: compact,
                                    ),
                            ),
                          ),
                          if (ranged && !yearly)
                            BoardCard(
                              'active',
                              _ActiveStaffPanel(report: report),
                            ),
                          if (ranged && yearly)
                            BoardCard(
                              'months',
                              _Panel(
                                title: 'Month by month',
                                icon: Icons.calendar_month_outlined,
                                child: _BucketTable(
                                  buckets: report.months,
                                  label: (m) => DateFormat('MMMM').format(m),
                                  compact: compact,
                                ),
                              ),
                            ),
                          if (ranged && !yearly) ...[
                            BoardCard(
                              'matrix',
                              _Panel(
                                title: 'Staff by day',
                                icon: Icons.grid_on_outlined,
                                child: _StaffDayMatrix(report: report),
                              ),
                            ),
                            BoardCard(
                              'days',
                              _Panel(
                                title: 'Day by day',
                                icon: Icons.calendar_view_day_outlined,
                                child: _DayTable(
                                  report: report,
                                  compact: compact,
                                  onOpenWeek: isAdmin
                                      ? (weekId) => ref
                                            .read(appActionsProvider)
                                            .selectTab(
                                              AppTab.week,
                                              weekId: weekId,
                                            )
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      // (One day has a single card.)
                      if (ranged)
                        const BoardFoot(boardKey: 'reports.clients', cards: []),
                    ],
                    // About the tracker's numbers: not the students'.
                    if (view != SectionTab.students) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Numbers for staff marked off are excluded. The daily '
                        'average counts working days so far, skipping holidays.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Dt.textMuted(theme),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionTabs(
              tab: view,
              onPart: (v) => setState(() => _view = v),
              beside: starRef == null || !ref.watch(favouritesAvailableProvider)
                  ? null
                  : StarButton(
                      kind: FavouriteKind.report,
                      id: starRef,
                      what: 'this report (it shows in the menu)',
                    ),
            ),
            Expanded(child: body),
          ],
        );
      },
    );
  }
}

// ------------------------------------------------------------- toolbar ----

class _Toolbar extends ConsumerWidget {
  const _Toolbar({
    required this.period,
    required this.label,
    required this.shortLabel,
    required this.isCurrent,
    required this.lastUpdated,
    required this.onPeriod,
    required this.onPickCustom,
    required this.vsLastYear,
    required this.onVsLastYear,
    required this.onStep,
    required this.onToday,
    required this.editWeekId,
    required this.report,
    this.previous,
    this.forClients = true,
    this.onSideBySide,
  });

  /// Opens Compare with this period and the one it's compared with.
  final VoidCallback? onSideBySide;

  /// The client report: its downloads, last entry and "Edit in tracker".
  /// Applications and Revenue only use the period.
  final bool forClients;

  /// The comparison period (for the downloads).
  final Report? previous;

  /// Comparing with a year earlier rather than the previous period.
  final bool vsLastYear;
  final ValueChanged<bool> onVsLastYear;

  /// The period on screen, for the Download menu.
  final Report report;

  final ReportPeriod period;
  final String label;

  /// For phones; files keep the whole one.
  final String shortLabel;
  final bool isCurrent;
  final DateTime? lastUpdated;
  final ValueChanged<ReportPeriod> onPeriod;

  /// Opens the date picker for a custom period.
  final VoidCallback onPickCustom;
  final ValueChanged<int> onStep;
  final VoidCallback onToday;

  /// Set for the admin on a day/week view: opens that week in the tracker.
  final int? editWeekId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final unit = switch (period) {
      ReportPeriod.day => 'day',
      ReportPeriod.week => 'week',
      ReportPeriod.month => 'month',
      ReportPeriod.year => 'year',
      ReportPeriod.custom => 'period',
    };
    final phone = MediaQuery.sizeOf(context).width < 600;
    final segments = SegmentedButton<ReportPeriod>(
      key: const ValueKey('reports-period'),
      segments: [
        const ButtonSegment(value: ReportPeriod.day, label: TrText('Day')),
        const ButtonSegment(value: ReportPeriod.week, label: Text('Week')),
        const ButtonSegment(value: ReportPeriod.month, label: Text('Month')),
        const ButtonSegment(value: ReportPeriod.year, label: Text('Year')),
        // Phones: an icon, so five segments still fit.
        ButtonSegment(
          value: ReportPeriod.custom,
          tooltip: 'Choose dates',
          label: phone
              ? const Icon(Icons.date_range, size: 18)
              : const Text('Custom'),
        ),
      ],
      selected: {period},
      showSelectedIcon: false,
      // Four segments must fit a phone: full width, equal segments.
      expandedInsets: MediaQuery.sizeOf(context).width < 600
          ? EdgeInsets.zero
          : null,
      style: MediaQuery.sizeOf(context).width < 600 ? Dt.phoneSegments : null,
      onSelectionChanged: (s) => onPeriod(s.first),
    );
    final custom = period == ReportPeriod.custom;
    final navigator = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Previous $unit',
          visualDensity: VisualDensity.compact,
          onPressed: () => onStep(-1),
          icon: const Icon(Icons.chevron_left, size: 18),
        ),
        // The arrows either side of what they change. Custom dates: tap
        // them to choose others.
        Flexible(
          child: InkWell(
            key: const ValueKey('reports-custom-dates'),
            onTap: custom ? onPickCustom : null,
            borderRadius: BorderRadius.circular(Dt.rSm),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: custom ? 4 : 0,
                vertical: 4,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      phone ? shortLabel : label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (custom) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.edit_calendar_outlined,
                      size: 16,
                      color: Dt.textMuted(theme),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next $unit',
          visualDensity: VisualDensity.compact,
          onPressed: () => onStep(1),
          icon: const Icon(Icons.chevron_right, size: 18),
        ),
        // (Phones: behind the dots.)
        if (!isCurrent && !phone) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: onToday, child: const TrText('Today')),
        ],
      ],
    );
    final muted = Dt.textMuted(theme);
    final lastEntry = lastUpdated == null || !forClients
        ? null
        : Text(
            'Last entry ${_relative(lastUpdated!)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(color: muted),
          );
    final compare = period == ReportPeriod.year
        ? null
        : PopupMenuButton<int>(
            key: const ValueKey('reports-compare-menu'),
            tooltip: 'What to compare with',
            position: PopupMenuPosition.under,
            initialValue: vsLastYear ? 1 : 0,
            onSelected: (v) =>
                v == 2 ? onSideBySide?.call() : onVsLastYear(v == 1),
            itemBuilder: (_) => [
              PopupMenuItem(
                height: Dt.menuRow,
                value: 0,
                child: Text('Compare with the previous $unit'),
              ),
              PopupMenuItem(
                height: Dt.menuRow,
                value: 1,
                child: Text('Compare with the same $unit last year'),
              ),
              if (onSideBySide != null) ...[
                const PopupMenuDivider(),
                const PopupMenuItem(
                  key: ValueKey('reports-side-by-side'),
                  height: Dt.menuRow,
                  value: 2,
                  child: Text('Side by side with any dates…'),
                ),
              ],
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.compare_arrows, size: 15, color: muted),
                  const SizedBox(width: 4),
                  Text(
                    vsLastYear ? 'vs last year' : 'vs previous $unit',
                    style: theme.textTheme.labelSmall?.copyWith(color: muted),
                  ),
                  Icon(Icons.arrow_drop_down, size: 16, color: muted),
                ],
              ),
            ),
          );
    final download = _DownloadMenu(
      report: report,
      title: label,
      previous: previous,
    );
    final edit = editWeekId == null
        ? null
        : OutlinedButton.icon(
            onPressed: () => ref
                .read(appActionsProvider)
                .selectTab(AppTab.week, weekId: editWeekId),
            icon: const Icon(Icons.edit_outlined, size: 14),
            label: const Text('Edit in tracker'),
          );

    // Phones have everything in it; tablets the files and the way to the
    // tracker.
    final more = PhoneMoreMenu(
      key: const ValueKey('reports-more'),
      items: [
        if (phone && !isCurrent)
          (
            key: const ValueKey('reports-today'),
            icon: Icons.today_outlined,
            label: 'Back to today',
            onTap: onToday,
          ),
        if (phone && period != ReportPeriod.year) ...[
          (
            key: const ValueKey('reports-against'),
            icon: Icons.compare_arrows,
            label: vsLastYear
                ? 'Compare with the previous $unit'
                : 'Compare with the same $unit last year',
            onTap: () => onVsLastYear(!vsLastYear),
          ),
          if (onSideBySide != null)
            (
              key: const ValueKey('reports-side-by-side'),
              icon: Icons.vertical_split_outlined,
              label: 'Side by side with any dates…',
              onTap: onSideBySide!,
            ),
        ],
        if (editWeekId != null)
          (
            key: const ValueKey('reports-edit'),
            icon: Icons.edit_outlined,
            label: 'Edit in tracker',
            onTap: () => ref
                .read(appActionsProvider)
                .selectTab(AppTab.week, weekId: editWeekId),
          ),
        if (forClients)
          for (final (kind, icon, text) in const [
            ('xlsx', Icons.table_view_outlined, 'Save as Excel'),
            ('pdf', Icons.picture_as_pdf_outlined, 'Save as PDF'),
            ('print', Icons.print_outlined, 'Printable page'),
          ])
            (
              key: ValueKey('reports-$kind'),
              icon: icon,
              label: text,
              onTap: () =>
                  _downloadReport(context, ref, kind, report, label, previous),
            ),
      ],
    );

    // Phones: one line. The length of time, the dates between their
    // arrows, and everything else behind the dots.
    if (phone) {
      const names = {
        ReportPeriod.day: 'Day',
        ReportPeriod.week: 'Week',
        ReportPeriod.month: 'Month',
        ReportPeriod.year: 'Year',
        ReportPeriod.custom: 'Dates',
      };
      return Row(
        children: [
          PopupMenuButton<ReportPeriod>(
            key: const ValueKey('reports-period'),
            tooltip: 'How long',
            position: PopupMenuPosition.under,
            initialValue: period,
            onSelected: onPeriod,
            itemBuilder: (_) => [
              for (final p in ReportPeriod.values)
                PopupMenuItem(
                  key: ValueKey('reports-period-${p.name}'),
                  height: context.sizes.menuRow,
                  value: p,
                  child: Text(
                    p == ReportPeriod.custom ? 'Choose dates…' : names[p]!,
                  ),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    names[period]!,
                    style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more, size: 20, color: Dt.textMuted(theme)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: navigator),
          ),
          more,
        ],
      );
    }

    // Tablets: fixed lines, each the same height whatever the
    // period, so switching Day / Week / Month / Year never moves the page.
    if (MediaQuery.sizeOf(context).width < 1050) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerLeft, child: segments),
          const SizedBox(height: 8),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(child: navigator),
                ?compare,
                if (forClients) more,
              ],
            ),
          ),
          // The same height with and without it: the page stays put.
          if (forClients)
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(20),
              child: lastEntry,
            ),
        ],
      );
    }

    return Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        segments,
        navigator,
        Wrap(
          spacing: 0,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ?lastEntry,
            if (compare != null) ...[const SizedBox(width: 10), compare],
            if (forClients) ...[const SizedBox(width: 10), download],
            if (edit != null) ...[const SizedBox(width: 10), edit],
          ],
        ),
      ],
    );
  }

  static String _relative(DateTime t) {
    final now = DateTime.now();
    if (_sameDay(t, now)) return 'today at ${DateFormat('HH:mm').format(t)}';
    if (_sameDay(t, now.subtract(const Duration(days: 1)))) {
      return 'yesterday at ${DateFormat('HH:mm').format(t)}';
    }
    return DateFormat('d MMM, HH:mm').format(t);
  }
}

// ---------------------------------------------------------------- KPIs ----

class _Kpis extends StatelessWidget {
  const _Kpis({
    required this.target,
    required this.report,
    required this.previous,
    required this.against,
    required this.period,
    required this.compact,
    this.withTotal = true,
  });

  /// Not on phones, where the total is the page's first line.
  final bool withTotal;

  final Report report;

  /// Daily client target from Settings (null: none set).
  final int? target;

  /// The previous period (null when it wasn't tracked): adds "vs" lines.
  final Report? previous;
  final String against;
  final ReportPeriod period;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final avg = report.dailyAverage;
    Widget? vs(int current, int Function(Report) of) => previous == null
        ? null
        : _Delta(current: current, previous: of(previous!), against: against);
    final tiles = <(String, String, String, Color?, Widget?)>[
      if (withTotal)
        (
          'Total clients',
          '${report.total}',
          'New + existing',
          null,
          vs(report.total, (r) => r.total),
        ),
      (
        'New clients',
        '${report.newClients}',
        _share(report.newClients, report.total),
        Dt.newGreen(theme.brightness),
        vs(report.newClients, (r) => r.newClients),
      ),
      (
        'Existing clients',
        '${report.existingClients}',
        _share(report.existingClients, report.total),
        Dt.existingBlue(theme.brightness),
        vs(report.existingClients, (r) => r.existingClients),
      ),
      if (period != ReportPeriod.day)
        (
          'Average per day',
          avg == avg.roundToDouble()
              ? avg.toStringAsFixed(0)
              : avg.toStringAsFixed(1),
          target == null
              ? '${report.staffedDaysSoFar} working '
                    '${report.staffedDaysSoFar == 1 ? 'day' : 'days'} so far'
              : 'Target $target / day',
          null,
          target == null
              ? null
              : _TargetBar(value: avg, target: target!.toDouble()),
        ),
      (
        'Staff who saw clients',
        '${report.staffWithClients}',
        'of ${report.staff.length} on the rota',
        null,
        null,
      ),
    ];
    return KpiGrid(
      grouped: true,
      orderKey: 'reports.details',
      columns: compact ? 2 : tiles.length,
      ids: [for (final t in tiles) t.$1],
      children: [
        for (final (label, value, caption, color, footer) in tiles)
          _Tile(
            label: label,
            value: value,
            caption: caption,
            color: color,
            footer: footer,
          ),
      ],
    );
  }

  static String _share(int part, int total) =>
      total == 0 ? '–' : '${(part * 100 / total).round()}% of all clients';
}

/// Phones: the report's answer in one line of large type, and how it
/// compares.
class _MainFigure extends StatelessWidget {
  const _MainFigure({
    required this.report,
    required this.previous,
    required this.against,
  });

  final Report report;
  final Report? previous;
  final String against;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          AnimatedValueText(
            '${report.total}',
            key: const ValueKey('reports-total'),
            maxLines: 1,
            style: Dt.tab(theme.textTheme.displaySmall!)
                .copyWith(fontSize: 40, height: 1.1),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.total == 1 ? 'client' : 'clients',
                  style: theme.textTheme.bodyMedium,
                ),
                if (previous case final p?)
                  _Delta(
                    current: report.total,
                    previous: p.total,
                    against: against,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.value,
    required this.caption,
    this.color,
    this.footer,
  });

  final String label;
  final String value;
  final String caption;

  /// What it's drawn in elsewhere on the page.
  final Color? color;

  /// Optional extra line, e.g. a "vs last week" comparison.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // The Clarity KPI card: label, the big number, then the caption.
    // A cell of the grouped counts (phones): the group is the card.
    final flat = KpiGroupCell.of(context);
    final phone = MediaQuery.sizeOf(context).width < 600;
    return FadeSlideIn(
      child: Container(
        padding: phone
            ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
            : const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: flat
            ? null
            : BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Its colour in the chart, as a dot: the number itself is text.
            Row(
              children: [
                if (color case final color?) ...[
                  MeaningDot(color, size: 8),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Shrinks a long value ("Wednesday") rather than cutting it off.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  AnimatedValueText(
                    value,
                    maxLines: 1,
                    style: Dt.tab(theme.textTheme.displaySmall!),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
            if (footer != null) ...[
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 18),
                child: footer,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- panels ----

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
    this.trailingWidget,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final String? trailing;

  /// Header content on the right that isn't plain text (e.g. a legend).
  final Widget? trailingWidget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final heading = Text(title, style: theme.textTheme.titleMedium);
    final trailingContent =
        trailingWidget ??
        (trailing == null
            ? null
            : Text(
                trailing!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ));
    return FadeSlideIn(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          border: Border.all(color: scheme.outline),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: trailingContent == null
                  ? heading
                  : LayoutBuilder(
                      builder: (context, box) {
                        if (box.maxWidth <
                            MediaQuery.textScalerOf(context).scale(280)) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [heading, trailingContent],
                          );
                        }
                        return Row(
                          spacing: 12,
                          children: [
                            Expanded(child: heading),
                            trailingContent,
                          ],
                        );
                      },
                    ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty({required this.period});
  final ReportPeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final what = switch (period) {
      ReportPeriod.day => 'this day',
      ReportPeriod.week => 'this week',
      ReportPeriod.month => 'this month',
      ReportPeriod.year => 'this year',
      ReportPeriod.custom => 'these dates',
    };
    final canEdit = ref.watch(canEditProvider);
    return PanelEmpty(
      key: const ValueKey('reports-empty'),
      icon: Icons.insert_chart_outlined,
      title: 'Nothing tracked for $what yet',
      message:
          'Step back with the arrows above to see an earlier period'
          '${canEdit ? ', or enter client numbers on the tracker' : ''}.',
      actions: [
        if (canEdit)
          (
            'Open the tracker',
            () => ref.read(navTabProvider.notifier).set(AppTab.week),
          ),
      ],
    );
  }
}

// --------------------------------------------------------------- tables ----

/// A simple aligned table: first column flexes, the rest are fixed width
/// and right-aligned numbers.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.cells,
    required this.widths,
    this.header = false,
    this.last = false,
    this.onTap,
    this.horizontalPadding = 20,
  });

  final List<Widget> cells;
  final List<double> widths;
  final bool header;
  final bool last;
  final VoidCallback? onTap;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Container(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: header ? 8 : 9,
      ),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(
                bottom: BorderSide(
                  color: scheme.outline.withValues(alpha: header ? 1 : 0.6),
                ),
              ),
      ),
      child: Row(
        children: [
          Expanded(child: cells.first),
          for (var i = 1; i < cells.length; i++)
            SizedBox(
              width: widths[i - 1],
              // Bigger text shrinks to its column rather than breaking a
              // number over two lines.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: cells[i],
              ),
            ),
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

TextStyle _headStyle(ThemeData theme) =>
    (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      fontSize: 10.5,
      color: Dt.textMuted(theme),
    );

TextStyle _num(ThemeData theme, {Color? color, bool bold = false}) => Dt.tab(
  theme.textTheme.bodyMedium!,
).copyWith(color: color, fontWeight: bold ? FontWeight.w600 : FontWeight.w500);

Widget _count(ThemeData theme, int v, {Color? color, bool bold = false}) =>
    Text(
      v == 0 ? '–' : '$v',
      style: _num(
        theme,
        color: v == 0 ? Dt.textFaint(theme) : color,
        bold: bold,
      ),
    );

class _StaffTable extends StatelessWidget {
  const _StaffTable({
    required this.report,
    required this.compact,
    this.previous,
    this.against = '',
  });

  final Report report;
  final bool compact;

  /// The period compared with: adds a per-person change column.
  final Report? previous;
  final String against;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = _headStyle(theme);
    final newC = Dt.newGreen(theme.brightness);
    final exC = Dt.existingBlue(theme.brightness);
    final top = report.staff.isEmpty ? 0 : report.staff.first.total;
    final before = previous == null
        ? null
        : {for (final s in previous!.staff) s.staffId: s.total};
    final widths = compact
        ? const [52.0, 64.0, 52.0]
        : [64.0, 72.0, 64.0, if (before != null) 76.0, 150.0, 84.0, 84.0, 64.0];

    return Column(
      children: [
        _Row(
          header: true,
          widths: widths,
          cells: [
            TrText('Staff', style: head),
            TrText('New', style: head),
            Text('Existing', style: head),
            Text('Total', style: head),
            if (!compact) ...[
              if (before != null)
                Tooltip(
                  message: 'Change vs $against',
                  child: TrText('Change', style: head),
                ),
              Text('Share of clients', style: head),
              Text('Avg / day', style: head),
              Text('Days worked', style: head),
              Text('Days off', style: head),
            ],
          ],
        ),
        for (var i = 0; i < report.staff.length; i++)
          () {
            final s = report.staff[i];
            final share = report.total == 0 ? 0.0 : s.total / report.total;
            return _Row(
              last: i == report.staff.length - 1,
              widths: widths,
              onTap: () => showStaffProfile(context, s.staffId),
              cells: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.name,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: s.total == 0 ? Dt.textMuted(theme) : null,
                        ),
                      ),
                    ),
                    if (!s.active) ...[
                      const SizedBox(width: 6),
                      Text(
                        'inactive',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Dt.textFaint(theme),
                        ),
                      ),
                    ],
                  ],
                ),
                _count(theme, s.newClients, color: newC),
                _count(theme, s.existingClients, color: exC),
                _count(theme, s.total, bold: true),
                if (!compact) ...[
                  if (before != null)
                    _ChangeCell(current: s.total, previous: before[s.staffId]),
                  _ShareBar(
                    share: share,
                    relative: top == 0 ? 0 : s.total / top,
                  ),
                  Tooltip(
                    message: 'Clients per day worked so far',
                    child: Text(
                      s.daysWorked == 0 || s.total == 0
                          ? '–'
                          : _avgText(s.dailyAverage),
                      style: _num(
                        theme,
                        color: s.daysWorked == 0 || s.total == 0
                            ? Dt.textFaint(theme)
                            : null,
                      ),
                    ),
                  ),
                  Text(
                    '${s.daysWorked}',
                    style: _num(theme, color: Dt.textMuted(theme)),
                  ),
                  Text(
                    s.daysOff == 0 ? '–' : '${s.daysOff}',
                    style: _num(
                      theme,
                      color: s.daysOff == 0
                          ? Dt.textFaint(theme)
                          : Dt.textMuted(theme),
                    ),
                  ),
                ],
              ],
            );
          }(),
      ],
    );
  }
}

/// Bar scaled to the top performer, with the % of all clients beside it.
class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share, required this.relative});

  /// Fraction of all clients in the period.
  final double share;

  /// Fraction of the top performer's total (bar length).
  final double relative;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 90,
          height: 6,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Stack(
              children: [
                Container(color: context.clarity.track),
                AnimatedFraction(
                  fraction: relative,
                  color: context.clarity.accent,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Wide enough for "100%"; one line always (a big text size shrinks
        // it rather than dropping the % to a second line).
        SizedBox(
          width: 44,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              share == 0 ? '–' : '${(share * 100).round()}%',
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.right,
              style: _num(theme, color: Dt.textMuted(theme)),
            ),
          ),
        ),
      ],
    );
  }
}

class _DayTable extends StatelessWidget {
  const _DayTable({
    required this.report,
    required this.onOpenWeek,
    this.compact = false,
  });

  final Report report;

  /// Phone width: narrower columns, no "Staff off" column.
  final bool compact;

  /// Admin only: tapping a day opens its week in the tracker.
  final ValueChanged<int>? onOpenWeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = _headStyle(theme);
    final now = DateTime.now();
    final widths = compact
        ? const [40.0, 60.0, 44.0]
        : const [64.0, 72.0, 64.0, 96.0];

    return Column(
      children: [
        _Row(
          header: true,
          widths: widths,
          cells: [
            TrText('Day', style: head),
            TrText('New', style: head),
            Text('Existing', style: head),
            Text('Total', style: head),
            if (!compact) Text('Staff off', style: head),
          ],
        ),
        for (var i = 0; i < report.days.length; i++)
          () {
            final d = report.days[i];
            final note = d.isHoliday
                ? 'Holiday'
                : d.offCount == 0
                ? '–'
                : '${d.offCount}';
            return _Row(
              last: i == report.days.length - 1,
              widths: widths,
              onTap: onOpenWeek == null ? null : () => onOpenWeek!(d.weekId),
              cells: [
                Row(
                  children: [
                    if (d.note != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Tooltip(
                          message: d.note!,
                          child: Icon(
                            Icons.sticky_note_2_outlined,
                            size: 13,
                            color: Dt.textMuted(theme),
                          ),
                        ),
                      ),
                    Flexible(
                      child: Text(
                        DateFormat(compact ? 'EEE d' : 'EEE d MMM')
                            .format(d.date),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (_sameDay(d.date, now)) ...[
                      const SizedBox(width: 8),
                      TrText(
                        'Today',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Dt.textMuted(theme),
                        ),
                      ),
                    ],
                  ],
                ),
                _count(
                  theme,
                  d.newClients,
                  color: Dt.newGreen(theme.brightness),
                ),
                _count(
                  theme,
                  d.existingClients,
                  color: Dt.existingBlue(theme.brightness),
                ),
                _count(theme, d.total, bold: true),
                if (!compact)
                  Text(
                    note,
                    style: _num(
                      theme,
                      color: note == '–'
                          ? Dt.textFaint(theme)
                          : Dt.textMuted(theme),
                    ),
                  ),
              ],
            );
          }(),
      ],
    );
  }
}

// -------------------------------------------------------------- helpers ----

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Today, or the working day before on a day off (the day view's default).
DateTime _lastWeekday(DateTime d) => HolidayBook.isWorkday(d)
    ? DateTime(d.year, d.month, d.day)
    : HolidayBook.nextWorkday(d, step: -1);

/// The period before, for comparisons. A period still in progress is
/// compared with the same point in the previous one (this week so far vs
/// last week up to the same weekday), so half a week isn't measured
/// against a whole one.
@visibleForTesting
(DateTime, DateTime) previousReportRange(
  ReportPeriod period,
  (DateTime, DateTime) range, {
  required DateTime today,
  bool vsLastYear = false,
  int customDays = 0,
}) {
  final (from, to) = range;
  final running = to.isAfter(today) && !from.isAfter(today);
  final end = running ? today : to;
  if (vsLastYear || period == ReportPeriod.year) {
    // 52 weeks back keeps weekdays aligned (Monday with Monday); months
    // and years compare like for like.
    const year = Duration(days: 364);
    return switch (period) {
      ReportPeriod.day ||
      ReportPeriod.week ||
      ReportPeriod.custom => (from.subtract(year), end.subtract(year)),
      ReportPeriod.month || ReportPeriod.year => (
        DateTime(from.year - 1, from.month, 1),
        // A finished period is compared with the whole one (February
        // 2025 with all 29 days of February 2024).
        running
            ? DateTime(
                end.year - 1,
                end.month,
                end.day.clamp(1, DateTime(end.year - 1, end.month + 1, 0).day),
              )
            : DateTime(end.year - 1, end.month + 1, 0),
      ),
    };
  }
  return switch (period) {
    ReportPeriod.day => (_stepWeekday(from, -1), _stepWeekday(from, -1)),
    ReportPeriod.week => (
      from.subtract(const Duration(days: 7)),
      end.subtract(const Duration(days: 7)),
    ),
    ReportPeriod.month => (
      DateTime(from.year, from.month - 1, 1),
      // Running: the same day-of-month last month, clamped to that
      // month's length. Finished: the whole of last month (all of
      // January for February, not just its first 28 days).
      running
          ? DateTime(
              from.year,
              from.month - 1,
              end.day.clamp(1, DateTime(from.year, from.month, 0).day),
            )
          : DateTime(from.year, from.month, 0),
    ),
    ReportPeriod.year => throw StateError('handled above'),
    // The same number of days just before (up to the same point when
    // the period is still running).
    ReportPeriod.custom => (
      DateTime(from.year, from.month, from.day - customDays),
      DateTime(
        from.year,
        from.month,
        from.day - customDays + end.difference(from).inDays,
      ),
    ),
  };
}

/// Moves [delta] working days, over weekends and holidays.
DateTime _stepWeekday(DateTime d, int delta) {
  var day = d;
  var left = delta.abs();
  while (left > 0) {
    day = HolidayBook.nextWorkday(day, step: delta.sign);
    left--;
  }
  return day;
}

/// The last day of money for a client report from [from] to [to]: the
/// Sunday for a Monday–Friday week (money comes in at weekends too),
/// otherwise [to].
@visibleForTesting
DateTime moneyEnd(DateTime from, DateTime to) =>
    from.weekday == DateTime.monday &&
        to.weekday == DateTime.friday &&
        DateTime.utc(to.year, to.month, to.day)
                .difference(DateTime.utc(from.year, from.month, from.day))
                .inDays ==
            4
    ? DateTime(to.year, to.month, to.day + 2)
    : to;

// ------------------------------------------------------------ downloads ----

/// "Download ▾": the period on screen as a full Excel workbook, or a
/// printable page (the browser's print dialog can save it as a PDF).
/// Saves [report] as [kind] (xlsx, pdf or print), named after [title].
void _downloadReport(
  BuildContext context,
  WidgetRef ref,
  String kind,
  Report report,
  String title,
  Report? previous,
) {
  final slug = title
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  final target = ref.read(dailyTargetProvider);
  // Revenue goes in only for those allowed to see and export it. Money
  // is by calendar day: a Monday–Friday week's file has the whole
  // week's money, Saturday and Sunday included.
  final revenue =
      ref.read(seesRevenueProvider) &&
          ref.read(mayDoProvider(ActionRight.exportMoney))
      ? ref
            .read(revenueRepositoryProvider)
            .entriesBetween(report.from, moneyEnd(report.from, report.to))
      : null;
  final currency = ref.read(currencyProvider);
  if (kind == 'pdf') {
    savePrintable(
      context,
      fileName: 'client_report_$slug',
      build: (fonts) => reportToPdf(report, title: title, fonts: fonts),
    );
  } else if (kind == 'xlsx') {
    deliverFile(
      context,
      dialogTitle: 'Save report as Excel',
      fileName: 'client_report_$slug.xlsx',
      extension: 'xlsx',
      bytes: reportToExcel(
        report,
        title: title,
        target: target,
        previous: previous?.days.isEmpty ?? true ? null : previous,
        revenue: revenue,
        currency: currency,
      ),
    );
  } else {
    deliverFile(
      context,
      dialogTitle: 'Save printable report',
      fileName: 'client_report_$slug.html',
      extension: 'html',
      bytes: reportToPrintableHtml(
        report,
        title: title,
        target: target,
        previous: previous?.days.isEmpty ?? true ? null : previous,
        revenue: revenue,
        currency: currency,
      ),
    );
  }
}

class _DownloadMenu extends ConsumerWidget {
  const _DownloadMenu({
    required this.report,
    required this.title,
    this.previous,
  });

  final Report report;
  final String title;

  /// The comparison period, summarised in the files when it was tracked.
  final Report? previous;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: 'Download this report',
      position: PopupMenuPosition.under,
      onSelected: (kind) =>
          _downloadReport(context, ref, kind, report, title, previous),
      itemBuilder: (_) => const [
        PopupMenuItem(
          height: Dt.menuRow,
          value: 'xlsx',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.table_view_outlined, size: 18),
            title: Text('Excel workbook (.xlsx)'),
            subtitle: Text('Summary, staff, days and the full grid'),
          ),
        ),
        PopupMenuItem(
          height: Dt.menuRow,
          value: 'pdf',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.picture_as_pdf_outlined, size: 18),
            title: Text('PDF, ready to print'),
            subtitle: Text('Totals, week by week, staff and days on A4'),
          ),
        ),
        PopupMenuItem(
          height: Dt.menuRow,
          value: 'print',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.print_outlined, size: 18),
            title: Text('Printable page / PDF'),
            subtitle: Text('Opens the print dialog — choose “Save as PDF”'),
          ),
        ),
      ],
      child: IgnorePointer(
        child: OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.download_outlined, size: 14),
          label: const TrText('Download'),
        ),
      ),
    );
  }
}

/// Thin progress bar toward a target, with "62% of target" beside it.
class _TargetBar extends StatelessWidget {
  const _TargetBar({required this.value, required this.target});

  final double value;
  final double target;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fraction = target <= 0 ? 0.0 : value / target;
    final reached = fraction >= 1;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Stack(
                  children: [
                    Container(color: scheme.onSurface.withValues(alpha: 0.08)),
                    AnimatedFraction(
                      fraction: fraction,
                      color: reached
                          ? Dt.statusGreen(theme.brightness)
                          : scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            reached ? 'Target met' : '${(fraction * 100).round()}%',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
