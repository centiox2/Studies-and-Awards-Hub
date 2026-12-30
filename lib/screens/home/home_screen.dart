import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/leave_service.dart' show leaveAvailableProvider;
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/card_board.dart';
import '../../widgets/clarity.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/menu_row.dart' show KeyCap;
import '../../widgets/sync_status.dart';
import '../bar_actions.dart' show BarAction;
import '../daily_reports/notifications_sheet.dart'
    show ReportBell, bellEverywhereProvider;
import '../dashboard/overview_cards.dart' show NewsHeadlinesPanel;
import '../dashboard/starred_card.dart';
import '../quick_search/quick_search_dialog.dart' show showQuickSearch;
import 'home_actions.dart';
import 'home_data.dart';
import 'home_day_card.dart';
import 'home_moved_note.dart';
import 'home_needs_card.dart';
import 'home_pages_card.dart';
import 'home_side_cards.dart';

/// Home, the page the app opens on: hello and the day in a line, search,
/// what to start, then what needs the person, their day and where they left
/// off (on a phone, every page they have too). Each part can be moved or hidden
/// (Customise). Shown at once from what's on the device; anything asked
/// online fills in after.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  static const boardKey = 'home';

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  Timer? _timer;
  bool _active = false;

  void _tick() {
    if (mounted) ref.read(homeClockProvider.notifier).tick();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The clock runs only while Home shows, and catches up when it's back.
    final active = PageActivity.of(context);
    if (active == _active) return;
    _active = active;
    _timer?.cancel();
    if (!active) return;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = ref.watch(availableAppTabsProvider);
    final prefs = ref.watch(uiPrefProvider);
    ref.watch(cardOrderVersionProvider);
    final accounts = ref.watch(accountsEnabledProvider);
    final sidebar = AppLayout.sidebar(context);
    final startable = ref.watch(homeActionsProvider);
    final cards = <BoardCard>[
      if (accounts)
        const BoardCard('needs', HomeNeedsCard(), label: 'Needs you'),
      // Phones: what needs them first, then what they can start.
      if (!sidebar && startable.isNotEmpty)
        BoardCard('actions', _QuickActions(startable), label: 'Quick actions'),
      if (tabs.contains(AppTab.todo) ||
          tabs.contains(AppTab.dailyReports) ||
          ref.watch(leaveAvailableProvider))
        const BoardCard('day', HomeDayCard(), column: 1, label: 'My day'),
      // Beside the menu itself they'd only be said twice.
      if (!sidebar)
        const BoardCard('pages', HomePagesCard(), label: 'All your pages'),
      if (ref.watch(homeRecentProvider.select((r) => r.isNotEmpty)))
        const BoardCard(
          'recent',
          HomeRecentCard(),
          column: 1,
          label: 'Continue',
        ),
      if (tabs.contains(AppTab.week) ||
          tabs.contains(AppTab.reports) ||
          (tabs.contains(AppTab.revenue) && ref.watch(seesRevenueProvider)))
        const BoardCard('figures', HomeFiguresCard(), label: 'Key figures'),
      if (ref.watch(starredCardShownProvider))
        const BoardCard(
          'starred',
          StarredClientsPanel(),
          label: 'Starred clients',
        ),
      if (tabs.contains(AppTab.news))
        const BoardCard(
          'news',
          NewsHeadlinesPanel(),
          column: 1,
          label: 'Immigration news',
        ),
    ];
    final extras = [if (sidebar) const BoardExtra('actions', 'Quick actions')];
    void customise() => showBoardCardPicker(
      context,
      ref,
      boardKey: HomeScreen.boardKey,
      cards: cards,
      extras: extras,
      maxColumns: 2,
    );
    final actions =
        !sidebar || boardHidden(prefs, HomeScreen.boardKey, 'actions')
        ? const <BarAction>[]
        : startable;
    return SingleChildScrollView(
      key: const ValueKey('home-page'),
      padding: clarityPagePadding(MediaQuery.sizeOf(context).width),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Phones say hello in the page's large title.
              if (sidebar) ...[
                _Header(onCustomise: customise),
                const SizedBox(height: Dt.s8),
              ],
              const _DayLine(),
              const MenuMovedNote(),
              // Phones search from the title row.
              if (sidebar) ...[
                const SizedBox(height: Dt.s20),
                const _SearchBox(),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: Dt.s12),
                _QuickActions(actions),
              ],
              SizedBox(height: sidebar ? Dt.s24 : Dt.s16),
              CardBoard(
                boardKey: HomeScreen.boardKey,
                minColumnWidth: 340,
                maxColumns: 2,
                cards: cards,
              ),
              if (!sidebar) ...[
                const SizedBox(height: Dt.s12),
                Center(
                  child: TextButton.icon(
                    key: const ValueKey('home-customise'),
                    style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    onPressed: customise,
                    icon: const Icon(Icons.tune, size: 18),
                    label: const Text('Customise Home'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Good morning, Ellis" with the page's buttons (computers and tablets).
class _Header extends ConsumerWidget {
  const _Header({required this.onCustomise});
  final VoidCallback onCustomise;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PageHeader(
    title: ref.watch(homeGreetingProvider),
    actions: [
      if (ref.watch(cloudSyncProvider.select((s) => s.phase)) != SyncPhase.off)
        const SyncStatusBadge(),
      if (ref.watch(bellEverywhereProvider)) const ReportBell(),
      IconButton(
        key: const ValueKey('home-customise'),
        tooltip: 'Customise Home',
        onPressed: onCustomise,
        icon: const Icon(Icons.tune, size: 20),
      ),
    ],
  );
}

/// The date, then the day in a line.
class _DayLine extends ConsumerWidget {
  const _DayLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final date = DateFormat('EEEE, d MMMM')
        .format(ref.watch(homeClockProvider));
    final day = ref.watch(homeDayProvider);
    return Text.rich(
      key: const ValueKey('home-summary'),
      TextSpan(
        text: date,
        children: [
          // Until the tasks are here there's nothing true to say.
          if (day.loaded)
            TextSpan(
              text: ' · ${day.summary}',
              style: TextStyle(color: c.textSecondary),
            ),
        ],
      ),
      style: theme.textTheme.bodyLarge?.copyWith(color: c.textMuted),
    );
  }
}

/// Looks like a box to type in; opens the app's own search (Ctrl+K).
class _SearchBox extends StatelessWidget {
  const _SearchBox();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final radius = BorderRadius.circular(Dt.rMd);
    return Semantics(
      button: true,
      label: 'Search',
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: c.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('home-search'),
          onTap: () => showQuickSearch(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Icon(Icons.search, size: 20, color: c.textMuted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Search people, tasks, tables and pages',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  if (!touchLayout(context)) ...[
                    const SizedBox(width: 12),
                    const KeyCap('Ctrl K'),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What can be started from here: buttons in rows, or one row to swipe on
/// a phone.
class _QuickActions extends ConsumerWidget {
  const _QuickActions(this.actions);
  final List<BarAction> actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = !AppLayout.sidebar(context);
    final touch = phone || touchLayout(context);
    final buttons = [
      for (final a in actions)
        OutlinedButton.icon(
          key: ValueKey('home-action-${a.key}'),
          style: touch
              ? OutlinedButton.styleFrom(minimumSize: const Size(0, 48))
              : null,
          onPressed: () => a.run(context, ref),
          icon: Icon(a.icon, size: 18),
          label: Text(a.label),
        ),
    ];
    if (!phone) return Wrap(spacing: 8, runSpacing: 8, children: buttons);
    return SingleChildScrollView(
      key: const ValueKey('home-actions'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, b) in buttons.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            b,
          ],
        ],
      ),
    );
  }
}
