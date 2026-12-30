import 'package:flutter/material.dart';

import '../../widgets/motion.dart';

/// Something that scrolls without a bar: where there's more of it, its edge
/// fades into [color], so a list that goes on doesn't look like it's over.
class EdgeFade extends StatefulWidget {
  const EdgeFade({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  State<EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<EdgeFade> {
  bool _above = false;
  bool _below = false;

  bool _see(ScrollMetrics m) {
    if (m.axis != Axis.vertical) return false;
    final above = m.extentBefore > 1;
    final below = m.extentAfter > 1;
    if (above != _above || below != _below) {
      setState(() {
        _above = above;
        _below = below;
      });
    }
    return false;
  }

  Widget _edge(bool on, {required bool top}) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: 36,
    child: IgnorePointer(
      child: AnimatedOpacity(
        key: ValueKey(top ? 'more-above' : 'more-below'),
        opacity: on ? 1 : 0,
        duration: Motion.of(context, Motion.fast),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [widget.color, widget.color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => n.depth == 0 && _see(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => n.depth == 0 && _see(n.metrics),
          child: widget.child,
        ),
      ),
      _edge(_above, top: true),
      _edge(_below, top: false),
    ],
  );
}
