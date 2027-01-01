import 'package:flutter/material.dart';

/// The type scale: Geist in three weights (400, 500, 600), each size with
/// its line height and the spacing that suits it. Pages reach it through
/// the theme's TextTheme, named beside each style.
abstract final class AppText {
  static const String font = 'Geist';

  /// Inter has the letters and signs Geist doesn't (₦, ₵, ✓, Vietnamese).
  static const List<String> fallback = [
    'Inter',
    'Segoe UI',
    'Roboto',
    'Helvetica Neue',
    'Arial',
    'sans-serif',
  ];

  static TextStyle _s(
    double size,
    double line,
    FontWeight weight, [
    double spacing = 0,
  ]) => TextStyle(
    fontFamily: font,
    fontFamilyFallback: fallback,
    fontSize: size,
    height: line / size,
    fontWeight: weight,
    letterSpacing: spacing,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const _regular = FontWeight.w400;
  static const _medium = FontWeight.w500;
  static const _strong = FontWeight.w600;

  /// One big number on a phone (displayMedium).
  static final hero = _s(40, 44, _strong, -.9);

  /// Sign-in only (headlineLarge).
  static final display = _s(32, 38, _strong, -.7);

  /// The number of a figure (displaySmall).
  static final figure = _s(28, 32, _strong, -.58);

  /// A page's title on a phone.
  static final pagePhone = _s(28, 34, _strong, -.58);

  /// A page's title, or the name of the one thing a page is about
  /// (headlineMedium, headlineSmall).
  static final page = _s(24, 30, _strong, -.46);

  /// A window's title, a part of a page (titleLarge).
  static final section = _s(18, 24, _strong, -.25);

  /// A card's title (titleMedium).
  static final title = _s(15, 20, _strong, -.13);

  /// Words to read (bodyMedium), and the same made strong (titleSmall).
  static final body = _s(14, 20, _regular, -.08);
  static final strong = _s(14, 20, _strong, -.08);
  static final bodyTouch = _s(15, 22, _regular, -.1);
  static final strongTouch = _s(15, 22, _strong, -.1);

  /// Buttons, tabs, field labels (labelMedium).
  static final label = _s(13, 18, _medium);
  static final labelTouch = _s(14, 20, _medium);

  /// Buttons and tabs under a finger (labelLarge there).
  static final buttonTouch = _s(15, 20, _medium);
  static final buttonLarge = _s(14, 20, _medium);

  /// Second lines (bodySmall) and small headings, never in capitals
  /// (labelSmall).
  static final caption = _s(12, 16, _regular);
  static final captionTouch = _s(13, 18, _regular);
  static final micro = _s(12, 16, _medium);

  /// What a table's cell is written in, with a mouse or a finger: as much
  /// as can be seen at once, and still read.
  static final cell = _s(13, 18, _regular);

  /// The smallest there is: counts, keys, the bottom bar.
  static final smallest = _s(11, 14, _medium);

  static final field = body;
  static final fieldTouch = _s(16, 22, _regular);

  /// The theme's text, for a mouse or a finger.
  static TextTheme theme({
    required Color text,
    required Color muted,
    bool touch = false,
  }) {
    TextStyle c(TextStyle s) => s.copyWith(color: text);
    return TextTheme(
      displayLarge: c(hero),
      displayMedium: c(hero),
      displaySmall: c(figure),
      headlineLarge: c(display),
      headlineMedium: c(page),
      headlineSmall: c(page),
      titleLarge: c(section),
      titleMedium: c(title),
      titleSmall: c(touch ? strongTouch : strong),
      // What a TextField is typed in.
      bodyLarge: c(touch ? fieldTouch : field),
      bodyMedium: c(touch ? bodyTouch : body),
      bodySmall: (touch ? captionTouch : caption).copyWith(color: muted),
      labelLarge: c(touch ? buttonTouch : buttonLarge),
      labelMedium: c(touch ? labelTouch : label),
      labelSmall: c(micro),
    );
  }
}
