import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ai_summary_service.dart';
import '../services/grid_tables.dart';
import 'app_state.dart';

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
          // News is collected online: online accounts only.
          (tab != AppTab.news || accounts) &&
          // The student tracker is read online, per person.
          (tab != AppTab.students || accounts) &&
          // Whoever has been given a table.
          (tab != AppTab.tables || tables) &&
          (tab != AppTab.aiSummary || aiAccess))
        tab,
  ];
  return [
    for (final tab in byRole)
      if (tab == AppTab.start ||
          tab == AppTab.aiSummary ||
          tab == AppTab.tables ||
          // Everyone's, whatever pages they were given: so nobody takes
          // a client's passport to a converter site.
          tab == AppTab.converter ||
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
    NotifierProvider<MobileNavigationNotifier, List<AppTab>?>(
      MobileNavigationNotifier.new,
    );

class MobileNavigationNotifier extends Notifier<List<AppTab>?> {
  static const maxPinned = 4;
  late String _key;

  @override
  List<AppTab>? build() {
    final user = ref.watch(currentUserProvider);
    final role = ref.watch(sessionProvider);
    _key =
        'navigation.bottom.${user == null ? 'profile.${role?.name}' : 'user.${user.id}'}';
    final saved = ref.read(uiPrefProvider).get(_key);
    if (saved == null) return null;
    try {
      // A plain list: saved before Home was a page of its own, when the bar's
      // Home button was the Overview. It opens Home now; the Overview is
      // under More, and the bar can be changed as before.
      final data = jsonDecode(saved);
      final before = data is List;
      final names = before ? data : (data as Map)['tabs'] as List;
      final tabs = <AppTab>[];
      for (final name in names) {
        var tab = AppTab.values.where((t) => t.name == name).firstOrNull;
        if (before && tab == AppTab.home) tab = AppTab.start;
        if (tab != null && !tabs.contains(tab)) tabs.add(tab);
      }
      return tabs.isEmpty ? null : List.unmodifiable(tabs.take(maxPinned));
    } catch (_) {
      return null;
    }
  }

  void save(List<AppTab> tabs) {
    final allowed = ref.read(availableAppTabsProvider);
    final selected = tabs.where(allowed.contains).toSet().toList();
    if (selected.isEmpty || selected.length > maxPinned) {
      throw ArgumentError('Choose between one and four available pages.');
    }
    ref
        .read(uiPrefProvider)
        .set(
          _key,
          jsonEncode({
            'tabs': [for (final t in selected) t.name],
          }),
        );
    state = List.unmodifiable(selected);
  }

  void reset() {
    ref.read(uiPrefProvider).remove(_key);
    state = null;
  }
}

/// A saved page that is no longer allowed never appears in navigation.
final mobileBarTabsProvider = Provider<List<AppTab>>((ref) {
  final allowed = ref.watch(availableAppTabsProvider);
  final saved = ref.watch(mobileNavigationProvider);
  final selected = saved?.where(allowed.contains).toList() ?? [];
  if (selected.isNotEmpty) return selected;
  return defaultMobileBarTabs(allowed);
});

/// Four pages suggested for a role, offered when someone first signs in on
/// a phone: what that kind of work opens most. Only pages the person may
/// open; the rest filled from their other pages.
List<AppTab> suggestedMobileBarTabs(List<AppTab> allowed, UserRole? role) {
  final byRole = switch (role) {
    UserRole.admin => [
      AppTab.start,
      AppTab.dailyReports,
      AppTab.revenue,
      AppTab.applications,
    ],
    UserRole.adminTeam => [
      AppTab.start,
      AppTab.week,
      AppTab.dailyReports,
      AppTab.applications,
    ],
    UserRole.director => [
      AppTab.start,
      AppTab.reports,
      AppTab.revenue,
      AppTab.applications,
    ],
    UserRole.team || null => [
      AppTab.start,
      AppTab.dailyReports,
      AppTab.todo,
      AppTab.applications,
    ],
  };
  return [...byRole, ...defaultMobileBarTabs(allowed), ...allowed]
      .where(allowed.contains)
      .toSet()
      .take(MobileNavigationNotifier.maxPinned)
      .toList();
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

List<AppTab> defaultMobileBarTabs(List<AppTab> allowed) {
  final defaults = [
    AppTab.start,
    if (allowed.contains(AppTab.dailyReports)) AppTab.applications,
    AppTab.week,
    AppTab.reports,
    AppTab.revenue,
    ...allowed,
  ];
  return defaults
      .where(allowed.contains)
      .toSet()
      .take(MobileNavigationNotifier.maxPinned)
      .toList();
}
