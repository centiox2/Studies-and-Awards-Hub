import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../motion.dart';
import '../sliding_mark.dart';

/// One page on a [PhoneBar].
@immutable
class PhoneBarItem {
  const PhoneBarItem({
    required this.icon,
    required this.label,
    this.onTap,
    this.onHold,
    this.key,
  });

  /// With how many are waiting on it, also while it's open.
  final Widget icon;
  final String label;
  final VoidCallback? onTap;

  /// Pressed and held.
  final VoidCallback? onHold;
  final Key? key;
}

/// A phone's menu, along the bottom: the sidebar laid flat. The open page is
/// on the same grey, its word at full strength, with the same gold line at
/// the edge; both slide to the next one.
class PhoneBar extends StatefulWidget {
  const PhoneBar({super.key, required this.items, required this.selected});

  final List<PhoneBarItem> items;
  final int selected;

  @override
  State<PhoneBar> createState() => _PhoneBarState();
}

class _PhoneBarState extends State<PhoneBar> {
  final _places = <GlobalKey>[];

  static const _round = BorderRadius.all(Radius.circular(Dt.rMd));
  static const _gap = EdgeInsets.fromLTRB(4, 7, 4, 5);

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final items = widget.items;
    while (_places.length < items.length) {
      _places.add(GlobalKey());
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.chrome,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: SafeArea(
        top: false,
        // Five words side by side: bigger than this, none could be read.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: SlidingMark(
            keys: _places.sublist(0, items.length),
            selected: widget.selected,
            paint: (canvas, at) => canvas
              ..drawRRect(
                _round.toRRect(_gap.deflateRect(at)),
                Paint()..color = c.selectedBg,
              )
              ..drawRRect(
                RRect.fromRectAndCorners(
                  Rect.fromLTWH(at.center.dx - 12, at.top, 24, 3),
                  bottomLeft: const Radius.circular(Dt.rMark),
                  bottomRight: const Radius.circular(Dt.rMark),
                ),
                Paint()..color = Dt.brandGold,
              ),
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                children: [
                  for (final (i, item) in items.indexed)
                    Expanded(
                      key: _places[i],
                      child: _Button(
                        item,
                        key: item.key,
                        on: i == widget.selected,
                        place: MaterialLocalizations.of(context)
                            .tabLabel(tabIndex: i + 1, tabCount: items.length),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button(this.item, {super.key, required this.on, required this.place});

  final PhoneBarItem item;
  final bool on;

  /// "Tab 2 of 5", read out.
  final String place;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final colour = on ? c.text : c.textMuted;
    return MergeSemantics(
      child: Semantics(
        selected: on,
        button: true,
        hint: place,
        child: InkWell(
          onTap: item.onTap,
          onLongPress: item.onHold,
          customBorder: const _Inside(_PhoneBarState._gap),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 13, 6, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(size: 22, color: colour),
                    child: item.icon,
                  ),
                  const SizedBox(height: 3),
                  AnimatedDefaultTextStyle(
                    duration: Motion.of(context, Motion.fast),
                    style: AppText.smallest.copyWith(
                      color: colour,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    ),
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where a press shows: on the same box as the open page's grey, though the
/// whole height can be pressed.
class _Inside extends RoundedRectangleBorder {
  const _Inside(this.gap) : super(borderRadius: _PhoneBarState._round);

  final EdgeInsets gap;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      super.getOuterPath(gap.deflateRect(rect), textDirection: textDirection);
}
