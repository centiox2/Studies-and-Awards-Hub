import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// A bordered card whose rows are made only as they come near the screen: it
/// looks as a card with a column of rows does, however many there are.
class SliverCard extends StatelessWidget {
  const SliverCard({super.key, required this.sliver});

  /// The rows ([row] for each of them, so the corners stay round).
  final Widget sliver;

  /// Row [i] of [count], with the corners of the card cut off it.
  static Widget row(int i, int count, Widget child) {
    if (i > 0 && i < count - 1) return child;
    const round = Radius.circular(Dt.rMd - 1);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: i == 0 ? round : Radius.zero,
        bottom: i == count - 1 ? round : Radius.zero,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      sliver: SliverPadding(padding: const EdgeInsets.all(1), sliver: sliver),
    );
  }
}

/// [sliver] no wider than [max], with [pad] at both sides: in the middle of
/// the page, or [atStart].
class SliverWidth extends StatelessWidget {
  const SliverWidth({
    super.key,
    required this.max,
    required this.sliver,
    this.pad = 0,
    this.atStart = false,
  });

  final double max;
  final double pad;
  final bool atStart;
  final Widget sliver;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final spare = math.max(0.0, constraints.crossAxisExtent - 2 * pad - max);
      return SliverPadding(
        padding: EdgeInsetsDirectional.only(
          start: pad + (atStart ? 0 : spare / 2),
          end: pad + (atStart ? spare : spare / 2),
        ),
        sliver: sliver,
      );
    },
  );
}
