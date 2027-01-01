import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;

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
                    text: ' (${tr('optional')})',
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
        Semantics(
          label: optional ? '${tr(label)}, optional' : tr(label),
          child: child,
        ),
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

/// A button in the same row as [AppField]s: it stands level with the boxes,
/// not with the labels above them, at any text size.
class BesideFields extends StatelessWidget {
  const BesideFields({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      // As tall as a label.
      ExcludeSemantics(
        child: Text('', style: Theme.of(context).textTheme.labelMedium),
      ),
      const SizedBox(height: Dt.s6),
      child,
    ],
  );
}

/// Something chosen in a window of its own (a day): it looks like the fields
/// beside it, and a press opens the window.
class AppPickField extends StatelessWidget {
  const AppPickField(
    this.label, {
    super.key,
    required this.value,
    required this.example,
    required this.icon,
    required this.onPressed,
    this.error,
    this.whyLocked,
  });

  final String label;

  /// What's chosen, or null.
  final String? value;

  /// Shown faintly until something is.
  final String example;
  final IconData icon;

  /// Null: it can't be changed ([whyLocked] says why).
  final VoidCallback? onPressed;
  final String? error;
  final String? whyLocked;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final sizes = context.sizes;
    final edges = Theme.of(context).inputDecorationTheme;
    final chosen = value;
    final locked = onPressed == null;
    return AppField(
      label,
      hint: locked ? whyLocked : null,
      error: error,
      child: Semantics(
        button: true,
        enabled: !locked,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(Dt.rMd),
          child: InputDecorator(
            decoration: InputDecoration(
              fillColor: locked ? c.neutralBg : null,
              enabledBorder: error != null ? edges.errorBorder : null,
              prefixIcon: Icon(icon, size: sizes.icon),
              suffixIcon: locked
                  ? Icon(AppIcons.locked, size: sizes.icon)
                  : null,
            ),
            child: TrText(
              chosen ?? example,
              typed: chosen != null,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (sizes.isTouch ? AppText.fieldTouch : AppText.field)
                  .copyWith(
                    color: chosen == null || locked ? c.textMuted : c.text,
                  ),
            ),
          ),
        ),
      ),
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
    this.formatters,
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

  /// What can't be typed at all (letters in an amount).
  final List<TextInputFormatter>? formatters;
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
        inputFormatters: formatters,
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
