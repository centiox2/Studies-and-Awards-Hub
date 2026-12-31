import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';

/// A field with its label above it, where it stays readable after typing.
/// [child] is one control, without a label of its own.
class AppField extends StatelessWidget {
  const AppField(
    this.label, {
    super.key,
    required this.child,
    this.optional = false,
    this.hint,
    this.error,
  });

  final String label;

  /// Marked in the label: what may be left out is said, not what's needed.
  final bool optional;

  /// Under the field ("With the country code"), until there's an [error].
  final String? hint;

  /// What's wrong and how to put it right.
  final String? error;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final wrong = error;
    final under = wrong ?? hint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Read out with the field itself, below.
        ExcludeSemantics(
          child: Text.rich(
            TextSpan(
              text: tr(label),
              children: [
                if (optional)
                  TextSpan(
                    text: ' (optional)',
                    style: TextStyle(
                      color: c.textMuted,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
              ],
            ),
            style: theme.textTheme.labelMedium?.copyWith(
              color: c.textSecondary,
            ),
          ),
        ),
        const SizedBox(height: Dt.s6),
        Semantics(label: optional ? '$label, optional' : label, child: child),
        if (under != null) ...[
          const SizedBox(height: Dt.s6),
          Semantics(
            liveRegion: wrong != null,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (wrong != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(AppIcons.problem, size: 14, color: c.red.fg),
                  ),
                  const SizedBox(width: Dt.s4),
                ],
                Expanded(
                  child: TrText(
                    under,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: wrong == null ? null : c.red.fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A line (or, with [lines], a box) to type in, with its label above.
class AppTextField extends StatelessWidget {
  const AppTextField(
    this.label, {
    super.key,
    required this.controller,
    this.optional = false,
    this.example,
    this.hint,
    this.error,
    this.whyLocked,
    this.icon,
    this.before,
    this.numbers = false,
    this.lines = 1,
    this.keyboard,
    this.action,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final bool optional;

  /// Shown faintly while it's empty.
  final String? example;
  final String? hint;
  final String? error;

  /// It can't be changed, and why: a lock, and the reason under it.
  final String? whyLocked;
  final IconData? icon;

  /// Words before what's typed ("KSh").
  final String? before;

  /// An amount: to the right, in figures that line up.
  final bool numbers;
  final int lines;
  final TextInputType? keyboard;
  final TextInputAction? action;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final sizes = context.sizes;
    final locked = whyLocked != null;
    final style = (sizes.isTouch ? AppText.fieldTouch : AppText.field).copyWith(
      color: locked ? c.textMuted : c.text,
    );
    // The red edge of a mistake; its words are under the field.
    final edges = theme.inputDecorationTheme;
    final wrong = error != null;
    final prefix = icon != null
        ? Icon(icon, size: sizes.icon)
        : before != null
        ? Padding(
            padding: EdgeInsetsDirectional.only(
              start: sizes.isTouch ? 16 : 12,
              end: 8,
            ),
            child: Center(
              widthFactor: 1,
              child: Text(before!, style: style.copyWith(color: c.textMuted)),
            ),
          )
        : null;
    return AppField(
      label,
      optional: optional,
      hint: whyLocked ?? hint,
      error: error,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        enabled: !locked,
        style: numbers ? Dt.tab(style) : style,
        textAlign: numbers ? TextAlign.end : TextAlign.start,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 6,
        keyboardType: keyboard,
        textInputAction: action,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          hintText: example,
          fillColor: locked ? c.neutralBg : null,
          enabledBorder: wrong ? edges.errorBorder : null,
          focusedBorder: wrong ? edges.focusedErrorBorder : null,
          prefixIcon: prefix,
          suffixIcon: locked ? Icon(AppIcons.locked, size: sizes.icon) : null,
        ),
      ),
    );
  }
}
