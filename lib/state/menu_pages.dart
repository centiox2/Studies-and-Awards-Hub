import 'package:flutter/material.dart' show IconData, Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/daily_reports_service.dart';
import '../services/favourites_service.dart';
import '../services/grid_tables.dart';
import 'app_state.dart';
import 'mobile_navigation.dart';

/// The menu's headings. Home and the Inbox stand above them and Settings at the foot.
enum MenuGroup {
  top(''),
  work('Work'),
  clients('Clients'),
  numbers('Numbers'),
  office('Office'),
  foot('');

  const MenuGroup(this.label);
  final String label;
}

/// The pages in the menu. Each holds one or more views ([AppTab]), shown as
/// tabs along its top. Access, links, stars and what's kept open go by view;
/// the menu, the phone's bar and the page's title go by page.
enum MenuPage {
  home('Home', Icons.home_outlined, MenuGroup.top, AppTab.start),
  inbox('Inbox', Icons.forum_outlined, MenuGroup.top, AppTab.inbox),
  tasks('Tasks', Icons.task_alt, MenuGroup.work, AppTab.dailyReports),
  tracker(
    'Tracker',
    Icons.calendar_view_week_outlined,
    MenuGroup.work,
    AppTab.week,
  ),
  applications(
    'Applications',
    Icons.school_outlined,
    MenuGroup.clients,
    AppTab.applications,
  ),
  students(
    'Students',
    Icons.person_search_outlined,
    MenuGroup.clients,
    AppTab.students,
  ),
  tables(
    'Tables',
    Icons.table_chart_outlined,
    MenuGroup.clients,
    AppTab.tables,
  ),
  revenue(
    'Revenue',
    Icons.payments_outlined,
    MenuGroup.numbers,
    AppTab.revenue,
  ),
  reports('Reports', Icons.show_chart, MenuGroup.numbers, AppTab.reports),
  news('News', Icons.newspaper_outlined, MenuGroup.office, AppTab.news),
  tools('Tools', Icons.handyman_outlined, MenuGroup.office, AppTab.converter),
  appInsights(
    'Insights and security',
    Icons.insights_outlined,
    MenuGroup.office,
    AppTab.appInsights,
  ),
  settings(
    'Settings',
    Icons.settings_outlined,
    MenuGroup.foot,
    AppTab.settings,
  );

  const MenuPage(this.label, this.icon, this.group, this.main);

  final String label;
  final IconData icon;
  final MenuGroup group;

  /// The view the page is named after.
  final AppTab main;
}

/// The page [view] is on. Past weeks are with the tracker, or, for someone
/// who only reads them ([allowed] has no tracker), with the reports.
MenuPage menuPageOf(AppTab view, Iterable<AppTab> allowed) => switch (view) {
  AppTab.start => MenuPage.home,
  AppTab.inbox => MenuPage.inbox,
  AppTab.dailyReports || AppTab.todo => MenuPage.tasks,
  AppTab.week => MenuPage.tracker,
  AppTab.history =>
    !allowed.contains(AppTab.week) &&
            (allowed.contains(AppTab.reports) || allowed.contains(AppTab.home))
        ? MenuPage.reports
        : MenuPage.tracker,
  AppTab.applications => MenuPage.applications,
  AppTab.students => MenuPage.students,
  AppTab.tables => MenuPage.tables,
  AppTab.revenue => MenuPage.revenue,
  AppTab.home || AppTab.reports || AppTab.aiSummary => MenuPage.reports,
  AppTab.news => MenuPage.news,
  AppTab.converter => MenuPage.tools,
  AppTab.appInsights => MenuPage.appInsights,
  AppTab.settings || AppTab.staff => MenuPage.settings,
};

/// The order of a page's views when it isn't the order they're declared in:
/// the first one is what the page opens on.
const _viewOrder = [
  AppTab.dailyReports,
  AppTab.todo,
  AppTab.week,
  AppTab.home,
  AppTab.reports,
  AppTab.history,
  AppTab.aiSummary,
  AppTab.settings,
  AppTab.staff,
];

/// A page of the menu as this person has it: with the views they may open.
class MenuEntry {
  const MenuEntry(this.page, this.views);

  final MenuPage page;

  /// In the order of their tabs; never empty.
  final List<AppTab> views;

  /// The view the page is known by: its main one, or the only one they have.
  AppTab get lead => views.contains(page.main) ? page.main : views.first;

  /// Someone with just one part of a page sees that part's own name: a
  /// menu item called Reports that only has the Overview would mislead.
  bool get _onePart => views.length == 1 && views.first != page.main;

  String get label => _onePart ? views.first.label : page.label;
  String get shortLabel =>
      _onePart ? views.first.shortLabel : page.main.shortLabel;
  IconData get icon => _onePart ? views.first.icon : page.icon;

  bool has(AppTab view) => views.contains(view);
}

/// The menu for someone who may open [allowed], in order.
List<MenuEntry> menuEntriesFor(Iterable<AppTab> allowed) {
  final byPage = <MenuPage, List<AppTab>>{};
  for (final view in allowed) {
    byPage.putIfAbsent(menuPageOf(view, allowed), () => []).add(view);
  }
  int place(AppTab t) => _viewOrder.indexOf(t);
  return [
    for (final page in MenuPage.values)
      if (byPage[page] case final views?)
        MenuEntry(page, views..sort((a, b) => place(a) - place(b))),
  ];
}

/// The menu: the sidebar, the phone's bar and More, and page titles.
final menuEntriesProvider = Provider<List<MenuEntry>>(
  (ref) => menuEntriesFor(ref.watch(availableAppTabsProvider)),
);

/// The page [view] is on, as this person has it.
MenuEntry menuEntryOf(List<MenuEntry> menu, AppTab view) => menu.firstWhere(
  (e) => e.has(view),
  // Not theirs to open (a page being closed): its own name.
  orElse: () => MenuEntry(menuPageOf(view, [view]), [view]),
);

/// Opens a page from the menu: on the view last open there, else its first.
void openMenuEntry(WidgetRef ref, MenuEntry entry) => ref
    .read(navTabProvider.notifier)
    .set(ref.read(navTabProvider.notifier).latestOf(entry.views));

// ------------------------------------------------------ Tabs of a page ---

/// The tabs along the top of a page with several views. Some views have
/// tabs of their own (the team's tasks, each report): they sit in the same
/// row, so where something lives never needs explaining.
enum SectionTab {
  mine(AppTab.dailyReports, 'My week'),
  team(AppTab.dailyReports, 'Team'),
  todo(AppTab.todo, 'To-do'),
  insights(AppTab.dailyReports, 'Insights'),
  thisWeek(AppTab.week, 'This week'),
  overview(AppTab.home, 'Overview'),

  // (The names of the reports are stored: starred ones, and the last open.)
  details(AppTab.reports, 'Clients'),
  pastWeeks(AppTab.history, 'Past weeks'),
  applications(AppTab.reports, 'Applications'),
  students(AppTab.reports, 'Students'),
  revenue(AppTab.reports, 'Revenue'),
  trends(AppTab.reports, 'Trends'),
  compare(AppTab.reports, 'Compare'),
  aiSummary(AppTab.aiSummary, 'AI summary');

  const SectionTab(this.view, this.label);

  /// The view it's on, or part of.
  final AppTab view;
  final String label;

  /// The reports: the parts of [AppTab.reports].
  static final reports = [
    for (final t in values)
      if (t.view == AppTab.reports) t,
  ];
}

/// The tabs of the page [view] is on, for this person.
final sectionTabsProvider = Provider.family<List<SectionTab>, AppTab>((
  ref,
  view,
) {
  final entry = menuEntryOf(ref.watch(menuEntriesProvider), view);
  final allowed = ref.watch(availableAppTabsProvider);
  final (:seesTeam, :seesOthers) = entry.has(AppTab.dailyReports)
      ? ref.watch(
          reportViewProvider.select(
            (s) => (
              seesTeam:
                  (s?.meta.reviews ?? false) || (s?.meta.seesOthers ?? false),
              seesOthers: s?.meta.seesOthers ?? false,
            ),
          ),
        )
      : (seesTeam: false, seesOthers: false);
  return [
    for (final t in SectionTab.values)
      if (entry.has(t.view) &&
          switch (t) {
            SectionTab.team => seesTeam,
            SectionTab.insights => seesOthers,
            SectionTab.applications => allowed.contains(AppTab.applications),
            SectionTab.students => allowed.contains(AppTab.students),
            SectionTab.revenue => ref.watch(seesRevenueProvider),
            _ => true,
          })
        t,
  ];
});

/// Opens [tab] from another view of its page.
void openSectionTab(WidgetRef ref, SectionTab tab) {
  ref.read(appActionsProvider).selectTab(tab.view);
  switch (tab) {
    case SectionTab.mine:
      ref.read(reportFocusProvider.notifier).request(ReportFocus.mine);
    case SectionTab.team:
      ref.read(reportFocusProvider.notifier).request(ReportFocus.team);
    case SectionTab.insights:
      ref.read(reportFocusProvider.notifier).request(ReportFocus.reporting);
    default:
      if (tab.view == AppTab.reports) {
        ref.read(reportViewRequestProvider.notifier).set(tab.name);
      }
  }
}

// ------------------------------------------------------ Starred tables ---

/// What a starred table is kept as: a starred page of its own, so older
/// versions (and the online database) need to know nothing new.
String starredTableRef(int table) => 'table:$table';

/// The starred tables this person still has, in the tables' own order.
final starredTablesProvider = Provider<List<GridTable>>((ref) {
  final starred = ref.watch(favouriteRefsProvider(FavouriteKind.page));
  if (!starred.any((r) => r.startsWith('table:'))) return const [];
  if (!ref.watch(availableAppTabsProvider).contains(AppTab.tables)) {
    return const [];
  }
  return [
    for (final t in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
      if (!t.archived && starred.contains(starredTableRef(t.id))) t,
  ];
});

/// Opens [table] on the Tables page.
void openStarredTable(WidgetRef ref, int table) {
  ref.read(tableRequestProvider.notifier).set(table);
  ref.read(appActionsProvider).selectTab(AppTab.tables);
}
