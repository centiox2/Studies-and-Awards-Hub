import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../repositories/client_count_repository.dart';
import '../../design/airtable_tags.dart';
import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../repositories/week_repository.dart';
import '../../services/todo_service.dart';
import '../../services/ai_summary_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_page_header.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';
import '../../widgets/card_board.dart';
import '../ai_summary/ai_summary_screen.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;

/// The Overview: the week's clients beside the money that came in, then a
/// board of cards (pipeline, client trend, AI summary, today) that can be
/// rearranged by press and hold.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = ref.watch(availableAppTabsProvider);
    final tracker = allowed.contains(AppTab.week);
    final revenue = allowed.contains(AppTab.revenue);
    final width = MediaQuery.sizeOf(context).width;

    final week = tracker
        ? const _WeekPanel(key: ValueKey('overview-week'))
        : null;
    final money = revenue ? const _RevenuePanel() : null;

    final cards = <BoardCard>[
      if (allowed.contains(AppTab.applications))
        const BoardCard('applications', _ApplicationsPanel()),
      if (tracker)
        const BoardCard('client-trend', _ClientTrendPanel(), column: 1),
      if (ref.watch(aiSummaryAccessProvider.select(summaryAccessGranted)))
        const BoardCard('ai', AiSummaryPreview(bottomPadding: 0), column: 2),
      if (allowed.contains(AppTab.todo) ||
          allowed.contains(AppTab.applications))
        const BoardCard('todo', _TodayPanel(), column: 2),
    ];
    return SingleChildScrollView(
      key: const ValueKey('overview-page'),
      padding: clarityPagePadding(width),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppPageHeader(
                tab: AppTab.home,
                actions: [
                  if (tracker)
                    WeekRangeButton(canStart: ref.watch(canEditProvider)),
                ],
              ),
              const SizedBox(height: Dt.s20),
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
                const SizedBox(height: Dt.gap),
                CardBoard(
                  boardKey: 'overview',
                  minColumnWidth: 340,
                  cards: cards,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "View all" in a card's header: opens the page the card summarises.
class _ViewAll extends StatelessWidget {
  const _ViewAll({super.key, required this.tooltip, required this.onPressed});
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: context.clarity.textMuted,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        textStyle: Theme.of(context).textTheme.labelMedium
            ?.copyWith(fontWeight: FontWeight.w400),
      ),
      child: const Text('View all'),
    ),
  );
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
    final open = _ViewAll(
      key: const ValueKey('overview-open-week'),
      tooltip: 'Open Weekly tracker',
      onPressed: openWeek,
    );
    if (data == null) {
      return AppPanel(
        title: 'This week',
        compactHeader: true,
        trailingWidget: open,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No week yet. Start one to begin tracking clients.',
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
          ),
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
                caption: 'team',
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
    final points = ref.watch(
      _clientTrendProvider(DateUtils.dateOnly(DateTime.now())),
    );
    return AppPanel(
      key: const ValueKey('overview-client-trend'),
      title: 'Client trend',
      subtitle: 'Last 4 weeks through today',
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

/// Money in: today and this month, then each day of this week as a bar,
/// net of refunds.
class _RevenuePanel extends ConsumerWidget {
  const _RevenuePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final currency = ref.watch(currencyProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final first = DateTime(now.year, now.month);
    final lastFirst = DateTime(now.year, now.month - 1);
    final lastSame = DateTime(
      lastFirst.year,
      lastFirst.month,
      now.day.clamp(1, DateTime(now.year, now.month, 0).day),
    );
    final monday = WeekRepository.mondayOf(today);
    final month = ref.watch(revenueDaysProvider((first, today)));
    final last = ref.watch(revenueDaysProvider((lastFirst, lastSame)));
    final week = ref.watch(revenueDaysProvider((monday, today)));
    final entries = ref.watch(revenueEntriesProvider(today));
    final monthCents = month.fold(0, (a, d) => a + d.totalCents);
    final lastCents = last.fold(0, (a, d) => a + d.totalCents);
    final todayCents = entries.fold(0, (a, e) => a + e.amountCents);
    final weekCents = week.fold(0, (a, d) => a + d.totalCents);
    final weekPayments = week.fold(0, (a, d) => a + d.count);
    final (delta, tone) = lastCents == 0
        ? (null, DeltaTone.neutral)
        : deltaVsLast(monthCents, lastCents, vs: 'same days last month');
    final withMoney = [
      for (final d in week)
        if (d.entries > 0) d,
    ];
    final without = [
      for (final d in week)
        if (d.entries == 0) d,
    ];
    final scale = withMoney.fold(
      0,
      (m, d) => d.totalCents.abs() > m ? d.totalCents.abs() : m,
    );
    final best = withMoney.isEmpty
        ? null
        : withMoney.reduce((a, b) => b.totalCents > a.totalCents ? b : a);
    final money = Dt.money(theme.brightness);
    void open() => ref.read(appActionsProvider).selectTab(AppTab.revenue);
    final figure = Dt.tab(theme.textTheme.bodyMedium!);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textMuted);
    return AppPanel(
      key: const ValueKey('overview-revenue'),
      title: 'Money in',
      compactHeader: true,
      trailingWidget: _ViewAll(
        key: const ValueKey('overview-open-revenue'),
        tooltip: 'Open Revenue',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: FigureStat(
                    label: 'Today',
                    value: formatMoney(todayCents, currency),
                    large: true,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: FigureStat(
                    label: DateFormat('MMMM').format(now),
                    value: formatMoney(monthCents, currency),
                    large: true,
                  ),
                ),
              ],
            ),
            if (delta != null) ...[
              const SizedBox(height: 4),
              Text(
                delta,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: switch (tone) {
                    DeltaTone.up => c.positiveFg,
                    DeltaTone.down => c.negativeFg,
                    DeltaTone.neutral => c.textMuted,
                  },
                ),
              ),
            ],
            const SizedBox(height: 16),
            Divider(height: 1, color: c.borderSubtle),
            const SizedBox(height: 14),
            Text(
              'THIS WEEK · ${formatMoney(weekCents, currency).toUpperCase()} · '
              '$weekPayments ${weekPayments == 1 ? 'PAYMENT' : 'PAYMENTS'}',
              style: microLabel(theme),
            ),
            const SizedBox(height: 4),
            for (final d in withMoney)
              InkWell(
                key: ValueKey('overview-revenue-${d.date.weekday}'),
                onTap: () {
                  ref.read(revenueDateProvider.notifier).set(d.date);
                  open();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        child: Text(
                          DateFormat('EEE').format(d.date),
                          style: muted,
                        ),
                      ),
                      Expanded(
                        child: ExcludeSemantics(
                          child: LinearProgressIndicator(
                            value: scale == 0 ? 0 : d.totalCents.abs() / scale,
                            minHeight: 6,
                            backgroundColor: c.track,
                            color: d.totalCents < 0 ? c.negativeFg : money,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        formatMoney(d.totalCents, currency),
                        style: figure.copyWith(
                          fontWeight: FontWeight.w600,
                          color: d.totalCents < 0 ? c.negativeFg : c.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (without.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        without
                            .map((d) => DateFormat('EEE').format(d.date))
                            .join(', '),
                        style: muted,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Text('No payments', style: muted),
                  ],
                ),
              ),
            if (best != null && withMoney.length > 1) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Best day: ${DateFormat('EEE d MMM').format(best.date)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Text(
                    formatMoney(best.totalCents, currency),
                    style: Dt.tab(theme.textTheme.bodySmall!)
                        .copyWith(fontWeight: FontWeight.w600, color: c.text),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Every application, read once per data change and shared by the
/// Overview's two application panels (rather than a full table read on
/// each of their rebuilds).
final _overviewApplicationsProvider = Provider.autoDispose<List<Application>>((
  ref,
) {
  ref.watch(dataVersionProvider);
  return ref.read(applicationRepositoryProvider).all();
});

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
    final apps = ref.watch(_overviewApplicationsProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // The same rule as the Applications page: this calendar month only.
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
      trailingWidget: _ViewAll(
        key: const ValueKey('overview-open-applications'),
        tooltip: 'Open Applications',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
        child: apps.isEmpty
            ? Text(
                'No applications yet. They come from the Airtable tracker '
                '(Applications page).',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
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
                          caption: 'this month',
                        ),
                      ),
                      Expanded(
                        child: FigureStat(
                          label: 'COEs',
                          value: '$coes',
                          caption: 'this month',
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
    for (final app in ref.watch(_overviewApplicationsProvider)) app.key: app,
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
                Text(
                  status,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color),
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
