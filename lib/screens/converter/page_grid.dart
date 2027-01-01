import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/empty_state.dart';
import 'page_thumbs.dart';

/// Every page of the new PDF, in order: drag to move (hold first on a
/// phone), tap to select, turn or take out. A sliver, so long files only
/// draw what's in view.
class PageGrid extends ConsumerStatefulWidget {
  const PageGrid({
    super.key,
    required this.state,
    required this.thumbs,
    this.more,
  });

  final ConverterState state;
  final PageThumbs thumbs;

  /// Adding and clearing files, where they have no list of their own.
  final Widget? more;

  @override
  ConsumerState<PageGrid> createState() => _PageGridState();
}

class _PageGridState extends ConsumerState<PageGrid> {
  final _chosen = <int>{};
  int? _last;
  EdgeDraggingAutoScroller? _edge;

  ConverterNotifier get _notifier => ref.read(converterProvider.notifier);

  @override
  void didUpdateWidget(PageGrid old) {
    super.didUpdateWidget(old);
    _chosen.retainAll({for (final s in widget.state.slots) s.id});
  }

  @override
  void dispose() {
    _edge?.stopAutoScroll();
    super.dispose();
  }

  void _tap(int index) {
    final slots = widget.state.slots;
    setState(() {
      // Shift: everything from the last one tapped.
      if (HardwareKeyboard.instance.isShiftPressed &&
          _last != null &&
          _last! < slots.length) {
        final from = _last! < index ? _last! : index;
        final to = _last! < index ? index : _last!;
        _chosen.addAll([for (var i = from; i <= to; i++) slots[i].id]);
      } else if (!_chosen.remove(slots[index].id)) {
        _chosen.add(slots[index].id);
      }
      _last = index;
    });
  }

  /// A computer: a drag starts at once. On a touch screen it would fight
  /// with scrolling, so the page is held first.
  static bool _mouse(BuildContext context) =>
      Theme.of(context).platform != TargetPlatform.android &&
      AppLayout.sidebar(context);

  void _dragging(BuildContext cell, DragUpdateDetails d) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    _edge ??= EdgeDraggingAutoScroller(scrollable, velocityScalar: 40);
    _edge!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: d.globalPosition, width: 60, height: 120),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    if (s.slots.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Dt.s24),
          child: Column(
            children: [
              EmptyState(
                icon: Icons.auto_awesome_motion_outlined,
                title: 'All pages are taken out',
                actionLabel: 'Put them back',
                actionIcon: Icons.undo,
                onAction: _notifier.resetPages,
              ),
              ?widget.more,
            ],
          ),
        ),
      );
    }
    final several = s.items.length > 1;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: _bar(context, s)),
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 168,
            mainAxisExtent: 172 + (several ? 62 : 46) * scale + 8,
            crossAxisSpacing: Dt.s12,
            mainAxisSpacing: Dt.s12,
          ),
          itemCount: s.slots.length,
          itemBuilder: (context, i) => _cell(context, s, i, several),
          findChildIndexCallback: (key) {
            final id = (key as ValueKey<String>).value;
            final i = s.slots.indexWhere((x) => 'converter-page-${x.id}' == id);
            return i < 0 ? null : i;
          },
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, ConverterState s) {
    final theme = Theme.of(context);
    final n = _chosen.length;
    final touch = !AppLayout.sidebar(context);
    final hold = !_mouse(context);
    final can = !s.busy;
    Widget icon(
      String key,
      String tip,
      IconData icon,
      VoidCallback? onPressed,
    ) => IconButton(
      key: ValueKey('converter-pages-$key'),
      tooltip: tip,
      onPressed: can ? onPressed : null,
      icon: Icon(icon, size: 19),
    );
    final pages = s.slots.length == 1 ? '1 page' : '${s.slots.length} pages';
    // Where the files have no list of their own, one is named here.
    final name = widget.more != null && s.items.length == 1
        ? s.items.single.name
        : null;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            text: n > 0 ? '$n selected' : name ?? pages,
            children: [
              if (n == 0 && name != null)
                TextSpan(text: '  $pages', style: theme.textTheme.bodySmall),
            ],
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall,
        ),
        if (n == 0 && s.slots.length > 1)
          Text(
            hold
                ? 'Hold a page to move it. Tap to select.'
                : 'Drag a page to move it. Click to select.',
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
    final buttons = [
      if (n > 0) ...[
        icon(
          'earlier',
          'Move earlier',
          Icons.arrow_back,
          () => _notifier.nudgePages(_chosen, -1),
        ),
        icon(
          'later',
          'Move later',
          Icons.arrow_forward,
          () => _notifier.nudgePages(_chosen, 1),
        ),
        icon(
          'turn',
          'Turn right',
          Icons.rotate_right,
          () => _notifier.turnPages(_chosen, 90),
        ),
        icon(
          'remove',
          'Take out',
          Icons.delete_outline,
          () => _notifier.removePages({..._chosen}),
        ),
        if (!touch)
          TextButton(
            key: const ValueKey('converter-pages-only'),
            onPressed: can
                ? () => _notifier.removePages({
                    for (final x in s.slots)
                      if (!_chosen.contains(x.id)) x.id,
                  })
                : null,
            child: const Text('Keep only these'),
          )
        else
          icon(
            'only',
            'Keep only these',
            Icons.filter_none,
            () => _notifier.removePages({
              for (final x in s.slots)
                if (!_chosen.contains(x.id)) x.id,
            }),
          ),
        icon('none', 'Select none', Icons.close, () => setState(_chosen.clear)),
      ] else ...[
        if (s.arranged)
          icon(
            'reset',
            'Put the pages back as they were',
            Icons.undo,
            _notifier.resetPages,
          ),
        // (One page is turned on the page itself.)
        if (s.slots.length > 1)
          icon(
            'turn-all',
            'Turn every page right',
            Icons.rotate_right,
            () => _notifier.turnPages({for (final x in s.slots) x.id}, 90),
          ),
        ?widget.more,
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: LayoutBuilder(
          // The buttons go under the words when there's no room beside them.
          builder: (context, box) => box.maxWidth < (n > 0 ? 440 : 320)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label,
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: buttons,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: label),
                    ...buttons,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, ConverterState s, int i, bool several) {
    final slot = s.slots[i];
    final item = s.item(slot.item)!;
    final cell = _PageCell(
      number: i + 1,
      item: item,
      from: several
          ? '${slot.page == null ? '' : '${slot.page! + 1} · '}${item.name}'
          : null,
      chosen: _chosen.contains(slot.id),
      thumb: ThumbView(
        thumbs: widget.thumbs,
        item: item,
        page: slot.page,
        turn: slot.turn,
      ),
      onTap: () => _tap(i),
      onTurn: s.busy ? null : () => _notifier.turnPages({slot.id}, 90),
      onRemove: s.busy ? null : () => _notifier.removePages({slot.id}),
    );
    if (s.busy) {
      return KeyedSubtree(
        key: ValueKey('converter-page-${slot.id}'),
        child: cell,
      );
    }
    final flying = Opacity(
      opacity: .92,
      child: SizedBox(
        width: 120,
        height: 150,
        child: ThumbView(
          thumbs: widget.thumbs,
          item: item,
          page: slot.page,
          turn: slot.turn,
        ),
      ),
    );
    final mouse = _mouse(context);
    void ended() => _edge?.stopAutoScroll();
    final faded = Opacity(opacity: .3, child: cell);
    return DragTarget<int>(
      key: ValueKey('converter-page-${slot.id}'),
      onWillAcceptWithDetails: (d) => d.data != slot.id,
      onAcceptWithDetails: (d) {
        final from = s.slots.indexWhere((x) => x.id == d.data);
        // Dropped on a later page: after it, so it lands where it's shown.
        _notifier.movePage(d.data, from < i ? i + 1 : i);
      },
      builder: (context, over, _) {
        final c = context.clarity;
        final from = over.isEmpty
            ? -1
            : s.slots.indexWhere((x) => x.id == over.first);
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            mouse
                ? Draggable<int>(
                    data: slot.id,
                    dragAnchorStrategy: pointerDragAnchorStrategy,
                    feedback: FractionalTranslation(
                      translation: const Offset(-.5, -.5),
                      child: flying,
                    ),
                    childWhenDragging: faded,
                    onDragUpdate: (d) => _dragging(context, d),
                    onDragEnd: (_) => ended(),
                    child: cell,
                  )
                : LongPressDraggable<int>(
                    data: slot.id,
                    delay: const Duration(milliseconds: 300),
                    dragAnchorStrategy: pointerDragAnchorStrategy,
                    feedback: FractionalTranslation(
                      translation: const Offset(-.5, -.5),
                      child: flying,
                    ),
                    childWhenDragging: faded,
                    onDragUpdate: (d) => _dragging(context, d),
                    onDragEnd: (_) => ended(),
                    child: cell,
                  ),
            if (over.isNotEmpty)
              Positioned(
                top: 0,
                bottom: 0,
                left: from < i ? null : -8,
                right: from < i ? -8 : null,
                width: 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(Dt.rMark),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PageCell extends StatelessWidget {
  const _PageCell({
    required this.number,
    required this.item,
    required this.from,
    required this.chosen,
    required this.thumb,
    required this.onTap,
    required this.onTurn,
    required this.onRemove,
  });

  final int number;
  final ConverterItem item;
  final String? from;
  final bool chosen;
  final Widget thumb;
  final VoidCallback onTap;
  final VoidCallback? onTurn;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Semantics(
      label: 'Page $number${from == null ? '' : ', from $from'}',
      selected: chosen,
      child: Material(
        color: chosen ? c.accentSoft : c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: chosen ? c.accent : c.border,
            width: chosen ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            children: [
              SizedBox(
                height: 172,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                  child: thumb,
                ),
              ),
              if (from != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    from!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: AppText.smallest.fontSize,
                    ),
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    IconButton(
                      key: ValueKey('converter-turn-$number'),
                      tooltip: 'Turn right',
                      onPressed: onTurn,
                      icon: const Icon(Icons.rotate_right, size: 18),
                    ),
                    Expanded(
                      child: Text(
                        '$number',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        style: Dt.tab(theme.textTheme.bodyMedium!)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      key: ValueKey('converter-out-$number'),
                      tooltip: 'Take out',
                      onPressed: onRemove,
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
