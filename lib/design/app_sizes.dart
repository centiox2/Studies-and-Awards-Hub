import 'package:flutter/material.dart';

/// How big controls are: [computer] (or [compact]) for a mouse, [touch] for
/// a finger. The
/// shared parts read it with `context.sizes`, so one part serves both; which
/// one applies is set once, by the theme (`touchTargets`).
@immutable
class AppSizes extends ThemeExtension<AppSizes> {
  const AppSizes._({
    required this.isTouch,
    required this.small,
    required this.control,
    required this.large,
    required this.chip,
    required this.menuRow,
    required this.listRow,
    required this.tag,
    required this.tick,
    required this.radius,
    required this.smallRadius,
    required this.icon,
    required this.iconButton,
  });

  final bool isTouch;

  /// Small buttons (in a card's heading, a row).
  final double small;

  /// Buttons and fields.
  final double control;

  /// The one big button of a page or window.
  final double large;
  final double chip;
  final double menuRow;
  final double listRow;
  final double tag;
  final double tick;

  /// The corners of buttons and fields.
  final double radius;
  final double smallRadius;

  /// Icons in buttons, fields and rows.
  final double icon;

  /// Icons that are a button by themselves.
  final double iconButton;

  static const computer = AppSizes._(
    isTouch: false,
    small: 28,
    control: 36,
    large: 44,
    chip: 36,
    menuRow: 34,
    listRow: 48,
    tag: 22,
    tick: 18,
    radius: 8,
    smallRadius: 6,
    icon: 16,
    iconButton: 18,
  );

  /// For a mouse, with more on the screen (Settings › Appearance).
  static const compact = AppSizes._(
    isTouch: false,
    small: 26,
    control: 32,
    large: 40,
    chip: 30,
    menuRow: 30,
    listRow: 40,
    tag: 20,
    tick: 16,
    radius: 8,
    smallRadius: 6,
    icon: 16,
    iconButton: 18,
  );

  static const touch = AppSizes._(
    isTouch: true,
    small: 36,
    control: 48,
    large: 48,
    chip: 36,
    menuRow: 52,
    listRow: 60,
    tag: 24,
    tick: 24,
    radius: 12,
    smallRadius: 8,
    icon: 20,
    iconButton: 24,
  );

  static AppSizes of(ThemeData theme) =>
      theme.extension<AppSizes>() ?? computer;

  @override
  AppSizes copyWith() => this;

  @override
  AppSizes lerp(ThemeExtension<AppSizes>? other, double t) =>
      other is AppSizes && t >= .5 ? other : this;
}

extension AppSizesContext on BuildContext {
  AppSizes get sizes => AppSizes.of(Theme.of(this));
}

/// The widths of windows. Whatever is above [small] is a whole page on a
/// phone.
abstract final class WindowWidth {
  /// A question or one field.
  static const small = 400.0;

  /// A form or a picker.
  static const medium = 560.0;

  /// A form with a side part, a preview.
  static const large = 760.0;

  /// A task with its conversation, a record.
  static const workspace = 1100.0;
}
