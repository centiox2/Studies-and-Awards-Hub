import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/favourites_service.dart';
import '../../services/grid_tables.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../widgets/panels.dart';
import '../dashboard/overview_cards.dart' show overviewApplicationsProvider;
import '../menu_stars.dart';
import 'home_data.dart';
import 'home_rows.dart';
import '../../l10n/words.dart';

String _count(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : many ?? '${one}s'}';

/// The line under a page's name on Home: a live figure from what's already
/// on this device, or a few words on what the page is for. A page this
/// doesn't know shows its name alone.
final homePageLineProvider = Provider.autoDispose.family<String?, AppTab>((
  ref,
  tab,
) {
  final now = ref.watch(homeClockProvider);
  final today = midnightOf(now);
  switch (tab) {
    case AppTab.home:
      return 'The week’s figures';
    case AppTab.dailyReports:
      final open = ref.watch(
        reportViewProvider.select(
          (s) => s?.tasks.where((t) => t.isOpen).length,
        ),
      );
      final review = ref.watch(
        reportBadgeProvider.select((b) => b?.toReview ?? 0),
      );
      return open == null
          ? 'Your tasks and reports'
          : '$open open${review > 0 ? ' · $review to review' : ''}';
    case AppTab.inbox:
      final n = ref.watch(reportBadgeProvider.select((b) => b?.inbox ?? 0));
      return n == 0 ? 'Chats with colleagues' : _count(n, 'unread chat');
    case AppTab.todo:
      final n = ref.watch(homeTodosProvider).length;
      return n == 0 ? 'Nothing for today' : '$n for today';
    case AppTab.week:
      final week = ref.watch(currentWeekProvider);
      if (week == null) return 'Client numbers';
      final start = week.week.startDate;
      final next = DateTime(start.year, start.month, start.day + 7);
      return today.isBefore(start) || !today.isBefore(next)
          ? 'Client numbers'
          : '${week.totals.total} this week';
    case AppTab.revenue:
      // The device's own day, as Revenue goes by.
      final d = midnightOf(DateTime.now());
      final n = ref.watch(
        revenueDaysProvider((d, d)).select((days) => days.single.count),
      );
      return n == 0 ? 'No payments today' : '${_count(n, 'payment')} today';
    case AppTab.applications:
      final n = ref.watch(
        overviewApplicationsProvider.select(
          (all) => all.where((a) => a.inProgress).length,
        ),
      );
      return '$n in progress';
    case AppTab.students:
      final n = ref.watch(
        studentsCacheProvider.select(
          (d) => d?.mine.where((s) => !s.finished).length,
        ),
      );
      return n == null || n == 0 ? 'Their progress' : '$n yours';
    case AppTab.tables:
      final n = ref.watch(
        gridTablesProvider.select(
          (t) => t.value?.where((x) => !x.archived).length ?? 0,
        ),
      );
      return _count(n, 'table');
    case AppTab.staff:
      final n = ref.watch(
        staffListProvider.select((all) => all.where((s) => s.active).length),
      );
      return '$n active';
    case AppTab.history:
      return 'Every week by month';
    case AppTab.reports:
      return 'Charts and trends';
    case AppTab.aiSummary:
      return 'Each day, written up';
    case AppTab.news:
      return 'Study and visa news';
    case AppTab.appInsights:
      return 'How the app is used';
    case AppTab.settings:
      return 'You and this app';
    // Home itself, and pages this doesn't know yet.
    default:
      return null;
  }
});

/// Every page this person has, in the menu's order (starred ones first),
/// each with a live line; then the other things they starred (a tab of a
/// page, a table, a report). Made from the menu's own list, so a new page is
/// here by itself.
class HomePagesCard extends ConsumerWidget {
  const HomePagesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.page));
    final pages = starredFirst(
      ref.watch(menuEntriesProvider).where((e) => e.page != MenuPage.home),
      starred,
      (e) => e.lead.name,
    );
    final stars = [
      for (final s in ref.watch(menuStarsProvider))
        if (!pages.any((e) => e.lead == s.view)) s,
    ];
    return AppPanel(
      key: const ValueKey('home-pages'),
      title: 'All your pages',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: LayoutBuilder(
          builder: (context, box) {
            // As many as fit with their names whole, also in large text.
            final wide = MediaQuery.textScalerOf(context).scale(150);
            final cols = (box.maxWidth / wide).floor().clamp(1, 4);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < pages.length; i += cols)
                  Row(
                    children: [
                      for (var j = i; j < i + cols; j++)
                        Expanded(
                          child: j < pages.length
                              ? _PageTile(
                                  pages[j],
                                  starred: starred.contains(pages[j].lead.name),
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                if (stars.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 2),
                    child: TrText('Starred', style: microLabel(theme)),
                  ),
                  for (final s in stars)
                    HomeRow(
                      key: ValueKey('home-${s.id}'),
                      icon: s.icon,
                      title: tr(s.label),
                      trailing: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(Icons.star, size: 15, color: c.warningFg),
                      ),
                      onTap: () => s.open(ref),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One page; by itself, so a figure changing redraws only its tile.
class _PageTile extends ConsumerWidget {
  const _PageTile(this.entry, {required this.starred});

  final MenuEntry entry;
  final bool starred;

  @override
  Widget build(BuildContext context, WidgetRef ref) => HomeRow(
    key: ValueKey('home-page-${entry.lead.name}'),
    icon: entry.icon,
    title: tr(entry.label),
    titleLines: 2,
    detail: ref.watch(homePageLineProvider(entry.lead)),
    trailing: starred
        ? Icon(
            Icons.star,
            size: 14,
            color: context.clarity.warningFg,
            semanticLabel: 'Starred',
          )
        : null,
    onTap: () => openMenuEntry(ref, entry),
  );
}
