import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../services/daily_reports_service.dart';
import '../screens/todo/quick_todo.dart' show todoNewCountProvider;
import '../state/app_state.dart' show AppTab;
import '../state/menu_pages.dart';
import 'app_layout.dart';
import 'clarity.dart';
import 'kept_pages.dart' show PageActivity;
import '../l10n/words.dart';

/// The tabs along the top of a page of the menu, the same row in the same
/// place whichever of its views is open: going from Tasks' My week to To-do
/// only changes what's under it. Nothing for someone with a single part.
class SectionTabs extends ConsumerStatefulWidget {
  const SectionTabs({
    super.key,
    required this.tab,
    this.onPart,
    this.trailing,
    this.beside,
  });

  /// The open one.
  final SectionTab tab;

  /// The open view's own parts, when it has several (My week, Team…): it
  /// shows the one picked. The others open their view.
  final ValueChanged<SectionTab>? onPart;

  /// The view's tools, at the right of the row (or above it, when there
  /// isn't the room).
  final Widget? trailing;

  /// Something small that always stays beside the row (a star).
  final Widget? beside;

  /// Under the page's title, above whatever scrolls.
  static const top = 4.0;

  /// The row's, with the tallest tools it's given: a button's touch target
  /// (48, where fingers are used) and the space under it.
  static double height(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
      ? 56
      : 48;

  @override
  ConsumerState<SectionTabs> createState() => _SectionTabsState();
}

class _SectionTabsState extends ConsumerState<SectionTabs> {
  /// The tab last open on each page of the menu. Its views are pages of
  /// their own, each with this row: the one coming in slides its line from
  /// where the one before had it.
  static final _lastOpen = <AppTab, SectionTab>{};

  SectionTab? _cameFrom;
  bool _showing = false;

  AppTab get _page =>
      ref.read(sectionTabsProvider(widget.tab.view)).firstOrNull?.view ??
      widget.tab.view;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final showing = PageActivity.of(context);
    if (showing && !_showing) {
      final before = _lastOpen[_page];
      _cameFrom = before == widget.tab ? null : before;
      _lastOpen[_page] = widget.tab;
    } else if (!showing) {
      _cameFrom = null;
    }
    _showing = showing;
  }

  @override
  void didUpdateWidget(SectionTabs old) {
    super.didUpdateWidget(old);
    if (_showing && old.tab != widget.tab) _lastOpen[_page] = widget.tab;
  }

  @override
  Widget build(BuildContext context) {
    final SectionTabs(:tab, :onPart, :trailing, :beside) = widget;
    final tabs = ref.watch(sectionTabsProvider(tab.view));
    if (tabs.length < 2 && trailing == null && beside == null) {
      return const SizedBox.shrink();
    }
    // Phones: past weeks are behind the calendar in the tracker's header.
    if (tab == SectionTab.thisWeek && !AppLayout.sidebar(context)) {
      return const SizedBox.shrink();
    }
    final pad = clarityHPad(context);
    final tabRow = UnderlineTabs<SectionTab>(
      key: const ValueKey('section-tabs'),
      tabs: [for (final t in tabs) (t, tr(t.label))],
      selected: tab,
      badges: _badges(ref, tabs),
      cameFrom: _cameFrom,
      trailing: trailing,
      onChanged: (t) {
        if (t == tab) return;
        if (onPart != null && t.view == tab.view) {
          onPart(t);
        } else {
          openSectionTab(ref, t);
        }
      },
    );
    // As tall with a view's tools beside the tabs as without them: the tabs
    // stay where they are, whichever is opened.
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: AppLayout.sidebar(context) ? SectionTabs.height(context) : 0,
      ),
      child: tabRow,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, SectionTabs.top, pad, 0),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: beside == null
              ? SizedBox(width: double.infinity, child: row)
              : Row(
                  children: [
                    Expanded(child: row),
                    const SizedBox(width: 8),
                    beside,
                  ],
                ),
        ),
      ),
    );
  }

  /// Tasks: how many are open, wait for a review, or are new on the to-do
  /// list; the same whichever of them is open.
  Map<SectionTab, (String, bool)> _badges(
    WidgetRef ref,
    List<SectionTab> tabs,
  ) {
    if (!tabs.contains(SectionTab.mine)) return const {};
    final open = ref.watch(
      reportViewProvider.select((s) => s?.tasks.length ?? 0),
    );
    final int review =
        ref.watch(reportBadgeProvider.select((b) => b?.toReview)) ??
        ref.watch(reportViewProvider.select((s) => s?.badge.toReview)) ??
        0;
    final given = tabs.contains(SectionTab.todo)
        ? ref.watch(todoNewCountProvider)
        : 0;
    return {
      if (open > 0) SectionTab.mine: ('$open', false),
      if (given > 0) SectionTab.todo: ('$given new', true),
      if (review > 0) SectionTab.team: ('$review to review', true),
    };
  }
}

/// A view with its page's tabs above it.
class WithSectionTabs extends StatelessWidget {
  const WithSectionTabs({super.key, required this.tab, required this.child});

  final SectionTab tab;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTabs(tab: tab),
      Expanded(child: child),
    ],
  );
}
