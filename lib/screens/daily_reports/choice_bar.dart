import 'dart:math';

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../widgets/motion.dart';

/// One of a few, side by side on a grey track with the chosen one raised.
/// They share the width evenly when they fit, by their words when only that
/// fits, else two in a row.
class ChoiceBar<T> extends StatelessWidget {
  const ChoiceBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.again,
    this.short = const {},
  });

  final List<({T value, String label, Key key, Widget? lead})> options;
  final T selected;

  /// Null: can't be changed now.
  final ValueChanged<T>? onChanged;

  /// Whether pressing the chosen one says so too (no: nothing happens).
  final bool Function(T value)? again;

  /// Fewer words for an option, for when two in a row don't fit whole.
  final Map<T, String> short;

  static const _gap = 7.0;
  static const _side = 10.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final style = theme.textTheme.labelMedium!;
    // Lighter than the track in the dark too.
    final raised = theme.brightness == Brightness.dark
        ? Color.alphaBlend(c.text.withValues(alpha: .16), c.surface)
        : c.surface;
    final scaler = MediaQuery.textScalerOf(context);

    /// How wide an option's words (and mark) are, at their boldest.
    double natural(({T value, String label, Key key, Widget? lead}) o) {
      final text = TextPainter(
        text: TextSpan(
          text: o.label,
          style: style.copyWith(fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = text.width.ceilToDouble() + 1;
      text.dispose();
      return w + _side * 2 + (o.lead == null ? 0 : 13 + _gap);
    }

    Widget option(
      ({T value, String label, Key key, Widget? lead}) o, [
      String? words,
    ]) {
      final on = o.value == selected;
      return Semantics(
        selected: on,
        inMutuallyExclusiveGroup: true,
        button: true,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          curve: Motion.curve,
          decoration: BoxDecoration(
            color: on ? raised : raised.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(Dt.rSm),
            boxShadow: on
                ? [
                    BoxShadow(
                      color: theme.colorScheme.shadow.withValues(
                        alpha: theme.brightness == Brightness.dark ? .35 : .14,
                      ),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : const [],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: o.key,
              borderRadius: BorderRadius.circular(Dt.rSm),
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              hoverColor: on
                  ? Colors.transparent
                  : c.text.withValues(alpha: .05),
              onTap:
                  onChanged == null || (on && !(again?.call(o.value) ?? false))
                  ? null
                  : () => onChanged!(o.value),
              child: Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(
                  horizontal: _side - 1,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (o.lead case final lead?) ...[
                      lead,
                      const SizedBox(width: _gap),
                    ],
                    Flexible(
                      child: Text(
                        words ?? o.label,
                        semanticsLabel: words == null ? null : o.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(
                          fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                          color: on ? c.text : c.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.track.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final widths = [for (final o in options) natural(o)];
          final sum = widths.fold(0.0, (a, b) => a + b);
          final even = widths.reduce(max) * options.length <= box.maxWidth;
          if (even || sum <= box.maxWidth) {
            final spare = (box.maxWidth - sum) / options.length;
            return Row(
              children: [
                for (final (i, o) in options.indexed)
                  if (even)
                    Expanded(child: option(o))
                  else
                    SizedBox(width: widths[i] + spare, child: option(o)),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < options.length; i += 2)
                Row(
                  children: [
                    for (final o in options.skip(i).take(2))
                      Expanded(
                        child: option(
                          o,
                          natural(o) > box.maxWidth / 2 ? short[o.value] : null,
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
