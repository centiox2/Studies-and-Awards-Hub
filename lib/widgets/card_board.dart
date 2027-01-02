import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import 'app_dialog.dart';
import 'motion.dart';
import 'unmeasured.dart';
import '../state/app_state.dart';
import '../l10n/words.dart';

/// One card on a [CardBoard].
class BoardCard {
  const BoardCard(this.id, this.child, {this.column = 0, this.label});

  /// Steady name, used to remember where it was put.
  final String id;
  final Widget child;

  /// Where it starts out (0 = first column), before anyone moves it.
  final int column;

  /// Its name in the "Cards" list where cards are shown or hidden (null:
  /// always shown).
  final String? label;
}

/// The cards hidden on a board on this device (Settings › Reset card
/// order shows them all again).
Set<String> hiddenBoardCards(UiPrefs prefs, String boardKey) {
  final raw = prefs.get('${CardBoard.prefPrefix}$boardKey.hidden');
  return raw == null || raw.isEmpty ? {} : raw.split('').toSet();
}

/// Something on a page above its board that can be hidden like a card
/// ("Headline numbers", "This week").
class BoardExtra {
  const BoardExtra(this.id, this.label);
  final String id;
  final String label;
}

/// Whether [id] (a card or a [BoardExtra]) is hidden on [boardKey].
bool boardHidden(UiPrefs prefs, String boardKey, String id) =>
    hiddenBoardCards(prefs, boardKey).contains(id);

/// The saved layout key for [cols] columns.
String _layoutPref(String boardKey, int cols) =>
    '${CardBoard.prefPrefix}$boardKey.$cols';

/// The default columns read across, as one list.
List<String> _rowOrder(List<BoardCard> cards, int maxColumns) {
  final byCol = List.generate(maxColumns, (_) => <String>[]);
  for (final c in cards) {
    byCol[c.column.clamp(0, maxColumns - 1)].add(c.id);
  }
  final out = <String>[];
  for (var row = 0; ; row++) {
    var any = false;
    for (final col in byCol) {
      if (row < col.length) {
        out.add(col[row]);
        any = true;
      }
    }
    if (!any) break;
  }
  return out;
}

/// Where each of [cards] sits with [cols] columns: each column's ids, top
/// to bottom. A saved layout first; then cards not in it in their own
/// column (or, with fewer columns than the most and nothing saved, the
/// default order dealt across so the columns stay balanced).
List<List<String>> boardLayout(
  UiPrefs prefs,
  String boardKey,
  List<BoardCard> cards,
  int cols,
  int maxColumns,
) {
  final ids = [for (final c in cards) c.id];
  final columns = List.generate(cols, (_) => <String>[]);
  final raw = prefs.get(_layoutPref(boardKey, cols));
  if (cols < maxColumns && (raw == null || raw.isEmpty)) {
    for (final (index, id) in _rowOrder(cards, maxColumns).indexed) {
      columns[index % cols].add(id);
    }
    return columns;
  }
  final placed = <String>{};
  if (raw != null && raw.isNotEmpty) {
    for (final (i, col) in raw.split('\u0002').indexed) {
      if (i >= cols) break;
      for (final id in col.split('\u0001')) {
        if (ids.contains(id) && placed.add(id)) columns[i].add(id);
      }
    }
  }
  for (final card in cards) {
    if (placed.contains(card.id)) continue;
    final col = cols == 1 ? 0 : card.column.clamp(0, cols - 1);
    columns[col].add(card.id);
  }
  return columns;
}

void saveBoardLayout(
  UiPrefs prefs,
  String boardKey,
  int cols,
  List<List<String>> layout,
) => prefs.set(
  _layoutPref(boardKey, cols),
  [for (final c in layout) c.join('\u0001')].join('\u0002'),
);

/// The cards in reading order: the one-column order (a phone's).
List<String> boardOrder(
  UiPrefs prefs,
  String boardKey,
  List<BoardCard> cards,
  int maxColumns,
) => boardLayout(prefs, boardKey, cards, 1, maxColumns).first;

/// Puts the cards in [order] for every number of columns: one column
/// takes it as it is; wider layouts keep each card in its column and order
/// each column by it.
void setBoardOrder(
  UiPrefs prefs,
  String boardKey,
  List<BoardCard> cards,
  int maxColumns,
  List<String> order,
) {
  final rank = {for (final (i, id) in order.indexed) id: i};
  int at(String id) => rank[id] ?? order.length;
  for (var cols = 1; cols <= maxColumns; cols++) {
    final layout = cols == 1
        ? [
            [...order],
          ]
        : [
            for (final col in boardLayout(
              prefs,
              boardKey,
              cards,
              cols,
              maxColumns,
            ))
              [...col]..sort((a, b) => at(a).compareTo(at(b))),
          ];
    saveBoardLayout(prefs, boardKey, cols, layout);
  }
}

/// Choose what a board shows and in what order: a switch for each card
/// (and for [extras], the parts above the board), cards dragged by their
/// handle to reorder, and "Reset" for the starting layout.
Future<void> showBoardCardPicker(
  BuildContext context,
  WidgetRef ref, {
  required String boardKey,
  required List<BoardCard> cards,
  List<BoardExtra> extras = const [],
  int maxColumns = 3,
}) {
  final prefs = ref.read(uiPrefProvider);
  final named = [
    for (final c in cards)
      if (c.label != null) c,
  ];
  final byId = {for (final c in named) c.id: c};
  List<String> readOrder() => [
    for (final id in boardOrder(prefs, boardKey, cards, maxColumns))
      if (byId.containsKey(id)) id,
  ];
  var hidden = hiddenBoardCards(prefs, boardKey);
  var order = readOrder();
  void bump() => ref.read(cardOrderVersionProvider.notifier).bump();
  void saveHidden(Set<String> next) {
    hidden = next;
    prefs.set('${CardBoard.prefPrefix}$boardKey.hidden', next.join('\u0001'));
    bump();
  }

  return showAppDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final theme = Theme.of(context);
        final c = context.clarity;
        final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
        Widget toggle(String id, String label, {Widget? leading}) => Row(
          key: ValueKey('board-row-$id'),
          children: [
            ?leading,
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: hidden.contains(id) ? c.textMuted : null,
                ),
              ),
            ),
            Switch(
              key: ValueKey('board-show-$id'),
              value: !hidden.contains(id),
              onChanged: (show) => setState(
                () => saveHidden(
                  show ? ({...hidden}..remove(id)) : {...hidden, id},
                ),
              ),
            ),
          ],
        );
        final screen = MediaQuery.sizeOf(context);
        return AppDialog(
          key: const ValueKey('board-picker'),
          title: const TrText('Customise'),
          contentPadding: const EdgeInsets.fromLTRB(24, 12, 16, 0),
          content: SizedBox(
            width: 420,
            height: (screen.height * 0.62).clamp(240.0, 620.0),
            child: Unmeasured(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: TrText(
                      'Switch parts on or off, and drag a card by its handle '
                      'to change the order. On the page, press and hold a '
                      'card to move it to the other column.',
                      style: muted,
                    ),
                  ),
                  if (extras.isNotEmpty) ...[
                    const SliverToBoxAdapter(
                      child: _PickerHeading('At the top'),
                    ),
                    SliverList.list(
                      children: [
                        for (final e in extras)
                          Padding(
                            padding: const EdgeInsets.only(left: 40),
                            child: toggle(e.id, e.label),
                          ),
                      ],
                    ),
                  ],
                  const SliverToBoxAdapter(child: _PickerHeading('Cards')),
                  SliverReorderableList(
                    itemCount: order.length,
                    onReorderItem: (from, to) => setState(() {
                      order.insert(to, order.removeAt(from));
                      setBoardOrder(prefs, boardKey, cards, maxColumns, order);
                      bump();
                    }),
                    proxyDecorator: (child, _, _) => Material(
                      elevation: 6,
                      color: c.surfaceRaised,
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      child: child,
                    ),
                    itemBuilder: (context, i) {
                      final id = order[i];
                      return KeyedSubtree(
                        key: ValueKey('board-order-$id'),
                        child: toggle(
                          id,
                          byId[id]!.label!,
                          leading: ReorderableDragStartListener(
                            index: i,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: SizedBox(
                                key: ValueKey('board-handle-$id'),
                                width: 40,
                                height: 44,
                                child: Icon(
                                  Icons.drag_indicator,
                                  size: 20,
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('board-reset'),
              onPressed: () => setState(() {
                prefs.clearPrefix('${CardBoard.prefPrefix}$boardKey.');
                hidden = {};
                order = readOrder();
                bump();
              }),
              child: const TrText('Reset'),
            ),
            FilledButton(
              key: const ValueKey('board-done'),
              onPressed: () => Navigator.of(context).pop(),
              child: const TrText('Done'),
            ),
          ],
        );
      },
    ),
  );
}

class _PickerHeading extends StatelessWidget {
  const _PickerHeading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: context.clarity.textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Cards in columns that can be moved anywhere: press and hold one (a
/// moment with the mouse, a long press on a phone or tablet), then drag it
/// onto another card to put it there, or onto the empty
/// space under any column. Where each card sits is remembered on this
/// device, separately for each number of columns (a phone's single column
/// keeps its own order).
class CardBoard extends ConsumerStatefulWidget {
  const CardBoard({
    super.key,
    required this.boardKey,
    required this.cards,
    this.maxColumns = 3,
    this.minColumnWidth = 380,
    this.bySteps = false,
  });

  /// Names the saved layout ("overview", "applications.quick").
  final String boardKey;
  final List<BoardCard> cards;
  final int maxColumns;
  final double minColumnWidth;

  /// Opening, each column gets one card more in every picture drawn, from
  /// the top: a page with many full cards answers the click at once rather
  /// than stand still until all of them are made.
  final bool bySteps;

  /// Prefix of the saved layouts (Settings › Reset card order clears it).
  static const prefPrefix = 'board.';

  /// How long the mouse button is held before a card lifts.
  static const holdMs = 350;

  @override
  ConsumerState<CardBoard> createState() => _CardBoardState();
}

class _CardBoardState extends ConsumerState<CardBoard> {
  bool _dragging = false;

  /// [CardBoard.bySteps]: how many cards of each column are made so far
  /// (null: all of them).
  late int? _made = widget.bySteps ? 1 : null;

  void _makeMore(List<List<String>> layout) {
    final made = _made;
    if (made == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _made != made) return;
      setState(
        () => _made = layout.every((c) => c.length <= made) ? null : made + 1,
      );
    });
  }

  /// The cards not hidden on this device.
  List<BoardCard> get _shown {
    final hidden = hiddenBoardCards(ref.read(uiPrefProvider), widget.boardKey);
    return [
      for (final c in widget.cards)
        if (c.label == null || !hidden.contains(c.id)) c,
    ];
  }

  /// The saved layout: each column's card ids, top to bottom.
  List<List<String>> _layout(int cols) => boardLayout(
    ref.read(uiPrefProvider),
    widget.boardKey,
    _shown,
    cols,
    widget.maxColumns,
  );

  void _save(int cols, List<List<String>> layout) =>
      saveBoardLayout(ref.read(uiPrefProvider), widget.boardKey, cols, layout);

  /// Puts [id] into column [col] before [before] (null: at the bottom).
  void _move(int cols, String id, int col, String? before) {
    final layout = _layout(cols);
    final fromCol = layout.indexWhere((c) => c.contains(id));
    final fromIndex = fromCol < 0 ? -1 : layout[fromCol].indexOf(id);
    for (final c in layout) {
      c.remove(id);
    }
    final target = layout[col];
    var at = before == null ? target.length : target.indexOf(before);
    if (at < 0) at = target.length;
    // Dropped on a card further down its own column: it goes after it.
    if (before != null && fromCol == col) {
      final beforeIndex = layout[col].indexOf(before);
      if (fromIndex >= 0 && fromIndex <= beforeIndex) at = beforeIndex + 1;
    }
    target.insert(at.clamp(0, target.length), id);
    _save(cols, layout);
    setState(() => _dragging = false);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(cardOrderVersionProvider);
    final c = context.clarity;
    final byId = {for (final card in _shown) card.id: card.child};
    final touch = touchLayout(context);

    return LayoutBuilder(
      builder: (context, box) {
        const gap = Dt.gap;
        final cols = ((box.maxWidth + gap) / (widget.minColumnWidth + gap))
            .floor()
            .clamp(1, widget.maxColumns);
        final width = (box.maxWidth - gap * (cols - 1)) / cols;
        final layout = _layout(cols);
        _makeMore(layout);

        Widget draggable(String id) {
          final child = byId[id]!;
          return holdToMove(
            id: id,
            width: width,
            touch: touch,
            onStart: () => setState(() => _dragging = true),
            onEnd: () => setState(() => _dragging = false),
            child: child,
          );
        }

        Widget slot(int col, String id) => DragTarget<String>(
          // Not a figure from the row above, which moves on its own.
          onWillAcceptWithDetails: (d) =>
              d.data != id && byId.containsKey(d.data),
          onAcceptWithDetails: (d) => _move(cols, d.data, col, id),
          builder: (context, candidates, _) => DecoratedBox(
            key: ValueKey('board-card-$id'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rMd),
              border: candidates.isEmpty
                  ? null
                  : Border.all(color: c.accent, width: 2),
            ),
            child: draggable(id),
          ),
        );

        // The space under a column: drop here to put a card at its bottom.
        Widget tail(int col) => DragTarget<String>(
          onWillAcceptWithDetails: (d) => byId.containsKey(d.data),
          onAcceptWithDetails: (d) => _move(cols, d.data, col, null),
          builder: (context, candidates, _) => AnimatedContainer(
            key: ValueKey('board-tail-$col'),
            duration: Motion.of(context, Motion.fast),
            height: _dragging ? 120 : 0,
            margin: EdgeInsets.only(top: _dragging ? gap : 0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rMd),
              color: candidates.isEmpty ? null : c.accentSoft,
              border: _dragging
                  ? Border.all(
                      color: candidates.isEmpty ? c.border : c.accent,
                      width: candidates.isEmpty ? 1 : 2,
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: _dragging
                ? TrText(
                    'Drop here',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: c.textMuted),
                  )
                : null,
          ),
        );

        Widget column(int col) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, id)
                in layout[col].take(_made ?? layout[col].length).indexed) ...[
              if (i > 0) const SizedBox(height: gap),
              slot(col, id),
            ],
            tail(col),
          ],
        );

        if (cols == 1) return column(0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cols; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              SizedBox(width: width, child: column(i)),
            ],
          ],
        );
      },
    );
  }
}

/// Under a [CardBoard]: that its cards can be moved, and a button to choose
/// which ones show (those with a [BoardCard.label]).
class BoardFoot extends ConsumerWidget {
  const BoardFoot({
    super.key,
    required this.boardKey,
    required this.cards,
    this.maxColumns = 2,
  });

  final String boardKey;

  /// Without any that has a label, only that they can be moved is said.
  final List<BoardCard> cards;
  final int maxColumns;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(top: Dt.s8),
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Dt.s8,
      children: [
        TrText(
          'Press and hold a card to move it.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.clarity.textMuted),
        ),
        if (cards.any((c) => c.label != null))
          TextButton.icon(
            key: ValueKey('board-customise-$boardKey'),
            onPressed: () => showBoardCardPicker(
              context,
              ref,
              boardKey: boardKey,
              cards: cards,
              maxColumns: maxColumns,
            ),
            icon: const Icon(Icons.tune, size: 16),
            label: const TrText('Choose cards'),
          ),
      ],
    ),
  );
}

/// Whether cards are moved with a finger (phones, tablets, narrow windows)
/// or a mouse; only how long the hold is changes.
bool touchLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 1050 ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// A card that can be moved: press and hold (a moment with the mouse, a long
/// press by touch), then drag. A click, or quick clicks, never lifts it, so
/// its own buttons and links work as normal. Lifted, it shows a white
/// outline: ready to be moved.
Widget holdToMove({
  required String id,
  required double width,
  required bool touch,
  required Widget child,
  VoidCallback? onStart,
  VoidCallback? onEnd,
}) {
  final feedback = Material(
    color: Colors.transparent,
    elevation: 12,
    borderRadius: BorderRadius.circular(Dt.rMd),
    child: DecoratedBox(
      key: const ValueKey('board-lifted'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: Colors.white, width: 2),
        // Keeps the white outline visible on a light page.
        boxShadow: const [BoxShadow(color: Color(0x33000000), spreadRadius: 1)],
      ),
      child: Opacity(
        opacity: 0.95,
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
  return LongPressDraggable<String>(
    data: id,
    delay: touch
        ? kLongPressTimeout
        : const Duration(milliseconds: CardBoard.holdMs),
    feedback: feedback,
    childWhenDragging: Opacity(opacity: 0.3, child: child),
    hapticFeedbackOnStart: true,
    onDragStarted: onStart,
    onDragEnd: onEnd == null ? null : (_) => onEnd(),
    onDraggableCanceled: onEnd == null ? null : (_, _) => onEnd(),
    child: child,
  );
}
