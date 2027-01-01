import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' as fast show today;
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../repositories/client_count_repository.dart';
import '../../design/airtable_tags.dart';
import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../repositories/week_repository.dart';
import '../../services/todo_service.dart';
import '../../services/ai_summary_service.dart';
import '../../services/leave_service.dart' show leaveAvailableProvider;
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_page_header.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import 'people_cards.dart';
import 'who_away_card.dart';
import 'starred_card.dart';
import '../../widgets/panels.dart';
import '../../widgets/section_tabs.dart';
import '../../widgets/card_board.dart';
import '../ai_summary/ai_summary_screen.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../reports/reports_screen.dart'
    show
        QuickSummary,
        WhoTodayPanel,
        ApplicationUpdatesPanel,
        LatestUpdatesPanel,
        showDailySummary;
import '../../widgets/today_reports_panel.dart';
import 'overview_cards.dart';
import 'team_activity.dart';
import '../../widgets/chart_tip.dart';
import '../../l10n/words.dart';

/// The Overview: the week's clients beside the money that came in, then a
/// board of cards (pipeline, client trend, AI summary, today) that can be
/// rearranged by press and hold.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = ref.watch(availableAppTabsProvider);
    final tracker = allowed.contains(AppTab.week);
    // Client numbers without the tracker itself (Director, Team).
    final clients = tracker || allowed.contains(AppTab.reports);
    final revenue = allowed.contains(AppTab.revenue);
    final width = MediaQuery.sizeOf(context).width;

    // The parts above the cards can be hidden too (Customise).
    final prefs = ref.watch(uiPrefProvider);
    ref.watch(cardOrderVersionProvider);
    bool shows(String id) => !boardHidden(prefs, 'overview', id);
    final extras = [
      const BoardExtra('top-summary', 'Headline numbers'),
      if (tracker) const BoardExtra('top-week', 'This week'),
      if (revenue) const BoardExtra('top-money', 'Money in'),
    ];
    final week = tracker && shows('top-week')
        ? const _WeekPanel(key: ValueKey('overview-week'))
        : null;
    final money = revenue && shows('top-money') ? const _RevenuePanel() : null;

    // Two columns on a wide screen, kept about the same height:
    // applications and today, then the client graphs and the AI summary.
    // Press and hold any card to move it.
    final user = ref.watch(currentUserProvider);
    final given = user?.cards ?? const <String>{};
    final cards = <BoardCard>[
      // Everyone's own day: tasks due, students to follow up, to-dos.
      if (user != null)
        const BoardCard('my-day', MyDayPanel(), label: 'My day'),
      // What changed across the team (what this person may see of it).
      if (user != null &&
          ref.watch(accountsEnabledProvider) &&
          ref.watch(mayDoProvider(ActionRight.teamActivity)))
        const BoardCard(
          'team-activity',
          TeamActivityPanel(),
          column: 1,
          label: 'Team activity',
        ),
      // Cards the admin gives to people.
      if (given.contains('department'))
        const BoardCard(
          'department',
          DepartmentPanel(),
          column: 1,
          label: 'My department',
        ),
      if (allowed.contains(AppTab.applications))
        const BoardCard(
          'applications',
          _ApplicationsPanel(),
          label: 'Application pipeline',
        ),
      if (allowed.contains(AppTab.todo) ||
          allowed.contains(AppTab.applications))
        const BoardCard('todo', _TodayPanel(), label: 'Today'),
      if (tracker)
        const BoardCard(
          'client-trend',
          _ClientTrendPanel(),
          column: 1,
          label: 'Client trend',
        ),
      if (clients)
        const BoardCard(
          'client-mix',
          _MixPanel(),
          column: 1,
          label: 'Client mix',
        ),
      if (ref.watch(aiSummaryAccessProvider.select(summaryAccessGranted)))
        const BoardCard(
          'ai',
          AiSummaryPreview(bottomPadding: 0),
          column: 1,
          label: 'AI daily summary',
        ),
      if (allowed.contains(AppTab.students) && user != null)
        const BoardCard('students', StudentsOverviewPanel(), label: 'Students'),
      // What the person starred (only once they have).
      if (ref.watch(starredCardShownProvider))
        const BoardCard(
          'starred',
          StarredClientsPanel(),
          column: 1,
          label: 'Starred clients',
        ),
      // From what used to be Reports › Quick view.
      if (clients)
        const BoardCard('who', WhoTodayPanel(), label: 'Who’s seeing clients'),
      // Approved leave: today and the next four weeks (personal accounts).
      if (ref.watch(leaveAvailableProvider))
        const BoardCard(
          'who-away',
          WhoAwayPanel(),
          column: 1,
          label: 'Who’s away',
        ),
      if (allowed.contains(AppTab.applications))
        const BoardCard(
          'app-updates',
          ApplicationUpdatesPanel(),
          column: 1,
          label: 'Application updates',
        ),
      if (ref.watch(accountsEnabledProvider) &&
          (user?.mayOpen(AppTab.dailyReports.name) ?? false))
        const BoardCard(
          'daily-reports',
          TodayReportsPanel(),
          label: 'Today’s reports',
        ),
      if (clients)
        const BoardCard(
          'activity',
          LatestUpdatesPanel(),
          column: 1,
          label: 'Latest updates',
        ),
      if (allowed.contains(AppTab.news))
        const BoardCard(
          'news',
          NewsHeadlinesPanel(),
          column: 1,
          label: 'Immigration news',
        ),
      if (clients)
        const BoardCard('top-staff', TopStaffPanel(), label: 'Top staff'),
      if (allowed.contains(AppTab.applications)) ...[
        const BoardCard(
          'destinations',
          DestinationsPanel(),
          column: 1,
          label: 'Where students are going',
        ),
        const BoardCard(
          'workload',
          WorkloadPanel(),
          label: 'Open applications by person',
        ),
      ],
    ];
    final page = SingleChildScrollView(
      key: const ValueKey('overview-page'),
      padding: clarityPagePadding(width).copyWith(top: width < 600 ? 8 : 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // One line at every width: the week, then the page's tools.
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: tracker
                          ? WeekRangeButton(
                              canStart: ref.watch(canEditProvider),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (cards.isNotEmpty)
                    IconButton(
                      key: const ValueKey('overview-cards'),
                      tooltip: 'Customise the Overview',
                      onPressed: () => showBoardCardPicker(
                        context,
                        ref,
                        boardKey: 'overview',
                        cards: cards,
                        extras: extras,
                        maxColumns: 2,
                      ),
                      icon: const Icon(Icons.tune, size: 20),
                    ),
                  if (clients)
                    if (width < 600)
                      IconButton(
                        key: const ValueKey('share-summary'),
                        tooltip: 'Share summary',
                        onPressed: () => showDailySummary(context),
                        icon: const Icon(Icons.ios_share, size: 20),
                      )
                    else ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('share-summary'),
                        onPressed: () => showDailySummary(context),
                        icon: const Icon(Icons.ios_share, size: 16),
                        label: const Text('Share summary'),
                      ),
                    ],
                ],
              ),
              const SizedBox(height: Dt.s16),
              if (shows('top-summary')) ...[
                const QuickSummary(),
                const SizedBox(height: Dt.gap),
              ],
              if (week != null || money != null)
                LayoutBuilder(
                  builder: (context, box) {
                    // Side by side (two thirds and one third) when there's
                    // room, one above the other otherwise.
                    if (week != null && money != null && box.maxWidth >= 980) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 2, child: week),
                          const SizedBox(width: Dt.gap),
                          Expanded(child: money),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?week,
                        if (week != null && money != null)
                          const SizedBox(height: Dt.gap),
                        ?money,
                      ],
                    );
                  },
                ),
              if (cards.isNotEmpty) ...[
                if (week != null || money != null)
                  const SizedBox(height: Dt.gap),
                CardBoard(
                  boardKey: 'overview',
                  minColumnWidth: 340,
                  maxColumns: 2,
                  cards: cards,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return WithSectionTabs(tab: SectionTab.overview, child: page);
  }
}

String _formatAverage(double avg) {
  final rounded = (avg * 10).round() / 10;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(1);
}

/// The week on the Overview: its headline figures, clients per day (new
/// and existing), and whether each day has been entered.
class _WeekPanel extends ConsumerWidget {
  const _WeekPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final data = ref.watch(currentWeekProvider);
    final previous = ref.watch(previousWeekTotalsProvider);
    final staffAllowed = ref
        .watch(availableAppTabsProvider)
        .contains(AppTab.staff);
    final activeStaff = ref
        .watch(staffListProvider)
        .where((s) => s.active)
        .length;
    void openWeek() => ref.read(appActionsProvider).selectTab(AppTab.week);
    final open = OverviewViewAll(
      key: const ValueKey('overview-open-week'),
      tooltip: 'Open the tracker',
      onPressed: openWeek,
    );
    if (data == null) {
      return AppPanel(
        title: 'This week',
        compactHeader: true,
        trailingWidget: open,
        child: PanelEmpty(
          icon: Icons.calendar_view_week_outlined,
          title: 'No week yet',
          message: 'Start one on the tracker to begin tracking clients.',
          actions: [('Open the tracker', openWeek)],
        ),
      );
    }
    final today = DateUtils.dateOnly(DateTime.now());
    final days = data.days;
    final totals = data.totals;
    bool entered(DayWithCounts d) => d.workingRows.any((r) => r.total > 0);
    final enteredDays = days.where(entered).length;
    int newOf(DayWithCounts d) =>
        d.workingRows.fold(0, (a, r) => a + r.newClients);
    int existingOf(DayWithCounts d) =>
        d.workingRows.fold(0, (a, r) => a + r.existingClients);

    (String?, DeltaTone) delta(int now, int? before) =>
        before == null ? (null, DeltaTone.neutral) : deltaVsLast(now, before);

    StatusPill status(DayWithCounts d) {
      final date = DateUtils.dateOnly(d.day.date);
      if (d.isHoliday) return const StatusPill('Holiday');
      if (entered(d)) {
        return const StatusPill('Entered', tone: PillTone.positive);
      }
      if (date == today) {
        return const StatusPill('Due today', tone: PillTone.warning);
      }
      if (date.isAfter(today)) return const StatusPill('Upcoming');
      return const StatusPill('Not entered', tone: PillTone.warning);
    }

    final chart = StackedDayChart(
      height: 150,
      columnDividers: true,
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      days: [
        for (final d in days)
          ChartDay(
            date: d.day.date,
            newClients: newOf(d),
            existingClients: existingOf(d),
            isHoliday: d.isHoliday,
          ),
      ],
    );
    final (clientsDelta, clientsTone) = delta(totals.total, previous?.total);

    return AppPanel(
      title: 'Week of ${DateFormat('d MMM').format(data.week.startDate)}',
      compactHeader: true,
      trailingWidget: Row(
        mainAxisSize: MainAxisSize.min,
        children: [const NewExistingLegend(), const SizedBox(width: 4), open],
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 600) {
            // Phones: the total first, the split and pace beside it.
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: FigureStat(
                          key: const ValueKey('overview-total'),
                          label: 'Clients',
                          value: '${totals.total}',
                          caption: clientsDelta,
                          tone: clientsTone,
                          large: true,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(text: 'New '),
                                  TextSpan(
                                    text: '${totals.newClients}',
                                    style: TextStyle(
                                      color: c.seriesNew,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const TextSpan(text: ' · Existing '),
                                  TextSpan(
                                    text: '${totals.existingClients}',
                                    style: TextStyle(
                                      color: c.seriesExisting,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              textAlign: TextAlign.end,
                              style: Dt.tab(theme.textTheme.bodyMedium!)
                                  .copyWith(color: c.textMuted),
                            ),
                            Text(
                              [
                                '${_formatAverage(totals.dailyAverage)} a day',
                                if (staffAllowed) '$activeStaff staff',
                              ].join(' · '),
                              key: staffAllowed
                                  ? const ValueKey('overview-staff')
                                  : null,
                              textAlign: TextAlign.end,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  chart,
                  Center(
                    child: Text(
                      enteredDays == days.length
                          ? 'All ${days.length} days entered'
                          : '$enteredDays of ${days.length} days entered',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            );
          }
          final (newDelta, newTone) = delta(
            totals.newClients,
            previous?.newClients,
          );
          final (existingDelta, existingTone) = delta(
            totals.existingClients,
            previous?.existingClients,
          );
          final figures = <Widget>[
            FigureStat(
              key: const ValueKey('overview-total'),
              label: 'Clients',
              value: '${totals.total}',
              caption: clientsDelta,
              tone: clientsTone,
              large: true,
            ),
            FigureStat(
              label: 'New',
              value: '${totals.newClients}',
              caption: newDelta,
              tone: newTone,
              large: true,
            ),
            FigureStat(
              label: 'Existing',
              value: '${totals.existingClients}',
              caption: existingDelta,
              tone: existingTone,
              large: true,
            ),
            FigureStat(
              label: 'Per day',
              value: _formatAverage(totals.dailyAverage),
              caption: '$enteredDays of ${days.length} days entered',
              large: true,
            ),
            if (staffAllowed)
              FigureStat(
                key: const ValueKey('overview-staff'),
                label: 'Active staff',
                value: '$activeStaff',
                large: true,
              ),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.borderSubtle)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, figure) in figures.indexed) ...[
                      if (i > 0) const SizedBox(width: 16),
                      Expanded(child: figure),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: InkWell(onTap: openWeek, child: chart),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.borderSubtle)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final d in days)
                      Expanded(
                        key: ValueKey('overview-day-${d.day.id}'),
                        child: Column(
                          children: [
                            FittedBox(fit: BoxFit.scaleDown, child: status(d)),
                            const SizedBox(height: 6),
                            Text(
                              entered(d)
                                  ? '${newOf(d)} new · ${existingOf(d)} existing'
                                  : '—',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: Dt.tab(theme.textTheme.bodySmall!)
                                  .copyWith(color: c.textMuted),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// New and existing clients for each of the last four weeks through
/// [today], recomputed only when the data changes.
final _clientTrendProvider = Provider.autoDispose
    .family<List<ChartDay>, DateTime>((ref, today) {
      ref.watch(dataVersionProvider);
      final monday = WeekRepository.mondayOf(today);
      final weeks = ref.read(weekRepositoryProvider);
      final stats = ref.read(statisticsServiceProvider);
      final points = <ChartDay>[];
      for (var offset = 3; offset >= 0; offset--) {
        final start = DateTime(
          monday.year,
          monday.month,
          monday.day - offset * 7,
        );
        final week = weeks.findByStartDate(start);
        var newClients = 0;
        var existingClients = 0;
        if (week != null) {
          final totals = stats.weekTotals(week).perDay;
          for (final day in weeks.getDays(week.id)) {
            if (day.date.isAfter(today)) continue;
            newClients += totals[day.id]?.newClients ?? 0;
            existingClients += totals[day.id]?.existingClients ?? 0;
          }
        }
        points.add(
          ChartDay(
            date: start,
            newClients: newClients,
            existingClients: existingClients,
          ),
        );
      }
      return points;
    });

class _ClientTrendPanel extends ConsumerWidget {
  const _ClientTrendPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = overviewDay(ref);
    final points = ref.watch(_clientTrendProvider(day));
    return AppPanel(
      key: const ValueKey('overview-client-trend'),
      title: 'Client trend',
      subtitle: day == fast.today()
          ? 'Last 4 weeks through today'
          : '4 weeks through ${DateFormat('d MMM').format(day)}',
      trailingWidget: const NewExistingLegend(),
      child: points.every((point) => point.total == 0)
          ? const _OverviewEmpty('No clients recorded in this period.')
          : StackedDayChart(days: points, height: 120, byWeek: true),
    );
  }
}

class _OverviewEmpty extends StatelessWidget {
  const _OverviewEmpty(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: context.clarity.textMuted),
    ),
  );
}

/// Money in: the month so far as the headline, today and this week as
/// rows beneath, then each weekday of this week as a small column, net of
/// refunds.
class _RevenuePanel extends ConsumerWidget {
  const _RevenuePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final currency = ref.watch(currencyProvider);
    // As of the day the week picked in the header points to.
    final now = overviewDay(ref);
    final current = now == fast.today();
    final today = now;
    final first = DateTime(now.year, now.month);
    final lastFirst = DateTime(now.year, now.month - 1);
    final lastSame = DateTime(
      lastFirst.year,
      lastFirst.month,
      now.day.clamp(1, DateTime(now.year, now.month, 0).day),
    );
    final monday = WeekRepository.mondayOf(today);
    final sunday = monday.add(const Duration(days: 6));
    final month = ref.watch(revenueDaysProvider((first, today)));
    final last = ref.watch(revenueDaysProvider((lastFirst, lastSame)));
    final week = ref.watch(revenueDaysProvider((monday, sunday)));
    final entries = ref.watch(revenueEntriesProvider(today));
    final monthCents = month.fold(0, (a, d) => a + d.totalCents);
    final lastCents = last.fold(0, (a, d) => a + d.totalCents);
    final todayCents = entries.fold(0, (a, e) => a + e.amountCents);
    // Payments only: a refund isn't a payment (as on the Revenue page).
    final todayPayments = entries.where((e) => e.amountCents > 0).length;
    final weekCents = week.fold(0, (a, d) => a + d.totalCents);
    final weekPayments = week.fold(0, (a, d) => a + d.count);
    final monthPayments = month.fold(0, (a, d) => a + d.count);
    final daysWithMoney = month.where((d) => d.entries > 0).length;
    final (delta, tone) = lastCents == 0
        ? (null, DeltaTone.neutral)
        : moneyDeltaVsLast(
            monthCents,
            lastCents,
            currency,
            vs: 'same days last month',
          );
    final money = Dt.money(theme.brightness);
    // The whole week, Monday to Sunday, so every week looks the same;
    // days still to come show an empty slot.
    final weekdays = week;
    final scale = weekdays.fold(
      0,
      (m, d) => d.totalCents.abs() > m ? d.totalCents.abs() : m,
    );
    void open([DateTime? day]) {
      if (day != null) ref.read(revenueDateProvider.notifier).set(day);
      ref.read(appActionsProvider).selectTab(AppTab.revenue);
    }

    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final figure = Dt.tab(theme.textTheme.bodyMedium!)
        .copyWith(fontWeight: FontWeight.w600, color: c.text);
    Widget row(String label, String value, {String? note, Key? key}) =>
        Container(
          key: key,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                    if (note != null) Text(note, style: muted),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: figure),
                ),
              ),
            ],
          ),
        );

    return AppPanel(
      key: const ValueKey('overview-revenue'),
      title: 'Money in',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-revenue'),
        tooltip: 'Open Revenue',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FigureStat(
              label: current
                  ? '${DateFormat('MMMM').format(now)} so far'
                  : '1–${now.day} ${DateFormat('MMMM').format(now)}',
              value: formatMoney(monthCents, currency),
              caption: delta,
              tone: tone,
              large: true,
            ),
            const SizedBox(height: 14),
            row(
              current ? 'Today' : DateFormat('EEE d MMM').format(now),
              formatMoney(todayCents, currency),
              note:
                  '$todayPayments '
                  '${todayPayments == 1 ? 'payment' : 'payments'}',
              key: const ValueKey('overview-revenue-today'),
            ),
            row(
              current
                  ? 'This week'
                  : 'Week of ${DateFormat('d MMM').format(monday)}',
              formatMoney(weekCents, currency),
              note:
                  '$weekPayments ${weekPayments == 1 ? 'payment' : 'payments'}',
            ),
            row(
              'Per paying day',
              daysWithMoney == 0
                  ? '–'
                  : formatMoney(monthCents ~/ daysWithMoney, currency),
              note: '$monthPayments this month',
            ),
            const SizedBox(height: 12),
            // The week, Monday to Sunday: one column per day.
            SizedBox(
              height: 110,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final d in weekdays)
                    Expanded(
                      child: InkWell(
                        key: ValueKey('overview-revenue-${d.date.weekday}'),
                        // By touch the first tap shows the amount, the
                        // second opens the day.
                        onTap: ChartTip.byTouch ? null : () => open(d.date),
                        borderRadius: BorderRadius.circular(Dt.rSm),
                        child: ChartTip(
                          onTap: ChartTip.byTouch ? () => open(d.date) : null,
                          message:
                              '${DateFormat('EEE d MMM').format(d.date)}: '
                              '${formatMoney(d.totalCents, currency)}',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.bottomCenter,
                                    child: FractionallySizedBox(
                                      heightFactor: scale == 0
                                          ? 0.04
                                          : (d.totalCents.abs() / scale).clamp(
                                              0.04,
                                              1.0,
                                            ),
                                      widthFactor: 1,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: d.date.isAfter(today)
                                              ? c.track.withValues(alpha: 0.4)
                                              : d.entries == 0
                                              ? c.track
                                              : d.totalCents < 0
                                              ? c.negativeFg
                                              : money,
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    DateFormat('EEE').format(d.date),
                                    style: DateUtils.isSameDay(d.date, today)
                                        ? muted?.copyWith(
                                            color: c.text,
                                            fontWeight: FontWeight.w600,
                                          )
                                        : d.date.isAfter(today)
                                        ? muted?.copyWith(
                                            color: c.textMuted.withValues(
                                              alpha: 0.6,
                                            ),
                                          )
                                        : muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// New against existing clients this week, as shares of the total.
class _MixPanel extends ConsumerWidget {
  const _MixPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final data = ref.watch(currentWeekProvider);
    final n = data?.totals.newClients ?? 0;
    final e = data?.totals.existingClients ?? 0;
    final total = n + e;
    String share(int v) => total == 0 ? '–' : '${(v * 100 / total).round()}%';
    Widget side(String label, int v, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(Dt.rMark),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
            ],
          ),
          const SizedBox(height: 4),
          Text(share(v), style: Dt.tab(theme.textTheme.headlineSmall!)),
          Text(
            '$v ${v == 1 ? 'client' : 'clients'}',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
    return AppPanel(
      key: const ValueKey('client-mix'),
      title: 'Client mix',
      compactHeader: true,
      // Lined up with the "View all" text on the other cards.
      trailingWidget: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: TrText(
          'This week',
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Dt.rMark),
                child: SizedBox(
                  height: 8,
                  child: total == 0
                      ? ColoredBox(color: c.track)
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (n > 0)
                              Expanded(
                                flex: n,
                                child: ColoredBox(color: c.seriesNew),
                              ),
                            if (n > 0 && e > 0) const SizedBox(width: 2),
                            if (e > 0)
                              Expanded(
                                flex: e,
                                child: ColoredBox(color: c.seriesExisting),
                              ),
                          ],
                        ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                side('New', n, c.seriesNew),
                side('Existing', e, c.seriesExisting),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The application changes recorded on [day], newest first.
final _overviewChangesProvider = Provider.autoDispose
    .family<List<ApplicationChange>, DateTime>((ref, day) {
      ref.watch(dataVersionProvider);
      return ref.read(applicationRepositoryProvider).changesOn(day);
    });

class _ApplicationsPanel extends ConsumerWidget {
  const _ApplicationsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final apps = ref.watch(overviewApplicationsProvider);
    final today = fast.today();
    // The same rule as the Applications page: one calendar month, the one
    // the week picked in the header falls in (this month until one is).
    final now = overviewDay(ref);
    final monthCaption = now.year == today.year && now.month == today.month
        ? 'this month'
        : 'in ${DateFormat('MMM').format(now)}';
    bool thisMonth(DateTime? d) =>
        d != null && d.year == now.year && d.month == now.month;
    final inProgress = apps.where((a) => a.inProgress).length;
    final offers = apps.where((a) => thisMonth(a.offerDate)).length;
    final coes = apps.where((a) => thisMonth(a.coeDate)).length;
    final waiting = [
      for (final a in apps)
        if (a.offerOverdue(today)) (a, a.offerWaitDays(today)!),
    ]..sort((x, y) => y.$2.compareTo(x.$2));
    void open() => ref.read(appActionsProvider).selectTab(AppTab.applications);
    return AppPanel(
      key: const ValueKey('overview-applications'),
      title: 'Application pipeline',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-applications'),
        tooltip: 'Open Applications',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
        child: apps.isEmpty
            ? PanelEmpty(
                icon: Icons.school_outlined,
                title: 'No applications yet',
                message: 'They show here once they’re in Applications.',
                actions: [('Open Applications', open)],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: FigureStat(
                          label: 'In progress',
                          value: '$inProgress',
                          caption: 'open now',
                        ),
                      ),
                      Expanded(
                        child: FigureStat(
                          label: 'Offers',
                          value: '$offers',
                          caption: monthCaption,
                        ),
                      ),
                      Expanded(
                        child: FigureStat(
                          label: 'COEs',
                          value: '$coes',
                          caption: monthCaption,
                        ),
                      ),
                    ],
                  ),
                  if (waiting.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'WAITING FOR AN OFFER LETTER · ${waiting.length}',
                      style: microLabel(theme),
                    ),
                    for (final (a, days) in waiting.take(4))
                      InkWell(
                        key: ValueKey('overview-offer-${a.key}'),
                        onTap: () => showApplicationDetails(context, ref, a),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  a.student,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              if (a.assignee.isNotEmpty) ...[
                                Flexible(
                                  child: Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: TagChip(
                                      a.assignee,
                                      AirtableTags.assignee(a.assignee),
                                      dense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Text(
                                '$days d',
                                style: Dt.tab(theme.textTheme.bodySmall!)
                                    .copyWith(
                                      color: days > 21
                                          ? c.negativeFg
                                          : c.warningFg,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ],
              ),
      ),
    );
  }
}

/// What changed in applications on [today], one entry per student:
/// (the application when it's still listed, the student, what changed).
List<(Application?, String, List<String>)> _applicationUpdates(
  WidgetRef ref,
  DateTime today,
) {
  final apps = {
    for (final app in ref.watch(overviewApplicationsProvider)) app.key: app,
  };
  final updates = <String, Set<String>>{};
  final names = <String, String>{};
  void add(String key, String student, String detail) {
    names.putIfAbsent(key, () => student);
    updates.putIfAbsent(key, () => {}).add(detail);
  }

  for (final change in ref.watch(_overviewChangesProvider(today))) {
    if (change.field.endsWith('_date') &&
        apps.containsKey(change.key) &&
        DateUtils.isSameDay(DateTime.tryParse(change.newValue), today)) {
      continue;
    }
    add(
      change.key,
      change.student,
      change.field == 'removed'
          ? 'Removed from Airtable'
          : ApplicationActivity.describe(change),
    );
  }
  for (final app in apps.values) {
    final milestones = [
      (app.appDate, 'Application submitted'),
      (app.offerDate, 'Offer received'),
      (app.coeDate, 'COE issued'),
      (app.docDate, 'Documents submitted'),
    ];
    for (final (date, label) in milestones) {
      if (DateUtils.isSameDay(date, today)) add(app.key, app.student, label);
    }
    if (app.datedNotes.any((note) => DateUtils.isSameDay(note.$1, today))) {
      add(app.key, app.student, 'Dated note');
    }
  }
  return [
    for (final MapEntry(:key, :value) in updates.entries)
      (apps[key], apps[key]?.student ?? names[key]!, value.toList()),
  ];
}

/// Today: the open to-do items and the day's application updates, each
/// with a one-line status and its first few entries.
class _TodayPanel extends ConsumerWidget {
  const _TodayPanel();

  static const _shown = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final allowed = ref.watch(availableAppTabsProvider);
    final showTodo = allowed.contains(AppTab.todo);
    final showApps = allowed.contains(AppTab.applications);
    final today = DateUtils.dateOnly(DateTime.now());
    void go(AppTab tab) => ref.read(appActionsProvider).selectTab(tab);

    final todos = showTodo
        ? ref
              .watch(todoListProvider)
              .where((t) => !t.deleted && !t.archived && !t.done)
              .toList()
        : <TodoItem>[];
    todos.sort((a, b) {
      final overdue = (b.overdue ? 1 : 0).compareTo(a.overdue ? 1 : 0);
      if (overdue != 0) return overdue;
      final starred = (b.starred ? 1 : 0).compareTo(a.starred ? 1 : 0);
      if (starred != 0) return starred;
      return (a.planned ?? DateTime(9999)).compareTo(
        b.planned ?? DateTime(9999),
      );
    });
    final loaded = ref.read(todoListProvider.notifier).loaded;
    final updates = showApps
        ? _applicationUpdates(ref, today)
        : const <(Application?, String, List<String>)>[];

    Widget heading(String label, String status, Color color, AppTab tab) =>
        InkWell(
          onTap: () => go(tab),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    status,
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodyMedium?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        );
    Widget entry(
      String title,
      String? detail,
      Color? detailColor,
      VoidCallback onTap,
    ) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: c.text),
            ),
            if (detail != null)
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: detailColor ?? c.textMuted,
                ),
              ),
          ],
        ),
      ),
    );

    return AppPanel(
      key: const ValueKey('overview-todo'),
      title: 'Today',
      compactHeader: true,
      trailingWidget: showTodo
          ? IconButton(
              key: const ValueKey('overview-open-todo'),
              tooltip: 'Open your to-do list',
              onPressed: () => go(AppTab.todo),
              icon: const Icon(Icons.arrow_forward, size: 18),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showTodo) ...[
              Divider(height: 1, color: c.borderSubtle),
              heading(
                'To-do list',
                !loaded
                    ? 'Loading…'
                    : todos.isEmpty
                    ? 'All clear'
                    : '${todos.length} open',
                todos.isEmpty && loaded ? c.positiveFg : c.textMuted,
                AppTab.todo,
              ),
              for (final item in todos.take(_shown))
                entry(
                  item.title,
                  item.overdue
                      ? 'Overdue'
                      : item.planned == null
                      ? null
                      : 'Planned ${DateFormat('d MMM').format(item.planned!)}',
                  item.overdue ? c.warningFg : null,
                  () => go(AppTab.todo),
                ),
            ],
            if (showApps)
              KeyedSubtree(
                key: const ValueKey('overview-application-activity'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, color: c.borderSubtle),
                    heading(
                      'Application updates',
                      '${updates.length} '
                          '${updates.length == 1 ? 'record' : 'records'} today',
                      c.textMuted,
                      AppTab.applications,
                    ),
                    for (final (app, student, details) in updates.take(_shown))
                      entry(
                        student,
                        details.join(' · '),
                        null,
                        () => app == null
                            ? go(AppTab.applications)
                            : showApplicationDetails(context, ref, app),
                      ),
                    if (updates.length > _shown)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () => go(AppTab.applications),
                          child: Text('View ${updates.length - _shown} more'),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "↑ KSh 12,500 (25%) vs same days last month": [deltaVsLast] for money,
/// the difference as an amount rather than raw cents. The percentage only
/// when the earlier figure was above zero (refunds can make it negative,
/// where a percentage means nothing).
(String, DeltaTone) moneyDeltaVsLast(
  int now,
  int before,
  String currency, {
  required String vs,
}) {
  final diff = now - before;
  if (diff == 0) return ('Same as $vs', DeltaTone.neutral);
  final pct = before > 0 ? (diff.abs() * 100 / before).round() : null;
  return (
    '${diff < 0 ? '↓' : '↑'} ${formatMoney(diff.abs(), currency)}'
        '${pct == null ? '' : ' ($pct%)'} vs $vs',
    diff < 0 ? DeltaTone.down : DeltaTone.up,
  );
}
