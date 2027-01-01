import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import 'logo_loading.dart';
import 'tags.dart';
import '../../l10n/words.dart';

/// A button of the design system. How strong it looks says how much it
/// matters ([ButtonKind]); a page or window has one [ButtonKind.main].
class AppButton extends StatelessWidget {
  const AppButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = ButtonKind.second,
    this.size = ButtonSize.regular,
    this.icon,
    this.opensList = false,
    this.shortcut,
    this.working = false,
    this.whyOff,
    this.wide = false,
    this.focusNode,
    this.autofocus = false,
  });

  /// What it does: "Save changes", "Delete task".
  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;
  final ButtonSize size;
  final IconData? icon;

  /// An arrow after the word: it opens a list.
  final bool opensList;

  /// "Ctrl K", after the word (left out where there's no keyboard).
  final String? shortcut;

  /// Busy with what was pressed: a spinner in place of the words, the same
  /// width, and it can't be pressed again.
  final bool working;

  /// Why it can't be pressed, as a tooltip while [onPressed] is null.
  final String? whyOff;

  /// The whole width (the main button of a phone page).
  final bool wide;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final sizes = context.sizes;
    final iconSize = size == ButtonSize.small ? 16.0 : sizes.icon;
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    Widget child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: iconSize),
          const SizedBox(width: Dt.s6),
        ],
        Flexible(
          child: TrText(
            label,
            maxLines: large ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
        if (shortcut != null && !sizes.isTouch) ...[
          const SizedBox(width: Dt.s8),
          KeyMark(shortcut!),
        ],
        if (opensList) ...[
          const SizedBox(width: Dt.s4),
          Icon(AppIcons.opensList, size: iconSize),
        ],
      ],
    );
    if (working) child = WorkingWords(true, child);
    final button = TextButton(
      onPressed: working ? null : onPressed,
      focusNode: focusNode,
      autofocus: autofocus,
      style: buttonStyle(context.clarity, sizes, kind, size: size),
      child: child,
    );
    final sized = wide
        ? SizedBox(width: double.infinity, child: button)
        : button;
    final why = onPressed == null && !working ? whyOff : null;
    return why == null ? sized : Tooltip(message: why, child: sized);
  }
}

/// A button's words, or a spinner in their place while it's [working]: as
/// wide as before, so nothing beside it moves. (An [AppButton] has it.)
class WorkingWords extends StatelessWidget {
  const WorkingWords(this.working, this.words, {super.key});

  final bool working;
  final Widget words;

  @override
  Widget build(BuildContext context) => !working
      ? words
      : Stack(
          alignment: Alignment.center,
          children: [
            // Still read out, and still as wide.
            Opacity(opacity: 0, alwaysIncludeSemantics: true, child: words),
            LogoLoading(
              size: 14,
              color: IconTheme.of(context).color,
              label: 'Working',
            ),
          ],
        );
}

/// An action people know from its picture. Always with its name, as a
/// tooltip and read out.
class AppIconButton extends StatelessWidget {
  const AppIconButton(
    this.icon, {
    super.key,
    required this.name,
    required this.onPressed,
    this.shortcut,
    this.on = false,
    this.count = 0,
    this.small = false,
  });

  final IconData icon;
  final String name;
  final VoidCallback? onPressed;
  final String? shortcut;

  /// Switched on (a filter in use).
  final bool on;

  /// New for this person: unread notifications or messages.
  final int count;

  /// In a row or a card's heading.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final sizes = context.sizes;
    final c = context.clarity;
    final side = small && !sizes.isTouch ? sizes.small : sizes.control;
    final button = IconButton(
      tooltip: [tr(name), if (count > 0) '$count new', ?shortcut].join(', '),
      onPressed: onPressed,
      isSelected: on ? true : null,
      visualDensity: VisualDensity.standard,
      constraints: BoxConstraints.tightFor(width: side, height: side),
      padding: EdgeInsets.zero,
      iconSize: small && !sizes.isTouch ? 16 : sizes.iconButton,
      style: ButtonStyle(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              small ? sizes.smallRadius : sizes.radius,
            ),
          ),
        ),
      ),
      icon: Icon(icon),
    );
    if (count <= 0) return button;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        button,
        PositionedDirectional(
          top: sizes.isTouch ? 6 : 0,
          end: sizes.isTouch ? 6 : 0,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(Dt.rPill),
              ),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: ExcludeSemantics(
                  // Bigger, it would cover the icon it's on.
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.2,
                    child: CountBadge(count, forYou: true, small: true),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A phone page's main action, floating at the bottom right. It keeps its
/// word, because people find a button with a word faster.
class FloatingAction extends StatelessWidget {
  const FloatingAction(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon = AppIcons.add,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final radius = BorderRadius.circular(Dt.rLg);
    return Semantics(
      button: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: c.shadowFloat,
        ),
        child: Material(
          color: c.accent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 52,
                minWidth: 52,
                maxWidth: MediaQuery.sizeOf(context).width - 32,
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 20, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 24, color: c.onAccent),
                    const SizedBox(width: Dt.s8),
                    Flexible(
                      child: TrText(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.title.copyWith(color: c.onAccent),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A keyboard shortcut as a small key, in the colour of the words round it.
class KeyMark extends StatelessWidget {
  const KeyMark(this.keys, {super.key});

  final String keys;

  @override
  Widget build(BuildContext context) {
    final color =
        DefaultTextStyle.of(context).style.color ?? context.clarity.textMuted;
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(Dt.rTag),
        ),
        child: Text(
          keys,
          style: AppText.smallest.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ),
    );
  }
}
