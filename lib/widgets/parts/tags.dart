import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';

export '../../design/tone.dart';

/// One or two words on a tint. In lists and tables keep it for what stops
/// until a person acts (blocked, returned, not entered); the usual states
/// there are a [StatusWord].
class AppTag extends StatelessWidget {
  const AppTag(
    this.text, {
    super.key,
    this.tone = Tone.neutral,
    this.icon,
    this.small = false,
    this.opensList = false,
    this.minWidth = 0,
    this.colors,
  });

  final String text;
  final Tone tone;

  /// Instead of [tone]'s, where the page already has them.
  final ToneSet? colors;
  final IconData? icon;

  /// In calendars, and beside a name.
  final bool small;

  /// Pressing it opens a list: an arrow after the word.
  final bool opensList;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final colors = this.colors ?? context.clarity.tone(tone);
    final sizes = context.sizes;
    final height = small ? 18.0 : sizes.tag;
    final style = small
        ? AppText.smallest
        : sizes.isTouch
        ? AppText.captionTouch.copyWith(fontWeight: FontWeight.w500)
        : AppText.micro;
    final word = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: style.copyWith(color: colors.fg),
    );
    final gap = (height - style.fontSize! * style.height!) / 2;
    return Container(
      constraints: BoxConstraints(minWidth: minWidth),
      padding: EdgeInsetsDirectional.fromSTEB(
        small ? 6 : 8,
        gap,
        opensList ? 4 : (small ? 6 : 8),
        gap,
      ),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: icon == null && !opensList
          ? word
          : Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: colors.fg),
                  const SizedBox(width: Dt.s4),
                ],
                Flexible(child: word),
                if (opensList) ...[
                  const SizedBox(width: Dt.s2),
                  Icon(AppIcons.opensList, size: 14, color: colors.fg),
                ],
              ],
            ),
    );
  }
}

/// A status in a list or table: a dot in its colour and the word.
class StatusWord extends StatelessWidget {
  const StatusWord(this.text, {super.key, this.tone = Tone.neutral});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MeaningDot(c.tone(tone).solid, size: 8),
        const SizedBox(width: Dt.s6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (context.sizes.isTouch ? AppText.bodyTouch : AppText.label)
                .copyWith(fontWeight: FontWeight.w400, color: c.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// A date in a list: quiet, unless it needs a person ([Tone.amber] due
/// today, [Tone.red] overdue). The words always say what's wrong.
class DateWord extends StatelessWidget {
  const DateWord(this.text, {super.key, this.tone = Tone.neutral});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final quiet = tone == Tone.neutral;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style:
          Dt.tab(context.sizes.isTouch ? AppText.captionTouch : AppText.caption)
              .copyWith(
                color: quiet ? c.textMuted : c.tone(tone).fg,
                fontWeight: quiet ? FontWeight.w400 : FontWeight.w500,
              ),
    );
  }
}

/// A number in a pill: grey for how many there are, navy (gold in dark)
/// for what's new for this person.
class CountBadge extends StatelessWidget {
  const CountBadge(
    this.count, {
    super.key,
    this.forYou = false,
    this.small = false,
  });

  final int count;
  final bool forYou;

  /// On the corner of an icon.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final side = small ? 16.0 : 18.0;
    return Container(
      constraints: BoxConstraints(minWidth: side, minHeight: side),
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: small ? 1 : 2),
      decoration: BoxDecoration(
        color: forYou ? c.accent : c.neutralBg,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: Dt.tab(AppText.smallest).copyWith(
          fontWeight: FontWeight.w600,
          color: forYou ? c.onAccent : c.neutralFg,
        ),
      ),
    );
  }
}

/// How urgent, as three bars that can be compared down a list: one filled
/// for low, two for normal, three in amber for high. Urgent is a red square
/// with a !, so it isn't told from high by its colour alone.
class UrgencyBars extends StatelessWidget {
  const UrgencyBars(this.level, {super.key, this.size = 12, this.name});

  /// 1 (low) to 4 (urgent).
  final int level;
  final double size;

  /// "Urgent": the tooltip, and read out. None where the word is beside it.
  final String? name;

  Widget _urgent(Clarity c) => SizedBox(
    width: size * 13 / 12,
    height: size,
    child: CustomPaint(painter: _UrgentMark(c.red.solid, c.surface)),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final color = switch (level) {
      >= 4 => c.red.solid,
      3 => c.amber.solid,
      _ => c.neutral.solid,
    };
    final lit = level.clamp(1, 3);
    final bars = level >= 4
        ? _urgent(c)
        : SizedBox(
            width: size * 13 / 12,
            height: size,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, h) in const [5 / 12, 8 / 12, 1.0].indexed)
                  Container(
                    width: size / 4,
                    height: size * h,
                    decoration: BoxDecoration(
                      color: i < lit ? color : c.borderStrong,
                      borderRadius: BorderRadius.circular(Dt.rMark),
                    ),
                  ),
              ],
            ),
          );
    final said = name;
    if (said == null) return ExcludeSemantics(child: bars);
    return Tooltip(
      message: said,
      excludeFromSemantics: true,
      child: Semantics(label: said, child: bars),
    );
  }
}

class _UrgentMark extends CustomPainter {
  const _UrgentMark(this.color, this.sign);

  final Color color;
  final Color sign;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.height;
    final paint = Paint()..color = color;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(s / 4)),
      paint,
    );
    final x = size.width / 2;
    canvas
      ..drawLine(
        Offset(x, s * .26),
        Offset(x, s * .54),
        paint
          ..color = sign
          ..strokeWidth = s * .15
          ..strokeCap = StrokeCap.round,
      )
      ..drawCircle(Offset(x, s * .76), s * .09, paint);
  }

  @override
  bool shouldRepaint(_UrgentMark old) => old.color != color || old.sign != sign;
}

/// A bar that fills, always with its numbers over it.
class ProgressLine extends StatelessWidget {
  const ProgressLine(
    this.label, {
    super.key,
    required this.value,
    required this.of,
    this.says,
    this.color,
  });

  final String label;
  final num value;
  final num of;

  /// The numbers in words; "4 of 6" when not given.
  final String? says;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final share = of <= 0 ? 0.0 : (value / of).clamp(0, 1).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
            const SizedBox(width: Dt.s8),
            Text(
              says ?? '$value of $of',
              style: Dt.tab(theme.textTheme.bodySmall!),
            ),
          ],
        ),
        const SizedBox(height: Dt.s6),
        FilledBar(share: share, color: color ?? c.accent),
      ],
    );
  }
}

/// The bar by itself: [share] of its width in [color].
class FilledBar extends StatelessWidget {
  const FilledBar({
    super.key,
    required this.share,
    required this.color,
    this.height = 6,
    this.behind,
  });

  final double share;
  final Color color;
  final double height;

  /// What isn't filled (null: the app's own, on a page).
  final Color? behind;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Dt.rPill),
    child: SizedBox(
      width: double.infinity,
      height: height,
      child: ColoredBox(
        color: behind ?? context.clarity.track,
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: share.clamp(0.0, 1.0),
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(Dt.rPill),
            ),
          ),
        ),
      ),
    ),
  );
}
