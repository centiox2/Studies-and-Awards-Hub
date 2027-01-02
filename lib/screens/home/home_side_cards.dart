import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../services/app_links.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';
import '../dashboard/overview_cards.dart' show OverviewViewAll;
import '../open_link.dart';
import '../quick_search/quick_search_dialog.dart' show viewedAgo;
import 'home_data.dart';
import 'home_rows.dart';
import '../../models/dates.dart';

/// "Continue": what was opened last on this device, to go back to.
class HomeRecentCard extends ConsumerWidget {
  const HomeRecentCard({super.key});

  static const shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(homeRecentProvider).take(shown);
    // How long ago moves on with the clock.
    ref.watch(homeClockProvider);
    final now = DateTime.now();
    return AppPanel(
      key: const ValueKey('home-recent'),
      title: 'Continue where you left off',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final r in items)
              HomeRow(
                key: ValueKey('home-recent-${r.link.url}'),
                icon: switch (r.link.kind) {
                  LinkKind.task => Icons.task_alt,
                  LinkKind.student => Icons.person_search_outlined,
                  LinkKind.client => Icons.school_outlined,
                  LinkKind.staff => Icons.person_outline,
                  LinkKind.table => Icons.table_chart_outlined,
                  _ => Icons.history,
                },
                title: r.title,
                detail: [
                  if (r.subtitle.isNotEmpty) r.subtitle,
                  viewedAgo(r.at, now),
                ].join(' · '),
                onTap: () => openAppLink(context, ref, r.link),
              ),
          ],
        ),
      ),
    );
  }
}

/// The figures that matter most, for those who may see them: clients this
/// week, and this month's money.
class HomeFiguresCard extends ConsumerWidget {
  const HomeFiguresCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = ref.watch(availableAppTabsProvider);
    ref.watch(homeClockProvider);
    final today = midnightOf(DateTime.now());
    DateTime back(DateTime d, int n) => DateTime(d.year, d.month, d.day - n);
    final monday = back(today, today.weekday - 1);
    final figures = <Widget>[];
    if (tabs.contains(AppTab.week) || tabs.contains(AppTab.reports)) {
      // Monday to today (Friday at the weekend), against the same days of
      // last week.
      final last = today.weekday > DateTime.friday
          ? back(today, today.weekday - DateTime.friday)
          : today;
      final week = ref.watch(reportProvider((monday, last)));
      final before = ref.watch(
        reportProvider((back(monday, 7), back(last, 7))),
      );
      final (delta, tone) = before.days.isEmpty
          ? ('Monday to ${Dates.longWeekday.format(last)}', DeltaTone.neutral)
          : deltaVsLast(week.total, before.total);
      figures.add(
        FigureStat(
          key: const ValueKey('home-clients'),
          label: 'Clients this week',
          value: '${week.total}',
          caption: delta,
          tone: tone,
        ),
      );
    }
    if (ref.watch(seesRevenueProvider) && tabs.contains(AppTab.revenue)) {
      final days = ref.watch(
        revenueDaysProvider((DateTime(today.year, today.month), today)),
      );
      final n = days.fold(0, (a, d) => a + d.count);
      figures.add(
        FigureStat(
          key: const ValueKey('home-money'),
          label: 'Money in, ${Dates.longMonth.format(today)}',
          value: formatMoney(
            days.fold(0, (a, d) => a + d.totalCents),
            ref.watch(currencyProvider),
          ),
          caption: n == 0
              ? 'No payments yet'
              : '$n ${n == 1 ? 'payment' : 'payments'}',
        ),
      );
    }
    return AppPanel(
      key: const ValueKey('home-figures'),
      title: 'Key figures',
      compactHeader: true,
      trailingWidget: tabs.contains(AppTab.home)
          ? OverviewViewAll(
              key: const ValueKey('home-open-overview'),
              tooltip: 'Open the Overview',
              onPressed: () =>
                  ref.read(appActionsProvider).selectTab(AppTab.home),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = MediaQuery.textScalerOf(context).scale(140);
            if (box.maxWidth < wide * figures.length) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, f) in figures.indexed) ...[
                    if (i > 0) const SizedBox(height: Dt.s12),
                    f,
                  ],
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, f) in figures.indexed) ...[
                  if (i > 0) const SizedBox(width: Dt.s16),
                  Expanded(child: f),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
