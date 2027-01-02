import 'package:flutter/material.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../widgets/motion.dart' show Skeleton;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/news_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import '../news/country_flag.dart';
import '../news/news_screen.dart' show showNewsArticle;
import '../../l10n/words.dart';
import '../../models/dates.dart';

/// "View all" in a card's header: opens the page the card summarises.
class OverviewViewAll extends StatelessWidget {
  const OverviewViewAll({
    super.key,
    required this.tooltip,
    required this.onPressed,
  });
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
      child: const TrText('View all'),
    ),
  );
}

/// How many rows a ranked card shows.
const overviewRankRows = 5;

/// Every application, read once per data change and shared by the
/// Overview's application cards (rather than a full table read on each of
/// their rebuilds).
final overviewApplicationsProvider = Provider.autoDispose<List<Application>>((
  ref,
) {
  ref.watch(dataVersionProvider);
  return ref.read(applicationRepositoryProvider).all();
});

/// Counts of [keys], largest first (then by name), with everything past
/// [overviewRankRows] folded into one "Others" row.
List<(String, int)> rankCounts(Iterable<String> keys) {
  final counts = <String, int>{};
  for (final k in keys) {
    counts[k] = (counts[k] ?? 0) + 1;
  }
  final rows = counts.entries.map((e) => (e.key, e.value)).toList()
    ..sort((a, b) {
      final byCount = b.$2.compareTo(a.$2);
      return byCount != 0
          ? byCount
          : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
    });
  if (rows.length <= overviewRankRows) return rows;
  final rest = rows.skip(overviewRankRows - 1).fold(0, (a, r) => a + r.$2);
  return [...rows.take(overviewRankRows - 1), ('Others', rest)];
}

/// The News country for an application's destination, for its flag.
NewsCountry? destinationCountry(String destination) {
  final d = destination.trim().toLowerCase();
  if (d.isEmpty) return null;
  if (const {
    'uk',
    'u.k.',
    'united kingdom',
    'england',
    'scotland',
    'wales',
  }.contains(d)) {
    return NewsCountry.uk;
  }
  if (d == 'nz') return NewsCountry.newZealand;
  for (final c in NewsCountry.values) {
    if (c != NewsCountry.international && c.label.toLowerCase() == d) {
      return c;
    }
  }
  return null;
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => InlineEmpty(text);
}

/// Who saw the most clients this week, new and existing.
class TopStaffPanel extends ConsumerWidget {
  const TopStaffPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(currentWeekProvider);
    final rows = [
      for (final s in data?.staffTotals ?? const [])
        if (s.total > 0) s,
    ]..sort((a, b) => b.total.compareTo(a.total));
    final top = rows.take(overviewRankRows).toList();
    final max = top.isEmpty ? 0 : top.first.total;
    final canTrack = ref.watch(availableAppTabsProvider).contains(AppTab.week);
    return AppPanel(
      key: const ValueKey('overview-top-staff'),
      title: 'Top staff this week',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-staff-week'),
        tooltip: canTrack ? 'Open the tracker' : 'Open Reports',
        onPressed: () => ref
            .read(appActionsProvider)
            .selectTab(canTrack ? AppTab.week : AppTab.reports),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: top.isEmpty
            ? const _Empty('No clients entered this week yet.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: NewExistingLegend(),
                  ),
                  const SizedBox(height: 4),
                  for (final (i, s) in top.indexed)
                    SplitMeter(
                      key: ValueKey('overview-top-staff-$i'),
                      label: '${i + 1}. ${s.name}',
                      newCount: s.newClients,
                      existingCount: s.existingClients,
                      max: max,
                    ),
                  if (rows.length > top.length)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${rows.length - top.length} more with clients '
                        'this week',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: context.clarity.textMuted),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Where the open applications are headed.
class DestinationsPanel extends ConsumerWidget {
  const DestinationsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final open = ref
        .watch(overviewApplicationsProvider)
        .where((a) => a.inProgress)
        .toList();
    final rows = rankCounts([
      for (final a in open)
        a.country.trim().isEmpty ? 'Not set' : a.country.trim(),
    ]);
    final max = rows.isEmpty ? 0 : rows.first.$2;
    return AppPanel(
      key: const ValueKey('overview-destinations'),
      title: 'Where students are going',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-destinations'),
        tooltip: 'Open Applications',
        onPressed: () =>
            ref.read(appActionsProvider).selectTab(AppTab.applications),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: rows.isEmpty
            ? const _Empty('No applications in progress.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${open.length} in progress',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: c.textMuted),
                  ),
                  for (final (i, (name, count)) in rows.indexed)
                    Padding(
                      key: ValueKey('overview-destination-$i'),
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 26,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: switch (destinationCountry(name)) {
                                final country? => Align(
                                  alignment: Alignment.centerLeft,
                                  child: CountryFlag(country, height: 12),
                                ),
                                null => const SizedBox.shrink(),
                              },
                            ),
                          ),
                          Expanded(
                            child: Meter(
                              label: name,
                              value: count,
                              max: max,
                              color: c.seriesExisting,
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

/// Open applications per person, and how many of theirs have waited too
/// long for an offer letter.
class WorkloadPanel extends ConsumerWidget {
  const WorkloadPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final now = DateTime.now();
    final today = midnightOf(now);
    final open = ref
        .watch(overviewApplicationsProvider)
        .where((a) => a.inProgress)
        .toList();
    String who(Application a) =>
        a.assignee.trim().isEmpty ? 'Unassigned' : a.assignee.trim();
    final rows = rankCounts(open.map(who));
    final shown = {for (final r in rows) r.$1};
    final overdue = <String, int>{};
    for (final a in open) {
      if (!a.offerOverdue(today)) continue;
      final name = shown.contains(who(a)) ? who(a) : 'Others';
      overdue[name] = (overdue[name] ?? 0) + 1;
    }
    final max = rows.isEmpty ? 0 : rows.first.$2;
    return AppPanel(
      key: const ValueKey('overview-workload'),
      title: 'Open applications by person',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-workload'),
        tooltip: 'Open Applications',
        onPressed: () =>
            ref.read(appActionsProvider).selectTab(AppTab.applications),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: rows.isEmpty
            ? const _Empty('No applications in progress.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, (name, count)) in rows.indexed)
                    Padding(
                      key: ValueKey('overview-workload-$i'),
                      padding: const EdgeInsets.only(top: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Meter(
                            label: name,
                            value: count,
                            max: max,
                            color: c.seriesNew,
                          ),
                          if ((overdue[name] ?? 0) > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                '${overdue[name]} waiting too long for an '
                                'offer',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.warningFg,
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

/// The latest important and breaking immigration news.
class NewsHeadlinesPanel extends ConsumerWidget {
  const NewsHeadlinesPanel({super.key});

  static const rows = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final state = ref.watch(newsHighlightsProvider);
    final items = (state.value ?? const <NewsArticle>[]).take(rows).toList();
    final Widget body;
    if (items.isNotEmpty) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, a) in items.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.borderSubtle),
            InkWell(
              key: ValueKey('overview-news-${a.id}'),
              onTap: () => showNewsArticle(context, a),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 26,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: CountryFlag(
                            a.country ?? NewsCountry.international,
                            height: 12,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            a.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: c.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              if (a.highlight != null) a.highlight!.label,
                              Dates.dayMonth.format(a.publishedAt),
                              a.source,
                            ].where((s) => s.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: a.highlight == NewsHighlight.breaking
                                  ? c.warningFg
                                  : c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    } else if (state.hasError && !state.isLoading) {
      body = Row(
        children: [
          const Expanded(child: _Empty('News could not be loaded.')),
          TextButton(
            onPressed: () => ref.invalidate(newsHighlightsProvider),
            child: const TrText('Try again'),
          ),
        ],
      );
    } else if (state.isLoading) {
      // The shape of what's coming, not a spinner.
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Skeleton(lines: 3),
      );
    } else {
      body = const _Empty('No important or breaking news right now.');
    }
    return AppPanel(
      key: const ValueKey('overview-news'),
      title: 'Immigration news',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-news'),
        tooltip: 'Open News',
        onPressed: () => ref.read(appActionsProvider).selectTab(AppTab.news),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: body,
      ),
    );
  }
}
