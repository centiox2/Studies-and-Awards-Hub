import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/export_actions.dart';
import '../../services/inbox_service.dart' show inboxCountProvider;
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../state/sidebar_state.dart';
import '../../widgets/detail_pane.dart' show isTouchDevice;
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../menu_stars.dart';
import '../open_link.dart';
import '../todo/quick_todo.dart';
import 'account_menu.dart';
import 'edge_fade.dart';
import '../../l10n/words.dart';

/// Opens or closes the sidebar, the page keeping its width while it moves.
void moveSidebar(WidgetRef ref, {required bool collapsed}) {
  if (ref.read(sidebarCollapsedProvider) == collapsed) return;
  // Closed from the keyboard in the middle of dragging its edge.
  ref.read(sidebarDraggedProvider.notifier).set(false);
  if (Motion.of(ref.context, AppSidebar.duration) == Duration.zero) {
    // Nothing moves: it's there at once.
    ref.read(sidebarCollapsedProvider.notifier).set(collapsed);
    return;
  }
  final moving = ref.read(sidebarMovingProvider.notifier)..set(true);
  ref.read(sidebarCollapsedProvider.notifier).set(collapsed);
  // In case the move's end is never heard (no animation at all).
  Future.delayed(
    AppSidebar.duration + const Duration(milliseconds: 120),
    () => moving.set(false),
  );
}

/// What's waiting on a page of the menu. A [count] of 0 is only a dot.
typedef _Waiting = ({int count, String words, Key key});

/// The menu beside the page: open, with names, or closed to a strip of
/// icons. Both have the same rows at the same height, so opening it only
/// brings the names: no icon moves away from under the pointer.
class AppSidebar extends ConsumerStatefulWidget {
  const AppSidebar({
    super.key,
    this.reportDue = false,
    this.reportCount = 0,
    this.overPage = false,
    required this.menu,
    required this.selected,
    required this.onOpened,
    required this.onSearch,
  });

  final List<MenuEntry> menu;

  /// Nothing recorded today yet: a dot on Tasks.
  final bool reportDue;

  /// Unread notifications plus work to review.
  final int reportCount;

  /// A tablet: open, it lies over the page.
  final bool overPage;
  final AppTab selected;

  /// Something in it was opened (a menu over the page closes).
  final VoidCallback onOpened;
  final VoidCallback onSearch;

  static const stripWidth = 64.0;

  /// Opening and closing: the sidebar and the page beside it move together.
  static const duration = Duration(milliseconds: 240);
  static const curve = Curves.easeInOutCubic;

  /// How long the pointer rests on the closed sidebar before the names show.
  static const peekAfter = Duration(milliseconds: 450);

  @override
  ConsumerState<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends ConsumerState<AppSidebar> {
  /// Closed, but shown over the page while the pointer is on it.
  bool _peek = false;
  Timer? _soon;

  /// The account menu is open: the pointer is on that, not on the sidebar.
  bool _account = false;
  bool _inside = false;

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  void _show(bool on, Duration after) {
    _soon?.cancel();
    _soon = Timer(after, () {
      if (!mounted || _peek == on || (!on && (_account || _inside))) return;
      if (on && !ref.read(sidebarCollapsedProvider)) return;
      setState(() => _peek = on);
    });
  }

  void _enter(PointerDeviceKind kind) {
    _inside = true;
    if (kind == PointerDeviceKind.mouse &&
        !widget.overPage &&
        ref.read(sidebarCollapsedProvider)) {
      _show(true, AppSidebar.peekAfter);
    }
  }

  void _leave() {
    _inside = false;
    _show(false, const Duration(milliseconds: 220));
  }

  /// Something was pressed: no peek until the pointer comes back.
  void _done() {
    _soon?.cancel();
    if (_peek) setState(() => _peek = false);
  }

  void _opened() {
    _done();
    widget.onOpened();
  }

  /// A row's height; headings and the rest are as high in both states too.
  double _rowHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(13) +
      (context.sizes.isTouch ? 31 : 22);

  double _headingHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(13) + 21;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final collapsed = ref.watch(sidebarCollapsedProvider);
    final open = !collapsed || _peek;
    final wide = widget.overPage
        ? SidebarWidth.usual
        : ref.watch(sidebarWidthProvider);
    final dragged = ref.watch(sidebarDraggedProvider);
    // Each layout keeps its own width while the sidebar opens or closes:
    // the edge reveals or covers it (nothing is squeezed or laid out again
    // on each frame), and the menu and the strip of icons fade into each
    // other.
    Widget fixed(double width, Widget child) => OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: width,
      maxWidth: width,
      child: child,
    );
    final box = AnimatedContainer(
      key: const ValueKey('sidebar'),
      duration: dragged
          ? Duration.zero
          : Motion.of(context, AppSidebar.duration),
      curve: AppSidebar.curve,
      width: open ? wide : AppSidebar.stripWidth,
      // The frame's colour; the page panel beside it draws the edge. Over
      // the page it has an edge of its own.
      decoration: BoxDecoration(
        color: c.chrome,
        border: Border(
          right: BorderSide(
            color: _peek ? c.border : c.border.withValues(alpha: 0),
          ),
        ),
        boxShadow: _peek ? c.shadowFloat : null,
      ),
      clipBehavior: Clip.hardEdge,
      child: _Fade(
        open: open,
        strip: fixed(AppSidebar.stripWidth, _column(context, strip: true)),
        full: fixed(wide, _column(context, strip: false)),
      ),
    );
    return MouseRegion(
      onEnter: (e) => _enter(e.kind),
      onExit: (_) => _leave(),
      child: Listener(
        // Pressing an icon isn't asking for the names.
        onPointerDown: (_) => _soon?.cancel(),
        // The box stays at the same place in the tree with and without the
        // edge to drag, or closing it would jump instead of move.
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            box,
            if (!collapsed && !widget.overPage && !isTouchDevice)
              const Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: _WidthHandle(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _column(BuildContext context, {required bool strip}) {
    final c = context.clarity;
    final due = ref.watch(backupDueProvider);
    final scaler = MediaQuery.textScalerOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: scaler.scale(36) + 10,
            child: strip
                ? const Center(child: BrandMark(size: 34))
                : const _Brand(),
          ),
          const SizedBox(height: 12),
          _SearchBox(strip: strip, onTap: () => _press(widget.onSearch)),
          const SizedBox(height: 10),
          Expanded(
            child: EdgeFade(
              color: c.chrome,
              child: _menu(context, strip: strip),
            ),
          ),
          const SizedBox(height: 6),
          if (due) _backup(context, strip: strip),
          // Settings at the foot of the menu, above who's signed in.
          for (final e in widget.menu)
            if (e.page.group == MenuGroup.foot) _page(context, e, strip: strip),
          _toggle(context, strip: strip),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Divider(height: 1, color: c.border),
          ),
          SizedBox(
            height: scaler.scale(38) + 10,
            child: AccountMenu(
              strip: strip,
              onOpen: (open) {
                _account = open;
                if (!open && !_inside) _leave();
              },
            ),
          ),
        ],
      ),
    );
  }

  void _press(VoidCallback run) {
    _done();
    run();
  }

  /// The pages, scrolling when the window is short: Home and the Inbox,
  /// what's starred, the pages under their headings, then what was opened
  /// last.
  Widget _menu(BuildContext context, {required bool strip}) {
    final folded = ref.watch(foldedGroupsProvider);
    final starred = ref.watch(starredEntriesProvider);
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(
        // The strip and the menu are in step while neither is scrolled.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final e in widget.menu)
              if (e.page.group == MenuGroup.top && !starred.contains(e.page))
                _page(context, e, strip: strip),
            _stars(context, strip: strip),
            for (final g in MenuGroup.values)
              if (g.label.isNotEmpty)
                ..._group(context, g, folded.contains(g), strip: strip),
            if (!strip) _recent(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _group(
    BuildContext context,
    MenuGroup g,
    bool folded, {
    required bool strip,
  }) {
    // (A starred page is with the starred ones.)
    final starred = ref.watch(starredEntriesProvider);
    final pages = [
      for (final e in widget.menu)
        if (e.page.group == g && !starred.contains(e.page)) e,
    ];
    if (pages.isEmpty) return const [];
    // Folded, the page that's open still shows: one is never lost.
    final shown = [
      for (final e in pages)
        if (!folded || e.has(widget.selected)) e,
    ];
    final hidden = pages.length - shown.length;
    final waits = [
      for (final e in pages)
        if (!shown.contains(e)) ?_waiting(e)?.words,
    ].join('\n');
    return [
      _Heading(
        g.label,
        key: ValueKey('${strip ? 'strip-' : ''}group-${g.name}'),
        height: _headingHeight(context),
        strip: strip,
        folded: folded,
        hidden: hidden,
        waits: waits,
        onTap: () => ref.read(foldedGroupsProvider.notifier).toggle(g),
      ),
      for (final e in shown) _page(context, e, strip: strip),
    ];
  }

  _Waiting? _waiting(MenuEntry e) {
    if (e.page == MenuPage.inbox) {
      final chats = ref.watch(inboxCountProvider);
      return chats == 0
          ? null
          : (
              count: chats,
              words: chats == 1
                  ? '1 chat with something new'
                  : '$chats chats with something new',
              key: const ValueKey('inbox-count'),
            );
    }
    final reports = e.has(AppTab.dailyReports) ? widget.reportCount : 0;
    final given = e.has(AppTab.todo) ? ref.watch(todoNewCountProvider) : 0;
    if (reports + given > 0) {
      return (
        count: reports + given,
        words: [
          if (reports == 1)
            '1 new notification or task to review'
          else if (reports > 0)
            '$reports new notifications or tasks to review',
          if (given == 1)
            '1 to-do from a colleague'
          else if (given > 0)
            '$given to-dos from colleagues',
        ].join('\n'),
        key: ValueKey(reports > 0 ? 'report-count' : 'todo-new-count'),
      );
    }
    if (e.has(AppTab.dailyReports) && widget.reportDue) {
      return (
        count: 0,
        words: 'Nothing sent today yet',
        key: const ValueKey('report-due-dot'),
      );
    }
    return null;
  }

  /// One page of the menu. [star]: its key among the starred ones.
  Widget _page(
    BuildContext context,
    MenuEntry e, {
    required bool strip,
    String? star,
  }) => _Row(
    key: ValueKey('${strip ? 'strip' : 'full'}-row-${e.lead.name}'),
    tapKey: ValueKey(star ?? '${strip ? 'strip' : 'menu'}-${e.lead.name}'),
    height: _rowHeight(context),
    strip: strip,
    icon: Icon(e.icon),
    label: e.label,
    active: e.has(widget.selected),
    waiting: _waiting(e),
    onHover: !strip && e.has(AppTab.todo)
        ? const QuickTodoButton(compact: true)
        : null,
    onTap: () {
      openMenuEntry(ref, e);
      _opened();
    },
  );

  /// Starred pages, tables and reports (nothing when none are starred), in
  /// the order they were dragged into.
  Widget _stars(BuildContext context, {required bool strip}) {
    final stars = ref.watch(menuStarsProvider);
    if (stars.isEmpty) return const SizedBox.shrink();
    Widget row(MenuStar s) => s.entry != null
        ? _page(
            context,
            s.entry!,
            strip: strip,
            star: '${strip ? 'strip-' : ''}favourite-${s.id}',
          )
        : _Row(
            tapKey: ValueKey('${strip ? 'strip-' : ''}favourite-${s.id}'),
            height: _rowHeight(context),
            strip: strip,
            // Every table has the same icon: closed, its letter tells it apart.
            icon: strip && s.view == null ? _Letter(s.label) : Icon(s.icon),
            label: s.label,
            active: s.view == widget.selected,
            onTap: () {
              s.open(ref);
              _opened();
            },
          );
    return Column(
      key: ValueKey(strip ? 'strip-favourites' : 'menu-favourites'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading('Starred', height: _headingHeight(context), strip: strip),
        if (strip || stars.length == 1)
          for (final s in stars) row(s)
        else
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            proxyDecorator: (child, _, _) => Material(
              color: context.clarity.selectedBg,
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: child,
            ),
            onReorderItem: (from, to) {
              final ids = [for (final s in stars) s.id];
              ids.insert(to, ids.removeAt(from));
              ref.read(starOrderProvider.notifier).set(ids);
            },
            children: [
              for (final (i, s) in stars.indexed)
                // A finger holds it first, so that a swipe still scrolls.
                isTouchDevice
                    ? ReorderableDelayedDragStartListener(
                        key: ValueKey('star-${s.id}'),
                        index: i,
                        child: row(s),
                      )
                    : ReorderableDragStartListener(
                        key: ValueKey('star-${s.id}'),
                        index: i,
                        child: row(s),
                      ),
            ],
          ),
      ],
    );
  }

  /// The last three things opened, for who asked for them.
  Widget _recent(BuildContext context) {
    if (!ref.watch(menuRecentProvider)) return const SizedBox.shrink();
    final allowed = ref.watch(availableAppTabsProvider);
    final items = ref
        .watch(recentlyViewedProvider)
        .where((r) => allowed.contains(linkTab(r.link)))
        .take(3)
        .toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('menu-recent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading('Recent', height: _headingHeight(context), strip: false),
        for (final r in items)
          _Row(
            tapKey: ValueKey('recent-${r.link.url}'),
            height: _rowHeight(context),
            strip: false,
            icon: Icon(switch (r.link.kind) {
              LinkKind.task => Icons.task_alt,
              LinkKind.student => Icons.person_search_outlined,
              LinkKind.client => Icons.school_outlined,
              LinkKind.staff => Icons.person_outline,
              LinkKind.table => Icons.table_chart_outlined,
              _ => Icons.history,
            }),
            label: r.title,
            onTap: () {
              _opened();
              unawaited(openAppLink(this.context, ref, r.link));
            },
          ),
      ],
    );
  }

  /// "No backup yet", on one line: it's there until there is one, so it
  /// mustn't push the menu away.
  Widget _backup(BuildContext context, {required bool strip}) {
    final c = context.clarity;
    final theme = Theme.of(context);
    final last = ref.watch(lastBackupProvider);
    final days = last == null ? 0 : DateTime.now().difference(last).inDays;
    final title = last == null ? 'No backup yet' : 'Backup $days days old';
    final icon = Icon(AppIcons.problem, size: 18, color: c.warningFg);
    void save() => _press(() => backupToFile(this.context, ref));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Tooltip(
        message: '$title. What’s here is only on this device: save a copy.',
        child: Material(
          color: c.noticeBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rSm),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(strip ? 'strip-backup' : 'backup-notice'),
            onTap: save,
            child: SizedBox(
              height: _rowHeight(context),
              child: strip
                  ? Semantics(button: true, label: title, child: icon)
                  : Row(
                      children: [
                        const SizedBox(width: 12),
                        icon,
                        const SizedBox(width: 10),
                        Expanded(
                          child: TrText(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: Dt.s8),
                        // (In a language where it's long it gives way.)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 84),
                          child: TrText(
                            'Back up',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: c.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Opens and closes it, at the same place both ways.
  Widget _toggle(BuildContext context, {required bool strip}) {
    final c = context.clarity;
    final collapsed = ref.watch(sidebarCollapsedProvider);
    final label = !collapsed
        ? 'Close menu'
        : strip
        ? 'Open menu'
        : 'Keep open';
    return _Row(
      tapKey: ValueKey(strip ? 'sidebar-expand' : 'sidebar-collapse'),
      height: _rowHeight(context),
      strip: strip,
      quiet: true,
      icon: Icon(
        collapsed
            ? Icons.keyboard_double_arrow_right_rounded
            : Icons.keyboard_double_arrow_left_rounded,
      ),
      label: label,
      hint: isTouchDevice ? null : 'Ctrl B',
      end: strip || isTouchDevice
          ? null
          : DefaultTextStyle.merge(
              style: TextStyle(color: c.textMuted),
              child: const KeyMark('Ctrl B'),
            ),
      onTap: () {
        // Peeking: it's there already, and stays.
        _soon?.cancel();
        moveSidebar(ref, collapsed: !collapsed);
        if (_peek) setState(() => _peek = false);
      },
    );
  }
}

/// The strip of icons and the full menu, built once each; only their fade
/// changes from frame to frame.
class _Fade extends StatelessWidget {
  const _Fade({required this.open, required this.strip, required this.full});

  final bool open;
  final Widget strip;
  final Widget full;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: open ? 1 : 0),
    duration: Motion.of(context, AppSidebar.duration),
    builder: (context, open, _) {
      Widget layer(String key, double opacity, Widget child) {
        final shown = opacity > 0;
        return Offstage(
          offstage: !shown,
          child: IgnorePointer(
            ignoring: opacity < 1,
            child: ExcludeFocus(
              excluding: opacity < 1,
              child: Opacity(
                opacity: opacity,
                child: KeyedSubtree(key: ValueKey(key), child: child),
              ),
            ),
          ),
        );
      }

      final fullOpacity = const Interval(
        0.25,
        1,
        curve: Curves.easeOut,
      ).transform(open);
      final stripOpacity = const Interval(
        0.5,
        1,
        curve: Curves.easeIn,
      ).transform(1 - open);
      return Stack(
        alignment: Alignment.topLeft,
        fit: StackFit.expand,
        children: [
          layer('sidebar-strip', stripOpacity, strip),
          layer('sidebar-full', fullOpacity, full),
        ],
      );
    },
  );
}

/// The open sidebar's edge: dragged to make it wider or narrower, pressed
/// twice for its usual width.
class _WidthHandle extends ConsumerStatefulWidget {
  const _WidthHandle();

  @override
  ConsumerState<_WidthHandle> createState() => _WidthHandleState();
}

class _WidthHandleState extends ConsumerState<_WidthHandle> {
  bool _hover = false;
  double _from = 0;
  double _moved = 0;

  void _end() {
    // Only pressed, or the sidebar was closed meanwhile.
    if (!ref.read(sidebarDraggedProvider)) return;
    ref.read(sidebarDraggedProvider.notifier).set(false);
    ref.read(sidebarWidthProvider.notifier).keep();
  }

  @override
  Widget build(BuildContext context) {
    final dragged = ref.watch(sidebarDraggedProvider);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const ValueKey('sidebar-edge'),
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onHorizontalDragStart: (_) {
          _from = ref.read(sidebarWidthProvider);
          _moved = 0;
          ref.read(sidebarDraggedProvider.notifier).set(true);
        },
        onHorizontalDragUpdate: (d) {
          _moved += d.delta.dx;
          ref.read(sidebarWidthProvider.notifier).drag(_from + _moved);
        },
        onHorizontalDragEnd: (_) => _end(),
        onHorizontalDragCancel: _end,
        onDoubleTap: () => ref.read(sidebarWidthProvider.notifier).reset(),
        child: SizedBox(
          width: 8,
          child: Align(
            alignment: Alignment.centerRight,
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.fast),
              width: 2,
              color: Dt.brandGold.withValues(alpha: _hover || dragged ? 1 : 0),
            ),
          ),
        ),
      ),
    );
  }
}

/// A line of the menu: an icon and a name, or only the icon.
class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.tapKey,
    required this.height,
    required this.strip,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.quiet = false,
    this.waiting,
    this.onHover,
    this.end,
    this.hint,
  });

  final Key tapKey;
  final double height;
  final bool strip;
  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  /// Not a page: its name is quieter.
  final bool quiet;
  final _Waiting? waiting;

  /// A button at its end while it's pointed at (always, for a finger).
  final Widget? onHover;
  final Widget? end;

  /// Its keys, said after its name on the strip.
  final String? hint;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = context.clarity;
    final colour = w.active ? c.text : c.textMuted;
    final waiting = w.waiting;
    final icon = IconTheme(
      data: IconThemeData(size: 18, color: colour),
      child: w.icon,
    );
    final Widget inside = w.strip
        ? Stack(
            alignment: Alignment.center,
            children: [
              icon,
              if (waiting != null)
                Positioned(
                  right: waiting.count == 0 ? 8 : 1,
                  top: waiting.count == 0 ? 6 : 1,
                  child: _Mark(waiting, corner: true),
                ),
            ],
          )
        : Row(
            children: [
              const SizedBox(width: 12),
              icon,
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr(w.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: w.active ? FontWeight.w600 : FontWeight.w500,
                    color: w.active
                        ? c.text
                        : w.quiet
                        ? c.textMuted
                        : c.textSecondary,
                  ),
                ),
              ),
              if (w.onHover case final button?)
                // Always there for the keyboard; seen when it's wanted.
                Opacity(
                  opacity: _on || context.sizes.isTouch ? 1 : 0,
                  child: SizedBox(height: w.height, child: button),
                ),
              if (waiting != null) ...[
                const SizedBox(width: 4),
                Tooltip(message: waiting.words, child: _Mark(waiting)),
              ],
              if (w.end case final end?) ...[const SizedBox(width: 4), end],
              const SizedBox(width: 12),
            ],
          );
    Widget row = AnimatedHighlight(
      on: w.active,
      color: c.selectedBg,
      radius: Dt.rSm,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(Dt.rSm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: w.tapKey,
          hoverColor: c.text.withValues(alpha: 0.05),
          onTap: w.onTap,
          onFocusChange: w.onHover == null
              ? null
              : (on) => setState(() => _on = on),
          child: Semantics(
            selected: w.active,
            button: true,
            label: w.strip ? tr(w.label) : null,
            // As wide as the menu: on the strip the icon is in its middle.
            child: SizedBox(
              height: w.height,
              width: double.infinity,
              child: inside,
            ),
          ),
        ),
      ),
    );
    if (w.onHover != null) {
      row = MouseRegion(
        onEnter: (_) => setState(() => _on = true),
        onExit: (_) => setState(() => _on = false),
        child: row,
      );
    }
    if (w.strip) {
      row = Tooltip(
        message: [
          w.hint == null ? tr(w.label) : '${tr(w.label)} (${w.hint})',
          ?waiting?.words,
        ].join('\n'),
        preferBelow: false,
        verticalOffset: 0,
        margin: const EdgeInsets.only(left: 56),
        child: row,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: row,
          ),
          // The page that's open: a gold line at the window's edge.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: AnimatedContainer(
                key: w.active ? const ValueKey('menu-here') : null,
                duration: Motion.of(context, Motion.fast),
                curve: Motion.curve,
                width: 3,
                height: w.active ? 20 : 0,
                decoration: const BoxDecoration(
                  color: Dt.brandGold,
                  borderRadius: BorderRadius.horizontal(
                    right: Radius.circular(Dt.rPill),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many are waiting, or a dot. On the [corner] of an icon it's cut out
/// of it by a ring of the sidebar's colour, so the icon can still be read.
class _Mark extends StatelessWidget {
  _Mark(this.waiting, {this.corner = false}) : super(key: waiting.key);

  final _Waiting waiting;
  final bool corner;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final Widget mark = waiting.count == 0
        ? Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: c.seriesNew,
              shape: BoxShape.circle,
            ),
          )
        : CountBadge(waiting.count, forYou: true, small: corner);
    if (!corner) return mark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.chrome,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Padding(padding: const EdgeInsets.all(1.5), child: mark),
    );
  }
}

/// A heading of the menu, pressed to fold what's under it. On the strip a
/// thin line, or a small arrow where something is folded.
class _Heading extends StatefulWidget {
  const _Heading(
    this.text, {
    super.key,
    required this.height,
    required this.strip,
    this.folded = false,
    this.hidden = 0,
    this.waits = '',
    this.onTap,
  });

  final String text;
  final double height;
  final bool strip;
  final bool folded;

  /// How many pages are folded away.
  final int hidden;

  /// What's waiting on those; empty for nothing.
  final String waits;
  final VoidCallback? onTap;

  @override
  State<_Heading> createState() => _HeadingState();
}

class _HeadingState extends State<_Heading> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = context.clarity;
    final dot = Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
    );
    if (w.strip && !w.folded) {
      return SizedBox(
        height: w.height,
        child: Center(child: Container(width: 24, height: 1, color: c.border)),
      );
    }
    final arrow = Icon(
      w.folded ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
      size: 16,
      color: c.textMuted,
    );
    final Widget line = w.strip
        ? Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [arrow, if (w.waits.isNotEmpty) dot],
            ),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 20, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          tr(w.text),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: microLabel(Theme.of(context)),
                        ),
                      ),
                      if (w.waits.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        dot,
                      ],
                    ],
                  ),
                ),
                // Folded it always shows, or it would look like nothing's
                // there.
                if (w.onTap != null)
                  Opacity(
                    opacity: _hover || w.folded || context.sizes.isTouch
                        ? 1
                        : 0,
                    child: arrow,
                  ),
              ],
            ),
          );
    if (w.onTap == null) return SizedBox(height: w.height, child: line);
    final row = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        expanded: !w.folded,
        label: w.strip ? tr(w.text) : null,
        child: InkWell(
          onTap: w.onTap,
          onFocusChange: (on) => setState(() => _hover = on),
          child: SizedBox(height: w.height, child: line),
        ),
      ),
    );
    if (!w.folded) return row;
    return Tooltip(
      message: [
        '${w.text}: ${w.hidden} ${w.hidden == 1 ? 'page' : 'pages'} folded',
        if (w.waits.isNotEmpty) w.waits,
      ].join('\n'),
      child: row,
    );
  }
}

/// A starred table or report on the strip: its first letter on a tile.
class _Letter extends StatelessWidget {
  const _Letter(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final letters = name.trim().characters;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Text(
        letters.isEmpty ? '?' : letters.first.toUpperCase(),
        textScaler: TextScaler.noScaling,
        style: AppText.smallest.copyWith(
          fontWeight: FontWeight.w600,
          color: c.textSecondary,
        ),
      ),
    );
  }
}

/// The "S&A" mark and the company.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Padding(
      // The mark is where it is on the strip.
      padding: const EdgeInsets.only(left: 15, right: 12),
      child: Row(
        children: [
          const BrandMark(size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Dt.appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Tooltip(
                  message: Dt.companyName,
                  child: Text(
                    Dt.companyShort,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Looks like a field; opens the quick search (Ctrl K).
class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.strip, required this.onTap});
  final bool strip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final icon = Icon(AppIcons.search, size: 18, color: c.textMuted);
    final box = Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rSm),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey(strip ? 'strip-search' : 'sidebar-search'),
        onTap: onTap,
        child: SizedBox(
          height:
              MediaQuery.textScalerOf(context).scale(13) +
              (context.sizes.isTouch ? 31 : 23),
          child: strip
              ? icon
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      icon,
                      const SizedBox(width: 12),
                      Expanded(
                        child: TrText(
                          'Search…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ),
                      if (!isTouchDevice)
                        DefaultTextStyle.merge(
                          style: TextStyle(color: c.textMuted),
                          child: const KeyMark('Ctrl K'),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Semantics(
        button: true,
        label: 'Search',
        child: strip ? Tooltip(message: 'Search (Ctrl K)', child: box) : box,
      ),
    );
  }
}

/// The Studies and Awards logo on its light square, readable on both
/// themes.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.28),
    child: Image.asset(
      Dt.logoAsset,
      key: const ValueKey('brand-logo'),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: '${Dt.companyName} logo',
    ),
  );
}
