import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../design/logo_shapes.dart';
import '../../l10n/words.dart';
import '../../widgets/motion.dart';
import '../daily_reports/chat/chat_style.dart';
import '../daily_reports/chat/chat_wallpaper.dart' show NavyPanel;
import '../home/home_data.dart' show homeGreeting;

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
                    child: _Panel(tall: true),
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
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        // The clock and battery over navy.
        value: SystemUiOverlayStyle.light,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Panel(tall: false),
              if (back != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Dt.s8, Dt.s8, 0, 0),
                    child: back,
                  ),
                ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    Dt.s16,
                    back == null ? Dt.s24 : Dt.s8,
                    Dt.s16,
                    Dt.s24,
                  ),
                  child: Center(heightFactor: 1, child: inside),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The navy side: the day and hello, the logo, whose app it is.
class _Panel extends StatelessWidget {
  const _Panel({required this.tall});

  /// Beside the form, the whole height; otherwise a band over it.
  final bool tall;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    final now = DateTime.now();
    final muted = theme.textTheme.bodyMedium?.copyWith(color: look.mineMuted);
    final names = Column(
      crossAxisAlignment: tall
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          Dt.appName,
          style: theme.textTheme.titleLarge?.copyWith(color: look.mineText),
        ),
        const SizedBox(height: 2),
        Text(Dt.companyName, style: muted, textAlign: TextAlign.center),
      ],
    );
    return RepaintBoundary(
      child: CustomPaint(
        painter: NavyPanel(
          look.mine,
          line: look.mineText.withValues(alpha: .06),
          gold: look.gold.withValues(alpha: .18),
          all: true,
        ),
        child: tall
            ? Padding(
                padding: const EdgeInsets.all(40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(DateFormat('EEEE, d MMMM').format(now), style: muted),
                    const SizedBox(height: Dt.s4),
                    Text(
                      homeGreeting(now, null),
                      style: theme.textTheme.displaySmall?.copyWith(
                        color: look.mineText,
                      ),
                    ),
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
                    names,
                  ],
                ),
              )
            : SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Dt.s16,
                    vertical: Dt.s24,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 112,
                        height: 78,
                        child: _DrawnLogo(letters: look.mineText),
                      ),
                      const SizedBox(height: Dt.s12),
                      names,
                    ],
                  ),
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
    if (drawn <= 0) return;
    canvas
      ..clipRect(Rect.fromLTRB(0, 0, logoLineEnd * drawn, logoHeight))
      ..drawPath(logoLine, paint..color = gold);
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.drawn != drawn || old.letters != letters || old.gold != gold;
}
