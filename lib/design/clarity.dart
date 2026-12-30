import 'package:flutter/material.dart';

import 'tone.dart';

/// A tone's colours: the tint behind a tag, the words on it, and the full
/// colour for a dot, an icon or a bar.
typedef ToneSet = ({Color bg, Color fg, Color solid});

/// The colours of the design system, light and dark. Read them with
/// `context.clarity` or `Clarity.of(theme)`; no page writes a colour of its
/// own. test/design_system_test.dart checks that every pair is readable.
@immutable
class Clarity extends ThemeExtension<Clarity> {
  const Clarity._({
    required this.brightness,
    required this.bg,
    required this.chrome,
    required this.surface,
    required this.surfaceRaised,
    required this.sunk,
    required this.fill,
    required this.selectedBg,
    required this.borderSubtle,
    required this.border,
    required this.borderStrong,
    required this.control,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.faint,
    required this.accent,
    required this.accentHover,
    required this.onAccent,
    required this.hover,
    required this.press,
    required this.focus,
    required this.scrim,
    required this.track,
    required this.gridline,
    required this.neutral,
    required this.blue,
    required this.purple,
    required this.green,
    required this.amber,
    required this.red,
    required this.danger,
    required this.dangerHover,
    required this.noticeBg,
    required this.tipBg,
    required this.tipFg,
    required this.seriesNew,
    required this.seriesExisting,
    required this.seriesThird,
    required this.seriesFourth,
    required this.people,
  });

  final Brightness brightness;

  // ---- Surfaces ------------------------------------------------------------

  /// The page.
  final Color bg;

  /// The menu and bars round the page: a little quieter than it.
  final Color chrome;

  /// Cards.
  final Color surface;

  /// What floats: menus, windows, messages.
  final Color surfaceRaised;

  /// Inside a field.
  final Color sunk;

  /// A card that opens something, under the pointer.
  final Color fill;

  /// The chosen row, page, chip or part.
  final Color selectedBg;

  // ---- Lines ---------------------------------------------------------------

  /// Between the rows of one card.
  final Color borderSubtle;

  /// Round a card.
  final Color border;

  /// Round a button, and a card under the pointer.
  final Color borderStrong;

  /// Round a field or a tick box: at least 3:1, so it can be seen.
  final Color control;

  // ---- Words ---------------------------------------------------------------

  final Color text;
  final Color textSecondary;

  /// Labels, captions and second lines: the quietest words may be.
  final Color textMuted;

  /// Icons that only decorate. Too faint for words.
  final Color faint;

  // ---- The accent ----------------------------------------------------------

  /// The main button, the open tab's line, links: the logo's navy in light,
  /// its gold in dark.
  final Color accent;
  final Color accentHover;
  final Color onAccent;

  // ---- What a control does -------------------------------------------------

  /// Laid over what's under the pointer, or pressed.
  final Color hover;
  final Color press;

  /// The soft ring round a field being typed in.
  final Color focus;

  /// Over the page behind a window.
  final Color scrim;

  /// Behind a bar's filled part.
  final Color track;
  final Color gridline;

  // ---- Tones ---------------------------------------------------------------

  final ToneSet neutral;
  final ToneSet blue;
  final ToneSet purple;
  final ToneSet green;
  final ToneSet amber;
  final ToneSet red;

  /// The filled button that deletes, in white letters.
  final Color danger;
  final Color dangerHover;

  /// A notice over a page or an AI card: amber at half strength.
  final Color noticeBg;

  /// A tooltip.
  final Color tipBg;
  final Color tipFg;

  // ---- Data ----------------------------------------------------------------

  /// New clients, existing clients, money, and a fourth series.
  final Color seriesNew;
  final Color seriesExisting;
  final Color seriesThird;
  final Color seriesFourth;

  /// The discs behind people's initials.
  final List<({Color disc, Color letters})> people;

  // ---- By meaning ----------------------------------------------------------

  Color get positiveBg => green.bg;
  Color get positiveFg => green.fg;
  Color get warningBg => amber.bg;
  Color get warningFg => amber.fg;
  Color get negativeFg => red.fg;
  Color get neutralBg => neutral.bg;
  Color get neutralFg => neutral.fg;

  /// Behind a chosen row or option. Grey: the accent is for the main button.
  Color get accentSoft => selectedBg;

  /// The words, edge and button of a notice: calm, on its tint.
  Color get noticeFg => textSecondary;
  Color get noticeBorder => noticeBg;
  Color get noticeBtnBorder => borderStrong;

  /// The logo's gold.
  Color get brandGold => gold;
  static const gold = Color(0xFFF5B400);

  /// Letters on the logo's gold, in light and dark.
  static const onGold = Color(0xFF1C1C1A);

  ToneSet tone(Tone t) => switch (t) {
    Tone.neutral => neutral,
    Tone.blue => blue,
    Tone.purple => purple,
    Tone.green => green,
    Tone.amber => amber,
    Tone.red => red,
  };

  /// The tint behind a notice of tone [t]: half as strong as a tag's.
  Color note(Tone t) =>
      t == Tone.neutral ? neutral.bg : Color.lerp(bg, tone(t).bg, .55)!;

  /// The disc for a person: the same for the same first name on every page.
  ({Color disc, Color letters}) person(String name) =>
      people[personPlace(name)];

  /// Which of [people] is theirs.
  int personPlace(String name) {
    final first = name.trim().toLowerCase().split(RegExp(r'\s+')).first;
    var h = 0;
    for (final unit in first.codeUnits) {
      h = (h * 31 + unit) & 0x3fffffff;
    }
    return h % people.length;
  }

  // ---- Shadows -------------------------------------------------------------

  static const _warm = Color(0xFF23211C);

  /// Under a card or a button. None in dark, where the edge does the work.
  List<BoxShadow> get shadowCard => brightness == Brightness.dark
      ? const []
      : [
          BoxShadow(
            color: _warm.withValues(alpha: .05),
            offset: const Offset(0, 1),
            blurRadius: 2,
          ),
        ];

  /// Menus, messages and the floating button. Its first layer is the edge.
  List<BoxShadow> get shadowFloat => brightness == Brightness.dark
      ? [
          BoxShadow(
            color: Colors.white.withValues(alpha: .09),
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: .5),
            offset: const Offset(0, 10),
            blurRadius: 28,
          ),
        ]
      : [
          BoxShadow(color: _warm.withValues(alpha: .08), spreadRadius: 1),
          BoxShadow(
            color: _warm.withValues(alpha: .06),
            offset: const Offset(0, 1),
            blurRadius: 2,
          ),
          BoxShadow(
            color: _warm.withValues(alpha: .12),
            offset: const Offset(0, 10),
            blurRadius: 28,
          ),
        ];

  /// Windows.
  List<BoxShadow> get shadowWindow => brightness == Brightness.dark
      ? [
          BoxShadow(
            color: Colors.white.withValues(alpha: .09),
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: .6),
            offset: const Offset(0, 24),
            blurRadius: 64,
          ),
        ]
      : [
          BoxShadow(color: _warm.withValues(alpha: .08), spreadRadius: 1),
          BoxShadow(
            color: _warm.withValues(alpha: .06),
            offset: const Offset(0, 2),
            blurRadius: 6,
          ),
          BoxShadow(
            color: _warm.withValues(alpha: .20),
            offset: const Offset(0, 24),
            blurRadius: 64,
          ),
        ];

  // ---- The two sets --------------------------------------------------------

  static const _white = Color(0xFFFFFFFF);

  /// Light: white cards on a warm off-white page.
  static const light = Clarity._(
    brightness: Brightness.light,
    bg: Color(0xFFFCFBF9),
    chrome: Color(0xFFF4F3F1),
    surface: _white,
    surfaceRaised: _white,
    sunk: _white,
    fill: Color(0xFFF8F8F6),
    selectedBg: Color(0xFFE7E6E4),
    borderSubtle: Color(0xFFF1F0EE),
    border: Color(0xFFE7E6E4),
    borderStrong: Color(0xFFD8D7D6),
    control: Color(0xFF91908F),
    text: Color(0xFF1C1C1A),
    textSecondary: Color(0xFF444442),
    textMuted: Color(0xFF686766),
    faint: Color(0xFF878684),
    accent: Color(0xFF001A45),
    accentHover: Color(0xFF0B2E6B),
    onAccent: _white,
    hover: Color(0x0923211C),
    press: Color(0x1223211C),
    focus: Color(0x40001A45),
    scrim: Color(0x66141311),
    track: Color(0xFFECEBE9),
    gridline: Color(0xFFF1F0EE),
    neutral: (
      bg: Color(0xFFF0EFED),
      fg: Color(0xFF4E4D4B),
      solid: Color(0xFF73716F),
    ),
    blue: (
      bg: Color(0xFFE4EDFF),
      fg: Color(0xFF1D4ED8),
      solid: Color(0xFF2563EB),
    ),
    purple: (
      bg: Color(0xFFEFE9FE),
      fg: Color(0xFF6D28D9),
      solid: Color(0xFF7C3AED),
    ),
    green: (
      bg: Color(0xFFE3F6EA),
      fg: Color(0xFF146C3E),
      solid: Color(0xFF16834A),
    ),
    amber: (
      bg: Color(0xFFFDF0DC),
      fg: Color(0xFF8F4A00),
      solid: Color(0xFFC2700A),
    ),
    red: (
      bg: Color(0xFFFDE8E8),
      fg: Color(0xFFB42318),
      solid: Color(0xFFD92D20),
    ),
    danger: Color(0xFFC9302A),
    dangerHover: Color(0xFFB42318),
    noticeBg: Color(0xFFFDF5E9),
    tipBg: Color(0xFF282726),
    tipFg: _white,
    seriesNew: Color(0xFFD4691C),
    seriesExisting: Color(0xFF5468F0),
    seriesThird: Color(0xFF0E9F75),
    seriesFourth: Color(0xFFE0517A),
    people: [
      (disc: gold, letters: onGold),
      (disc: Color(0xFF0B2E6B), letters: _white),
      (disc: Color(0xFF0E7C66), letters: _white),
      (disc: Color(0xFF7C3AED), letters: _white),
      (disc: Color(0xFFC2410C), letters: _white),
      (disc: Color(0xFF2563EB), letters: _white),
    ],
  );

  /// Dark: warm near-black, cards told apart by a hairline.
  static const dark = Clarity._(
    brightness: Brightness.dark,
    bg: Color(0xFF121110),
    chrome: Color(0xFF0D0C0B),
    surface: Color(0xFF191917),
    surfaceRaised: Color(0xFF222120),
    sunk: Color(0xFF121110),
    fill: Color(0xFF1E1E1C),
    selectedBg: Color(0xFF2B2A28),
    borderSubtle: Color(0xFF21201F),
    border: Color(0xFF282726),
    borderStrong: Color(0xFF373635),
    control: Color(0xFF6E6D6B),
    text: Color(0xFFF4F3F1),
    textSecondary: Color(0xFFCBCAC8),
    textMuted: Color(0xFF9C9B99),
    faint: Color(0xFF757472),
    accent: gold,
    accentHover: Color(0xFFFFC62E),
    onAccent: Color(0xFF121110),
    hover: Color(0x0AF7F5F0),
    press: Color(0x14F7F5F0),
    focus: Color(0x59F5B400),
    scrim: Color(0x99000000),
    track: Color(0xFF2C2B2A),
    gridline: Color(0xFF201F1E),
    neutral: (
      bg: Color(0xFF282726),
      fg: Color(0xFFCBCAC8),
      solid: Color(0xFF9C9B99),
    ),
    blue: (
      bg: Color(0xFF17284A),
      fg: Color(0xFFA9C3FF),
      solid: Color(0xFF6EA0FF),
    ),
    purple: (
      bg: Color(0xFF2A2342),
      fg: Color(0xFFC9B8FF),
      solid: Color(0xFFB79CFF),
    ),
    green: (
      bg: Color(0xFF14301F),
      fg: Color(0xFF86EFAC),
      solid: Color(0xFF4ADE80),
    ),
    amber: (
      bg: Color(0xFF3A2A10),
      fg: Color(0xFFFFC97A),
      solid: Color(0xFFF5A93B),
    ),
    red: (
      bg: Color(0xFF3A1B1E),
      fg: Color(0xFFFFB4B4),
      solid: Color(0xFFFF8A8A),
    ),
    danger: Color(0xFFD03A33),
    dangerHover: Color(0xFFB42318),
    noticeBg: Color(0xFF281F10),
    tipBg: Color(0xFF282726),
    tipFg: Color(0xFFF4F3F1),
    seriesNew: Color(0xFFF0A15E),
    seriesExisting: Color(0xFF7B8CFF),
    seriesThird: Color(0xFF2FD4A0),
    seriesFourth: Color(0xFFFF9DB6),
    people: [
      (disc: gold, letters: onGold),
      (disc: Color(0xFF3B62AE), letters: _white),
      (disc: Color(0xFF0E7C66), letters: _white),
      (disc: Color(0xFF7C3AED), letters: _white),
      (disc: Color(0xFFB8430F), letters: _white),
      (disc: Color(0xFF2B63D9), letters: _white),
    ],
  );

  static Clarity forBrightness(Brightness b) =>
      b == Brightness.light ? light : dark;

  static Clarity of(ThemeData theme) =>
      theme.extension<Clarity>() ?? forBrightness(theme.brightness);

  @override
  Clarity copyWith() => this;

  /// Light and dark switch at once (see ClientTrackerApp), never through
  /// colours in between.
  @override
  Clarity lerp(ThemeExtension<Clarity>? other, double t) =>
      other is Clarity && t >= .5 ? other : this;
}

extension ClarityContext on BuildContext {
  /// The colours for the current theme.
  Clarity get clarity => Clarity.of(Theme.of(this));
}
