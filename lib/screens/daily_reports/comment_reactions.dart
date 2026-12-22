import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';

/// [comment] with [me]'s [emoji] added, or taken back if it was there
/// (shown at once while the online database is asked).
ReportComment toggledReaction(ReportComment comment, String emoji, int me) {
  final had = comment.reacted(emoji, me);
  final out = <CommentReaction>[];
  var found = false;
  for (final r in comment.reactions) {
    if (r.emoji != emoji) {
      out.add(r);
      continue;
    }
    found = true;
    final keep = [
      for (final (i, id) in r.userIds.indexed)
        if (id != me) (id, i < r.names.length ? r.names[i] : ''),
    ];
    final ids = [for (final k in keep) k.$1, if (!had) me];
    if (ids.isEmpty) continue;
    out.add(
      CommentReaction(
        emoji: emoji,
        userIds: ids,
        names: [for (final k in keep) k.$2, if (!had) ''],
      ),
    );
  }
  if (!found && !had) {
    out.add(CommentReaction(emoji: emoji, userIds: [me], names: const ['']));
  }
  out.sort(
    (a, b) => CommentReaction.set
        .indexOf(a.emoji)
        .compareTo(CommentReaction.set.indexOf(b.emoji)),
  );
  return ReportComment(
    id: comment.id,
    body: comment.body,
    createdAt: comment.createdAt,
    kind: comment.kind,
    userId: comment.userId,
    userName: comment.userName,
    parentId: comment.parentId,
    reactions: out,
  );
}

/// "You, Grace and Brian": who reacted, "you" first.
String reactedBy(CommentReaction r, ReportsMeta meta) {
  final names = <String>[];
  for (final (i, id) in r.userIds.indexed) {
    if (id == meta.myId) continue;
    final given = i < r.names.length ? r.names[i].trim() : '';
    final name = given.isNotEmpty ? given : meta.nameOf(id);
    names.add(name.isEmpty ? 'Someone' : name);
  }
  if (r.userIds.contains(meta.myId)) names.insert(0, 'You');
  if (names.length < 2) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// A comment's reactions as small pills (emoji and count, yours outlined;
/// who reacted on hover or a long press), then a button to add one, and
/// Reply when it can be answered.
class ReactionBar extends StatelessWidget {
  const ReactionBar({
    super.key,
    required this.comment,
    required this.meta,
    required this.onToggle,
    this.onReply,
    this.alignEnd = false,
  });

  final ReportComment comment;
  final ReportsMeta meta;
  final void Function(String emoji) onToggle;

  /// Null: no Reply (a reply, or a task that can't be commented on).
  final VoidCallback? onReply;

  /// Under your own bubble, on the right.
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final id = comment.id;
    final small = theme.textTheme.labelMedium?.copyWith(
      color: c.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Wrap(
      alignment: alignEnd ? WrapAlignment.end : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final r in comment.reactions)
          Tooltip(
            message: reactedBy(r, meta),
            triggerMode: TooltipTriggerMode.longPress,
            child: _Pill(
              key: ValueKey('reaction-$id-${r.emoji}'),
              mine: r.userIds.contains(meta.myId),
              onTap: () => onToggle(r.emoji),
              child: Text(
                '${r.emoji} ${r.count}',
                style: small?.copyWith(fontSize: 12.5),
              ),
            ),
          ),
        _AddReaction(
          key: ValueKey('react-$id'),
          comment: comment,
          me: meta.myId,
          onPick: onToggle,
        ),
        if (onReply != null)
          TextButton(
            key: ValueKey('reply-$id'),
            style: TextButton.styleFrom(
              foregroundColor: c.textMuted,
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: onReply,
            child: const Text('Reply'),
          ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.mine,
    required this.onTap,
    required this.child,
  });

  final bool mine;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Material(
      color: mine ? c.selectedBg : c.chrome,
      shape: StadiumBorder(
        side: BorderSide(
          color: mine ? c.text.withValues(alpha: .45) : c.borderSubtle,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: child,
        ),
      ),
    );
  }
}

/// The smiley button: the six reactions to pick from.
class _AddReaction extends StatefulWidget {
  const _AddReaction({
    super.key,
    required this.comment,
    required this.me,
    required this.onPick,
  });

  final ReportComment comment;
  final int me;
  final void Function(String emoji) onPick;

  @override
  State<_AddReaction> createState() => _AddReactionState();
}

class _AddReactionState extends State<_AddReaction> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final comment = widget.comment;
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in CommentReaction.set)
                Padding(
                  padding: const EdgeInsets.all(2),
                  child: Material(
                    color: comment.reacted(e, widget.me)
                        ? c.selectedBg
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    child: InkWell(
                      key: ValueKey('react-${comment.id}-$e'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () {
                        _menu.close();
                        widget.onPick(e);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(e, style: const TextStyle(fontSize: 20)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'React',
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 30, height: 28),
        padding: EdgeInsets.zero,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: Icon(Icons.add_reaction_outlined, size: 16, color: c.textMuted),
      ),
    );
  }
}
