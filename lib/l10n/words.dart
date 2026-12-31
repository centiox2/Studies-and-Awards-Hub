import 'package:flutter/widgets.dart';

import 'swahili.dart';

/// The languages the app can be in (docs/languages.md).
enum AppLanguage {
  english('en', 'English'),
  swahili('sw', 'Kiswahili');

  const AppLanguage(this.code, this.label);
  final String code;

  /// Its own name, the same in every language.
  final String label;
}

/// The words the pages are in now, or null for the English they're written in.
Map<String, String>? _words;

/// Puts the app's words in [l]. (The pages are drawn again by
/// `languageProvider`, which keeps the choice too.)
void useLanguage(AppLanguage l) =>
    _words = l == AppLanguage.swahili ? swahili : null;

/// [en] in the app's language; as it is when there's no translation. Only
/// for the app's own words: never for a name, a title or anything typed.
String tr(String en) => _words?[en] ?? en;

/// A [Text] of the app's own words, shown in the app's language.
class TrText extends Text {
  const TrText(
    super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    this.typed = false,
  });

  /// Somebody wrote it (a name, a question): it's never translated. For the
  /// shared parts, which mostly hold the app's own words.
  final bool typed;

  @override
  String? get data => switch (super.data) {
    final en? when !typed => tr(en),
    final same => same,
  };
}
