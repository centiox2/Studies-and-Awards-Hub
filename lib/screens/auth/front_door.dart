import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../design/logo_shapes.dart';
import '../../l10n/words.dart';
import '../../widgets/motion.dart';
import '../daily_reports/chat/chat_style.dart';
import '../home/home_data.dart' show homeGreeting;
import '../../widgets/drifting_drawings.dart';

/// What everyone meets first, whoever they are: the office's navy with its
/// logo being drawn, and beside it (under it on a phone) what opens the app.
class FrontDoor extends StatelessWidget {
  const FrontDoor({
    super.key,
    required this.child,
    this.width = 380,
    this.onBack,
  });

  /// The form, or the choice of who it is.
  final Widget child;

  /// The most it's given.
  final double width;

  /// The way back, when there's somewhere to go back to: [backTo].
  final VoidCallback? onBack;
  static const backTo = 'Back to profiles';

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final beside = size.width >= 900 && size.height >= 480;
    final back = onBack == null
        ? null
        : TextButton.icon(
            onPressed: onBack,
            icon: const Icon(AppIcons.back, size: 18),
            label: const TrText(backTo),
          );
    final inside = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: FadeSlideIn(child: child),
    );
    if (beside) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Expanded(
                flex: 5,
                child: Padding(
                  padding: EdgeInsets.all(Dt.s12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(Dt.rLg)),
                    child: _Panel(),
                  ),
                ),
              ),
              Expanded(
                flex: 6,
                child: Stack(
                  children: [
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Dt.s32,
                          vertical: 56,
                        ),
                        child: inside,
                      ),
                    ),
                    if (back != null)
                      PositionedDirectional(
                        top: Dt.s16,
                        start: Dt.s16,
                        child: back,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _Upright(width: width, onBack: onBack, child: inside);
  }
}

/// A phone, or a tablet held upright: navy all over with the day, hello and
/// the logo, and what opens the app on a sheet that comes up from the bottom
/// (a card with navy around it when there's room).
class _Upright extends StatelessWidget {
  const _Upright({required this.width, required this.child, this.onBack});

  final double width;

  final Widget child;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final look = ChatColors.of(context);
    final safe = MediaQuery.paddingOf(context);
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: look.mine,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        // The clock and battery over navy.
        value: SystemUiOverlayStyle.light,
        child: DriftingDrawings(
          look.mine,
          line: look.mineText.withValues(alpha: .06),
          gold: look.gold.withValues(alpha: .18),
          child: LayoutBuilder(
            builder: (context, box) {
              final card = box.maxWidth >= 600;
              // Little height (a small phone, or its keyboard is open).
              final low = box.maxHeight < 600;
              final around = card ? Dt.s32 : Dt.s20;
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    // The logo is in the middle of what the sheet leaves.
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          around,
                          safe.top + (onBack == null ? Dt.s24 : Dt.s8),
                          around,
                          0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (onBack != null)
                              Transform.translate(
                                // (Its arrow in line with the words.)
                                offset: const Offset(-Dt.s12, 0),
                                child: TextButton.icon(
                                  onPressed: onBack,
                                  style: TextButton.styleFrom(
                                    foregroundColor: look.mineText,
                                  ),
                                  icon: const Icon(AppIcons.back, size: 18),
                                  label: const TrText(FrontDoor.backTo),
                                ),
                              ),
                            const _Hello(),
                          ],
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: around,
                          vertical: low ? Dt.s16 : Dt.s24,
                        ),
                        child: Column(
                          children: [
                            SizedBox(
                              width: low ? 120 : (card ? 240 : 176),
                              height: low ? 80 : (card ? 158 : 116),
                              child: _DrawnLogo(letters: look.mineText),
                            ),
                            SizedBox(height: low ? Dt.s8 : Dt.s16),
                            const _Names(middle: true),
                          ],
                        ),
                      ),
                      Center(
                        heightFactor: 1,
                        child: Container(
                          width: card ? width + 2 * Dt.s32 : double.infinity,
                          margin: EdgeInsets.only(
                            bottom: card ? safe.bottom + Dt.s32 : 0,
                          ),
                          padding: EdgeInsets.fromLTRB(
                            card ? Dt.s32 : Dt.s20,
                            card ? Dt.s32 : Dt.s24,
                            card ? Dt.s32 : Dt.s20,
                            card ? Dt.s32 : safe.bottom + Dt.s24,
                          ),
                          decoration: BoxDecoration(
                            color: theme.scaffoldBackgroundColor,
                            borderRadius: card
                                ? BorderRadius.circular(Dt.rLg)
                                : const BorderRadius.vertical(
                                    top: Radius.circular(Dt.rLg),
                                  ),
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: Center(heightFactor: 1, child: child),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The day, and hello.
class _Hello extends StatelessWidget {
  const _Hello();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          DateFormat('EEEE, d MMMM').format(now),
          style: theme.textTheme.bodyMedium?.copyWith(color: look.mineMuted),
        ),
        const SizedBox(height: Dt.s4),
        Text(
          homeGreeting(now, null),
          style: theme.textTheme.displaySmall?.copyWith(color: look.mineText),
        ),
      ],
    );
  }
}

/// Whose app it is.
class _Names extends StatelessWidget {
  const _Names({this.middle = false});

  final bool middle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    return Column(
      crossAxisAlignment: middle
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          Dt.appName,
          style: theme.textTheme.titleLarge?.copyWith(color: look.mineText),
        ),
        const SizedBox(height: 2),
        Text(
          Dt.companyName,
          style: theme.textTheme.bodyMedium?.copyWith(color: look.mineMuted),
          textAlign: middle ? TextAlign.center : null,
        ),
      ],
    );
  }
}

/// The navy side beside the form: the day and hello, the logo, whose app it
/// is.
class _Panel extends StatelessWidget {
  const _Panel();

  @override
  Widget build(BuildContext context) {
    final look = ChatColors.of(context);
    return RepaintBoundary(
      child: DriftingDrawings(
        look.mine,
        line: look.mineText.withValues(alpha: .06),
        gold: look.gold.withValues(alpha: .18),
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Hello(),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 300,
                      maxHeight: 210,
                    ),
                    child: _DrawnLogo(letters: look.mineText),
                  ),
                ),
              ),
              const _Names(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The logo, its gold line drawn through the letters once as it comes.
class _DrawnLogo extends StatelessWidget {
  const _DrawnLogo({required this.letters});

  final Color letters;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: '${Dt.companyName} logo',
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, const Duration(milliseconds: 1300)),
      curve: Curves.easeInOutCubic,
      builder: (context, drawn, _) => CustomPaint(
        size: Size.infinite,
        painter: _LogoPainter(drawn, letters, Dt.brandGold),
      ),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.drawn, this.letters, this.gold);

  final double drawn;
  final Color letters;
  final Color gold;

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
    canvas
      ..drawPath(logoLetters, paint..color = letters)
      ..drawPath(logoLine, paint..color = gold.withValues(alpha: .18));
    paintLogoLine(canvas, gold, to: drawn);
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.drawn != drawn || old.letters != letters || old.gold != gold;
}
