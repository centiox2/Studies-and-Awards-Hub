import '../../widgets/motion.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'task_countries.dart';
import 'task_slip.dart';
import '../../widgets/mentions.dart';
import '../../l10n/words.dart';

/// The columns of both boards, left to right: To do, In review (Needs
/// review on the team board) and Approved. Everything still on someone's
/// list is under To do, started or not; blocked work is marked in red
/// with its reason.
enum BoardColumn {
  toDo('To do', Icons.radio_button_unchecked),
  review('In review', Icons.hourglass_top),
  approved('Approved', Icons.check_circle);

  const BoardColumn(this.label, this.icon);
  final String label;
  final IconData icon;

  /// To do: work still on someone's list.
  bool get isOpen => this == toDo;

  /// "Needs review" on the team board: it's waiting for the reviewer.
  String labelOn({required bool team}) =>
      team && this == review ? 'Needs review' : label;

  Color color(ThemeData theme) {
    final c = Clarity.of(theme);
    return switch (this) {
      toDo => c.textMuted,
      review => c.warningFg,
      approved => c.positiveFg,
    };
  }
}

/// Which column [t] is in, the same on both boards: approved work is
/// Approved; work sent for review, In review; everything else (started,
/// blocked or returned to be fixed) is still To do.
BoardColumn boardColumnOf(ActivityReport t, {bool team = false}) {
  if (t.review == ReviewState.approved) return BoardColumn.approved;
  if (t.isSubmitted ||
      (t.status == ReportStatus.done && t.review != ReviewState.returned)) {
    return BoardColumn.review;
  }
  return BoardColumn.toDo;
}

/// Your board: whether [t] may be dragged to [to]. From To do onto In
/// review to send it (or send returned work again); from In review back
/// onto To do to take it back. Approving is the reviewer's.
bool canMoveOnBoard(ActivityReport t, BoardColumn to, {DateTime? now}) {
  if (t.pending) return false;
  final from = boardColumnOf(t);
  if (from == BoardColumn.toDo) return to == BoardColumn.review;
  if (from == BoardColumn.review) {
    // Taken back only as its Take back allows: unopened by the reviewer
    // and within [TaskRights.takeBackWindow] of sending.
    final sent = t.submittedAt;
    return to == BoardColumn.toDo &&
        t.isSaved &&
        t.review == ReviewState.submitted &&
        t.reviewSeenAt == null &&
        (sent == null ||
            (now ?? DateTime.now()).isBefore(
              sent.add(TaskRights.takeBackWindow),
            ));
  }
  return false;
}

/// The team board: work waiting for review that this person may review
/// can go onto Approved (approve it) or back onto To do (return it, with
/// a comment, to be fixed). Everything else is its owner's to move.
bool canMoveOnTeamBoard(
  ActivityReport t,
  BoardColumn to, {
  required bool reviewable,
}) =>
    reviewable &&
    !t.pending &&
    t.review == ReviewState.submitted &&
    (to == BoardColumn.approved || to == BoardColumn.toDo);

/// Tasks as a board: a column per stage with its count, each task a card
/// with its title, labels (due date, who assigned it, comments) and, when
/// it's High or Urgent, its urgency. Side by side on wide screens
/// (scrolling sideways when they don't fit), one above the other on a
/// phone.
///
/// Your board ([team] false): the tick on a card marks it done and sends
/// it for review; drag it onto In review to send it, or back onto To do
/// to take it back. The team board: each card says whose it is, and work
/// waiting for review has Approve and Return on it (or drag it onto
/// Approved, or back onto To do).
class TaskBoard extends StatefulWidget {
  const TaskBoard({
    super.key,
    required this.columns,
    required this.meta,
    required this.onOpen,
    required this.onMove,
    this.order = myBoard,
    this.team = false,
    this.canMove = canMoveOnBoard,
    this.onAdd,
    this.addLabel = 'New task',
    this.onStatus,
    this.onDone,
    this.onTakeBack,
    this.canReview,
    this.onApprove,
    this.onReturn,
    this.onPin,
    this.onDuplicate,
    this.canDelete,
    this.onDelete,
    this.busy = const {},
    this.headerActions = const {},
    this.fillBelow = 48,
    this.onSnooze,
    this.snoozed = const [],
    this.onReorder,
    this.selected,
    this.onSelect,
  });

  /// Snoozes a task off this person's board until a day (null: back now).
  final void Function(ActivityReport task, DateTime? until)? onSnooze;

  /// Your tasks snoozed for now: folded away under To do.
  final List<ActivityReport> snoozed;

  /// Your own order of a column's cards, top to bottom, after one was
  /// dragged to a new place in it (your board only).
  final void Function(BoardColumn column, List<ActivityReport> order)?
  onReorder;

  /// Choosing several cards at once: the ids chosen (null: not choosing).
  /// A tap on a card then chooses it, or not.
  final Set<int>? selected;
  final ValueChanged<ActivityReport>? onSelect;

  /// Room kept under the columns when they reach to the bottom of the
  /// page: the page's own padding.
  final double fillBelow;

  static const myBoard = BoardColumn.values;
  static const teamBoard = BoardColumn.values;

  final Map<BoardColumn, List<ActivityReport>> columns;
  final List<BoardColumn> order;
  final bool team;
  final ReportsMeta meta;
  final ValueChanged<ActivityReport> onOpen;
  final void Function(ActivityReport task, BoardColumn to) onMove;
  final bool Function(ActivityReport task, BoardColumn to) canMove;

  /// The + on the To do column ("New task", or "Assign a task").
  final VoidCallback? onAdd;
  final String addLabel;

  /// Changes an open task's status from its card's menu (To do, Doing,
  /// Blocked).
  final void Function(ActivityReport task, ReportStatus status)? onStatus;

  /// Marks a task on the list done (sends it for review) in one tap, from
  /// the tick on its card.
  final ValueChanged<ActivityReport>? onDone;

  /// Takes work sent for review back onto the list.
  final ValueChanged<ActivityReport>? onTakeBack;

  /// Whether this person may approve or return [task].
  final bool Function(ActivityReport task)? canReview;
  final ValueChanged<ActivityReport>? onApprove;
  final ValueChanged<ActivityReport>? onReturn;

  /// Pins a task to the top of this person's board ([on] false: unpins).
  final void Function(ActivityReport task, bool on)? onPin;

  /// Opens New task filled as a copy of a card's.
  final ValueChanged<ActivityReport>? onDuplicate;

  /// Whether this person may delete [task]; [onDelete] asks first.
  final bool Function(ActivityReport task)? canDelete;
  final ValueChanged<ActivityReport>? onDelete;

  /// Tasks being approved or returned right now (their buttons wait).
  final Set<int> busy;

  /// Beside a column's name, e.g. "Approve all".
  final Map<BoardColumn, Widget> headerActions;

  /// Narrower than this, the columns scroll sideways instead of shrinking.
  static const columnMin = 200.0;

  /// Narrower than this (a phone), the columns sit one above the other.
  static const stackBelow = 600.0;

  /// A long column shows this many cards, then "Show N more".
  static const firstCards = 15;

  @override
  State<TaskBoard> createState() => _TaskBoardState();
}

class _TaskBoardState extends State<TaskBoard> {
  /// Sideways, when the columns don't fit: with a scrollbar a mouse can
  /// drag (a wheel only scrolls the page down).
  final _sideways = ScrollController();

  /// On a phone, columns folded down to their heading: Approved to start
  /// with, so what's still to do isn't pushed off the screen.
  final _folded = <BoardColumn>{BoardColumn.approved};

  /// Columns showing every card, not only the first few, and how many of
  /// them are made so far: more are as the page is scrolled to them. (All
  /// at once, a thousand held the app up for more than a second.)
  final _all = <BoardColumn, int>{};

  /// Just reordered here: ids top to bottom, until the saved order comes
  /// back (so the card stays where it was dropped meanwhile).
  final _order = <BoardColumn, List<int>>{};

  /// The snoozed tasks are showing.
  bool _showSnoozed = false;

  @override
  void didUpdateWidget(TaskBoard old) {
    super.didUpdateWidget(old);
    // The saved order arrived: it is the one to show.
    if (!identical(old.columns, widget.columns)) _order.clear();
  }

  /// Side by side, the columns reach down to the bottom of the page (as
  /// lanes), however few cards they hold: this tall at least.
  double _fill = 0;
  final _rowKey = GlobalKey(debugLabel: 'board columns');

  /// How much room is left below the top of the columns, in the page that
  /// scrolls (less the page's own bottom padding).
  void _measure() {
    if (!mounted) return;
    final box = _rowKey.currentContext?.findRenderObject();
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    final page = scrollable?.context.findRenderObject();
    if (box is! RenderBox || page is! RenderBox || !box.attached) return;
    final top =
        box.localToGlobal(Offset.zero, ancestor: page).dy +
        scrollable!.position.pixels;
    // The room the page may take: a scroll view under a pull-to-refresh
    // is only as tall as what's in it.
    final height = page.constraints.hasBoundedHeight
        ? page.constraints.maxHeight
        : page.size.height;
    var fill = height - top - widget.fillBelow;
    // Too little room (a short window): as tall as the cards.
    if (fill < 240) fill = 0;
    if ((fill - _fill).abs() > 1) setState(() => _fill = fill);
  }

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  Widget _column(BoardColumn col, double cardWidth, {bool stacked = false}) {
    final w = widget;
    final alone = w.order.length == 1;
    return _Column(
      column: col,
      showHeading: !(stacked && alone),
      folded: stacked && !alone && _folded.contains(col),
      onFold: stacked
          ? () => setState(
              () => _folded.contains(col)
                  ? _folded.remove(col)
                  : _folded.add(col),
            )
          : null,
      limit: _all[col] ?? TaskBoard.firstCards,
      onShowAll: () => setState(() => _all[col] = TaskBoard.firstCards * 3),
      onNearEnd: _all.containsKey(col)
          ? () => setState(() => _all[col] = _all[col]! + TaskBoard.firstCards)
          : null,
      team: w.team,
      tasks: w.columns[col] ?? const [],
      meta: w.meta,
      cardWidth: cardWidth,
      canMove: w.canMove,
      moves: w.order,
      onOpen: w.onOpen,
      onMove: w.onMove,
      onStatus: w.onStatus,
      onDone: w.onDone,
      onTakeBack: w.onTakeBack,
      canReview: w.canReview,
      onApprove: w.onApprove,
      onReturn: w.onReturn,
      onPin: w.onPin,
      onDuplicate: w.onDuplicate,
      canDelete: w.canDelete,
      onDelete: w.onDelete,
      busy: w.busy,
      headerAction: w.headerActions[col],
      onAdd: col == BoardColumn.toDo ? w.onAdd : null,
      addLabel: w.addLabel,
      onSnooze: w.onSnooze,
      snoozed: col == BoardColumn.toDo && !w.team ? w.snoozed : const [],
      showSnoozed: _showSnoozed,
      onToggleSnoozed: () => setState(() => _showSnoozed = !_showSnoozed),
      manual: _order[col],
      onReorder: w.onReorder == null || w.team || w.selected != null
          ? null
          : (order) {
              setState(
                () => _order[col] = [
                  for (final t in order)
                    if (t.id != null) t.id!,
                ],
              );
              w.onReorder!(col, order);
            },
      selected: w.selected,
      onSelect: w.onSelect,
    );
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return LayoutBuilder(
      builder: (context, box) {
        // A line runs down the middle of it, from the headings to the end
        // of the longest column.
        const gap = 17.0;
        final between = Clarity.of(Theme.of(context)).border;
        // A phone: one column above the other, each the full width. On
        // the team board, what's waiting for review comes first.
        if (box.maxWidth < TaskBoard.stackBelow) {
          final stacked = widget.team && order.contains(BoardColumn.review)
              ? [
                  BoardColumn.review,
                  ...order.where((c) => c != BoardColumn.review),
                ]
              : order;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final col in stacked) ...[
                if (col != stacked.first) const SizedBox(height: Dt.s20),
                _column(col, box.maxWidth - 16, stacked: true),
              ],
            ],
          );
        }
        final n = order.length;
        final fits = (box.maxWidth - gap * (n - 1)) / n >= TaskBoard.columnMin;
        final width = fits
            ? (box.maxWidth - gap * (n - 1)) / n
            : TaskBoard.columnMin;
        WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
        final row = ConstrainedBox(
          key: _rowKey,
          constraints: BoxConstraints(minHeight: _fill),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final col in order) ...[
                  if (col != order.first)
                    VerticalDivider(
                      key: ValueKey('board-line-${col.name}'),
                      width: gap,
                      thickness: 1,
                      color: between,
                    ),
                  SizedBox(width: width, child: _column(col, width - 16)),
                ],
              ],
            ),
          ),
        );
        return fits
            ? row
            : Scrollbar(
                controller: _sideways,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  key: const ValueKey('board-scroll'),
                  controller: _sideways,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 14),
                  child: row,
                ),
              );
      },
    );
  }
}

/// The end of the cards made so far: says so when it comes within a screen
/// or so of being seen.
class _NearEnd extends StatefulWidget {
  const _NearEnd({required this.onNear});
  final VoidCallback onNear;

  @override
  State<_NearEnd> createState() => _NearEndState();
}

class _NearEndState extends State<_NearEnd> {
  ScrollPosition? _page;
  bool _looking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (page != _page) {
      _page?.removeListener(_look);
      _page = page?..addListener(_look);
    }
    _look();
  }

  @override
  void didUpdateWidget(_NearEnd old) {
    super.didUpdateWidget(old);
    _look();
  }

  @override
  void dispose() {
    _page?.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (_looking) return;
    _looking = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _looking = false;
        if (!mounted) return;
        final box = context.findRenderObject();
        if (box is! RenderBox || !box.attached) return;
        final ahead = MediaQuery.sizeOf(context).height * 2;
        if (box.localToGlobal(Offset.zero).dy < ahead) widget.onNear();
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 1);
}

class _Column extends StatelessWidget {
  const _Column({
    required this.column,
    required this.team,
    required this.tasks,
    required this.meta,
    required this.cardWidth,
    required this.canMove,
    required this.moves,
    required this.onOpen,
    required this.onMove,
    required this.busy,
    required this.addLabel,
    required this.folded,
    required this.onShowAll,
    this.onNearEnd,
    this.showHeading = true,
    this.onFold,
    this.limit,
    this.onStatus,
    this.onDone,
    this.onTakeBack,
    this.canReview,
    this.onApprove,
    this.onReturn,
    this.onPin,
    this.onDuplicate,
    this.canDelete,
    this.onDelete,
    this.headerAction,
    this.onAdd,
    this.onSnooze,
    this.snoozed = const [],
    this.showSnoozed = false,
    this.onToggleSnoozed,
    this.manual,
    this.onReorder,
    this.selected,
    this.onSelect,
  });

  final BoardColumn column;
  final bool team;
  final List<ActivityReport> tasks;
  final ReportsMeta meta;
  final double cardWidth;
  final bool Function(ActivityReport task, BoardColumn to) canMove;

  /// The board's columns: where a card could go.
  final List<BoardColumn> moves;
  final ValueChanged<ActivityReport> onOpen;
  final void Function(ActivityReport task, BoardColumn to) onMove;
  final void Function(ActivityReport task, ReportStatus status)? onStatus;
  final ValueChanged<ActivityReport>? onDone;
  final ValueChanged<ActivityReport>? onTakeBack;
  final bool Function(ActivityReport task)? canReview;
  final ValueChanged<ActivityReport>? onApprove;
  final ValueChanged<ActivityReport>? onReturn;
  final void Function(ActivityReport task, bool on)? onPin;
  final ValueChanged<ActivityReport>? onDuplicate;
  final bool Function(ActivityReport task)? canDelete;
  final ValueChanged<ActivityReport>? onDelete;
  final Set<int> busy;
  final Widget? headerAction;
  final VoidCallback? onAdd;
  final String addLabel;
  final void Function(ActivityReport task, DateTime? until)? onSnooze;
  final List<ActivityReport> snoozed;
  final bool showSnoozed;
  final VoidCallback? onToggleSnoozed;

  /// Ids in the order just dropped (before it's saved).
  final List<int>? manual;
  final ValueChanged<List<ActivityReport>>? onReorder;
  final Set<int>? selected;
  final ValueChanged<ActivityReport>? onSelect;

  /// Its name and count, unless the page already says what's shown.
  final bool showHeading;

  /// Folded to its heading (a phone); tapping the heading opens it.
  final bool folded;
  final VoidCallback? onFold;

  /// Cards shown before "Show N more"; null shows them all.
  final int? limit;
  final VoidCallback onShowAll;

  /// Every card is wanted, and the last one made is nearly in sight: null
  /// while only the first few show.
  final VoidCallback? onNearEnd;

  /// Slips across the page (a phone) instead of cards.
  bool get _list => onFold != null;

  String get _empty => switch (column) {
    BoardColumn.toDo =>
      team ? 'Nothing open.' : 'Nothing to do. Add one with New task.',
    BoardColumn.review =>
      // (A phone's list is ticked, not dragged.)
      team || _list
          ? 'Nothing waiting for review.'
          : 'Drag finished work here to send it for review.',
    BoardColumn.approved => 'Nothing approved in the last 7 days.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final title = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    return DragTarget<ActivityReport>(
      onWillAcceptWithDetails: (d) =>
          boardColumnOf(d.data, team: team) != column &&
          canMove(d.data, column),
      onAcceptWithDetails: (d) => onMove(d.data, column),
      builder: (context, candidates, _) {
        final hovering = candidates.isNotEmpty;
        return AnimatedContainer(
          key: ValueKey('board-${column.name}'),
          duration: Motion.of(context, Motion.fast),
          // No box round the cards: they stand on the page. It shows only
          // while a card is held over it.
          padding: _list
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(8, 8, 8, 8),
          decoration: BoxDecoration(
            color: hovering ? c.selectedBg : c.selectedBg.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(Dt.rLg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showHeading)
                Builder(
                  builder: (context) {
                    // Narrow (a tablet held upright): a button beside the name
                    // ("Approve all") would squeeze it, so it goes under it.
                    // The width is known, not measured: the board's row asks
                    // its columns for their height, and a LayoutBuilder can't
                    // answer that.
                    final below = cardWidth < 260 && headerAction != null;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: InkWell(
                            key: onFold == null
                                ? null
                                : ValueKey('board-fold-${column.name}'),
                            onTap: onFold,
                            borderRadius: BorderRadius.circular(Dt.rSm),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                6,
                                0,
                                0,
                                folded ? 0 : 8,
                              ),
                              // The same height with or without a button.
                              child: SizedBox(
                                height: 32,
                                child: Row(
                                  children: [
                                    StateIcon(switch (column) {
                                      BoardColumn.toDo => StateMark.toDo,
                                      BoardColumn.review => StateMark.review,
                                      BoardColumn.approved =>
                                        StateMark.approved,
                                    }, size: 14),
                                    const SizedBox(width: 10),
                                    // The name and count take the room; a button sits
                                    // at the far end.
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Flexible(
                                            child: _maybeTip(
                                              column == BoardColumn.approved
                                                  ? 'Approved in the last 7 days'
                                                  : null,
                                              TrText(
                                                column.labelOn(team: team),
                                                style: title,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          _Count(
                                            tasks.length,
                                            color: column.color(theme),
                                            key: ValueKey(
                                              'board-count-${column.name}',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (!folded && !below) ?headerAction,
                                    if (onFold != null)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        child: Icon(
                                          folded
                                              ? Icons.expand_more
                                              : Icons.expand_less,
                                          size: 18,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    if (onAdd != null && !folded)
                                      IconButton(
                                        key: const ValueKey('board-add'),
                                        tooltip: tr(addLabel),
                                        padding: EdgeInsets.zero,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 32,
                                              height: 32,
                                            ),
                                        onPressed: onAdd,
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        icon: const Icon(Icons.add, size: 18),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (below && !folded)
                          Padding(
                            padding: const EdgeInsets.only(left: 2, bottom: 8),
                            child: headerAction,
                          ),
                      ],
                    );
                  },
                ),
              if (!folded) ..._body(theme, c),
            ],
          ),
        );
      },
    );
  }

  /// Given to you and not opened yet: at the top of your To do, under
  /// "New", apart from the rest.
  List<ActivityReport> get _fresh => team || column != BoardColumn.toDo
      ? const []
      : [
          for (final t in tasks)
            if (t.isNewFor(meta.myId)) t,
        ];

  /// The rest: what you pinned first, then in your own order: any not
  /// placed yet on top (as given), then those you placed.
  List<ActivityReport> _rest(List<ActivityReport> fresh) {
    final others = [
      for (final t in tasks)
        if (!fresh.contains(t)) t,
    ];
    final just = manual;
    final place = just != null
        ? {for (final (i, id) in just.indexed) id: i}
        : null;
    int? rank(ActivityReport t) =>
        team ? null : (place != null ? place[t.id] : t.boardRank);
    List<ActivityReport> ordered(Iterable<ActivityReport> group) {
      final list = group.toList();
      final loose = [
        for (final t in list)
          if (rank(t) == null) t,
      ];
      final placed = [
        for (final t in list)
          if (rank(t) != null) t,
      ]..sort((a, b) => rank(a)!.compareTo(rank(b)!));
      return [...loose, ...placed];
    }

    return [
      ...ordered(others.where((t) => t.isPinnedBy(meta.myId))),
      ...ordered(others.where((t) => !t.isPinnedBy(meta.myId))),
    ];
  }

  /// [moved] dropped just above [before] (null: at the end): the new
  /// order of this column's cards (not the new ones), sent to be saved.
  void _drop(ActivityReport moved, ActivityReport? before) {
    final fresh = _fresh;
    final order = _rest(fresh)..removeWhere((t) => t.id == moved.id);
    final at = before == null
        ? order.length
        : order.indexWhere((t) => t.id == before.id);
    order.insert(at < 0 ? order.length : at, moved);
    onReorder!(order);
  }

  /// Whether [moved] may be dropped among this column's cards (above
  /// [before]): one of its own, placed in the same group (pinned or not).
  bool _canDrop(ActivityReport moved, ActivityReport? before) =>
      onReorder != null &&
      !moved.pending &&
      moved.isSaved &&
      moved.id != before?.id &&
      tasks.any((t) => t.id == moved.id) &&
      !_fresh.any((t) => t.id == moved.id) &&
      (before == null ||
          before.isPinnedBy(meta.myId) == moved.isPinnedBy(meta.myId));

  /// A card that another can be dropped above: a line shows where.
  Widget _dropAbove(ActivityReport t, Widget child) {
    if (onReorder == null || t.isNewFor(meta.myId)) return child;
    return DragTarget<ActivityReport>(
      onWillAcceptWithDetails: (d) => _canDrop(d.data, t),
      onAcceptWithDetails: (d) => _drop(d.data, t),
      builder: (context, over, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DropLine(on: over.isNotEmpty, key: ValueKey('board-drop-${t.id}')),
          child,
        ],
      ),
    );
  }

  /// A small heading across the column ("New · 2", "Earlier").
  Widget _section(
    ThemeData theme,
    Clarity c,
    String label, {
    Color? color,
    Key? key,
  }) => Padding(
    key: key,
    padding: const EdgeInsets.fromLTRB(6, 2, 2, 8),
    child: Row(
      children: [
        Text(label, style: microLabel(theme, color: color)),
        const SizedBox(width: 8),
        Expanded(child: Divider(height: 1, color: c.borderSubtle)),
      ],
    ),
  );

  List<Widget> _body(ThemeData theme, Clarity c) {
    final fresh = _fresh;
    final ordered = [...fresh, ..._rest(fresh)];
    final cut = limit != null && ordered.length > limit!;
    final shown = cut ? ordered.take(limit!) : ordered;
    return [
      // Keyed by task: a card that lands in this column (moved,
      // added) fades up into place; the rest stay put.
      for (final (i, t) in shown.indexed) ...[
        if (fresh.isNotEmpty && i == 0)
          _section(
            theme,
            c,
            'New · ${fresh.length}',
            color: c.accent,
            key: const ValueKey('board-new-section'),
          ),
        if (fresh.isNotEmpty && i == fresh.length)
          _section(
            theme,
            c,
            'Earlier',
            key: const ValueKey('board-earlier-section'),
          ),
        FadeSlideIn(
          key: ValueKey('enter-${t.id ?? t.hashCode}'),
          index: i,
          child: _dropAbove(
            t,
            Padding(
              padding: EdgeInsets.only(bottom: _list ? 12 : 8),
              child: _draggable(t, _card(t)),
            ),
          ),
        ),
      ],
      // Dropped below the last card: to the end.
      if (onReorder != null && ordered.length > fresh.length)
        DragTarget<ActivityReport>(
          onWillAcceptWithDetails: (d) => _canDrop(d.data, null),
          onAcceptWithDetails: (d) => _drop(d.data, null),
          builder: (context, over, _) => SizedBox(
            key: ValueKey('board-drop-end-${column.name}'),
            height: over.isNotEmpty ? 14 : 6,
            child: Align(
              alignment: Alignment.topCenter,
              child: _DropLine(on: over.isNotEmpty),
            ),
          ),
        ),
      if (cut && onNearEnd != null)
        _NearEnd(onNear: onNearEnd!)
      else if (cut)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('board-more-${column.name}'),
            onPressed: onShowAll,
            child: Text('Show ${ordered.length - limit!} more'),
          ),
        ),
      if (tasks.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
          child: Text(
            _empty,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ),
      if (snoozed.isNotEmpty) ...[
        const SizedBox(height: 4),
        InkWell(
          key: const ValueKey('board-snoozed-section'),
          onTap: onToggleSnoozed,
          borderRadius: BorderRadius.circular(Dt.rSm),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
            child: Row(
              children: [
                Icon(Icons.snooze, size: 14, color: c.textMuted),
                const SizedBox(width: 6),
                // Before the line beside it, which takes what's left.
                Flexible(
                  flex: 100,
                  child: Text(
                    'Snoozed · ${snoozed.length}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: microLabel(theme),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Divider(height: 1, color: c.borderSubtle)),
                Icon(
                  showSnoozed ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: c.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (showSnoozed)
          for (final t in snoozed)
            _SnoozedRow(
              task: t,
              onOpen: () => onOpen(t),
              onWake: onSnooze == null ? null : () => onSnooze!(t, null),
            ),
      ],
      if (onAdd != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('board-new-task'),
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 16),
            label: TrText(addLabel),
          ),
        ),
    ];
  }

  Widget _card(ActivityReport t) {
    final reviewable =
        column == BoardColumn.review &&
        !t.pending &&
        t.review == ReviewState.submitted &&
        (canReview?.call(t) ?? false);
    final card = _cardOnly(t, reviewable);
    // A phone (columns one above the other): swipe a card right to approve
    // it (or mark your own done), left to return it with a comment. The
    // card stays; the board updates once the change is saved.
    final right = reviewable && onApprove != null
        ? () => onApprove!(t)
        : onDone != null &&
              !team &&
              column.isOpen &&
              !(t.pending && t.isSubmitted)
        ? () => onDone!(t)
        : null;
    final left = reviewable && onReturn != null ? () => onReturn!(t) : null;
    if (onFold == null ||
        (right == null && left == null) ||
        busy.contains(t.id) ||
        selected != null) {
      return card;
    }
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final green = Dt.statusGreen(theme.brightness);
        final amber = Clarity.forBrightness(theme.brightness).warningFg;
        Widget side(IconData icon, String label, Color color, bool start) =>
            Container(
              alignment: start ? Alignment.centerLeft : Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(color: color),
                  ),
                ],
              ),
            );
        return Dismissible(
          key: ValueKey('swipe-task-${t.id ?? t.hashCode}'),
          direction: right != null && left != null
              ? DismissDirection.horizontal
              : right != null
              ? DismissDirection.startToEnd
              : DismissDirection.endToStart,
          // Felt once it's far enough to let go.
          onUpdate: (d) {
            if (d.reached && !d.previousReached) tickFelt(context);
          },
          confirmDismiss: (dir) async {
            (dir == DismissDirection.startToEnd ? right : left)?.call();
            return false;
          },
          background: side(
            Icons.check,
            reviewable ? 'Approve' : 'Done',
            green,
            true,
          ),
          secondaryBackground: side(Icons.undo, 'Return', amber, false),
          child: card,
        );
      },
    );
  }

  Widget _cardOnly(ActivityReport t, bool reviewable) {
    final choosing = selected != null && onSelect != null;
    return _Card(
      task: t,
      narrow: cardWidth < 240,
      row: _list,
      column: column,
      team: team,
      meta: meta,
      busy: busy.contains(t.id),
      onTap: choosing ? () => onSelect!(t) : () => onOpen(t),
      chosen: choosing ? (selected!.contains(t.id)) : null,
      onDone:
          onDone != null &&
              !team &&
              column.isOpen &&
              !(t.pending && t.isSubmitted)
          ? () => onDone!(t)
          : null,
      onApprove: reviewable && onApprove != null ? () => onApprove!(t) : null,
      onReturn: reviewable && onReturn != null ? () => onReturn!(t) : null,
      fresh: t.isNewFor(meta.myId) && !team,
      pinned: t.isPinnedBy(meta.myId),
      menu: _CardMenu(
        task: t,
        big: _list,
        onOpen: () => onOpen(t),
        onStatus: onStatus != null && !team && column.isOpen && !t.pending
            ? (s) => onStatus!(t, s)
            : null,
        onSend: !team && canMove(t, BoardColumn.review)
            ? () => onMove(t, BoardColumn.review)
            : null,
        // Only while it can still be taken back (two hours, unopened).
        onTakeBack:
            onTakeBack != null &&
                !t.pending &&
                t.isSaved &&
                t.review == ReviewState.submitted &&
                t.reviewSeenAt == null &&
                (t.submittedAt == null ||
                    DateTime.now().difference(t.submittedAt!) <
                        TaskRights.takeBackWindow)
            ? () => onTakeBack!(t)
            : null,
        onApprove: reviewable && onApprove != null ? () => onApprove!(t) : null,
        onReturn: reviewable && onReturn != null ? () => onReturn!(t) : null,
        onPin: onPin != null && t.isSaved && !t.pending
            ? () => onPin!(t, !t.isPinnedBy(meta.myId))
            : null,
        pinned: t.isPinnedBy(meta.myId),
        onDuplicate: onDuplicate == null ? null : () => onDuplicate!(t),
        today: meta.today,
        onSnooze:
            onSnooze != null &&
                !team &&
                column.isOpen &&
                t.isSaved &&
                !t.pending &&
                t.userId == meta.myId
            ? (until) => onSnooze!(t, until)
            : null,
        onDelete:
            onDelete != null &&
                t.isSaved &&
                !t.pending &&
                (canDelete?.call(t) ?? false)
            ? () => onDelete!(t)
            : null,
      ),
    );
  }

  /// What can move can be picked up. A long press on touch screens, so a
  /// swipe still scrolls the page.
  Widget _draggable(ActivityReport t, Widget card) {
    if (selected != null) return card;
    final from = boardColumnOf(t, team: team);
    final movable =
        moves.any((to) => to != from && canMove(t, to)) || _canDrop(t, null);
    if (!movable) return card;
    // Picked up: the card lifts off the board.
    final feedback = Material(
      color: Colors.transparent,
      child: LiftedDrag(width: cardWidth, child: card),
    );
    final ghost = Opacity(opacity: .35, child: card);
    final touch = switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return touch
        ? LongPressDraggable<ActivityReport>(
            data: t,
            feedback: feedback,
            childWhenDragging: ghost,
            child: card,
          )
        : Draggable<ActivityReport>(
            data: t,
            feedback: feedback,
            childWhenDragging: ghost,
            child: card,
          );
  }
}

/// How many cards a column holds, in a pill of the column's colour.
class _Count extends StatelessWidget {
  const _Count(this.n, {this.color, super.key});
  final int n;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Text(
      '$n',
      style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.task,
    required this.narrow,
    required this.row,
    required this.column,
    required this.team,
    required this.meta,
    required this.busy,
    required this.onTap,
    this.onDone,
    this.onApprove,
    this.onReturn,
    this.menu,
    this.fresh = false,
    this.pinned = false,
    this.chosen,
  });

  /// Choosing several cards: whether this one is chosen (null: not
  /// choosing). A check box takes the tick's place.
  final bool? chosen;

  /// A narrow column (a tablet held upright): the urgency goes with the
  /// labels so the title keeps its width, and Approve / Return stack.
  final bool narrow;

  /// Across the page (a phone): a [TaskSlip] instead of a card.
  final bool row;
  final ActivityReport task;
  final BoardColumn column;
  final bool team;
  final ReportsMeta meta;
  final bool busy;
  final VoidCallback onTap;

  /// The tick at the top: done (sent for review) in one tap.
  final VoidCallback? onDone;

  /// Work waiting for this person's review: its two decisions.
  final VoidCallback? onApprove;
  final VoidCallback? onReturn;

  /// The card's ⋯ menu: everything dragging does, by click or keyboard.
  final Widget? menu;

  /// Given to this person and not opened yet: a dot by its title.
  final bool fresh;

  /// Pinned by this person: a pin by its title.
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final today = meta.today;
    final finished = column == BoardColumn.approved;
    final urgent =
        t.urgency == TaskUrgency.high || t.urgency == TaskUrgency.urgent;
    final red = negativeTag(theme);
    final returned = t.review == ReviewState.returned;
    final due = dueText(t, today);
    final assigned = !t.isAssigned
        ? ''
        : t.assignedBy == meta.myId
        ? (t.userId == meta.myId ? '' : 'Assigned by you')
        : t.assignedByName.isEmpty
        ? 'A manager'
        : t.assignedByName;
    final dept = meta.department(t.departmentId);
    final counts = countsText(t, dept);
    final blocked = column.isOpen && t.status == ReportStatus.blocked;
    final waiting = column.isOpen && t.isWaiting;
    final violet = waitingTag(theme);
    final checks = t.checklist.length;
    final helping = t.isHelper(meta.myId) && t.userId != meta.myId;
    final whose = [
      t.userId == meta.myId ? 'You' : t.userName,
      if (meta.departments.length > 1) t.departmentName,
    ].where((s) => s.isNotEmpty).join(' · ');
    final labels = <Widget>[
      if (narrow && urgent)
        _UrgencyWord(t.urgency, key: ValueKey('board-urgency-${t.id}')),
      // The countries it's about, first: they say at a glance whose it is.
      if (t.countries.isNotEmpty)
        SizedBox(
          height: 22,
          child: Align(
            widthFactor: 1,
            child: TaskFlags(
              t.countries,
              key: ValueKey('board-flags-${t.id}'),
              height: 13,
            ),
          ),
        ),
      // (On a phone it's in the band, unless that says it was returned.)
      if (blocked && (!row || returned))
        _Label(
          'Blocked',
          icon: Icons.block,
          strong: red.fg,
          key: ValueKey('board-blocked-${t.id}'),
        ),
      if (waiting && (!row || returned))
        _Label(
          'Waiting',
          icon: Icons.pause_circle_outline,
          strong: violet.fg,
          key: ValueKey('board-waiting-${t.id}'),
        ),
      if (checks > 0)
        _Label(
          '${t.checkedCount}/$checks',
          icon: t.checkedCount == checks
              ? Icons.check_box_outlined
              : Icons.checklist,
          strong: t.checkedCount == checks && !finished ? c.positiveFg : null,
          key: ValueKey('board-checklist-${t.id}'),
        ),
      if (column.isOpen && t.startsLater)
        Tooltip(
          message: 'It can start once “${t.after!.title}” is finished',
          child: _Label(
            'Starts after ${t.after!.ref}',
            strong: violet.fg,
            key: ValueKey('board-after-${t.id}'),
          ),
        ),
      if (t.pending)
        _Label(
          t.isSubmitted ? 'Not sent yet' : 'Not saved yet',
          dot: c.warningFg,
        ),
      if (returned && !row)
        _Label('Returned', dot: c.amber.solid, strong: c.amber.fg),
      // Started: with no Doing column, the card says so.
      if (column.isOpen &&
          t.status == ReportStatus.inProgress &&
          !returned &&
          !row)
        _Label(
          'Started',
          icon: Icons.timelapse,
          key: ValueKey('board-started-${t.id}'),
        ),
      if (due.isNotEmpty && !finished && column != BoardColumn.review && !row)
        _Label(
          due,
          icon: Icons.event_outlined,
          strong: t.isOverdue(today)
              ? red.fg
              : t.isDueToday(today)
              ? c.warningFg
              : null,
        ),
      if (assigned.isNotEmpty && !helping)
        _Label(assigned, icon: Icons.person_outline),
      if (helping)
        _Label(
          'Helping ${t.userName.split(' ').first}',
          icon: Icons.handshake_outlined,
          strong: c.positiveFg,
          key: ValueKey('board-helping-${t.id}'),
        )
      else if (t.helpers.isNotEmpty)
        _Label(
          t.helpers.length == 1
              ? t.helpers.single.fullName.split(' ').first
              : '${t.helpers.length} helping',
          icon: Icons.group_outlined,
          key: ValueKey('board-helpers-${t.id}'),
        ),
      if (column == BoardColumn.review && !t.pending && !row)
        _Label(sentText(t, today), icon: Icons.send_outlined),
      if ((finished || (team && column == BoardColumn.review)) &&
          counts.isNotEmpty)
        _Label(counts, icon: Icons.tag),
      if (t.commentCount > 0)
        _Label('${t.commentCount}', icon: Icons.chat_bubble_outline),
      if (t.fileCount > 0)
        _Label(
          '${t.fileCount}',
          icon: Icons.attach_file,
          key: ValueKey('board-files-${t.id}'),
        ),
    ];
    final note = returned
        ? t.lastReviewNote
        : blocked
        ? t.blocker
        : waiting && t.blocker.trim().isNotEmpty
        ? 'Waiting on ${t.blocker.trim()}'
        : '';
    // Its description, under the title (the reviewer reads it before
    // deciding).
    final details = t.details.trim().replaceAll(RegExp(r'\s+'), ' ');
    final decide = onApprove != null || onReturn != null;
    final showWhose = team && whose.isNotEmpty;
    // Beside the title (or who it's for on the team board): pinned, its
    // repeat, its urgency and the ⋯ menu.
    final trailing = <Widget>[
      // (A phone's slip has a place of its own for it.)
      if (!row) TaskNews(t.id, right: 6),
      if (pinned)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Tooltip(
            message: 'Pinned',
            child: Icon(
              Icons.push_pin,
              key: ValueKey('board-pinned-${t.id}'),
              size: 13,
              color: c.accent,
            ),
          ),
        ),
      if (t.repeat != null)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Tooltip(
            message: 'Repeats ${t.repeat!.label.toLowerCase()}',
            child: Icon(
              Icons.repeat,
              key: ValueKey('board-repeat-${t.id}'),
              size: 14,
              color: c.textMuted,
            ),
          ),
        ),
      if (!narrow && urgent)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: _UrgencyWord(
            t.urgency,
            key: ValueKey('board-urgency-${t.id}'),
          ),
        ),
      ?menu,
    ];
    final titleText = Text(
      t.description,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: finished ? c.textSecondary : null,
      ),
    );
    final title = fresh
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // (Its number says so already.)
              Consumer(
                builder: (context, ref, dot) =>
                    TaskNews.of(ref, t.id) > 0 ? const SizedBox.shrink() : dot!,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, right: 6),
                  child: Container(
                    key: ValueKey('board-fresh-${t.id}'),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: c.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              Expanded(child: titleText),
            ],
          )
        : titleText;
    void prefetch(bool on) {
      if (on) {
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read(dailyReportsProvider).prefetch(t.id!);
      }
    }

    // Pointing at it: its conversation and files are fetched now, so
    // they're there when it opens.
    final onHover = t.isSaved && !t.pending ? prefetch : null;
    final under = <Widget>[
      if (details.isNotEmpty) ...[
        const SizedBox(height: 4),
        MentionText(
          details,
          key: ValueKey('board-details-${t.id}'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: c.textSecondary,
            height: 1.4,
          ),
        ),
      ],
      if (note.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          returned
              ? '${t.reviewedByName.isEmpty ? 'Reviewer' : t.reviewedByName}: “$note”'
              : note,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
        ),
      ],
      if (labels.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: labels),
      ],
      if (decide) ...[
        const SizedBox(height: 12),
        Flex(
          // Narrow: Approve on top, Return under it, full width.
          direction: narrow ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: narrow
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          verticalDirection: narrow
              ? VerticalDirection.up
              : VerticalDirection.down,
          children: [
            if (onReturn != null)
              _fill(
                narrow,
                OutlinedButton(
                  key: ValueKey('return-${t.id}'),
                  style: row
                      ? quietOutline(theme)
                      : quietOutline(theme).merge(_small),
                  onPressed: busy ? null : onReturn,
                  child: const TrText('Return'),
                ),
              ),
            if (onReturn != null && onApprove != null)
              const SizedBox(width: 8, height: 8),
            if (onApprove != null)
              _fill(
                narrow,
                FilledButton.icon(
                  key: ValueKey('approve-${t.id}'),
                  style: row
                      ? quietOutline(theme)
                      : quietOutline(theme).merge(_small),
                  onPressed: busy ? null : onApprove,
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const TrText('Approve', maxLines: 1, softWrap: false),
                ),
              ),
          ],
        ),
      ],
    ];
    if (row) {
      return _slip(
        context,
        title: title,
        whose: showWhose ? whose : '',
        due: due,
        trailing: trailing,
        under: under,
        onHover: onHover,
      );
    }
    final card = Material(
      // What's wrong is said by its word, in red; the card stays calm.
      color: chosen == true ? c.selectedBg : c.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: chosen == true ? c.accent : c.border,
          width: chosen == true ? 1.5 : 1,
        ),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('board-card-${t.id}'),
        onTap: onTap,
        onHover: onHover,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showWhose) ...[
                // The team board: whose it is on top, then the title.
                Row(
                  children: [
                    if (chosen != null) ...[
                      SizedBox.square(
                        dimension: 20,
                        child: Checkbox(
                          key: ValueKey('board-select-${t.id}'),
                          value: chosen,
                          onChanged: (_) => onTap(),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Initial(
                      t.userId == meta.myId ? meta.myName : t.userName,
                      size: 24,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: KeyedSubtree(
                        key: ValueKey('board-whose-${t.id}'),
                        child: Text(
                          whose,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ),
                    ),
                    ...trailing,
                  ],
                ),
                const SizedBox(height: 10),
                title,
              ] else
                // Your board: the tick, the title and what's beside it on
                // one line, with no empty row above.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (chosen != null) ...[
                      SizedBox.square(
                        dimension: 22,
                        child: Checkbox(
                          key: ValueKey('board-select-${t.id}'),
                          value: chosen,
                          onChanged: (_) => onTap(),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ] else if (onDone != null) ...[
                      _DoneButton(task: t, onDone: onDone!),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: title,
                      ),
                    ),
                    const SizedBox(width: 4),
                    ...trailing,
                  ],
                ),
              ...under,
            ],
          ),
        ),
      ),
    );
    return card;
  }

  /// The same task on a phone: how it stands and when it's due are in the
  /// band on top, so nothing of one task can be taken for the next one's.
  Widget _slip(
    BuildContext context, {
    required Widget title,
    required String whose,
    required String due,
    required List<Widget> trailing,
    required List<Widget> under,
    required ValueChanged<bool>? onHover,
  }) {
    final theme = Theme.of(context);
    final t = task;
    final today = meta.today;
    final open = column.isOpen;
    final returned = open && t.review == ReviewState.returned;
    final blocked = open && t.status == ReportStatus.blocked;
    final waiting = open && t.isWaiting;
    final started = open && t.status == ReportStatus.inProgress;
    final (tone, mark, state, key) = switch (column) {
      BoardColumn.approved => (
        Tone.green,
        StateMark.approved,
        'Approved',
        null,
      ),
      BoardColumn.review => (Tone.purple, StateMark.review, '', null),
      _ when returned => (Tone.amber, StateMark.toDo, 'Returned', null),
      _ when blocked => (Tone.red, StateMark.blocked, 'Blocked', 'blocked'),
      _ when waiting => (Tone.purple, StateMark.waiting, 'Waiting', 'waiting'),
      _ when started => (Tone.blue, StateMark.doing, 'Started', 'started'),
      _ => (Tone.neutral, StateMark.toDo, '', null),
    };
    final when = switch (column) {
      BoardColumn.approved => '',
      BoardColumn.review => switch (t.pending ? '' : sentText(t, today)) {
        '' => 'In review',
        final sent => sent,
      },
      _ => due.isEmpty && state.isEmpty ? 'No due date' : due,
    };
    final Widget? before = chosen != null
        ? Checkbox(
            key: ValueKey('board-select-${t.id}'),
            value: chosen,
            onChanged: (_) => onTap(),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : onDone != null
        ? _DoneButton(task: t, onDone: onDone!, big: true)
        : null;
    return TaskSlip(
      // Late or due today says more than being started.
      tone: !open
          ? tone
          : t.isOverdue(today)
          ? Tone.red
          : t.isDueToday(today) && !blocked
          ? Tone.amber
          : tone,
      mark: mark,
      state: state,
      stateKey: key == null ? null : ValueKey('board-$key-${t.id}'),
      when: when,
      news: TaskNews(t.id, right: 6),
      trailing: trailing,
      chosen: chosen ?? false,
      tapKey: ValueKey('board-card-${t.id}'),
      onTap: onTap,
      onHover: onHover,
      child: Padding(
        padding: EdgeInsets.fromLTRB(before == null ? 16 : 6, 4, 16, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (before != null)
              SizedBox(width: 40, height: 40, child: Center(child: before)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (whose.isNotEmpty) ...[
                      Row(
                        children: [
                          Initial(
                            t.userId == meta.myId ? meta.myName : t.userName,
                            size: 24,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: KeyedSubtree(
                              key: ValueKey('board-whose-${t.id}'),
                              child: Text(
                                whose,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: context.clarity.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    title,
                    ...under,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A button sharing a row (wide), or on its own line (narrow).
  static Widget _fill(bool narrow, Widget button) =>
      narrow ? button : Expanded(child: button);

  static final _small = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 38)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

/// The tick on a card on your list: tap it and the task is done and sent
/// for review, the same as Mark done. An outlined tick, filled green when
/// pointed at.
class _DoneButton extends StatefulWidget {
  const _DoneButton({
    required this.task,
    required this.onDone,
    this.big = false,
  });

  /// For a finger.
  final bool big;
  final ActivityReport task;
  final VoidCallback onDone;

  @override
  State<_DoneButton> createState() => _DoneButtonState();
}

class _DoneButtonState extends State<_DoneButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = widget.task;
    final again = t.review == ReviewState.returned;
    return Tooltip(
      message: again
          ? 'Send again for review'
          : 'Mark done and send for review',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: InkResponse(
          key: ValueKey('submit-${t.id}'),
          radius: widget.big ? 20 : 16,
          onTap: widget.onDone,
          child: SizedBox.square(
            dimension: widget.big ? 40 : 22,
            child: Icon(
              _hover ? Icons.check_circle : Icons.check_circle_outline,
              size: widget.big ? 24 : 20,
              semanticLabel: again
                  ? 'Send again for review'
                  : 'Mark done and send for review',
              color: _hover ? c.positiveFg : c.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// A tinted tag on a card: a word, and an icon only where it is the word
/// (comments, files).
class _Label extends StatelessWidget {
  const _Label(this.text, {super.key, this.icon, this.dot, this.strong});

  final String text;
  final IconData? icon;
  final Color? dot;

  /// Text in this colour on a tint of it, for what needs attention.
  final Color? strong;

  static final _iconOnly = {
    Icons.chat_bubble_outline,
    Icons.attach_file,
    Icons.tag,
    Icons.repeat,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final neutral = toneColors(Tone.neutral, theme);
    final fg = strong ?? dot ?? neutral.fg;
    final bg = strong == null && dot == null
        ? neutral.bg
        : fg.withValues(alpha: theme.brightness == Brightness.dark ? .2 : .1);
    final showIcon = icon != null && _iconOnly.contains(icon);
    return Container(
      constraints: const BoxConstraints(maxWidth: 220),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showIcon)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(icon, size: 13, color: fg),
            ),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A card's ⋯ menu: open it, move it between To do and Doing, mark it
/// blocked (or not), send it for review or take it back, approve or
/// return it. The same moves as dragging, for the keyboard, screen
/// readers, and anyone who'd rather click.
class _CardMenu extends StatefulWidget {
  const _CardMenu({
    required this.task,
    required this.onOpen,
    this.onStatus,
    this.onSend,
    this.onTakeBack,
    this.onApprove,
    this.onReturn,
    this.onPin,
    this.pinned = false,
    this.onDuplicate,
    this.onDelete,
    this.onSnooze,
    this.today,
    this.big = false,
  });

  /// For a finger.
  final bool big;

  /// Snoozes it until a day (its owner, on their board).
  final ValueChanged<DateTime>? onSnooze;
  final DateTime? today;

  final ActivityReport task;
  final VoidCallback onOpen;
  final ValueChanged<ReportStatus>? onStatus;
  final VoidCallback? onSend;
  final VoidCallback? onTakeBack;
  final VoidCallback? onApprove;
  final VoidCallback? onReturn;
  final VoidCallback? onPin;
  final bool pinned;
  final VoidCallback? onDuplicate;
  final VoidCallback? onDelete;

  @override
  State<_CardMenu> createState() => _CardMenuState();
}

class _CardMenuState extends State<_CardMenu> {
  /// The ⋯ button's: closing the menu hands focus back to it, not to the
  /// card (which would stay tinted as focused).
  final _button = FocusNode(debugLabel: 'card menu');

  /// Opened with a click or tap (not the keyboard): once it closes the
  /// button lets go of focus, so it doesn't stay highlighted.
  bool _byPointer = false;

  @override
  void dispose() {
    _button.dispose();
    super.dispose();
  }

  ActivityReport get task => widget.task;
  VoidCallback get onOpen => widget.onOpen;
  ValueChanged<ReportStatus>? get onStatus => widget.onStatus;
  VoidCallback? get onSend => widget.onSend;
  VoidCallback? get onTakeBack => widget.onTakeBack;
  VoidCallback? get onApprove => widget.onApprove;
  VoidCallback? get onReturn => widget.onReturn;
  VoidCallback? get onPin => widget.onPin;
  bool get pinned => widget.pinned;
  VoidCallback? get onDuplicate => widget.onDuplicate;
  VoidCallback? get onDelete => widget.onDelete;
  ValueChanged<DateTime>? get onSnooze => widget.onSnooze;
  DateTime? get today => widget.today;

  Widget _statusItem(ReportStatus s, IconData icon, String label) =>
      MenuItemButton(
        key: ValueKey('board-status-${task.id}-${s.code}'),
        leadingIcon: Icon(icon, size: 18),
        onPressed: () => onStatus!(s),
        child: Text(label),
      );

  @override
  Widget build(BuildContext context) {
    final t = task;
    return MenuAnchor(
      childFocusNode: _button,
      // A click outside only closes the menu; it doesn't also open or
      // press what's under it.
      consumeOutsideTap: true,
      onClose: () {
        if (_byPointer) {
          _byPointer = false;
          // After the menu has handed focus back.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _button.unfocus();
          });
        }
      },
      menuChildren: [
        MenuItemButton(
          key: ValueKey('board-open-${t.id}'),
          leadingIcon: const Icon(Icons.open_in_new, size: 18),
          onPressed: onOpen,
          child: const TrText('Open'),
        ),
        if (onStatus != null) ...[
          if (t.status == ReportStatus.blocked)
            _statusItem(ReportStatus.inProgress, Icons.play_arrow, 'Unblock')
          else
            _statusItem(ReportStatus.blocked, Icons.block, 'Blocked…'),
          if (t.status == ReportStatus.waiting)
            _statusItem(ReportStatus.inProgress, Icons.play_arrow, 'Resume')
          else
            _statusItem(
              ReportStatus.waiting,
              Icons.pause_circle_outline,
              'Waiting on someone…',
            ),
        ],
        if (onSnooze != null && today != null)
          SubmenuButton(
            key: ValueKey('board-snooze-${t.id}'),
            leadingIcon: const Icon(Icons.snooze, size: 18),
            menuChildren: [
              for (final (label, day) in snoozeChoices(today!))
                MenuItemButton(
                  key: ValueKey('board-snooze-${t.id}-$label'),
                  onPressed: () => onSnooze!(day),
                  trailingIcon: Text(
                    snoozeDayText(day, today!),
                    style: TextStyle(
                      fontSize: AppText.caption.fontSize,
                      color: Clarity.of(Theme.of(context)).textMuted,
                    ),
                  ),
                  child: Text(label),
                ),
              MenuItemButton(
                key: ValueKey('board-snooze-${t.id}-pick'),
                onPressed: () async {
                  final day = await pickSnoozeDay(context, today!);
                  if (day != null) onSnooze!(day);
                },
                child: const TrText('Pick a day…'),
              ),
            ],
            child: const TrText('Snooze'),
          ),
        if (onSend != null)
          MenuItemButton(
            key: ValueKey('board-send-${t.id}'),
            leadingIcon: const Icon(Icons.send_outlined, size: 18),
            onPressed: onSend,
            child: Text(
              t.review == ReviewState.returned
                  ? 'Send again for review'
                  : 'Mark done and send for review',
            ),
          ),
        if (onTakeBack != null)
          MenuItemButton(
            key: ValueKey('board-take-back-${t.id}'),
            leadingIcon: const Icon(Icons.undo, size: 18),
            onPressed: onTakeBack,
            child: const TrText('Take back'),
          ),
        if (onApprove != null)
          MenuItemButton(
            key: ValueKey('board-approve-${t.id}'),
            leadingIcon: const Icon(Icons.check, size: 18),
            onPressed: onApprove,
            child: const TrText('Approve'),
          ),
        if (onReturn != null)
          MenuItemButton(
            key: ValueKey('board-return-${t.id}'),
            leadingIcon: const Icon(Icons.reply, size: 18),
            onPressed: onReturn,
            child: const TrText('Return with comment…'),
          ),
        if (onPin != null)
          MenuItemButton(
            key: ValueKey('board-pin-${t.id}'),
            leadingIcon: Icon(
              pinned ? Icons.push_pin_outlined : Icons.push_pin,
              size: 18,
            ),
            onPressed: onPin,
            child: Text(pinned ? 'Unpin' : 'Pin to top'),
          ),
        if (onDuplicate != null)
          MenuItemButton(
            key: ValueKey('board-duplicate-${t.id}'),
            leadingIcon: const Icon(Icons.copy_all_outlined, size: 18),
            onPressed: onDuplicate,
            child: const TrText('Duplicate…'),
          ),
        if (onDelete != null) ...[
          const Divider(height: 8),
          MenuItemButton(
            key: ValueKey('board-delete-${t.id}'),
            leadingIcon: Icon(
              Icons.delete_outline,
              size: 18,
              color: Clarity.of(Theme.of(context)).negativeFg,
            ),
            onPressed: onDelete,
            child: TrText(
              'Delete…',
              style: TextStyle(color: Clarity.of(Theme.of(context)).negativeFg),
            ),
          ),
        ],
      ],
      builder: (context, controller, _) => SizedBox.square(
        dimension: widget.big ? 40 : 24,
        child: Listener(
          onPointerDown: (_) => _byPointer = true,
          child: IconButton(
            key: ValueKey('board-menu-${t.id}'),
            focusNode: _button,
            tooltip: 'More',
            padding: EdgeInsets.zero,
            iconSize: widget.big ? 20 : 16,
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            icon: const Icon(Icons.more_horiz),
          ),
        ),
      ),
    );
  }
}

/// "High" or "Urgent" on a card, as a word (normal and low say nothing).
class _UrgencyWord extends StatelessWidget {
  const _UrgencyWord(this.u, {super.key});
  final TaskUrgency u;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final urgent = u == TaskUrgency.urgent;
    final fg = urgent ? c.negativeFg : c.warningFg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: urgent ? c.negativeFg.withValues(alpha: 0.12) : c.warningBg,
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          UrgencyIcon(u, size: 11, labelled: false),
          const SizedBox(width: Dt.s4),
          Flexible(
            child: Text(
              u.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: AppText.smallest.fontSize,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// [child], with a tooltip when there is something to say.
Widget _maybeTip(String? message, Widget child) =>
    message == null ? child : Tooltip(message: message, child: child);

/// Where a dragged card will land: a line across the column.
class _DropLine extends StatelessWidget {
  const _DropLine({required this.on, super.key});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    return AnimatedContainer(
      duration: Motion.of(context, Motion.press),
      height: on ? 3 : 0,
      margin: EdgeInsets.only(bottom: on ? 6 : 0),
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(Dt.rMark),
      ),
    );
  }
}

/// A snoozed task under To do: its title, when it's back, and Wake.
class _SnoozedRow extends StatelessWidget {
  const _SnoozedRow({required this.task, required this.onOpen, this.onWake});

  final ActivityReport task;
  final VoidCallback onOpen;
  final VoidCallback? onWake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final until = task.snoozedUntil;
    return InkWell(
      key: ValueKey('board-snoozed-${task.id}'),
      onTap: onOpen,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 0, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                task.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.textSecondary,
                ),
              ),
            ),
            if (until != null) ...[
              const SizedBox(width: 8),
              Text(
                snoozeDayText(until, null),
                style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
            ],
            if (onWake != null)
              TextButton(
                key: ValueKey('board-unsnooze-${task.id}'),
                onPressed: onWake,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const TrText('Wake'),
              ),
          ],
        ),
      ),
    );
  }
}
