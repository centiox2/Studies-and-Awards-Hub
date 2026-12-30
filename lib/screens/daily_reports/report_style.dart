import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../widgets/parts/parts.dart';

export '../../design/tone.dart';

/// Daily reports' own names for the design system's parts
/// (lib/widgets/parts), and a small icon for where each task stands.

/// A tone's background and text colour, in light and dark.
ToneSet toneColors(Tone t, ThemeData theme) => Clarity.of(theme).tone(t);

/// The colours of the status icons.
abstract final class StateColors {
  static Color doing(ThemeData t) => Clarity.of(t).blue.solid;
  static Color review(ThemeData t) => Clarity.of(t).purple.solid;
  static Color approved(ThemeData t) => Clarity.of(t).green.solid;
  static Color blocked(ThemeData t) => Clarity.of(t).red.solid;
  static Color toDo(ThemeData t) => Clarity.of(t).textMuted;
}

/// A word on a tint ("Today", "With Elodie", "3/6").
class ToneTag extends StatelessWidget {
  const ToneTag(this.text, {super.key, this.tone = Tone.neutral, this.icon});

  final String text;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => AppTag(text, tone: tone, icon: icon);
}

ButtonStyle _button(ThemeData theme, ButtonKind kind, [bool big = false]) =>
    buttonStyle(
      Clarity.of(theme),
      AppSizes.of(theme),
      kind,
      size: big ? ButtonSize.large : ButtonSize.regular,
    );

/// The main button. Adding, approving and saving all look the same: a page
/// has one filled button, in the accent.
ButtonStyle inkButton(ThemeData theme, {bool big = false}) =>
    _button(theme, ButtonKind.main, big);
ButtonStyle amberButton(ThemeData theme, {bool big = false}) =>
    _button(theme, ButtonKind.main, big);
ButtonStyle approveButton(ThemeData theme) => _button(theme, ButtonKind.main);

/// The other useful actions: outlined.
ButtonStyle quietOutline(ThemeData theme) => _button(theme, ButtonKind.second);

/// A keyboard shortcut drawn as a small key ("N", "⌘↵").
class KeyHint extends StatelessWidget {
  const KeyHint(this.text, {super.key, this.onDark = false});

  final String text;

  /// On a filled button.
  final bool onDark;

  @override
  Widget build(BuildContext context) => KeyMark(text);
}

/// A person's round letters.
class Initial extends StatelessWidget {
  const Initial(this.name, {super.key, this.size = 24, this.dark = false});

  final String name;
  final double size;

  /// Yours.
  final bool dark;

  @override
  Widget build(BuildContext context) => PersonFace(name, size: size);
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

/// A switch between a few ways to look at the same thing.
typedef SoftSegments<T> = AppSegments<T>;

/// Daily reports' dialogs once had a look of their own; they have the
/// app's now.
class ReportTheme extends StatelessWidget {
  const ReportTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
