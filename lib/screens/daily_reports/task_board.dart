import '../../widgets/motion.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import 'report_ui.dart';

/// The columns a board can have, left to right. Your own board has To do
/// (whatever its status: To do, Doing or Blocked, shown and changed on the
/// card), In review and Approved; the team board adds Blocked, so the
/// people who review see what's stuck at a glance.
enum BoardColumn {
  toDo('To do', Icons.radio_button_unchecked),
  blocked('Blocked', Icons.block),
  review('In review', Icons.hourglass_top),
  approved('Approved', Icons.check_circle);

  const BoardColumn(this.label, this.icon);
  final String label;
  final IconData icon;

  /// "Needs review" on the team board: it's waiting for the reviewer.
  String labelOn({required bool team}) =>
      team && this == review ? 'Needs review' : label;

  Color color(ThemeData theme) {
    final c = Clarity.of(theme);
    return switch (this) {
      toDo => c.textMuted,
      blocked => negativeTag(theme).fg,
      review => c.warningFg,
      approved => c.positiveFg,
    };
  }
}

/// Which column [t] is in: returned work is back under To do; work sent
/// for review is In review; approved work, Approved. On the team board,
/// blocked work has its own column.
BoardColumn boardColumnOf(ActivityReport t, {bool team = false}) {
  if (t.review == ReviewState.returned) return BoardColumn.toDo;
  if (t.review == ReviewState.approved) return BoardColumn.approved;
  if (t.isSubmitted || t.status == ReportStatus.done) {
    return BoardColumn.review;
  }
  if (team && t.status == ReportStatus.blocked) return BoardColumn.blocked;
  return BoardColumn.toDo;
}

/// Your board: whether [t] may be dragged to [to]. From the list onto In
/// review to send it (or send returned work again), and from In review
/// back onto the list to take it back. Approving is the reviewer's.
bool canMoveOnBoard(ActivityReport t, BoardColumn to) {
  if (t.pending) return false;
  final from = boardColumnOf(t);
  if (from == BoardColumn.toDo) return to == BoardColumn.review;
  if (from == BoardColumn.review) {
    return to == BoardColumn.toDo &&
        t.isSaved &&
        t.review == ReviewState.submitted;
  }
  return false;
}

/// The team board: work waiting for review that this person may review
/// can go onto Approved (approve it) or back onto To do (return it, with
/// a comment). Everything else is its owner's to move.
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
/// with its number, urgency, status, title and labels (due date, who
/// assigned it, comments). Side by side on wide screens (scrolling
/// sideways when they don't fit), one above the other on a phone.
///
/// Your board ([team] false): drag a card onto In review to send it, or
/// back onto To do to take it back. The team board: each card says whose
/// it is, and work waiting for review has Approve and Return on it (or
/// drag it onto Approved, or back onto To do).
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
    this.busy = const {},
    this.headerActions = const {},
  });

  static const myBoard = [
    BoardColumn.toDo,
    BoardColumn.review,
    BoardColumn.approved,
  ];
  static const teamBoard = [
    BoardColumn.toDo,
    BoardColumn.blocked,
    BoardColumn.review,
    BoardColumn.approved,
  ];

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

  /// Changes an open task's status from its card (To do, Doing, Blocked).
  final void Function(ActivityReport task, ReportStatus status)? onStatus;

  /// Marks a task on the list done (sends it for review) in one tap, from
  /// the circle on its card.
  final ValueChanged<ActivityReport>? onDone;

  /// Takes work sent for review back onto the list.
  final ValueChanged<ActivityReport>? onTakeBack;

  /// Whether this person may approve or return [task].
  final bool Function(ActivityReport task)? canReview;
  final ValueChanged<ActivityReport>? onApprove;
  final ValueChanged<ActivityReport>? onReturn;

  /// Tasks being approved or returned right now (their buttons wait).
  final Set<int> busy;

  /// Beside a column's name, e.g. "Approve all".
  final Map<BoardColumn, Widget> headerActions;

  /// Narrower than this, the columns scroll sideways instead of shrinking.
  static const columnMin = 228.0;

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

  /// Columns showing every card, not only the first few.
  final _all = <BoardColumn>{};

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  Widget _column(BoardColumn col, double cardWidth, {bool stacked = false}) {
    final w = widget;
    return _Column(
      column: col,
      folded: stacked && _folded.contains(col),
      onFold: stacked
          ? () => setState(
              () => _folded.contains(col)
                  ? _folded.remove(col)
                  : _folded.add(col),
            )
          : null,
      limit: _all.contains(col) ? null : TaskBoard.firstCards,
      onShowAll: () => setState(() => _all.add(col)),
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
      busy: w.busy,
      headerAction: w.headerActions[col],
      onAdd: col == BoardColumn.toDo ? w.onAdd : null,
      addLabel: w.addLabel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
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
                if (col != stacked.first) const SizedBox(height: gap),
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
        final row = IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final col in order) ...[
                if (col != order.first) const SizedBox(width: gap),
                SizedBox(width: width, child: _column(col, width - 16)),
              ],
            ],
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
    this.onFold,
    this.limit,
    this.onStatus,
    this.onDone,
    this.onTakeBack,
    this.canReview,
    this.onApprove,
    this.onReturn,
    this.headerAction,
    this.onAdd,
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
  final Set<int> busy;
  final Widget? headerAction;
  final VoidCallback? onAdd;
  final String addLabel;

  /// Folded to its heading (a phone); tapping the heading opens it.
  final bool folded;
  final VoidCallback? onFold;

  /// Cards shown before "Show N more"; null shows them all.
  final int? limit;
  final VoidCallback onShowAll;

  String get _empty => switch (column) {
    BoardColumn.toDo =>
      team
          ? 'Nobody has open work.'
          : 'Nothing to do. Type a task above to add one.',
    BoardColumn.blocked => 'Nothing blocked.',
    BoardColumn.review =>
      team
          ? 'Nothing waiting for review.'
          : 'Drag finished work here to send it for review.',
    BoardColumn.approved => 'Nothing approved in the last 7 days.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final title = theme.textTheme.titleSmall?.copyWith(
      fontSize: 14,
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
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          decoration: BoxDecoration(
            color: hovering ? c.accentSoft : c.chrome,
            border: Border.all(color: hovering ? c.accent : c.borderSubtle),
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    padding: EdgeInsets.fromLTRB(6, 0, 0, folded ? 0 : 8),
                    // The same height with or without a button.
                    child: SizedBox(
                      height: 32,
                      child: Row(
                        children: [
                          Icon(
                            column.icon,
                            size: 16,
                            color: column.color(theme),
                          ),
                          const SizedBox(width: 8),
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
                                    Text(
                                      column.labelOn(team: team),
                                      style: title,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _Count(
                                  tasks.length,
                                  key: ValueKey('board-count-${column.name}'),
                                ),
                              ],
                            ),
                          ),
                          if (!folded) ?headerAction,
                          if (onFold != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Icon(
                                folded ? Icons.expand_more : Icons.expand_less,
                                size: 18,
                                color: c.textMuted,
                              ),
                            ),
                          if (onAdd != null && !folded)
                            IconButton(
                              key: const ValueKey('board-add'),
                              tooltip: addLabel,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              onPressed: onAdd,
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.add, size: 18),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (!folded) ..._body(theme, c),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _body(ThemeData theme, Clarity c) {
    final cut = limit != null && tasks.length > limit!;
    final shown = cut ? tasks.take(limit!) : tasks;
    return [
      // Keyed by task: a card that lands in this column (moved,
      // added) fades up into place; the rest stay put.
      for (final (i, t) in shown.indexed)
        FadeSlideIn(
          key: ValueKey('enter-${t.id ?? t.hashCode}'),
          index: i,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _draggable(t, _card(t)),
          ),
        ),
      if (cut)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('board-more-${column.name}'),
            onPressed: onShowAll,
            child: Text('Show ${tasks.length - limit!} more'),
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
      if (onAdd != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('board-new-task'),
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 16),
            label: Text(addLabel),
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
              column == BoardColumn.toDo &&
              !(t.pending && t.isSubmitted)
        ? () => onDone!(t)
        : null;
    final left = reviewable && onReturn != null ? () => onReturn!(t) : null;
    if (onFold == null ||
        (right == null && left == null) ||
        busy.contains(t.id)) {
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
                borderRadius: BorderRadius.circular(Dt.rSm),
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
    return _Card(
      task: t,
      column: column,
      team: team,
      meta: meta,
      busy: busy.contains(t.id),
      onTap: () => onOpen(t),
      onStatus: onStatus == null ? null : (s) => onStatus!(t, s),
      onDone:
          onDone != null &&
              !team &&
              column == BoardColumn.toDo &&
              !(t.pending && t.isSubmitted)
          ? () => onDone!(t)
          : null,
      onApprove: reviewable && onApprove != null ? () => onApprove!(t) : null,
      onReturn: reviewable && onReturn != null ? () => onReturn!(t) : null,
      menu: _CardMenu(
        task: t,
        onOpen: () => onOpen(t),
        onSend: !team && canMove(t, BoardColumn.review)
            ? () => onMove(t, BoardColumn.review)
            : null,
        onTakeBack:
            onTakeBack != null &&
                !t.pending &&
                t.isSaved &&
                t.review == ReviewState.submitted
            ? () => onTakeBack!(t)
            : null,
        onApprove: reviewable && onApprove != null ? () => onApprove!(t) : null,
        onReturn: reviewable && onReturn != null ? () => onReturn!(t) : null,
      ),
    );
  }

  /// What can move can be picked up. A long press on touch screens, so a
  /// swipe still scrolls the page.
  Widget _draggable(ActivityReport t, Widget card) {
    final from = boardColumnOf(t, team: team);
    final movable = moves.any((to) => to != from && canMove(t, to));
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

class _Count extends StatelessWidget {
  const _Count(this.n, {super.key});
  final int n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: c.neutralBg,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Text(
        '$n',
        style: theme.textTheme.labelSmall?.copyWith(
          color: c.neutralFg,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.task,
    required this.column,
    required this.team,
    required this.meta,
    required this.busy,
    required this.onTap,
    this.onStatus,
    this.onDone,
    this.onApprove,
    this.onReturn,
    this.menu,
  });

  final ActivityReport task;
  final BoardColumn column;
  final bool team;
  final ReportsMeta meta;
  final bool busy;
  final VoidCallback onTap;
  final ValueChanged<ReportStatus>? onStatus;

  /// The circle at the top: done (sent for review) in one tap.
  final VoidCallback? onDone;

  /// Work waiting for this person's review: its two decisions.
  final VoidCallback? onApprove;
  final VoidCallback? onReturn;

  /// The card's ⋯ menu: everything dragging does, by click or keyboard.
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = task;
    final today = meta.today;
    final finished = column == BoardColumn.approved;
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
    // Open work: its status, changed right here on your own board.
    final working =
        (column == BoardColumn.toDo || column == BoardColumn.blocked) &&
        !returned &&
        t.status.isOpen;
    final whose = [
      t.userId == meta.myId ? 'You' : t.userName,
      if (meta.departments.length > 1) t.departmentName,
    ].where((s) => s.isNotEmpty).join(' · ');
    final labels = <Widget>[
      if (working &&
          column != BoardColumn.blocked &&
          !(onStatus == null && t.status == ReportStatus.toDo))
        t.pending || onStatus == null
            ? _Label(t.status.label, dot: statusTag(t.status, theme).fg)
            : _StatusPill(task: t, onStatus: onStatus!),
      if (t.pending)
        _Label(
          t.isSubmitted ? 'Not sent yet' : 'Not saved yet',
          dot: c.warningFg,
        ),
      if (returned) _Label('Returned', dot: red.fg, strong: red.fg),
      if (due.isNotEmpty && !finished && column != BoardColumn.review)
        _Label(
          due,
          icon: Icons.event_outlined,
          strong: t.isOverdue(today)
              ? red.fg
              : t.isDueToday(today)
              ? c.warningFg
              : null,
        ),
      if (assigned.isNotEmpty) _Label(assigned, icon: Icons.person_outline),
      if (column == BoardColumn.review && !t.pending)
        _Label(sentText(t, today), icon: Icons.send_outlined),
      if ((finished || (team && column == BoardColumn.review)) &&
          counts.isNotEmpty)
        _Label(counts, icon: Icons.tag),
      if (t.commentCount > 0)
        _Label('${t.commentCount}', icon: Icons.chat_bubble_outline),
    ];
    final note = returned
        ? t.lastReviewNote
        : working && t.status == ReportStatus.blocked
        ? 'Blocked: ${t.blocker}'
        : '';
    // What the reviewer reads before deciding.
    final details = team && column == BoardColumn.review
        ? t.details.trim()
        : '';
    final decide = onApprove != null || onReturn != null;
    return Material(
      color: returned ? red.bg : c.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: returned ? red.fg.withValues(alpha: .5) : c.border,
        ),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('board-card-${t.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (onDone != null)
                    _DoneButton(task: t, onDone: onDone!)
                  else
                    Icon(
                      working ? t.status.icon : column.icon,
                      size: 14,
                      color: working
                          ? statusTag(t.status, theme).fg
                          : column.color(theme),
                    ),
                  const SizedBox(width: 6),
                  if (team && whose.isNotEmpty) ...[
                    _Initials(t.userId == meta.myId ? meta.myName : t.userName),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: team && whose.isNotEmpty
                        ? KeyedSubtree(
                            key: ValueKey('board-whose-${t.id}'),
                            child: Text(
                              whose,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12,
                                color: c.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          )
                        : Text(
                            t.ref.isEmpty ? 'New' : t.ref,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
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
                  UrgencyIcon(t.urgency),
                  ?menu,
                ],
              ),
              const SizedBox(height: 6),
              Text(
                t.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: finished ? c.textSecondary : null,
                ),
              ),
              if (details.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  details,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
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
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: returned ? red.fg : c.textSecondary,
                  ),
                ),
              ],
              if (labels.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: labels),
              ],
              if (decide) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (onReturn != null)
                      Expanded(
                        child: OutlinedButton(
                          key: ValueKey('return-${t.id}'),
                          style: dangerOutline(theme).merge(_small),
                          onPressed: busy ? null : onReturn,
                          child: const Text('Return'),
                        ),
                      ),
                    if (onReturn != null && onApprove != null)
                      const SizedBox(width: 8),
                    if (onApprove != null)
                      Expanded(
                        child: FilledButton(
                          key: ValueKey('approve-${t.id}'),
                          style: _small,
                          onPressed: busy ? null : onApprove,
                          child: const Text('Approve'),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static final _small = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

/// The circle on a card on your list: tap it and the task is done (sent
/// for review), the same as Mark done. It shows the status until hovered,
/// then a tick.
class _DoneButton extends StatefulWidget {
  const _DoneButton({required this.task, required this.onDone});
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
      message: again ? 'Send again' : 'Mark done',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: InkResponse(
          key: ValueKey('submit-${t.id}'),
          radius: 14,
          onTap: widget.onDone,
          child: SizedBox.square(
            dimension: 18,
            child: Icon(
              _hover ? Icons.check_circle : t.status.icon,
              size: 16,
              color: _hover ? c.positiveFg : statusTag(t.status, theme).fg,
            ),
          ),
        ),
      ),
    );
  }
}

/// A person's initials in a small circle, so a column of cards reads by
/// who at a glance.
class _Initials extends StatelessWidget {
  const _Initials(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    final initials = parts.isEmpty
        ? '?'
        : parts.length == 1
        ? parts.first.characters.first.toUpperCase()
        : (parts.first.characters.first + parts.last.characters.first)
              .toUpperCase();
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.neutralBg, shape: BoxShape.circle),
      child: Text(
        initials,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: c.neutralFg,
        ),
      ),
    );
  }
}

/// A small bordered label on a card: an icon or a coloured dot, and a word.
class _Label extends StatelessWidget {
  const _Label(this.text, {this.icon, this.dot, this.strong});

  final String text;
  final IconData? icon;
  final Color? dot;

  /// Text (and icon) in this colour, for what needs attention.
  final Color? strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final fg = strong ?? c.textSecondary;
    return Container(
      constraints: const BoxConstraints(maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: strong ?? c.border),
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null)
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(right: 5),
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            )
          else if (icon != null)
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
                fontSize: 12,
                color: fg,
                fontWeight: strong == null ? null : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A card's ⋯ menu: open it, send it for review or take it back, approve
/// or return it. The same moves as dragging, for the keyboard, screen
/// readers, and anyone who'd rather click.
class _CardMenu extends StatelessWidget {
  const _CardMenu({
    required this.task,
    required this.onOpen,
    this.onSend,
    this.onTakeBack,
    this.onApprove,
    this.onReturn,
  });

  final ActivityReport task;
  final VoidCallback onOpen;
  final VoidCallback? onSend;
  final VoidCallback? onTakeBack;
  final VoidCallback? onApprove;
  final VoidCallback? onReturn;

  @override
  Widget build(BuildContext context) {
    final t = task;
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          key: ValueKey('board-open-${t.id}'),
          leadingIcon: const Icon(Icons.open_in_new, size: 18),
          onPressed: onOpen,
          child: const Text('Open'),
        ),
        if (onSend != null)
          MenuItemButton(
            key: ValueKey('board-send-${t.id}'),
            leadingIcon: const Icon(Icons.send_outlined, size: 18),
            onPressed: onSend,
            child: Text(
              t.review == ReviewState.returned ? 'Send again' : 'Mark done',
            ),
          ),
        if (onTakeBack != null)
          MenuItemButton(
            key: ValueKey('board-take-back-${t.id}'),
            leadingIcon: const Icon(Icons.undo, size: 18),
            onPressed: onTakeBack,
            child: const Text('Take back'),
          ),
        if (onApprove != null)
          MenuItemButton(
            key: ValueKey('board-approve-${t.id}'),
            leadingIcon: const Icon(Icons.check, size: 18),
            onPressed: onApprove,
            child: const Text('Approve'),
          ),
        if (onReturn != null)
          MenuItemButton(
            key: ValueKey('board-return-${t.id}'),
            leadingIcon: const Icon(Icons.reply, size: 18),
            onPressed: onReturn,
            child: const Text('Return with comment…'),
          ),
      ],
      builder: (context, controller, _) => SizedBox.square(
        dimension: 24,
        child: IconButton(
          key: ValueKey('board-menu-${t.id}'),
          tooltip: 'More',
          padding: EdgeInsets.zero,
          iconSize: 16,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.more_horiz),
        ),
      ),
    );
  }
}

/// An open task's status on its card, as a small menu: To do, Doing or
/// Blocked (which asks why).
class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.task, required this.onStatus});

  final ActivityReport task;
  final ValueChanged<ReportStatus> onStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = task;
    final colors = statusTag(t.status, theme);
    return MenuAnchor(
      menuChildren: [
        for (final s in ReportStatus.working)
          MenuItemButton(
            key: ValueKey('board-status-${t.id}-${s.code}'),
            leadingIcon: Icon(s == t.status ? Icons.check : s.icon, size: 18),
            onPressed: s == t.status ? null : () => onStatus(s),
            child: Text(s == ReportStatus.blocked ? 'Blocked…' : s.label),
          ),
      ],
      builder: (context, controller, _) => Semantics(
        button: true,
        label: 'Status: ${t.status.label}. Change',
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('board-status-${t.id}'),
          borderRadius: BorderRadius.circular(Dt.rTag),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
            decoration: BoxDecoration(
              color: colors.bg,
              borderRadius: BorderRadius.circular(Dt.rTag),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t.status.label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colors.fg,
                  ),
                ),
                Icon(Icons.arrow_drop_down, size: 16, color: colors.fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [child], with a tooltip when there is something to say.
Widget _maybeTip(String? message, Widget child) =>
    message == null ? child : Tooltip(message: message, child: child);
