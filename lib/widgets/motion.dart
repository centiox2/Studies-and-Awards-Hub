import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'app_dialog.dart';
import 'app_layout.dart';

/// The app's motion: short, quiet and purposeful. Everything here turns off
/// when the device asks for reduced motion.
abstract final class Motion {
  /// A press, a tick, a switch.
  static const press = Duration(milliseconds: 100);

  /// A highlight, a menu.
  static const fast = Duration(milliseconds: 140);

  /// A page, a window, a message.
  static const medium = Duration(milliseconds: 200);

  /// A bar growing, a number counting.
  static const slow = Duration(milliseconds: 280);

  /// Quick to start, soft to stop.
  static const curve = Cubic(.23, 1, .32, 1);

  /// [d], or zero when the user has asked for less motion.
  static Duration of(BuildContext context, Duration d) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false ? Duration.zero : d;
}

/// Grows or shrinks with what's in it. With less motion asked for it's only
/// the child: an [AnimatedSize] that takes no time fails while it's laid out.
class SmoothSize extends StatelessWidget {
  const SmoothSize({
    super.key,
    required this.child,
    this.duration = Motion.fast,
    this.curve = Motion.curve,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) =>
      Motion.of(context, duration) == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          curve: curve,
          alignment: alignment,
          child: child,
        );
}

/// Cross-fades (with a slight rise) between pages or views. Give each child
/// a distinct key.
class FadeThroughSwitcher extends StatelessWidget {
  const FadeThroughSwitcher({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    // A true fade-through: the old page is gone within the first third,
    // then the new one comes in. The two never show over each other.
    switchInCurve: const Interval(0.3, 1, curve: Motion.curve),
    switchOutCurve: const Interval(0.7, 1, curve: Curves.easeIn),
    // The old page fades out under the new one and takes no clicks. Both
    // are wrapped the same way and keyed by their page, so the page that's
    // leaving keeps its place in the tree. (Wrapping only the old one
    // made Flutter throw it away and build it again from scratch just to
    // fade it out — the main cost of every page change.)
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.topCenter,
      children: [
        for (final p in previous)
          IgnorePointer(key: p.key, ignoring: true, child: p),
        if (current != null)
          IgnorePointer(key: current.key, ignoring: false, child: current),
      ],
    ),
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween(begin: 0.985, end: 1.0).animate(animation),
        alignment: Alignment.topCenter,
        child: RepaintBoundary(child: child),
      ),
    ),
    child: child,
  );
}

/// Fades and rises into place the first time it's built — panels and tiles
/// arriving on screen. [index] staggers a group.
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    final delay = (index.clamp(0, 8) * 0.06);
    final duration = Motion.of(context, Motion.slow);
    if (duration == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Interval(delay / (1 + delay), 1, curve: Motion.curve),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}

/// A number that counts to its value: up from zero when it first appears,
/// then from the old value to the new one when it changes. A figure with
/// one number in it counts too, keeping its words and thousands commas
/// ("KSh 12,300", "45%", "26.3 h"); anything else ("Tuesday", "3 of 5",
/// "–") fades instead.
class AnimatedValueText extends StatelessWidget {
  const AnimatedValueText(
    this.value, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String value;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  static final _figure = RegExp(r'^(\D*?)(-?\d[\d,]*(?:\.\d+)?)(\D*)$');

  /// The words before, the number and the words after, or null when
  /// [value] isn't a single number.
  static (String, double, int, bool, String)? parse(String value) {
    final m = _figure.firstMatch(value);
    if (m == null) return null;
    final digits = m[2]!;
    // "1,2" isn't a thousands figure; leave odd text alone.
    if (digits.contains(',') &&
        !RegExp(r'^-?\d{1,3}(,\d{3})*(\.\d+)?$').hasMatch(digits)) {
      return null;
    }
    final plain = digits.replaceAll(',', '');
    final decimals = plain.contains('.') ? plain.split('.').last.length : 0;
    return (m[1]!, double.parse(plain), decimals, digits.contains(','), m[3]!);
  }

  static String _format(double v, int decimals, bool commas) {
    final s = v.toStringAsFixed(decimals);
    if (!commas) return s;
    final neg = s.startsWith('-');
    final parts = (neg ? s.substring(1) : s).split('.');
    final whole = parts.first.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '${neg ? '-' : ''}$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    Text text(String s) => Text(
      s,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
    final duration = Motion.of(context, Motion.slow);
    final parts = parse(value);
    if (parts == null || duration == Duration.zero) {
      return AnimatedSwitcher(
        duration: Motion.of(context, Motion.fast),
        child: KeyedSubtree(key: ValueKey(value), child: text(value)),
      );
    }
    final (before, target, decimals, commas, after) = parts;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: target),
      duration: duration,
      curve: Motion.curve,
      builder: (context, v, _) =>
          // The final frame shows the exact text it was given.
          text(
            v == target
                ? value
                : '$before${_format(v, decimals, commas)}$after',
          ),
    );
  }
}

/// Grows its child in from one edge when first built — chart bars rising
/// from the axis. [index] staggers bars left to right.
class GrowIn extends StatelessWidget {
  const GrowIn({
    super.key,
    required this.child,
    this.index = 0,
    this.axis = Axis.vertical,
  });

  final Widget child;
  final int index;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.slow);
    if (duration == Duration.zero) return child;
    final delay = index.clamp(0, 20) * 0.035;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Interval(delay / (1 + delay), 1, curve: Motion.curve),
      child: child,
      builder: (context, t, child) => Transform.scale(
        scaleX: axis == Axis.horizontal ? t : 1,
        scaleY: axis == Axis.vertical ? t : 1,
        alignment: axis == Axis.vertical
            ? Alignment.bottomCenter
            : Alignment.centerLeft,
        child: child,
      ),
    );
  }
}

/// A filled share of a track (progress and share bars) that slides to its
/// new length when the value changes.
class AnimatedFraction extends StatelessWidget {
  const AnimatedFraction({
    super.key,
    required this.fraction,
    required this.color,
  });

  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
    duration: Motion.of(context, Motion.slow),
    curve: Motion.curve,
    builder: (context, f, _) => FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: f,
      child: Container(color: color),
    ),
  );
}

/// The "Live" dot: sends out a ring each time [pingKey] changes (a new
/// update arrived), so the boss sees when numbers move.
class LiveDot extends StatefulWidget {
  const LiveDot({super.key, required this.color, this.size = 8, this.pingKey});

  final Color color;
  final double size;
  final Object? pingKey;

  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didUpdateWidget(covariant LiveDot old) {
    super.didUpdateWidget(old);
    if (old.pingKey != widget.pingKey &&
        Motion.of(context, Motion.slow) != Duration.zero) {
      // Two rings for a new update.
      _ring
        ..reset()
        ..forward().then((_) {
          if (mounted) _ring.forward(from: 0);
        });
    }
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _ring,
            builder: (context, _) {
              final t = Curves.easeOut.transform(_ring.value);
              if (_ring.value == 0) return const SizedBox.shrink();
              return Container(
                width: s + s * 2.2 * t,
                height: s + s * 2.2 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.color.withValues(alpha: 0.7 * (1 - t)),
                    width: 1.5,
                  ),
                ),
              );
            },
          ),
          Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

/// [showDialog] with the app's entrance: the dialog fades in and settles
/// from 96% to full size (a fade alone reads as flat), and leaves faster
/// than it came. Use it for every dialog so they all move alike.
///
/// [page]: a long form or a record. On a phone it opens as a page of its
/// own (full screen, sliding up; the back gesture closes it) instead of a
/// box in the middle; elsewhere it's the usual dialog.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  bool page = false,
}) {
  final off = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  if (page && !AppLayout.sidebar(context)) {
    return Navigator.of(context)
        .push<T>(PhonePageRoute<T>(builder: builder, animate: !off));
  }
  final app = Theme.of(Navigator.of(context, rootNavigator: true).context)
      .dialogTheme;
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    animationStyle: off
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Motion.medium,
            reverseDuration: Motion.fast,
          ),
    // As the app draws it, also over a phone page or a side pane: what fills
    // those is drawn without corners, from the top. (Not by the page it was
    // opened from: that may be gone while this still shows.)
    builder: (here) => Theme(
      data: Theme.of(here).copyWith(dialogTheme: app),
      child: Builder(
        builder: (context) => _DialogEntrance(child: builder(context)),
      ),
    ),
  );
}

/// A dialog shown as a phone page: the whole screen, the dialog's own
/// title, content and buttons from the top, on the page colour (no card in
/// a card). It slides up a little as it fades in.
class PhonePageRoute<T> extends PageRoute<T> {
  PhonePageRoute({
    required this.builder,
    this.animate = true,
    this.steady = false,
  }) : super(fullscreenDialog: true);

  final WidgetBuilder builder;
  final bool animate;

  /// The page doesn't hear of the keyboard: what has to be over it is in a
  /// [KeyboardLift].
  final bool steady;
  final _bar = PhonePageBar();

  @override
  void dispose() {
    _bar.dispose();
    super.dispose();
  }

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => true;

  @override
  Duration get transitionDuration => animate ? Motion.medium : Duration.zero;

  @override
  Duration get reverseTransitionDuration =>
      animate ? Motion.fast : Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final page = Theme(
      data: theme.copyWith(
        dialogTheme: theme.dialogTheme.copyWith(
          insetPadding: EdgeInsets.zero,
          alignment: Alignment.topCenter,
          elevation: 0,
          backgroundColor: c.bg,
          shadowColor: Colors.transparent,
          shape: const RoundedRectangleBorder(),
        ),
      ),
      child: Builder(builder: builder),
    );
    final whole = Material(
      key: const ValueKey('phone-page'),
      color: c.bg,
      child: SafeArea(
        child: PhonePageScope(
          bar: _bar,
          // From the bottom up, so the bar is built after the page and
          // knows whether the page draws its own.
          child: Column(
            verticalDirection: VerticalDirection.up,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: page),
              ListenableBuilder(
                listenable: _bar,
                builder: (context, _) => _bar.taken
                    ? const SizedBox.shrink()
                    : const Padding(
                        padding: EdgeInsets.fromLTRB(4, 4, 4, 0),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: PhoneBackButton(),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!steady) return whole;
    return Builder(
      builder: (context) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            viewInsets: EdgeInsets.zero,
            padding: media.viewPadding,
          ),
          child: whole,
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!animate) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween(
        begin: const Offset(0, .06),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  }
}

class _DialogEntrance extends StatelessWidget {
  const _DialogEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null) return child;
    return ScaleTransition(
      scale: Tween(begin: 0.96, end: 1.0).animate(
        CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      ),
      child: child,
    );
  }
}

/// A card being dragged: lifted off the page — a touch larger, tilted,
/// with a soft shadow — easing into that pose as it's picked up.
class LiftedDrag extends StatelessWidget {
  const LiftedDrag({super.key, required this.child, required this.width});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, Motion.fast),
      curve: Motion.curve,
      child: SizedBox(width: width, child: child),
      builder: (context, t, child) => Transform.rotate(
        angle: -0.025 * t,
        child: Transform.scale(
          scale: 1 + 0.03 * t,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rMd),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: (dark ? 0.5 : 0.14) * t,
                  ),
                  blurRadius: 24 * t,
                  offset: Offset(0, 10 * t),
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Placeholder shapes while something loads, with a soft light passing
/// over them (still when the device asks for less motion).
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.lines = 3, this.cards = 0});

  /// Text-like bars.
  final int lines;

  /// Card-like blocks above the lines.
  final int cards;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final base = c.track;
    final shine = c.borderSubtle;
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(height > 20 ? 8 : 4),
        ),
      ),
    );
    const widths = [0.92, 0.7, 0.84, 0.55, 0.76, 0.64];
    final shapes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < widget.cards; i++) ...[
          bar(1, 88),
          const SizedBox(height: 12),
        ],
        for (var i = 0; i < widget.lines; i++) ...[
          bar(widths[i % widths.length], 12),
          const SizedBox(height: 12),
        ],
      ],
    );
    return Semantics(
      label: 'Loading',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _sweep,
            child: shapes,
            builder: (context, child) => ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (rect) {
                final x = -1.0 + 3.0 * _sweep.value;
                return LinearGradient(
                  begin: Alignment(x - 1, 0),
                  end: Alignment(x + 1, 0),
                  colors: [base, shine, base],
                  stops: const [0.25, 0.5, 0.75],
                ).createShader(rect);
              },
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// A selected row's fill (sidebar pages, settings categories) that fades
/// in and out instead of jumping.
class AnimatedHighlight extends StatelessWidget {
  const AnimatedHighlight({
    super.key,
    required this.on,
    required this.color,
    required this.radius,
    required this.child,
  });

  final bool on;
  final Color color;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Motion.of(context, Motion.fast),
    curve: Motion.curve,
    decoration: BoxDecoration(
      // Fading to the same colour, clear: no grey in between.
      color: on ? color : color.withValues(alpha: 0),
      borderRadius: BorderRadius.circular(radius),
    ),
    child: child,
  );
}
