import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/app_theme.dart';
import '../../../widgets/motion.dart';

// How conversations and the Inbox's list move: short, once, and not at all
// when the device asks for less motion. What doesn't move costs nothing.

/// A message that has just come (or been sent) grows into its place from
/// its writer's side. Without [play] it's only the child.
class Arrive extends StatefulWidget {
  const Arrive({
    super.key,
    required this.play,
    required this.mine,
    required this.child,
  });

  /// Looked at once, as it's first built.
  final bool play;
  final bool mine;
  final Widget child;

  @override
  State<Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<Arrive> with SingleTickerProviderStateMixin {
  AnimationController? _in;
  bool _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    if (!widget.play || Motion.of(context, Motion.slow) == Duration.zero) {
      return;
    }
    _in = AnimationController(vsync: this, duration: Motion.slow)..forward();
  }

  @override
  void dispose() {
    _in?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = _in;
    if (run == null) return widget.child;
    final from = widget.mine ? Alignment.bottomRight : Alignment.bottomLeft;
    return AnimatedBuilder(
      animation: run,
      child: widget.child,
      builder: (context, child) {
        final t = Motion.curve.transform(run.value);
        return ClipRect(
          // Once there, its shadow and reactions may reach past it.
          clipBehavior: t < 1 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.scale(
                // (A little past its size and back.)
                scale: .84 + .16 * Curves.easeOutBack.transform(run.value),
                alignment: from,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Springs up a little as it appears (a reaction). Without [play] it's
/// only the child.
class PopIn extends StatelessWidget {
  const PopIn({super.key, required this.play, required this.child});

  final bool play;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final time = Motion.of(context, Motion.slow);
    if (!play || time == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .4, end: 1),
      duration: time,
      curve: Curves.easeOutBack,
      child: child,
      builder: (_, t, child) => Transform.scale(scale: t, child: child),
    );
  }
}

/// Changes one small thing for another (a tick, a number, an icon): the new
/// one grows in as the old one fades. Give each child a key of its own.
class SwapPop extends StatelessWidget {
  const SwapPop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    reverseDuration: Motion.of(context, Motion.press),
    switchInCurve: Curves.easeOutBack,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, t) => ScaleTransition(
      scale: Tween(begin: .5, end: 1.0).animate(t),
      child: FadeTransition(
        // (The curve goes a little past the end.)
        opacity: t.drive(_atMostOne),
        child: child,
      ),
    ),
    child: child,
  );

  static final _atMostOne = Animatable<double>.fromCallback(
    (t) => t.clamp(0.0, 1.0),
  );
}

/// A row of a list that has changed places: it slides from where it was, or
/// from further away than a row, rises and fades in where it now is. [turn]
/// changes when the list shows something else altogether, which doesn't move.
class RowGlide extends StatefulWidget {
  const RowGlide({
    super.key,
    required this.place,
    required this.turn,
    required this.child,
  });

  final int place;
  final Object turn;
  final Widget child;

  @override
  State<RowGlide> createState() => _RowGlideState();
}

class _RowGlideState extends State<RowGlide>
    with SingleTickerProviderStateMixin {
  AnimationController? _move;

  /// How far it has to come, in pixels.
  double _from = 0;
  bool _far = false;

  @override
  void didUpdateWidget(RowGlide old) {
    super.didUpdateWidget(old);
    final moved = old.place - widget.place;
    if (moved == 0 || old.turn != widget.turn) return;
    final time = Motion.of(context, Motion.slow);
    final box = context.findRenderObject();
    if (time == Duration.zero || box is! RenderBox || !box.hasSize) return;
    _far = moved.abs() > 1;
    _from = (_far ? moved.sign * .4 : moved) * box.size.height;
    (_move ??= AnimationController(vsync: this))
      ..duration = time
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _move?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final move = _move;
    // (The same place in the tree, moving or not: the row stays itself.)
    return AnimatedBuilder(
      animation: move ?? kAlwaysCompleteAnimation,
      child: widget.child,
      builder: (context, child) {
        final t = move == null ? 1.0 : Motion.curve.transform(move.value);
        return Opacity(
          opacity: _far ? t : 1,
          child: Transform.translate(
            offset: Offset(0, _from * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Lights up and fades as [count] goes up: something new came. Nothing is
/// kept for a row that nothing comes to.
class Glow extends StatefulWidget {
  const Glow({
    super.key,
    required this.count,
    required this.color,
    required this.child,
  });

  final int count;
  final Color color;
  final Widget child;

  @override
  State<Glow> createState() => _GlowState();
}

class _GlowState extends State<Glow> with SingleTickerProviderStateMixin {
  AnimationController? _run;

  @override
  void didUpdateWidget(Glow old) {
    super.didUpdateWidget(old);
    if (widget.count <= old.count ||
        Motion.of(context, Motion.slow) == Duration.zero) {
      return;
    }
    (_run ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )).forward(from: 0);
  }

  @override
  void dispose() {
    _run?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _run ?? kAlwaysCompleteAnimation,
    child: widget.child,
    builder: (context, child) {
      final left = 1 - Curves.easeInOut.transform(_run?.value ?? 1);
      return DecoratedBox(
        decoration: BoxDecoration(
          color: widget.color.withValues(alpha: widget.color.a * left),
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: child,
      );
    },
  );
}

/// Comes in from the side it's opened towards (a chat beside its list), once.
/// Give it a key of what it shows.
class SideIn extends StatelessWidget {
  const SideIn({super.key, required this.child, this.from = 18});

  final Widget child;

  /// Pixels: more than 0 from the right.
  final double from;

  @override
  Widget build(BuildContext context) {
    final time = Motion.of(context, Motion.slow);
    // With less motion it's all there from the start. The same widgets
    // either way: what's in it isn't started over as the setting changes.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: time == Duration.zero ? 1 : 0, end: 1),
      duration: time,
      curve: Motion.curve,
      child: child,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(from * (1 - t), 0),
          child: child,
        ),
      ),
    );
  }
}

/// Changes a line for another: the new one rises in as the old one fades.
/// Give each child a key of its own.
class SwapLine extends StatelessWidget {
  const SwapLine({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    reverseDuration: Motion.of(context, Motion.press),
    switchInCurve: Motion.curve,
    layoutBuilder: (now, before) =>
        Stack(alignment: Alignment.centerLeft, children: [...before, ?now]),
    transitionBuilder: (child, t) => FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .45),
          end: Offset.zero,
        ).animate(t),
        child: child,
      ),
    ),
    child: child,
  );
}

/// Gives a little under the finger or the mouse, and springs back. It only
/// looks on: the press itself is for what's in it.
class Pressed extends StatefulWidget {
  const Pressed({super.key, required this.child, this.to = .98});

  final Widget child;

  /// How small it gets.
  final double to;

  @override
  State<Pressed> createState() => _PressedState();
}

class _PressedState extends State<Pressed> {
  bool _down = false;
  Offset _at = Offset.zero;

  void _is(bool down) {
    if (down != _down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) {
      _at = e.position;
      _is(true);
    },
    // (Drawn along: the list moves, it isn't pressed.)
    onPointerMove: (e) {
      if (_down && (e.position - _at).distance > 8) _is(false);
    },
    onPointerUp: (_) => _is(false),
    onPointerCancel: (_) => _is(false),
    child: AnimatedScale(
      scale: _down ? widget.to : 1,
      duration: Motion.of(context, _down ? Motion.press : Motion.medium),
      curve: _down ? Curves.easeOut : Curves.easeOutBack,
      child: widget.child,
    ),
  );
}

/// Three dots, one after the other: someone is writing.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, required this.color, this.size = 7});

  final Color color;
  final double size;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  int _rounds = 0;
  bool _begun = false;

  /// It stops by itself after a minute: nobody writes that long without a
  /// pause, and nothing left behind keeps the screen busy.
  static const _most = 50;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun || Motion.of(context, Motion.slow) == Duration.zero) return;
    _begun = true;
    _run.addStatusListener((s) {
      if (s == AnimationStatus.completed && ++_rounds < _most) {
        unawaited(_run.forward(from: 0));
      }
    });
    unawaited(_run.forward());
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size(widget.size * 4.4, widget.size * 1.8),
        painter: _DotsPainter(_run, widget.color, widget.size),
      ),
    ),
  );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.run, this.color, this.size) : super(repaint: run);

  final Animation<double> run;
  final Color color;
  final double size;

  @override
  void paint(Canvas canvas, Size area) {
    for (var i = 0; i < 3; i++) {
      final t = (run.value * 1.6 - i * .2).clamp(0.0, 1.0);
      final up = math.sin(t * math.pi);
      canvas.drawCircle(
        Offset(
          size / 2 + i * size * 1.7,
          area.height - size / 2 - up * size * .7,
        ),
        size / 2,
        Paint()..color = color.withValues(alpha: .45 + .55 * up),
      );
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) =>
      old.color != color || old.size != size || old.run != run;
}

/// On a phone: a message drawn to the right is answered.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.onReply, required this.child});

  final VoidCallback onReply;
  final Widget child;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  /// How far it's drawn, in pixels.
  late final _at = AnimationController.unbounded(vsync: this);
  double _drawn = 0;

  static const _enough = 56.0;
  static const _most = 76.0;

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _draw(DragUpdateDetails d) {
    final before = _drawn;
    _drawn = math.max(0, _drawn + (d.primaryDelta ?? 0));
    // Harder to draw past what's needed.
    _at.value = _drawn <= _enough
        ? _drawn
        : math.min(_most, _enough + (_drawn - _enough) * .3);
    if (before < _enough && _drawn >= _enough) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void _end([DragEndDetails? _]) {
    final reply = _drawn >= _enough;
    _drawn = 0;
    unawaited(
      _at.animateTo(
        0,
        duration: Motion.of(context, Motion.medium),
        curve: Motion.curve,
      ),
    );
    if (reply) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return GestureDetector(
      onHorizontalDragUpdate: _draw,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _end,
      child: AnimatedBuilder(
        animation: _at,
        child: widget.child,
        builder: (context, child) {
          final part = (_at.value / _enough).clamp(0.0, 1.0);
          return Stack(
            children: [
              Transform.translate(
                offset: Offset(math.max(0, _at.value), 0),
                child: child,
              ),
              if (part > 0)
                Positioned(
                  left: 4,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Opacity(
                      opacity: part,
                      child: Transform.scale(
                        scale: .6 + .4 * part,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: part == 1 ? c.accent : c.neutralBg,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.reply_rounded,
                            size: 19,
                            color: part == 1 ? c.onAccent : c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
