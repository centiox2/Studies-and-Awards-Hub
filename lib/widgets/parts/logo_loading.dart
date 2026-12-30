import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/logo_shapes.dart';

/// Something is being fetched or worked on: the company's logo, with its
/// gold line running through the letters, over and over. The same movement
/// as the opening screens.
///
/// In place of a round spinner everywhere. How far something is, is a bar;
/// where the shape of what comes is known, a `Skeleton` is better.
class LogoLoading extends StatefulWidget {
  const LogoLoading({
    super.key,
    this.size = 16,
    this.color,
    this.plain = false,
    this.label,
  });

  /// How high the room for it is, like an icon's size. It's wider than high.
  final double size;

  /// The letters'. Left out: the brand's navy, light in dark mode.
  final Color? color;

  /// All in [color], for on gold or a colour gold doesn't go with.
  final bool plain;

  /// For a screen reader.
  final String? label;

  /// How wide it is for each point of [size].
  static const widthFor = 1.4;

  @override
  State<LogoLoading> createState() => _LogoLoadingState();
}

class _LogoLoadingState extends State<LogoLoading>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final letters =
        widget.color ??
        (Theme.of(context).brightness == Brightness.dark
            ? c.text
            : Dt.brandNavy);
    final mark = SizedBox(
      width: widget.size * LogoLoading.widthFor,
      height: widget.size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: LogoLoadingPainter(
            _turn,
            letters: widget.plain ? letters.withValues(alpha: .5) : letters,
            line: widget.plain ? letters : Dt.brandGold,
            // Asked for less motion: the line only fades.
            still: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
          ),
        ),
      ),
    );
    final label = widget.label;
    return label == null ? mark : Semantics(label: label, child: mark);
  }
}

/// The company's logo, standing still: letters that can be read in light and
/// dark. [size] is its height, as for [LogoLoading].
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(size * LogoLoading.widthFor, size),
    painter: LogoLoadingPainter(
      kAlwaysDismissedAnimation,
      letters: Theme.of(context).brightness == Brightness.dark
          ? context.clarity.text
          : Dt.brandNavy,
      line: Dt.brandGold,
    ),
  );
}

class LogoLoadingPainter extends CustomPainter {
  LogoLoadingPainter(
    this.turn, {
    required this.letters,
    required this.line,
    this.still = false,
  }) : super(repaint: turn);

  final Animation<double> turn;
  final Color letters;
  final Color line;
  final bool still;

  /// Which part of the line is there at [t] of a round, from its left end
  /// (0) to its right (1). A round starts with the whole logo, so that a
  /// short wait shows that and not half of it.
  static (double, double) part(double t) {
    if (t < .2) return (0, 1);
    if (t < .55) return (Curves.easeInOutCubic.transform((t - .2) / .35), 1);
    return (0, Curves.easeInOutCubic.transform((t - .55) / .45));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final wide = size.width / logoWidth;
    final high = size.height / logoHeight;
    final scale = wide < high ? wide : high;
    canvas
      ..translate(
        (size.width - logoWidth * scale) / 2,
        (size.height - logoHeight * scale) / 2,
      )
      ..scale(scale);
    final paint = Paint();
    canvas.drawPath(logoLetters, paint..color = letters);
    if (still) {
      final up = 1 - (turn.value * 2 - 1).abs();
      canvas.drawPath(logoLine, paint..color = _faded(line, .3 + .7 * up));
      return;
    }
    canvas.drawPath(logoLine, paint..color = _faded(line, .22));
    final (from, to) = part(turn.value);
    if (to <= from) return;
    canvas
      ..clipRect(
        Rect.fromLTRB(from * logoLineEnd, 0, to * logoLineEnd, logoHeight),
      )
      ..drawPath(logoLine, paint..color = line);
  }

  static Color _faded(Color c, double by) => c.withValues(alpha: c.a * by);

  @override
  bool shouldRepaint(LogoLoadingPainter old) =>
      old.turn != turn ||
      old.letters != letters ||
      old.line != line ||
      old.still != still;
}
