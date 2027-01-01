import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ai_summary_service.dart';
import '../services/grid_tables.dart';
import 'app_state.dart';
import 'menu_pages.dart';

/// The same access rules drive the sidebar, bottom bar and its editor.
final availableAppTabsProvider = Provider<List<AppTab>>((ref) {
  final role = ref.watch(sessionProvider);
  final user = ref.watch(currentUserProvider);
  final accounts = ref.watch(accountsEnabledProvider);
  final aiAccess =
      accounts &&
      ref.watch(aiSummaryAccessProvider.select(summaryAccessGranted));
  final tables =
      accounts &&
      ref.watch(
        gridTablesProvider.select(
          (t) => t.value?.any((x) => !x.archived) ?? false,
        ),
      );
  final tabs = role?.canEdit == true
      ? AppTab.values
      : const [
          AppTab.start,
          // Overview holds what Reports' Quick view used to.
          AppTab.home,
          AppTab.dailyReports,
          AppTab.inbox,
          AppTab.todo,
          AppTab.reports,
          AppTab.revenue,
          AppTab.applications,
          AppTab.students,
          AppTab.tables,
          AppTab.history,
          AppTab.staff,
          AppTab.aiSummary,
          AppTab.news,
          AppTab.converter,
          AppTab.settings,
        ];
  final byRole = [
    for (final tab in tabs)
      if ((tab != AppTab.revenue ||
              (role?.seesRevenue ?? false) ||
              (user?.seesTransactions ?? false)) &&
          (tab != AppTab.dailyReports || accounts) &&
          // Chats are between accounts.
          (tab != AppTab.inbox || user != null && accounts) &&
          // News is collected online: online accounts only.
          (tab != AppTab.news || accounts) &&
          // The student tracker is read online, per person.
          (tab != AppTab.students || accounts) &&
          // Whoever has been given a table.
          (tab != AppTab.tables || tables) &&
          (tab != AppTab.aiSummary || aiAccess) &&
          // The admins', read online.
          (tab != AppTab.appInsights ||
              accounts && user != null && (role?.isAdmin ?? false)))
        tab,
  ];
  return [
    for (final tab in byRole)
      if (tab == AppTab.start ||
          tab == AppTab.aiSummary ||
          tab == AppTab.tables ||
          // Everyone's, whatever pages they were given: so nobody takes
          // a client's passport to a converter site,
          // and everyone writes to clients.
          tab == AppTab.converter ||
          // Everyone can be written to, so everyone can answer.
          tab == AppTab.inbox ||
          tab == AppTab.appInsights ||
          tab == AppTab.settings ||
          (user?.mayOpen(tab.name) ?? true) ||
          // Staff allowed to see all transactions, whatever their pages.
          (tab == AppTab.revenue && (user?.seesTransactions ?? false)) ||
          // Quick view moved from Reports to the Overview: whoever may
          // open Reports keeps it.
          (tab == AppTab.home && (user?.mayOpen(AppTab.reports.name) ?? true)))
        tab,
  ];
});

/// Saved locally for this person, so a shared phone keeps separate choices.
final mobileNavigationProvider =
    NotifierProvider<MobileNavigationNotifier, List<MenuPage>?>(
      MobileNavigationNotifier.new,
    );

class MobileNavigationNotifier extends Notifier<List<MenuPage>?> {
  static const maxPinned = 4;
  late String _key;

  @override
  List<MenuPage>? build() {
    final user = ref.watch(currentUserProvider);
    final role = ref.watch(sessionProvider);
    // (Past weeks are on the tracker's page or the reports', by access.)
    final allowed = ref.watch(availableAppTabsProvider);
    _key =
        'navigation.bottom.${user == null ? 'profile.${role?.name}' : 'user.${user.id}'}';
    final saved = ref.read(uiPrefProvider).get(_key);
    if (saved == null) return null;
    try {
      // A plain list: saved before Home was a page of its own, when the bar's
      // Home button was the Overview. It opens Home now.
      final data = jsonDecode(saved);
      final before = data is List;
      final names = before ? data : (data as Map)['tabs'] as List;
      // Saved as views: two that share a page now are one button.
      final pages = <MenuPage>{};
      for (final name in names) {
        var tab = AppTab.values.where((t) => t.name == name).firstOrNull;
        if (before && tab == AppTab.home) tab = AppTab.start;
        if (tab != null) pages.add(menuPageOf(tab, allowed));
      }
      return pages.isEmpty ? null : List.unmodifiable(pages.take(maxPinned));
    } catch (_) {
      return null;
    }
  }

  void save(List<MenuPage> pages) {
    final allowed = [for (final e in ref.read(menuEntriesProvider)) e.page];
    final selected = pages.where(allowed.contains).toSet().toList();
    if (selected.isEmpty || selected.length > maxPinned) {
      throw ArgumentError('Choose between one and four available pages.');
    }
    ref
        .read(uiPrefProvider)
        .set(
          _key,
          jsonEncode({
            'tabs': [for (final p in selected) p.main.name],
          }),
        );
    state = List.unmodifiable(selected);
  }

  void reset() {
    ref.read(uiPrefProvider).remove(_key);
    state = null;
  }
}

/// The phone's bar. A saved page that is no longer allowed never appears.
final mobileBarProvider = Provider<List<MenuEntry>>((ref) {
  final menu = ref.watch(menuEntriesProvider);
  final saved = ref.watch(mobileNavigationProvider) ?? const <MenuPage>[];
  final selected = _entries(menu, saved);
  return selected.isNotEmpty
      ? selected
      : suggestedMobileBar(menu, ref.watch(sessionProvider));
});

/// [pages], as this person has them; those they don't have left out.
List<MenuEntry> _entries(List<MenuEntry> menu, Iterable<MenuPage> pages) => [
  for (final p in pages) ...menu.where((e) => e.page == p),
];

/// The bar before anyone has chosen: four pages for the role, what that kind
/// of work opens most (the fifth for someone without one of them). Only
/// pages the person may open; the rest filled from their other pages.
List<MenuEntry> suggestedMobileBar(List<MenuEntry> menu, UserRole? role) {
  final byRole = switch (role) {
    UserRole.admin => [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.revenue,
      MenuPage.reports,
    ],
    UserRole.adminTeam => [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.tracker,
      MenuPage.applications,
    ],
    UserRole.director => [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.reports,
      MenuPage.revenue,
    ],
    UserRole.team || null => [
      MenuPage.home,
      MenuPage.tasks,
      MenuPage.inbox,
      MenuPage.students,
      MenuPage.applications,
    ],
  };
  return _firstFour(menu, byRole);
}

/// Whether this person has been offered the bottom-bar choice on a phone
/// (asked once; Settings › Navigation changes it later).
final mobileNavigationAskedProvider = Provider<bool>((ref) {
  final user = ref.watch(currentUserProvider);
  final role = ref.watch(sessionProvider);
  final key =
      'navigation.bottom.asked.${user == null ? 'profile.${role?.name}' : 'user.${user.id}'}';
  return ref.read(uiPrefProvider).get(key) != null ||
      ref.watch(mobileNavigationProvider) != null;
});

void markMobileNavigationAsked(WidgetRef ref) {
  final user = ref.read(currentUserProvider);
  final role = ref.read(sessionProvider);
  ref
      .read(uiPrefProvider)
      .set(
        'navigation.bottom.asked.${user == null ? 'profile.${role?.name}' : 'user.${user.id}'}',
        '1',
      );
  ref.invalidate(mobileNavigationAskedProvider);
}

/// The first of [pages] they have, then the rest of the [menu] (but for App
/// insights, which is looked at now and then).
List<MenuEntry> _firstFour(List<MenuEntry> menu, List<MenuPage> pages) => [
  ..._entries(menu, pages),
  ...menu.where(
    (e) => !pages.contains(e.page) && e.page != MenuPage.appInsights,
  ),
].take(MobileNavigationNotifier.maxPinned).toList();
