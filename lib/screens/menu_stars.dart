import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/favourites_service.dart';
import '../state/app_state.dart';
import '../state/menu_pages.dart';
import '../state/mobile_navigation.dart';
import '../state/sidebar_state.dart';
import 'reports/reports_screen.dart' show reportFavouriteLabel;

/// Something starred that opens from the menu: a page (or one of its tabs),
/// a table or a report.
class MenuStar {
  const MenuStar({
    required this.id,
    required this.label,
    required this.icon,
    required this.open,
    this.view,
    this.entry,
  });

  /// "page-todo", "table-12", "report-revenue|month".
  final String id;
  final String label;
  final IconData icon;
  final void Function(WidgetRef ref) open;

  /// The view it is, for a page.
  final AppTab? view;

  /// The page of the menu it is, when a whole page was starred (not one of
  /// its other tabs): it's only here then, not under its heading as well.
  final MenuEntry? entry;
}

/// The pages of the menu that are among the starred ones: shown there only.
final starredEntriesProvider = Provider<Set<MenuPage>>(
  (ref) => {for (final s in ref.watch(menuStarsProvider)) ?s.entry?.page},
);

/// What this person starred, for the menu, the phone's More, search and
/// Home: in the order they dragged them into in the sidebar, else pages,
/// then tables, then reports. Only what they may still open.
final menuStarsProvider = Provider<List<MenuStar>>((ref) {
  final views = ref.watch(availableAppTabsProvider);
  final pages = ref.watch(favouriteRefsProvider(FavouriteKind.page));
  final byLead = {for (final e in ref.watch(menuEntriesProvider)) e.lead: e};
  return inOrder<MenuStar>(
    [
      for (final t in views)
        if (t != AppTab.settings && pages.contains(t.name))
          if (byLead[t] case final e?)
            MenuStar(
              id: 'page-${t.name}',
              label: e.label,
              icon: e.icon,
              view: t,
              entry: e,
              open: (ref) => openMenuEntry(ref, e),
            )
          else
            MenuStar(
              id: 'page-${t.name}',
              label: t.label,
              icon: t.icon,
              view: t,
              open: (ref) => ref.read(appActionsProvider).selectTab(t),
            ),
      for (final t in ref.watch(starredTablesProvider))
        MenuStar(
          id: 'table-${t.id}',
          label: t.name,
          icon: Icons.table_rows_outlined,
          open: (ref) => openStarredTable(ref, t.id),
        ),
      if (views.contains(AppTab.reports))
        for (final r in ref.watch(favouriteRefsProvider(FavouriteKind.report)))
          if (reportFavouriteLabel(r) case final label?)
            MenuStar(
              id: 'report-$r',
              label: label,
              icon: Icons.insights_outlined,
              open: (ref) {
                ref.read(reportViewRequestProvider.notifier).set(r);
                ref.read(appActionsProvider).selectTab(AppTab.reports);
              },
            ),
    ],
    ref.watch(starOrderProvider),
    (s) => s.id,
  );
});
