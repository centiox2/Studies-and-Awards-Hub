import 'package:flutter/material.dart';

import 'app_sizes.dart';
import 'app_text.dart';
import 'clarity.dart';

/// How much a button matters.
enum ButtonKind {
  /// The one thing the page or window is for: filled with the accent.
  main,

  /// Other useful actions: outlined.
  second,

  /// Cancel, Clear, links in a card's heading: no edge until pointed at.
  quiet,

  /// Starts something that removes data: outlined, red words.
  delete,

  /// The last step of deleting, only in the window that asks: filled red.
  deleteForGood,
}

enum ButtonSize { small, regular, large }

/// The look of every button in the app. The theme uses it for Flutter's own
/// buttons, AppButton for the app's.
ButtonStyle buttonStyle(
  Clarity c,
  AppSizes sizes,
  ButtonKind kind, {
  ButtonSize size = ButtonSize.regular,
}) {
  final filled = kind == ButtonKind.main || kind == ButtonKind.deleteForGood;
  final outlined = kind == ButtonKind.second || kind == ButtonKind.delete;
  final height = switch (size) {
    ButtonSize.small => sizes.small,
    ButtonSize.regular => sizes.control,
    ButtonSize.large => sizes.large,
  };
  final text = switch (size) {
    ButtonSize.small => sizes.isTouch ? AppText.labelTouch : AppText.micro,
    ButtonSize.regular => sizes.isTouch ? AppText.buttonTouch : AppText.label,
    ButtonSize.large =>
      sizes.isTouch ? AppText.buttonTouch : AppText.buttonLarge,
  };
  final side = switch (size) {
    ButtonSize.small => 12.0,
    ButtonSize.regular => kind == ButtonKind.quiet ? 12.0 : 16.0,
    ButtonSize.large => 20.0,
  };
  final radius = size == ButtonSize.small ? sizes.smallRadius : sizes.radius;

  bool strong(Set<WidgetState> s) =>
      s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed);

  final fill = switch (kind) {
    ButtonKind.main => c.accent,
    ButtonKind.deleteForGood => c.danger,
    ButtonKind.second || ButtonKind.delete => c.surface,
    ButtonKind.quiet => c.press.withValues(alpha: 0),
  };
  final fillStrong = switch (kind) {
    ButtonKind.main => c.accentHover,
    ButtonKind.deleteForGood => c.dangerHover,
    ButtonKind.second => c.neutral.bg,
    ButtonKind.delete => c.red.bg,
    ButtonKind.quiet => c.press,
  };
  final letters = switch (kind) {
    ButtonKind.main => c.onAccent,
    ButtonKind.deleteForGood => Colors.white,
    ButtonKind.second => c.text,
    ButtonKind.delete => c.red.fg,
    ButtonKind.quiet => c.textSecondary,
  };

  return ButtonStyle(
    visualDensity: VisualDensity.standard,
    elevation: const WidgetStatePropertyAll(0),
    splashFactory: NoSplash.splashFactory,
    animationDuration: const Duration(milliseconds: 100),
    minimumSize: WidgetStatePropertyAll(Size(0, height)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: side)),
    textStyle: WidgetStatePropertyAll(text),
    iconSize: WidgetStatePropertyAll(
      size == ButtonSize.small ? 16 : sizes.icon,
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    ),
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled)
          ? (kind == ButtonKind.quiet ? Colors.transparent : c.neutral.bg)
          : strong(s)
          ? fillStrong
          : fill,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.textMuted : letters,
    ),
    iconColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.textMuted : letters,
    ),
    // Hover and focus are said by the fill and the edge; a press is a shade
    // over them.
    overlayColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.pressed)
          ? letters.withValues(alpha: .08)
          : Colors.transparent,
    ),
    // Keyboard focus: a 2 px ring, inside a filled button.
    side: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return BorderSide.none;
      if (s.contains(WidgetState.focused)) {
        return BorderSide(color: filled ? letters : c.accent, width: 2);
      }
      if (!outlined) return BorderSide.none;
      return BorderSide(
        color: kind == ButtonKind.delete && strong(s)
            ? c.red.solid
            : c.borderStrong,
      );
    }),
  );
}
