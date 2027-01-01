import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../l10n/words.dart';

/// A menu row in the desktop-app style: a muted 16px icon, the label, and
/// the keyboard shortcut (if any) in a quiet key cap at the end.
class MenuRow extends StatelessWidget {
  const MenuRow(
    this.icon,
    this.label, {
    super.key,
    this.shortcut,
    this.danger = false,
  });

  final IconData? icon;
  final String label;

  /// Shown at the end, e.g. "Ctrl K".
  final String? shortcut;

  /// A destructive action: red.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final colour = danger ? c.negativeFg : null;
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: colour ?? c.textMuted),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: TrText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: colour),
          ),
        ),
        if (shortcut != null) ...[const SizedBox(width: 16), KeyCap(shortcut!)],
      ],
    );
  }
}

/// A keyboard shortcut, quiet: "Ctrl K".
class KeyCap extends StatelessWidget {
  const KeyCap(this.keys, {super.key});

  final String keys;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: c.neutralBg,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Text(
        keys,
        style: TextStyle(
          fontFamily: Dt.font,
          fontSize: AppText.smallest.fontSize,
          fontWeight: FontWeight.w600,
          color: c.textMuted,
          height: 1.3,
        ),
      ),
    );
  }
}
