import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import 'report_style.dart';

/// One task in a phone's list, like a boarding pass: a tinted band on top
/// says how it stands and when it's due, then a tear line with a notch at
/// each side, then the task itself. The band is where a task begins and the
/// rounded foot is where it ends, whatever is written in between.
class TaskSlip extends StatelessWidget {
  const TaskSlip({
    super.key,
    required this.tone,
    required this.mark,
    required this.child,
    this.state = '',
    this.stateKey,
    this.when = '',
    this.news,
    this.trailing = const [],
    this.chosen = false,
    this.onTap,
    this.onHover,
    this.tapKey,
  });

  final Tone tone;
  final StateMark mark;

  /// How it stands ("Blocked"); empty when its date says enough.
  final String state;
  final Key? stateKey;

  /// "Due Fri 1 Jan", "Sent 15:48".
  final String when;

  /// How much is new about it (a [TaskNews]), before [trailing].
  final Widget? news;

  /// At the band's far end: its urgency, its menu.
  final List<Widget> trailing;

  /// Picked, while several are being chosen.
  final bool chosen;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHover;
  final Key? tapKey;
  final Widget child;

  static const _notch = 6.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final colours = c.tone(tone);
    final words = theme.textTheme.bodySmall?.copyWith(
      color: tone == Tone.neutral ? c.textSecondary : colours.fg,
    );
    // Known, not measured: the notches go where the band ends.
    final band = MediaQuery.textScalerOf(context).scale(16) + 24;
    return Material(
      color: chosen ? c.selectedBg : c.surface,
      shape: SlipBorder(
        seam: band,
        notch: _notch,
        side: BorderSide(
          color: chosen ? c.accent : c.border,
          width: chosen ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: tapKey,
        onTap: onTap,
        onHover: onHover,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Ink(
              height: band,
              color: tone == Tone.neutral ? c.neutral.bg : c.note(tone),
              padding: const EdgeInsets.only(left: Dt.s16, right: Dt.s4),
              child: Row(
                children: [
                  StateIcon(mark),
                  const SizedBox(width: Dt.s8),
                  if (state.isNotEmpty)
                    Text(
                      state,
                      key: stateKey,
                      maxLines: 1,
                      style: words?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  if (state.isNotEmpty && when.isNotEmpty)
                    Text(' · ', style: words),
                  Expanded(
                    child: Text(
                      when,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: state.isEmpty
                          ? words?.copyWith(fontWeight: FontWeight.w500)
                          : words,
                    ),
                  ),
                  const SizedBox(width: Dt.s8),
                  ?news,
                  ...trailing,
                  // The menu brings room of its own; other things need some.
                  if (trailing.isEmpty) const SizedBox(width: Dt.s8),
                ],
              ),
            ),
            CustomPaint(
              painter: _TearLine(c.border, _notch + 6),
              size: const Size.fromHeight(1),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// The dashes a slip would be torn along.
class _TearLine extends CustomPainter {
  const _TearLine(this.color, this.inset);
  final Color color;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = inset; x < size.width - inset; x += 8) {
      final end = (x + 4).clamp(0.0, size.width - inset);
      canvas.drawLine(Offset(x, .5), Offset(end, .5), paint);
    }
  }

  @override
  bool shouldRepaint(_TearLine old) => old.color != color || old.inset != inset;
}

/// A rounded card with a half-round notch at each side, [seam] from its top.
class SlipBorder extends ShapeBorder {
  const SlipBorder({
    required this.seam,
    required this.notch,
    this.side = BorderSide.none,
  });

  final double seam;
  final double notch;
  final BorderSide side;

  Path _path(Rect r) {
    const corner = Radius.circular(Dt.rMd);
    const k = Dt.rMd;
    final bite = Radius.circular(notch);
    final y = r.top + seam;
    return Path()
      ..moveTo(r.left + k, r.top)
      ..lineTo(r.right - k, r.top)
      ..arcToPoint(Offset(r.right, r.top + k), radius: corner)
      ..lineTo(r.right, y - notch)
      ..arcToPoint(Offset(r.right, y + notch), radius: bite, clockwise: false)
      ..lineTo(r.right, r.bottom - k)
      ..arcToPoint(Offset(r.right - k, r.bottom), radius: corner)
      ..lineTo(r.left + k, r.bottom)
      ..arcToPoint(Offset(r.left, r.bottom - k), radius: corner)
      ..lineTo(r.left, y + notch)
      ..arcToPoint(Offset(r.left, y - notch), radius: bite, clockwise: false)
      ..lineTo(r.left, r.top + k)
      ..arcToPoint(Offset(r.left + k, r.top), radius: corner)
      ..close();
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none) return;
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) =>
      SlipBorder(seam: seam * t, notch: notch * t, side: side.scale(t));

  @override
  bool operator ==(Object other) =>
      other is SlipBorder &&
      other.seam == seam &&
      other.notch == notch &&
      other.side == side;

  @override
  int get hashCode => Object.hash(seam, notch, side);
}
