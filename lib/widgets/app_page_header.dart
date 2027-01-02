import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/fast_dates.dart' show midnightOf;
import '../screens/weekly_tracker/new_week_dialog.dart';
import '../state/app_state.dart';
import '../services/favourites_service.dart';
import '../state/cloud_sync.dart';
import '../state/page_subline.dart';
import 'clarity.dart';
import 'app_layout.dart';
import 'star_button.dart';
import 'sync_status.dart';
import 'week_label.dart';
import '../l10n/words.dart';

/// The page title, a line about the page ([pageSublineProvider]), and
/// its toolbar — the sync status first, then [actions] (at most one
/// primary button, last).
class AppPageHeader extends ConsumerStatefulWidget {
  const AppPageHeader({
    super.key,
    required this.tab,
    this.actions = const [],
    this.title,
  });

  final AppTab tab;
  final List<Widget> actions;

  /// Overrides the page's usual title.
  final String? title;

  @override
  ConsumerState<AppPageHeader> createState() => _AppPageHeaderState();
}

class _AppPageHeaderState extends ConsumerState<AppPageHeader> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    // At midnight: the line may be the day, or count what's overdue.
    final next = DateTime(now.year, now.month, now.day + 1);
    _timer = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Phones: the title is in the phone header; only the buttons here.
    if (!AppLayout.sidebar(context)) {
      if (widget.actions.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: widget.actions,
      );
    }
    final now = DateTime.now();
    final today = midnightOf(now);
    // The sync chip (phones show it in the top bar instead).
    final sync =
        ref.watch(cloudSyncProvider.select((s) => s.phase)) != SyncPhase.off &&
        AppLayout.sidebar(context);
    final header = PageHeader(
      subtitle: ref.watch(pageSublineProvider((widget.tab, today))),
      title: widget.title ?? tr(widget.tab.label),
      actions: [
        if (widget.tab != AppTab.settings)
          StarButton(
            kind: FavouriteKind.page,
            id: widget.tab.name,
            what: '${widget.tab.label} (it shows under Starred in the menu)',
          ),
        if (sync) const SyncStatusBadge(),
        ...widget.actions,
      ],
    );
    // The same height whichever buttons a page has: what's under it stays put
    // when another of its tabs is opened.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: header,
      ),
    );
  }
}

/// "📅 9 – 13 Nov 2026 ▾": the week shown on the Overview and in the
/// Tracker; opens the recent weeks, all weeks and "New week".
class WeekRangeButton extends ConsumerWidget {
  const WeekRangeButton({
    super.key,
    this.canStart = true,
    this.prefix = '',
    this.iconOnly = false,
  });

  /// Phones: a calendar in the title's row.
  final bool iconOnly;

  /// Offer "New week…" (people who can change data).
  final bool canStart;

  /// Before the dates ("Week 46 · ").
  final String prefix;

  static const _maxListed = 10;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final week = ref.watch(currentWeekProvider)?.week;
    final label = week == null
        ? 'No active week'
        : '$prefix${shortRangeLabel(week.startDate, week.endDate)}';
    return MenuAnchor(
      alignmentOffset: const Offset(0, 6),
      menuChildren: [
        for (final w in ref.read(historyProvider).take(_maxListed))
          MenuItemButton(
            leadingIcon: SizedBox(
              width: 18,
              child: w.week.id == week?.id
                  ? const Icon(Icons.check, size: 16)
                  : null,
            ),
            trailingIcon: Text(
              '${w.totals.total}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            onPressed: () =>
                ref.read(currentWeekIdProvider.notifier).set(w.week.id),
            child: Text(shortRangeLabel(w.week.startDate, w.week.endDate)),
          ),
        // (Always on phones: their way to it, there's no tab for it.)
        if (iconOnly || ref.read(historyProvider).length > _maxListed)
          MenuItemButton(
            onPressed: () =>
                ref.read(appActionsProvider).selectTab(AppTab.history),
            child: const TrText('Past weeks…'),
          ),
        if (canStart)
          MenuItemButton(
            key: const ValueKey('new-week-menu'),
            leadingIcon: const Icon(Icons.add, size: 16),
            onPressed: () => showNewWeekDialog(context, ref),
            child: const TrText('New week…'),
          ),
      ],
      builder: (context, controller, _) => iconOnly
          ? IconButton(
              key: const ValueKey('week-picker'),
              tooltip: 'Choose the week: $label',
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              icon: const Icon(Icons.calendar_today_outlined),
            )
          : OutlinedButton.icon(
              key: const ValueKey('week-picker'),
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.expand_more, size: 16),
                ],
              ),
            ),
    );
  }
}
