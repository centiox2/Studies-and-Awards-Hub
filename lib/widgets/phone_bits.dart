import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'menu_row.dart';

/// Phones: a page's main action as a round gold button in the bottom
/// right corner, over the page (as in the My week design).
class PhoneFab extends StatelessWidget {
  const PhoneFab({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon = Icons.add,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Dt.brandGold,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: .3),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 56,
          height: 56,
          child: Icon(icon, size: 28, color: const Color(0xFF1B1B1D)),
        ),
      ),
    ),
  );
}

/// [page] with [fab] in its bottom right corner (nothing when null).
class WithPhoneFab extends StatelessWidget {
  const WithPhoneFab({super.key, required this.page, this.fab});

  final Widget page;
  final Widget? fab;

  @override
  Widget build(BuildContext context) {
    // The same shape with and without it: the page would start again, back
    // at its top, when the button comes or goes.
    return Stack(
      children: [
        Positioned.fill(child: page),
        if (fab case final fab?)
          PositionedDirectional(end: 16, bottom: 16, child: fab),
      ],
    );
  }
}

/// One choice in a [PhoneMoreMenu].
typedef PhoneMenuItem = ({
  Key key,
  IconData icon,
  String label,
  VoidCallback onTap,
});

/// Phones: a page's other actions behind "⋯" (a row of buttons wraps
/// into a muddle on a narrow screen).
class PhoneMoreMenu extends StatelessWidget {
  const PhoneMoreMenu({
    super.key,
    required this.items,
    this.tooltip = 'More actions',
    this.outlined = true,
  });

  final List<PhoneMenuItem> items;
  final String tooltip;

  /// A ring round it; without, it sits among plain icon buttons.
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final c = context.clarity;
    return PopupMenuButton<int>(
      tooltip: tooltip,
      onSelected: (i) => items[i].onTap(),
      itemBuilder: (_) => [
        for (final (i, item) in items.indexed)
          PopupMenuItem(
            key: item.key,
            value: i,
            height: Dt.menuRow,
            child: MenuRow(item.icon, item.label),
          ),
      ],
      child: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: outlined ? Border.all(color: c.border) : null,
        ),
        child: Icon(Icons.more_horiz, size: 20, color: c.text),
      ),
    );
  }
}
