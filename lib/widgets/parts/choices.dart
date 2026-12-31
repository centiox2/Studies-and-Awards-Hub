import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../motion.dart';
import '../../l10n/words.dart';

/// Two to four short ways to look at the same thing (Day, Week, Month), on
/// a grey track with the chosen one raised. More than four: a select.
class AppSegments<T> extends StatelessWidget {
  const AppSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });

  /// (value, label, key) for each option.
  final List<(T, String, Key?)> options;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Share the whole width between the options.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final sizes = context.sizes;
    final dark = theme.brightness == Brightness.dark;
    final raised = dark ? c.borderStrong : c.surface;
    final inset = sizes.isTouch ? 4.0 : 2.0;
    final radius = BorderRadius.circular(sizes.radius - inset);
    Widget option(T value, String label, Key? key) {
      final on = value == selected;
      // The chosen one moves at once: no press ripple or highlight is left
      // fading on the one before.
      return Semantics(
        selected: on,
        button: true,
        child: AnimatedContainer(
          key: key,
          duration: Motion.of(context, Motion.press),
          curve: Motion.curve,
          decoration: BoxDecoration(
            color: on ? raised : raised.withValues(alpha: 0),
            borderRadius: radius,
            boxShadow: on ? c.shadowCard : const [],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: radius,
              highlightColor: Colors.transparent,
              hoverColor: on ? Colors.transparent : c.hover,
              onTap: () => onChanged(value),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: sizes.control - 2 * inset,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: TrText(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (sizes.isTouch ? AppText.buttonTouch : AppText.label)
                              .copyWith(color: on ? c.text : c.textMuted),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Its parts stay side by side: past this size their words would be cut.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Container(
        padding: EdgeInsets.all(inset),
        decoration: BoxDecoration(
          color: c.neutralBg,
          borderRadius: BorderRadius.circular(sizes.radius),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            for (final (value, label, key) in options)
              if (expand)
                Expanded(child: option(value, label, key))
              else
                Flexible(child: option(value, label, key)),
          ],
        ),
      ),
    );
  }
}

/// A quick filter above a list; pressing it applies it at once. The chosen
/// one has a strong edge and word, so it doesn't rely on colour.
class AppChip extends StatelessWidget {
  const AppChip(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
    this.count,
    this.leading,
    this.onClear,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  /// How many it would leave, after the word.
  final int? count;
  final Widget? leading;

  /// It holds a value ("Due: this week"): a cross that takes it off.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final tap = onTap;
    return RawChip(
      // Windows would make it lower than the controls beside it.
      visualDensity: VisualDensity.standard,
      avatar: leading,
      showCheckmark: false,
      selected: selected,
      label: count == null
          ? TrText(label)
          : Text.rich(
              TextSpan(
                text: tr(label),
                children: [
                  TextSpan(
                    text: '  $count',
                    style: Dt.tab(TextStyle(color: c.textMuted)),
                  ),
                ],
              ),
            ),
      onSelected: tap == null ? null : (_) => tap(),
      isEnabled: tap != null,
      deleteIcon: const Icon(AppIcons.close, size: 16),
      deleteButtonTooltipMessage: tr('Clear'),
      onDeleted: onClear,
    );
  }
}

/// How a tick looks: square chooses (rows, options in a form), round
/// finishes a task or a step.
enum TickShape { square, round }

/// The tick by itself, for a row that is pressed as a whole.
class TickMark extends StatelessWidget {
  const TickMark({
    super.key,
    required this.on,
    this.shape = TickShape.square,
    this.enabled = true,
  });

  final bool on;
  final TickShape shape;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final size = context.sizes.tick;
    final filled = on && enabled;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.press),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled
            ? c.accent
            : enabled
            ? c.sunk
            : c.neutralBg,
        border: Border.all(
          color: filled
              ? c.accent
              : enabled
              ? c.control
              : c.borderStrong,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(
          shape == TickShape.round ? size / 2 : Dt.rTag,
        ),
      ),
      child: on
          ? Icon(
              AppIcons.chosen,
              size: size - 5,
              color: enabled ? c.onAccent : c.textMuted,
            )
          : null,
    );
  }
}

/// A tick with its words; the whole line can be pressed.
class TickLine extends StatelessWidget {
  const TickLine(
    this.label, {
    super.key,
    required this.on,
    required this.onChanged,
    this.shape = TickShape.square,
  });

  final String label;
  final bool on;
  final ValueChanged<bool>? onChanged;
  final TickShape shape;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final change = onChanged;
    final sizes = context.sizes;
    return MergeSemantics(
      child: Semantics(
        checked: on,
        enabled: change != null,
        child: InkWell(
          onTap: change == null ? null : () => change(!on),
          borderRadius: BorderRadius.circular(sizes.smallRadius),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: sizes.isTouch ? 48 : 28),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TickMark(on: on, shape: shape, enabled: change != null),
                SizedBox(width: sizes.isTouch ? 12 : 8),
                Flexible(
                  child: TrText(
                    label,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: change == null ? c.textMuted : null),
                  ),
                ),
                const SizedBox(width: Dt.s4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
