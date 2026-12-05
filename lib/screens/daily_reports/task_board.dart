import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import 'report_ui.dart';

/// The columns of the board, left to right: where a task is in its day.
enum BoardColumn {
  toDo('To do', Icons.radio_button_unchecked),
  doing('Doing', Icons.timelapse),
  blocked('Blocked', Icons.block),
  review('In review', Icons.hourglass_top),
  approved('Approved', Icons.check_circle);

  const BoardColumn(this.label, this.icon);
  final String label;
  final IconData icon;

  /// The status a task gets when dropped here (null: not a status column).
  ReportStatus? get status => switch (this) {
    toDo => ReportStatus.toDo,
    doing => ReportStatus.inProgress,
    blocked => ReportStatus.blocked,
    review || approved => null,
  };

  Color color(ThemeData theme) {
    final c = Clarity.of(theme);
    return switch (this) {
      toDo => c.textMuted,
      doing => c.accent,
      blocked => c.negativeFg,
      review => c.warningFg,
      approved => c.positiveFg,
    };
  }
}

/// Which column [t] is in: returned work is back on the to-do list;
/// work sent for review is "In review"; approved work, "Approved".
BoardColumn boardColumnOf(ActivityReport t) {
  if (t.review == ReviewState.returned) return BoardColumn.toDo;
  if (t.review == ReviewState.approved) return BoardColumn.approved;
  if (t.isSubmitted) return BoardColumn.review;
  return switch (t.status) {
    ReportStatus.toDo => BoardColumn.toDo,
    ReportStatus.inProgress => BoardColumn.doing,
    ReportStatus.blocked => BoardColumn.blocked,
    ReportStatus.done => BoardColumn.review,
  };
}

/// Whether [t] may be dragged to [to]. Open work moves between the
/// working columns, and any of it can be sent for review; returned work
/// only goes back for review; approving is the reviewer's.
bool canMoveOnBoard(ActivityReport t, BoardColumn to) {
  if (t.pending) return false;
  final from = boardColumnOf(t);
  if (from == to) return false;
  if (from == BoardColumn.review || from == BoardColumn.approved) {
    return false;
  }
  if (t.review == ReviewState.returned) return to == BoardColumn.review;
  return to != BoardColumn.approved;
}

/// Your tasks as a board: a column per stage with its count, each task a
/// card with its number, urgency, title and labels (due date, who
/// assigned it, comments). Drag a card to another column to change its
/// status, or onto "In review" to send it.
class TaskBoard extends StatefulWidget {
  const TaskBoard({
    super.key,
    required this.columns,
    required this.meta,
    required this.onOpen,
    required this.onMove,
    required this.onAdd,
    this.onTakeBack,
  });

  final Map<BoardColumn, List<ActivityReport>> columns;
  final ReportsMeta meta;
  final ValueChanged<ActivityReport> onOpen;
  final void Function(ActivityReport task, BoardColumn to) onMove;
  final VoidCallback onAdd;

  /// Takes work sent for review back onto the list.
  final ValueChanged<ActivityReport>? onTakeBack;

  /// Narrower than this, the columns scroll sideways instead of shrinking.
  static const columnMin = 228.0;

  @override
  State<TaskBoard> createState() => _TaskBoardState();
}

class _TaskBoardState extends State<TaskBoard> {
  /// Sideways, when the columns don't fit: with a scrollbar a mouse can
  /// drag (a wheel only scrolls the page down).
  final _sideways = ScrollController();

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final columns = widget.columns;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final n = BoardColumn.values.length;
        final fits = (box.maxWidth - gap * (n - 1)) / n >= TaskBoard.columnMin;
        final width = fits
            ? (box.maxWidth - gap * (n - 1)) / n
            : TaskBoard.columnMin;
        final row = IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final col in BoardColumn.values) ...[
                if (col != BoardColumn.values.first) const SizedBox(width: gap),
                SizedBox(
                  width: width,
                  child: _Column(
                    column: col,
                    tasks: columns[col] ?? const [],
                    meta: widget.meta,
                    cardWidth: width - 16,
                    onOpen: widget.onOpen,
                    onMove: widget.onMove,
                    onTakeBack: widget.onTakeBack,
                    onAdd: col == BoardColumn.toDo ? widget.onAdd : null,
                  ),
                ),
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
    required this.tasks,
    required this.meta,
    required this.cardWidth,
    required this.onOpen,
    required this.onMove,
    this.onTakeBack,
    this.onAdd,
  });

  final BoardColumn column;
  final List<ActivityReport> tasks;
  final ReportsMeta meta;
  final double cardWidth;
  final ValueChanged<ActivityReport> onOpen;
  final void Function(ActivityReport task, BoardColumn to) onMove;
  final ValueChanged<ActivityReport>? onTakeBack;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final title = theme.textTheme.titleSmall?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );
    return DragTarget<ActivityReport>(
      onWillAcceptWithDetails: (d) => canMoveOnBoard(d.data, column),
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
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 0, 8),
                  // The same height with or without the + button.
                  child: SizedBox(
                    height: 32,
                    child: Row(
                      children: [
                        Icon(column.icon, size: 16, color: column.color(theme)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            column.label,
                            style: title,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _Count(
                          tasks.length,
                          key: ValueKey('board-count-${column.name}'),
                        ),
                        const Spacer(),
                        if (onAdd != null)
                          IconButton(
                            key: const ValueKey('board-add'),
                            tooltip: 'Add a task',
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
              if (column == BoardColumn.approved)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                  child: Text(
                    'Last 7 days',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              for (final t in tasks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _draggable(
                    t,
                    _Card(
                      task: t,
                      column: column,
                      meta: meta,
                      onTap: () => onOpen(t),
                      menu: _CardMenu(
                        task: t,
                        onOpen: () => onOpen(t),
                        onMove: (to) => onMove(t, to),
                        onTakeBack: onTakeBack == null
                            ? null
                            : () => onTakeBack!(t),
                      ),
                    ),
                  ),
                ),
              if (tasks.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                  child: Text(
                    switch (column) {
                      BoardColumn.toDo => 'Nothing to do.',
                      BoardColumn.doing => 'Drag a task here when you start.',
                      BoardColumn.blocked => 'Nothing blocked.',
                      BoardColumn.review =>
                        'Drag finished work here to send '
                            'it for review.',
                      BoardColumn.approved =>
                        'Nothing approved in the last 7 days.',
                    },
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              if (onAdd != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('board-new-task'),
                    onPressed: onAdd,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('New task'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// Open work can be picked up and moved; a long press on touch screens,
  /// so a swipe still scrolls the page.
  Widget _draggable(ActivityReport t, Widget card) {
    if (t.pending ||
        column == BoardColumn.review ||
        column == BoardColumn.approved) {
      return card;
    }
    final feedback = Material(
      color: Colors.transparent,
      child: SizedBox(
        width: cardWidth,
        child: Opacity(opacity: .9, child: card),
      ),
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
    required this.meta,
    required this.onTap,
    this.menu,
  });

  final ActivityReport task;
  final BoardColumn column;
  final ReportsMeta meta;
  final VoidCallback onTap;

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
    final assigned = !t.isAssigned || t.assignedBy == meta.myId
        ? ''
        : t.assignedByName.isEmpty
        ? 'A manager'
        : t.assignedByName;
    final dept = meta.department(t.departmentId);
    final counts = countsText(t, dept);
    final labels = <Widget>[
      if (t.pending)
        _Label(
          t.isSubmitted ? 'Not sent yet' : 'Not saved yet',
          dot: c.warningFg,
        ),
      if (returned) _Label('Returned', dot: red.fg, strong: red.fg),
      if (due.isNotEmpty)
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
      if (finished && counts.isNotEmpty) _Label(counts, icon: Icons.tag),
      if (t.commentCount > 0)
        _Label('${t.commentCount}', icon: Icons.chat_bubble_outline),
    ];
    final note = returned
        ? t.lastReviewNote
        : t.status == ReportStatus.blocked && column == BoardColumn.blocked
        ? t.blocker
        : '';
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
                  Icon(column.icon, size: 14, color: column.color(theme)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      t.ref.isEmpty ? 'New' : t.ref,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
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
            ],
          ),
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

/// A card's ⋯ menu: open it, move it to another column, send it for
/// review or take it back. The same moves as dragging, for the keyboard,
/// screen readers, and anyone who'd rather click.
class _CardMenu extends StatelessWidget {
  const _CardMenu({
    required this.task,
    required this.onOpen,
    required this.onMove,
    this.onTakeBack,
  });

  final ActivityReport task;
  final VoidCallback onOpen;
  final ValueChanged<BoardColumn> onMove;
  final VoidCallback? onTakeBack;

  @override
  Widget build(BuildContext context) {
    final t = task;
    final moves = [
      for (final to in const [
        BoardColumn.toDo,
        BoardColumn.doing,
        BoardColumn.blocked,
      ])
        if (canMoveOnBoard(t, to)) to,
    ];
    final send = canMoveOnBoard(t, BoardColumn.review);
    final takeBack =
        onTakeBack != null &&
        !t.pending &&
        t.isSaved &&
        t.review == ReviewState.submitted;
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          key: ValueKey('board-open-${t.id}'),
          leadingIcon: const Icon(Icons.open_in_new, size: 18),
          onPressed: onOpen,
          child: const Text('Open'),
        ),
        for (final to in moves)
          MenuItemButton(
            key: ValueKey('board-move-${t.id}-${to.name}'),
            leadingIcon: Icon(to.icon, size: 18),
            onPressed: () => onMove(to),
            child: Text(
              to == BoardColumn.blocked
                  ? 'Move to Blocked…'
                  : 'Move to ${to.label}',
            ),
          ),
        if (send)
          MenuItemButton(
            key: ValueKey('board-send-${t.id}'),
            leadingIcon: const Icon(Icons.send_outlined, size: 18),
            onPressed: () => onMove(BoardColumn.review),
            child: Text(
              t.review == ReviewState.returned ? 'Send again' : 'Mark done',
            ),
          ),
        if (takeBack)
          MenuItemButton(
            key: ValueKey('board-take-back-${t.id}'),
            leadingIcon: const Icon(Icons.undo, size: 18),
            onPressed: onTakeBack,
            child: const Text('Take back'),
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
