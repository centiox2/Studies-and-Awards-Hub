import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../design/navy_panel.dart';
import '../../services/daily_reports_service.dart' show reportsChangedProvider;
import '../../services/follow_ups.dart';
import '../../services/home_jobs.dart';
import '../../services/inbox_service.dart' show inboxCountProvider;
import '../../services/leave_service.dart'
    show leaveAvailableProvider, leaveVersionProvider;
import '../../services/profile_service.dart' show staffDirectoryProvider;
import '../../state/app_state.dart';
import '../../state/app_visibility.dart';
import '../../state/cloud_sync.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/card_board.dart';
import '../../widgets/clarity.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/sync_status.dart';
import '../bar_actions.dart' show BarAction;
import '../daily_reports/notifications_sheet.dart'
    show ReportBell, bellEverywhereProvider;
import '../dashboard/overview_cards.dart' show NewsHeadlinesPanel;
import '../dashboard/starred_card.dart';
import 'home_actions.dart';
import 'home_chats_card.dart';
import 'home_clocks.dart';
import 'home_data.dart';
import 'home_day_card.dart';
import 'home_hero.dart';
import 'home_job_cards.dart';
import 'home_moved_note.dart';
import 'home_needs_card.dart';
import 'home_pages_card.dart';
import 'home_side_cards.dart';
import '../../l10n/words.dart';

/// Home, the page the app opens on: hello, the day in a line and what to
/// start, then what needs the person, their day and where they left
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
    if (!mounted) return;
    ref.read(homeClockProvider.notifier).tick();
    _catchUp();
  }

  /// When what Home shows was last read again.
  DateTime _read = DateTime.now();

  /// And everyone's names and photos: someone new shows without a restart.
  DateTime _people = DateTime.now();

  /// What comes with a notification is read at once. The rest (a request
  /// taken back, a change made on another device, notifications switched
  /// off) is picked up every few minutes while Home shows, and when it
  /// comes back.
  void _catchUp() {
    final now = DateTime.now();
    if (now.difference(_read) < const Duration(minutes: 5) ||
        !ref.read(appVisibleProvider) ||
        ref.read(cloudSyncProvider).phase != SyncPhase.live) {
      return;
    }
    _read = now;
    ref.read(reportsChangedProvider.notifier).bump();
    ref.read(leaveVersionProvider.notifier).bump();
    if (now.difference(_people) >= const Duration(hours: 1)) {
      _people = now;
      ref.invalidate(staffDirectoryProvider);
    }
    if (ref.read(availableAppTabsProvider).contains(AppTab.students)) {
      unawaited(ref.read(myFollowUpsProvider.notifier).refresh());
    }
    ref
      ..invalidate(homeClientsProvider)
      ..invalidate(homeWorkProvider);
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
      // One's job (docs/client-file.md): only for who has something there.
      if (ref.watch(
        homeWorkProvider.select((w) => w.value?.isNotEmpty ?? false),
      ))
        const BoardCard('work', HomeWorkCard(), label: 'Waiting in the tables'),
      if (ref.watch(
        homeClientsProvider.select((s) => (s.value?.total ?? 0) > 0),
      ))
        const BoardCard('clients', HomeClientsCard(), label: 'Clients by step'),
      if (tabs.contains(AppTab.todo) ||
          tabs.contains(AppTab.dailyReports) ||
          ref.watch(leaveAvailableProvider))
        const BoardCard('day', HomeDayCard(), column: 1, label: 'My day'),
      // (Asked for only while there is something new.)
      if (tabs.contains(AppTab.inbox) &&
          ref.watch(inboxCountProvider.select((n) => n > 0)))
        const BoardCard(
          'chats',
          HomeChatsCard(),
          column: 1,
          label: 'Unread chats',
        ),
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
          label: 'Immigration news',
        ),
    ];
    final extras = [
      if (startable.isNotEmpty) const BoardExtra('actions', 'Quick actions'),
      const BoardExtra('clocks', 'World clocks'),
    ];
    void customise() => showBoardCardPicker(
      context,
      ref,
      boardKey: HomeScreen.boardKey,
      cards: cards,
      extras: extras,
      maxColumns: 2,
    );
    final actions = boardHidden(prefs, HomeScreen.boardKey, 'actions')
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
              HomeHero(
                actions: actions,
                trailing: sidebar ? _PageButtons(onCustomise: customise) : null,
              ),
              if (!boardHidden(prefs, HomeScreen.boardKey, 'clocks'))
                const HomeClocks(),
              const MenuMovedNote(),
              SizedBox(height: sidebar ? Dt.s20 : Dt.s16),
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
                    label: const TrText('Customise Home'),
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

/// The page's buttons (computers and tablets), on the panel at its top.
class _PageButtons extends ConsumerWidget {
  const _PageButtons({required this.onCustomise});
  final VoidCallback onCustomise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = NavyPanel.of(context);
    Widget onPanel(Widget child) => Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: child,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ref.watch(cloudSyncProvider.select((s) => s.phase)) !=
            SyncPhase.off) ...[
          onPanel(const SyncStatusBadge()),
          const SizedBox(width: Dt.s8),
        ],
        if (ref.watch(bellEverywhereProvider)) ...[
          onPanel(const ReportBell()),
          const SizedBox(width: Dt.s8),
        ],
        IconButton(
          key: const ValueKey('home-customise'),
          tooltip: 'Customise Home',
          onPressed: onCustomise,
          color: look.text,
          icon: const Icon(Icons.tune, size: 20),
        ),
      ],
    );
  }
}
