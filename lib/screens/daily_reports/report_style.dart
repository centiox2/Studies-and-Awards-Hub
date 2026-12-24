import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';

/// The Daily reports look: a dark "ink" main button, amber for adding,
/// tinted tags, and a small icon for where each task stands.

/// The tones a tag can take.
enum Tone { neutral, amber, red, blue, purple, green }

/// A tone's background and text colour, in light and dark.
({Color bg, Color fg}) toneColors(Tone t, ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  final c = Clarity.of(theme);
  return switch (t) {
    Tone.neutral =>
      dark
          ? (bg: const Color(0xFF26272A), fg: c.textSecondary)
          : (bg: const Color(0xFFF1F1EF), fg: const Color(0xFF3B3C40)),
    Tone.amber =>
      dark
          ? (bg: const Color(0xFF3A2A10), fg: const Color(0xFFFFC97A))
          : (bg: const Color(0xFFFDF0DC), fg: const Color(0xFFA14B00)),
    Tone.red =>
      dark
          ? (bg: const Color(0xFF3A1B1E), fg: const Color(0xFFFFB4B4))
          : (bg: const Color(0xFFFDE8E8), fg: const Color(0xFFB42318)),
    Tone.blue =>
      dark
          ? (bg: const Color(0xFF17284A), fg: const Color(0xFFA9C3FF))
          : (bg: const Color(0xFFE4EDFF), fg: const Color(0xFF1D4ED8)),
    Tone.purple =>
      dark
          ? (bg: const Color(0xFF2A2342), fg: const Color(0xFFC9B8FF))
          : (bg: const Color(0xFFEFE9FE), fg: const Color(0xFF6D28D9)),
    Tone.green =>
      dark
          ? (bg: const Color(0xFF15301F), fg: const Color(0xFF86EFAC))
          : (bg: const Color(0xFFDDF7E5), fg: const Color(0xFF15803D)),
  };
}

/// The colours of the status icons.
class StateColors {
  static Color doing(ThemeData t) => t.brightness == Brightness.dark
      ? const Color(0xFF6EA0FF)
      : const Color(0xFF2563EB);
  static Color review(ThemeData t) => t.brightness == Brightness.dark
      ? const Color(0xFFB79CFF)
      : const Color(0xFF7C3AED);
  static Color approved(ThemeData t) => t.brightness == Brightness.dark
      ? const Color(0xFF4ADE80)
      : const Color(0xFF16A34A);
  static Color blocked(ThemeData t) => t.brightness == Brightness.dark
      ? const Color(0xFFFF8A8A)
      : const Color(0xFFDC2626);
  static Color toDo(ThemeData t) => Clarity.of(t).textMuted;
}

/// A word on a tinted, rounded tag ("Today", "With Elodie", "3/6").
class ToneTag extends StatelessWidget {
  const ToneTag(this.text, {super.key, this.tone = Tone.neutral, this.icon});

  final String text;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = toneColors(tone, theme);
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: Dt.font,
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: colors.fg,
        height: 1.3,
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: icon == null
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: colors.fg),
                const SizedBox(width: 4),
                Flexible(child: label),
              ],
            ),
    );
  }
}

/// The dark main button: near-black on light, near-white on dark.
ButtonStyle inkButton(ThemeData theme, {bool big = false}) {
  final c = Clarity.of(theme);
  return FilledButton.styleFrom(
    backgroundColor: c.text,
    foregroundColor: c.surface,
    disabledBackgroundColor: c.text.withValues(alpha: 0.25),
    disabledForegroundColor: c.surface.withValues(alpha: 0.8),
    minimumSize: Size(0, big ? 44 : 38),
    padding: EdgeInsets.symmetric(horizontal: big ? 20 : 16),
    textStyle: const TextStyle(
      fontFamily: Dt.font,
      fontWeight: FontWeight.w600,
      fontSize: 14,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Dt.rMd)),
  );
}

/// Amber, for adding something new.
ButtonStyle amberButton(ThemeData theme, {bool big = false}) =>
    FilledButton.styleFrom(
      backgroundColor: Dt.brandGold,
      foregroundColor: const Color(0xFF1B1B1D),
      disabledBackgroundColor: Dt.brandGold.withValues(alpha: 0.4),
      minimumSize: Size(0, big ? 44 : 38),
      padding: EdgeInsets.symmetric(horizontal: big ? 20 : 16),
      textStyle: const TextStyle(
        fontFamily: Dt.font,
        fontWeight: FontWeight.w600,
        fontSize: 14,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
    );

/// Green, for approving.
ButtonStyle approveButton(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  return FilledButton.styleFrom(
    backgroundColor: dark ? const Color(0xFF22A355) : const Color(0xFF15803D),
    foregroundColor: Colors.white,
    minimumSize: const Size(0, 38),
    textStyle: const TextStyle(
      fontFamily: Dt.font,
      fontWeight: FontWeight.w600,
      fontSize: 14,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Dt.rMd)),
  );
}

/// A quiet outlined button that matches the ink one.
ButtonStyle quietOutline(ThemeData theme) {
  final c = Clarity.of(theme);
  return OutlinedButton.styleFrom(
    foregroundColor: c.text,
    backgroundColor: c.surface,
    side: BorderSide(color: c.border),
    minimumSize: const Size(0, 38),
    textStyle: const TextStyle(
      fontFamily: Dt.font,
      fontWeight: FontWeight.w500,
      fontSize: 14,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Dt.rMd)),
  );
}

/// A keyboard shortcut drawn as a small key ("N", "⌘↵").
class KeyHint extends StatelessWidget {
  const KeyHint(this.text, {super.key, this.onDark = false});

  final String text;

  /// On an ink or amber button.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final fg = DefaultTextStyle.of(context).style.color ?? Colors.black;
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontFamily: Dt.font,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: fg.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }
}

/// A round initial for a person.
class Initial extends StatelessWidget {
  const Initial(this.name, {super.key, this.size = 24, this.dark = false});

  final String name;
  final double size;

  /// Filled ink (you), else a light grey disc.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    final words = name.trim().split(RegExp(r'\s+'));
    final letters = name.trim().isEmpty
        ? '?'
        : dark && words.length > 1
        ? '${words[0].characters.first}${words[1].characters.first}'
              .toUpperCase()
        : name.trim().characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: dark ? c.text : c.chrome,
          shape: BoxShape.circle,
          border: dark ? null : Border.all(color: c.borderSubtle),
        ),
        child: Text(
          letters,
          style: TextStyle(
            fontFamily: Dt.font,
            fontSize: size * (letters.length > 1 ? .36 : .44),
            fontWeight: FontWeight.w700,
            color: dark ? c.surface : c.text,
          ),
        ),
      ),
    );
  }
}

/// Where a task stands, as the small icon the designs use: a ring for To
/// do, a half-filled circle for Doing, a ring with a dot for Waiting, a red
/// dot for Blocked, a dashed ring for In review and a filled green dot for
/// Approved or Done.
enum StateMark { toDo, doing, waiting, blocked, review, approved }

class StateIcon extends StatelessWidget {
  const StateIcon(this.mark, {super.key, this.size = 14});

  final StateMark mark;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (mark) {
      StateMark.toDo => StateColors.toDo(theme),
      StateMark.doing || StateMark.waiting => StateColors.doing(theme),
      StateMark.blocked => StateColors.blocked(theme),
      StateMark.review => StateColors.review(theme),
      StateMark.approved => StateColors.approved(theme),
    };
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _StatePainter(mark, color),
      ),
    );
  }
}

class _StatePainter extends CustomPainter {
  _StatePainter(this.mark, this.color);

  final StateMark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final centre = Offset(r, r);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, size.width / 8);
    final fill = Paint()..color = color;
    final ring = r - stroke.strokeWidth / 2;
    switch (mark) {
      case StateMark.toDo:
        canvas.drawCircle(centre, ring, stroke);
      case StateMark.doing:
        canvas.drawCircle(centre, ring, stroke);
        canvas.drawArc(
          Rect.fromCircle(center: centre, radius: ring),
          math.pi / 2,
          math.pi,
          true,
          fill,
        );
      case StateMark.waiting:
        canvas.drawCircle(centre, ring, stroke);
        canvas.drawCircle(centre, r * .3, fill);
      case StateMark.blocked:
      case StateMark.approved:
        canvas.drawCircle(centre, r * .85, fill);
      case StateMark.review:
        const dashes = 8;
        for (var i = 0; i < dashes; i++) {
          final start = i * 2 * math.pi / dashes;
          canvas.drawArc(
            Rect.fromCircle(center: centre, radius: ring),
            start,
            math.pi / dashes,
            false,
            stroke..strokeCap = StrokeCap.round,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_StatePainter old) =>
      old.mark != mark || old.color != color;
}

/// A thin dashed rounded border, for "Not scheduled" and drop targets.
class DashedBorder extends StatelessWidget {
  const DashedBorder({
    super.key,
    required this.child,
    required this.color,
    this.radius = Dt.rLg,
    this.width = 1,
  });

  final Widget child;
  final Color color;
  final double radius;
  final double width;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _DashPainter(color, radius, width),
    child: child,
  );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color, this.radius, this.width);

  final Color color;
  final double radius;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    ).deflate(width / 2);
    final path = Path()..addRRect(rect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) =>
      old.color != color || old.radius != radius || old.width != width;
}

/// A segmented switch in the designs' style: a grey track with the chosen
/// option raised in white.
class SoftSegments<T> extends StatelessWidget {
  const SoftSegments({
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
    final c = Clarity.of(theme);
    Widget option(T value, String label, Key? key) {
      final on = value == selected;
      // The chosen one moves at once: no press ripple or highlight is left
      // fading on the one before.
      return Semantics(
        selected: on,
        button: true,
        child: AnimatedContainer(
          key: key,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: on ? c.surface : c.surface.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(Dt.rSm),
            boxShadow: on
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: theme.brightness == Brightness.dark ? .3 : .08,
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
              borderRadius: BorderRadius.circular(Dt.rSm),
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              hoverColor: on
                  ? Colors.transparent
                  : c.text.withValues(alpha: .05),
              onTap: () => onChanged(value),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    color: on ? c.text : c.textMuted,
                  ),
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
        color: c.chrome,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final (value, label, key) in options)
            if (expand)
              Expanded(child: option(value, label, key))
            else
              option(value, label, key),
        ],
      ),
    );
  }
}

/// Daily reports' own look for its dialogs: the ink main button, ink
/// ticks and ink focus lines (the app's navy accent elsewhere).
class ReportTheme extends StatelessWidget {
  const ReportTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: c.text,
          onPrimary: c.surface,
        ),
        filledButtonTheme: FilledButtonThemeData(style: inkButton(theme)),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: c.text),
        ),
        textSelectionTheme: theme.textSelectionTheme.copyWith(
          cursorColor: c.text,
          selectionHandleColor: c.text,
        ),
      ),
      child: child,
    );
  }
}
