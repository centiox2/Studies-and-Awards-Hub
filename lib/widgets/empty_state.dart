import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'parts/buttons.dart';
import 'parts/messages.dart';
import '../l10n/words.dart';

/// A whole page with nothing in it: what would be here, and the button that
/// starts it.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// The action's icon. Unset: a refresh arrow for "Try again", a plus for
  /// anything else ("Add client").
  final IconData? actionIcon;

  /// For what couldn't be read: reads it again, with a button that shows
  /// it's trying. In place of [actionLabel] and [onAction].
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final again = actionLabel?.toLowerCase().startsWith('try again') ?? false;
    return Center(
      child: EmptyMessage(
        icon: icon,
        title: title,
        text: message,
        actions: [
          if (onRetry case final retry?)
            TryAgainButton(retry, icon: AppIcons.refresh)
          else if (actionLabel case final label?)
            AppButton(
              label,
              // Trying again isn't what the page is for; adding the first
              // one is.
              kind: again ? ButtonKind.second : ButtonKind.main,
              icon: actionIcon ?? (again ? AppIcons.refresh : AppIcons.add),
              onPressed: onAction,
            ),
        ],
      ),
    );
  }
}

/// The empty state of a small card or chart: a faint icon and one muted
/// line, so small cards say "nothing here" the same way everywhere.
class InlineEmpty extends StatelessWidget {
  const InlineEmpty(this.text, {super.key, this.icon = Icons.inbox_outlined});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: context.clarity.faint),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TrText(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: Dt.textMuted(theme),
            ),
          ),
        ),
      ],
    );
  }
}

/// The empty state inside a card: an icon, what's missing, what to do, and
/// up to two links that help (e.g. "See yesterday's payments").
class PanelEmpty extends StatelessWidget {
  const PanelEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String? message;

  /// (label, onPressed)
  final List<(String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: EmptyMessage(
      compact: true,
      icon: icon,
      title: title,
      text: message,
      actions: [
        for (final (label, onPressed) in actions)
          AppButton(label, kind: ButtonKind.quiet, onPressed: onPressed),
      ],
    ),
  );
}
