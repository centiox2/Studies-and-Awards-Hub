import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The office's navy with its gold: the panels that greet (sign-in, Home,
/// an assigned task, Settings › Updates).
class NavyPanel {
  const NavyPanel._({
    required this.bg,
    required this.text,
    required this.soft,
    required this.muted,
    required this.gold,
  });

  final Color bg;
  final Color text;

  /// A lighter navy, for what sits on it.
  final Color soft;
  final Color muted;
  final Color gold;

  static const _light = NavyPanel._(
    bg: Dt.brandNavy,
    text: Color(0xFFFFFFFF),
    soft: Color(0xFF26375F),
    muted: Color(0xFFB9C3D9),
    gold: Clarity.gold,
  );

  static const _dark = NavyPanel._(
    bg: Color(0xFF14336E),
    text: Color(0xFFF7F8F8),
    soft: Color(0xFF274781),
    muted: Color(0xFFB9C3D9),
    gold: Clarity.gold,
  );

  static NavyPanel of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

/// A button on a [NavyPanel]: gold for the main one, a lighter navy for the
/// others.
ButtonStyle navyButton(
  BuildContext context, {
  required bool main,
  bool tall = false,
}) {
  final look = NavyPanel.of(context);
  final sizes = context.sizes;
  final letters = Theme.of(context).textTheme;
  final words = sizes.isTouch ? letters.titleSmall : letters.labelLarge;
  final ink = main ? Dt.brandNavy : look.text;
  return TextButton.styleFrom(
    backgroundColor: main ? look.gold : look.soft,
    foregroundColor: ink,
    // The theme's own buttons have quieter icons; not on navy.
    iconColor: ink,
    disabledBackgroundColor: look.soft,
    disabledForegroundColor: look.muted,
    disabledIconColor: look.muted,
    overlayColor: ink,
    side: BorderSide.none,
    minimumSize: Size(0, sizes.isTouch || tall ? 48 : 40),
    padding: const EdgeInsets.symmetric(horizontal: Dt.s16),
    textStyle: words?.copyWith(fontWeight: FontWeight.w600),
    visualDensity: VisualDensity.standard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(sizes.radius),
    ),
  );
}
