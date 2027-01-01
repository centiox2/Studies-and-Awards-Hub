import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import 'buttons.dart';
import 'logo_loading.dart';
import '../../l10n/words.dart';

/// Something true for the whole page or window until it changes (offline, a
/// file that couldn't be read), above what it's about. A calm tint; only
/// its icon has the full colour. At most one on a page.
class AppNote extends StatelessWidget {
  const AppNote({
    super.key,
    required this.title,
    this.text,
    this.tone = Tone.blue,
    this.icon,
    this.action,
  });

  final String title;
  final String? text;
  final Tone tone;
  final IconData? icon;

  /// One small quiet button.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final sizes = context.sizes;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TrText(
          title,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (text case final text?)
          TrText(
            text,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w400,
              color: c.textSecondary,
            ),
          ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: c.note(tone),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Its button goes under the words when there's little room.
          final under =
              action != null &&
              (box.maxWidth < 360 ||
                  MediaQuery.textScalerOf(context).scale(14) > 20);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon ??
                    switch (tone) {
                      Tone.red || Tone.amber => AppIcons.problem,
                      Tone.green => AppIcons.chosen,
                      _ => AppIcons.information,
                    },
                size: sizes.isTouch ? 20 : 18,
                color: c.tone(tone).solid,
              ),
              const SizedBox(width: Dt.s12),
              Expanded(
                child: under
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          words,
                          const SizedBox(height: Dt.s8),
                          action!,
                        ],
                      )
                    : words,
              ),
              if (action != null && !under) ...[
                const SizedBox(width: Dt.s12),
                action!,
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Nothing to show: a picture in a ring, what would be here, where it comes
/// from, and what to do about it. Also for a problem ([tone] red) and for
/// no access (a lock). The app's empty states are all drawn with it.
class EmptyMessage extends StatelessWidget {
  const EmptyMessage({
    super.key,
    required this.title,
    this.icon,
    this.text,
    this.tone = Tone.neutral,
    this.actions = const [],
    this.compact = false,
  });

  final IconData? icon;
  final String title;
  final String? text;
  final Tone tone;
  final List<Widget> actions;

  /// Inside a card, rather than for a whole page.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final ring = compact ? 40.0 : 48.0;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 20,
        vertical: compact ? 24 : 32,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Container(
              width: ring,
              height: ring,
              decoration: BoxDecoration(
                color: c.surface,
                shape: BoxShape.circle,
                border: Border.all(color: c.border),
              ),
              child: Icon(
                icon,
                size: compact ? 20 : 24,
                color: tone == Tone.neutral ? c.textMuted : c.tone(tone).solid,
              ),
            ),
            const SizedBox(height: Dt.s12),
          ],
          TrText(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          if (text case final text?) ...[
            const SizedBox(height: Dt.s4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: TrText(
                text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: Dt.s16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

/// Something is loading and there's no telling what shape it will have: the
/// logo in the middle of the room it gets. Where the shape is known, a
/// `Skeleton` is better; inside a button, the button's own.
class AppLoading extends StatelessWidget {
  const AppLoading({super.key, this.what = 'Loading'});

  /// For a screen reader.
  final String what;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(Dt.s8),
      child: LogoLoading(size: 30, label: what),
    ),
  );
}

/// Something that couldn't be read, said where it would have been, with a
/// button that reads it again.
class LoadFailed extends StatelessWidget {
  const LoadFailed(
    this.text, {
    super.key,
    required this.onRetry,
    this.centered = false,
  });

  final String text;

  /// Reads it again; the button waits until it's done.
  final Future<void> Function() onRetry;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        TrText(
          text,
          textAlign: centered ? TextAlign.center : null,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: context.clarity.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        TryAgainButton(onRetry),
      ],
    );
  }
}

/// "Try again" for what couldn't be read: it shows that it's trying, and
/// can't be pressed twice.
class TryAgainButton extends StatefulWidget {
  const TryAgainButton(
    this.onRetry, {
    super.key,
    this.kind = ButtonKind.second,
    this.size = ButtonSize.regular,
    this.icon,
  });

  final Future<void> Function() onRetry;
  final ButtonKind kind;
  final ButtonSize size;
  final IconData? icon;

  @override
  State<TryAgainButton> createState() => _TryAgainButtonState();
}

class _TryAgainButtonState extends State<TryAgainButton> {
  bool _trying = false;

  Future<void> _again() async {
    setState(() => _trying = true);
    try {
      await widget.onRetry();
    } catch (_) {
      // Still can't be read: the words beside it stay.
    }
    if (mounted) setState(() => _trying = false);
  }

  @override
  Widget build(BuildContext context) => AppButton(
    'Try again',
    kind: widget.kind,
    size: widget.size,
    icon: widget.icon,
    working: _trying,
    onPressed: _again,
  );
}
