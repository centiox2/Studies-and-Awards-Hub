import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import 'buttons.dart';
import '../../l10n/words.dart';

/// One thing in a list. In order: a tick, a person or icon, the title with
/// a line under it, then urgency, status or date, then "more". Pressing it
/// opens the thing; what's in it acts without opening.
class AppListRow extends StatefulWidget {
  const AppListRow({
    super.key,
    required this.title,
    this.second,
    this.leading,
    this.trailing = const [],
    this.button,
    this.actions = const [],
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.padding,
  });

  final String title;

  /// The line under the title.
  final String? second;
  final Widget? leading;

  /// The facts at the end. On a phone and with large text they go under
  /// the title, which would have no room beside them.
  final List<Widget> trailing;

  /// The one thing to do with it ("Done"), always there at the end, also on
  /// a phone.
  final Widget? button;

  /// Buttons that wait for the pointer or the keyboard. On a touch screen
  /// they always show, so give one ("more") there.
  final List<Widget> actions;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? padding;

  @override
  State<AppListRow> createState() => _AppListRowState();
}

class _AppListRowState extends State<AppListRow> {
  bool _over = false;
  bool _within = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final sizes = context.sizes;
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    final under = large || MediaQuery.sizeOf(context).width < 600;
    final second = widget.second;
    final facts = [
      for (final t in widget.trailing) ...[const SizedBox(width: Dt.s12), t],
    ];
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.title,
          maxLines: large ? 3 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        if (second != null && second.isNotEmpty)
          Text(
            second,
            maxLines: large ? 3 : 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        if (under && widget.trailing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Dt.s4),
            child: Wrap(
              spacing: Dt.s12,
              runSpacing: Dt.s4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: widget.trailing,
            ),
          ),
      ],
    );
    final shown = sizes.isTouch || _over || _within;
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) => setState(() => _within = f),
        child: Semantics(
          selected: widget.selected,
          child: Material(
            color: widget.selected ? c.selectedBg : Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: sizes.listRow),
                child: Padding(
                  padding:
                      widget.padding ??
                      EdgeInsets.symmetric(
                        horizontal: sizes.isTouch ? 16 : 20,
                        vertical: Dt.s8,
                      ),
                  child: Row(
                    children: [
                      if (widget.leading != null) ...[
                        widget.leading!,
                        const SizedBox(width: Dt.s12),
                      ],
                      Expanded(child: words),
                      if (!under) ...facts,
                      if (widget.button case final button?) ...[
                        const SizedBox(width: Dt.s12),
                        button,
                      ],
                      if (widget.actions.isNotEmpty)
                        // Keeps its place, so nothing moves under the
                        // pointer, and stays reachable by keyboard.
                        Opacity(
                          opacity: shown ? 1 : 0,
                          alwaysIncludeSemantics: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(width: Dt.s8),
                              ...widget.actions,
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rows in one card, with a soft line between them.
class AppRows extends StatelessWidget {
  const AppRows({super.key, required this.children, this.edge = true});

  final List<Widget> children;

  /// False on a phone, where rows run edge to edge without a card, and
  /// inside a card that already has an edge.
  final bool edge;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, row) in children.indexed) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: c.borderSubtle),
          row,
        ],
      ],
    );
    if (!edge) return Material(type: MaterialType.transparency, child: rows);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
        boxShadow: c.shadowCard,
      ),
      child: Material(type: MaterialType.transparency, child: rows),
    );
  }
}

/// A group's name over its rows, with how many there are.
class GroupHeading extends StatelessWidget {
  const GroupHeading(
    this.text, {
    super.key,
    this.count,
    this.action,
    this.typed = false,
  });

  final String text;

  /// Somebody wrote it (a poll's answer): it isn't translated.
  final bool typed;
  final int? count;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Row(
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: TrText(
              text,
              typed: typed,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: Dt.s8),
          Text(
            '$count',
            style: Dt.tab(theme.textTheme.bodySmall!)
                .copyWith(color: c.textMuted),
          ),
        ],
        if (action != null) ...[const Spacer(), action!],
      ],
    );
  }
}

/// While several are chosen: how many, what can be done with them, and
/// Clear. It floats at the bottom of lists, tables and boards alike.
class ChosenBar extends StatelessWidget {
  const ChosenBar({
    super.key,
    required this.count,
    required this.actions,
    required this.onClear,
  });

  final int count;

  /// Quiet buttons ([AppButton], [ButtonKind.quiet]).
  final List<Widget> actions;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    final chosen = Semantics(
      liveRegion: true,
      child: Text(
        '$count chosen',
        style: Dt.tab(Theme.of(context).textTheme.titleSmall!),
      ),
    );
    final clear = AppIconButton(
      AppIcons.close,
      name: 'Clear',
      shortcut: 'Esc',
      onPressed: onClear,
    );
    return LayoutBuilder(
      builder: (context, box) => DecoratedBox(
        decoration: BoxDecoration(
          color: c.surfaceRaised,
          borderRadius: BorderRadius.circular(Dt.rMd),
          boxShadow: c.shadowFloat,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
            child: large || box.maxWidth < 480
                // The buttons on a line of their own.
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: chosen),
                          clear,
                        ],
                      ),
                      Wrap(children: actions),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      chosen,
                      const SizedBox(width: Dt.s8),
                      Flexible(child: Wrap(children: actions)),
                      const SizedBox(width: Dt.s4),
                      clear,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
