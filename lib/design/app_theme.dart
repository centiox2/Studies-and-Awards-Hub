import 'package:flutter/material.dart';

/// Design system for S&A Hub: "Clarity".
///
/// Calm and data-focused: quiet navigation beside a neutral workspace, the
/// Studies and Awards navy as the one accent (the logo's gold in dark mode),
/// an orange/blue pair for data and
/// plain status colours. The rules every screen follows:
///
///  1. **Numbers first.** The key figure on a card is the biggest thing on
///     it; labels are small and grey. Numbers use tabular figures ([Dt.tab]).
///  2. **One accent.** [Clarity.accent] is the only brand colour: the
///     primary button, the active menu item, links and simple meters.
///  3. **Data colours mean data.** Orange is always new clients, blue is
///     always existing clients — never decoration.
///  4. **Status is spelled out.** A coloured status always has a word too
///     ([StatusPill]).
///  5. **Empty is not zero.** A day not yet entered shows "—".
///  6. **Quiet chrome.** 1px borders, no shadows, no gradients.
abstract final class Dt {
  // ---- Radius -------------------------------------------------------------
  static const double rSm = 6; // buttons, inputs, menu items
  static const double rMd = 8; // cards
  static const double rLg = 12; // dialogs, menus' outer edge
  static const double rTag = 4; // tags, chips, status labels

  /// A menu row: compact, as in desktop apps.
  static const double menuRow = 34;
  static const double rPill = 999; // pills and chips

  // ---- Spacing (4px grid) -------------------------------------------------
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s40 = 40;
  static const double s44 = 44;

  /// Gap between cards.
  static const double gap = 16;

  /// Max width of a page's content. Every page uses it (Overview included),
  /// so on a 1080p screen each fills the space beside the menu and lines
  /// up under its title; only wider screens leave margins.
  static const double contentMaxWidth = 1680;

  /// The company behind the app, shown beside the logo.
  static const String companyName = 'Studies and Awards Limited';

  /// The short form in the sidebar.
  static const String companyShort = 'Studies & Awards';

  /// The app's name, everywhere people see it.
  static const String appName = 'S&A Hub';

  /// The "sa" logo on its own light square.
  static const String logoAsset = 'assets/branding/logo-square.png';

  /// The typeface (bundled).
  static const String font = 'Inter';

  // ---- Brand ----------------------------------------------------------------

  /// Studies and Awards Limited navy and gold, from the logo (for the logo
  /// and exported documents; screens use [Clarity.accent]).
  static const Color brandNavy = Color(0xFF001A45);
  static const Color brandGold = Color(0xFFF5B400);

  /// The accent: the brand navy on light, the brand gold on dark.
  static Color brand(Brightness b) => Clarity.forBrightness(b).accent;

  /// Money: revenue bars and figures. A clear "cash" green that reads on
  /// both the light and the dark page.
  static Color money(Brightness b) =>
      b == Brightness.dark ? const Color(0xFF2FD4A0) : const Color(0xFF0E9F75);

  /// Text and icons on [brand].
  static Color onBrand(Brightness b) => Clarity.forBrightness(b).onAccent;

  // ---- Data colours ---------------------------------------------------------

  /// New clients (orange).
  static Color newGreen(Brightness b) => Clarity.forBrightness(b).seriesNew;
  static Color newGreenBright(Brightness b) => newGreen(b);

  /// Existing clients (blue).
  static Color existingBlue(Brightness b) =>
      Clarity.forBrightness(b).seriesExisting;
  static Color existingBlueBright(Brightness b) => existingBlue(b);

  /// Positive status text ("Entered", "Active").
  static Color statusGreen(Brightness b) => Clarity.forBrightness(b).positiveFg;

  // ---- Typography helpers ---------------------------------------------------

  static const List<String> _monoFallback = [
    'Consolas',
    'Cascadia Mono',
    'Menlo',
    'DejaVu Sans Mono',
    'monospace',
  ];

  /// Segmented buttons on a phone: tighter, so several segments fit.
  static const ButtonStyle phoneSegments = ButtonStyle(
    visualDensity: VisualDensity.compact,
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
  );

  /// Monospace with tabular figures (codes, references).
  static TextStyle mono(
    BuildContext context, {
    double? size,
    FontWeight? weight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: _monoFallback,
      fontFeatures: const [FontFeature.tabularFigures()],
      fontSize: size,
      fontWeight: weight,
      color: color ?? scheme.onSurface,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  /// Tabular figures on any style, so columns of numbers line up.
  static TextStyle tab(TextStyle base) =>
      base.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  /// Labels, captions, dates, empty cells.
  static Color textMuted(ThemeData theme) => Clarity.of(theme).textMuted;

  /// The faintest text (placeholders, disabled).
  static Color textFaint(ThemeData theme) =>
      Clarity.of(theme).textMuted.withValues(alpha: 0.75);
}

/// The Clarity colour tokens, light and dark (see the design kit's
/// tokens.css). Read with `Clarity.of(Theme.of(context))` or
/// `context.clarity`.
@immutable
class Clarity extends ThemeExtension<Clarity> {
  const Clarity({
    required this.bg,
    required this.chrome,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.borderSubtle,
    required this.borderStrong,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentHover,
    required this.accentSoft,
    required this.onAccent,
    required this.seriesNew,
    required this.seriesExisting,
    required this.seriesThird,
    required this.seriesFourth,
    required this.track,
    required this.gridline,
    required this.positiveBg,
    required this.positiveFg,
    required this.warningBg,
    required this.warningFg,
    required this.noticeBg,
    required this.noticeBorder,
    required this.noticeFg,
    required this.noticeBtnBorder,
    required this.neutralBg,
    required this.neutralFg,
    required this.negativeFg,
    required this.focus,
    required this.brandGold,
    required this.selectedBg,
  });

  final Color bg;
  final Color chrome;
  final Color surface;
  final Color surfaceRaised;
  final Color border;
  final Color borderSubtle;
  final Color borderStrong;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentHover;
  final Color accentSoft;
  final Color onAccent;
  final Color seriesNew;
  final Color seriesExisting;
  final Color seriesThird;
  final Color seriesFourth;
  final Color track;
  final Color gridline;
  final Color positiveBg;
  final Color positiveFg;
  final Color warningBg;
  final Color warningFg;
  final Color noticeBg;
  final Color noticeBorder;
  final Color noticeFg;
  final Color noticeBtnBorder;
  final Color neutralBg;
  final Color neutralFg;
  final Color negativeFg;

  /// The focus ring.
  final Color focus;

  /// The logo's gold (snackbar actions; the dark theme's accent).
  final Color brandGold;

  /// The chosen segment of a segmented control.
  final Color selectedBg;

  /// The light counterpart of [dark]: white surfaces on a pale grey page,
  /// the same hairline borders and data colours, and the brand navy as the
  /// accent (gold text is unreadable on white).
  static const light = Clarity(
    bg: Color(0xFFFAFAFA),
    chrome: Color(0xFFF3F3F4),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFFFFFFF),
    border: Color(0xFFE6E6E9),
    borderSubtle: Color(0xFFEFEFF1),
    borderStrong: Color(0xFFD9D9DD),
    text: Color(0xFF1F2023),
    textSecondary: Color(0xFF3C4149),
    textMuted: Color(0xFF66656E),
    accent: Color(0xFF001A45),
    accentHover: Color(0xFF0B2E6B),
    accentSoft: Color(0xFFFFF3CC),
    onAccent: Color(0xFFFFFFFF),
    seriesNew: Color(0xFFE5873E),
    seriesExisting: Color(0xFF5468F0),
    seriesThird: Color(0xFF0E9F75),
    seriesFourth: Color(0xFFE0517A),
    track: Color(0xFFEDEDEF),
    gridline: Color(0xFFF1F1F3),
    positiveBg: Color(0xFFE6F6EE),
    positiveFg: Color(0xFF16794A),
    warningBg: Color(0xFFFFF4D6),
    warningFg: Color(0xFF8A5A00),
    noticeBg: Color(0xFFFFF9E8),
    noticeBorder: Color(0xFFF1DE9F),
    noticeFg: Color(0xFF7A5200),
    noticeBtnBorder: Color(0xFFE3CB7E),
    neutralBg: Color(0xFFF0F0F2),
    neutralFg: Color(0xFF4B4D55),
    negativeFg: Color(0xFFC42B2B),
    focus: Color(0x40001A45),
    brandGold: Color(0xFFF5B400),
    selectedBg: Color(0xFFE8E8EB),
  );

  /// The redesign's palette (designs/SA-Hub-designs): near-black
  /// blue-grey surfaces separated by hairline borders, the logo's gold as
  /// the one accent, and colour kept for data and status.
  static const dark = Clarity(
    bg: Color(0xFF101112),
    chrome: Color(0xFF08090A),
    surface: Color(0xFF161718),
    surfaceRaised: Color(0xFF1C1C1F),
    border: Color(0xFF26282C),
    borderSubtle: Color(0xFF1E1F22),
    borderStrong: Color(0xFF34343A),
    text: Color(0xFFF7F8F8),
    textSecondary: Color(0xFFD0D6E0),
    textMuted: Color(0xFF8A8F98),
    accent: Color(0xFFF5B400),
    accentHover: Color(0xFFFFC62E),
    accentSoft: Color(0xFF2A2410),
    onAccent: Color(0xFF101112),
    seriesNew: Color(0xFFF0A15E),
    seriesExisting: Color(0xFF7B8CFF),
    seriesThird: Color(0xFF2FD4A0),
    seriesFourth: Color(0xFFFF9DB6),
    track: Color(0xFF232326),
    gridline: Color(0xFF1C1D1F),
    positiveBg: Color(0xFF12271F),
    positiveFg: Color(0xFF4CC38A),
    warningBg: Color(0xFF2A2410),
    warningFg: Color(0xFFF5B400),
    noticeBg: Color(0xFF17150D),
    noticeBorder: Color(0xFF3A3114),
    noticeFg: Color(0xFFF5B400),
    noticeBtnBorder: Color(0xFF3A3114),
    neutralBg: Color(0xFF1F2023),
    neutralFg: Color(0xFFD0D6E0),
    negativeFg: Color(0xFFEF6A6A),
    focus: Color(0x59F5B400),
    brandGold: Color(0xFFF5B400),
    selectedBg: Color(0xFF26272B),
  );

  static Clarity forBrightness(Brightness b) =>
      b == Brightness.light ? light : dark;

  static Clarity of(ThemeData theme) =>
      theme.extension<Clarity>() ?? forBrightness(theme.brightness);

  @override
  Clarity copyWith() => this;

  @override
  Clarity lerp(ThemeExtension<Clarity>? other, double t) {
    if (other is! Clarity) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return Clarity(
      bg: c(bg, other.bg),
      chrome: c(chrome, other.chrome),
      surface: c(surface, other.surface),
      surfaceRaised: c(surfaceRaised, other.surfaceRaised),
      border: c(border, other.border),
      borderSubtle: c(borderSubtle, other.borderSubtle),
      borderStrong: c(borderStrong, other.borderStrong),
      text: c(text, other.text),
      textSecondary: c(textSecondary, other.textSecondary),
      textMuted: c(textMuted, other.textMuted),
      accent: c(accent, other.accent),
      accentHover: c(accentHover, other.accentHover),
      accentSoft: c(accentSoft, other.accentSoft),
      onAccent: c(onAccent, other.onAccent),
      seriesNew: c(seriesNew, other.seriesNew),
      seriesExisting: c(seriesExisting, other.seriesExisting),
      seriesThird: c(seriesThird, other.seriesThird),
      seriesFourth: c(seriesFourth, other.seriesFourth),
      track: c(track, other.track),
      gridline: c(gridline, other.gridline),
      positiveBg: c(positiveBg, other.positiveBg),
      positiveFg: c(positiveFg, other.positiveFg),
      warningBg: c(warningBg, other.warningBg),
      warningFg: c(warningFg, other.warningFg),
      noticeBg: c(noticeBg, other.noticeBg),
      noticeBorder: c(noticeBorder, other.noticeBorder),
      noticeFg: c(noticeFg, other.noticeFg),
      noticeBtnBorder: c(noticeBtnBorder, other.noticeBtnBorder),
      neutralBg: c(neutralBg, other.neutralBg),
      neutralFg: c(neutralFg, other.neutralFg),
      negativeFg: c(negativeFg, other.negativeFg),
      focus: c(focus, other.focus),
      brandGold: c(brandGold, other.brandGold),
      selectedBg: c(selectedBg, other.selectedBg),
    );
  }
}

extension ClarityContext on BuildContext {
  /// The Clarity tokens for the current theme.
  Clarity get clarity => Clarity.of(Theme.of(this));
}

/// A small coloured dot before a label.
class MeaningDot extends StatelessWidget {
  const MeaningDot(this.color, {super.key, this.size = 6});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Section label: 11px, 600, UPPERCASE in use, lightly tracked, muted.
TextStyle microLabel(ThemeData theme, {Color? color}) => TextStyle(
  fontFamily: Dt.font,
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.66,
  color: color ?? Dt.textMuted(theme),
);

/// Builds the Clarity theme for [brightness].
ThemeData buildAppTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final c = Clarity.forBrightness(brightness);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: c.accentSoft,
    onPrimaryContainer: c.accent,
    secondary: c.textSecondary,
    onSecondary: c.surface,
    secondaryContainer: c.neutralBg,
    onSecondaryContainer: c.text,
    tertiary: c.seriesNew,
    onTertiary: c.surface,
    tertiaryContainer: c.neutralBg,
    onTertiaryContainer: c.text,
    error: c.negativeFg,
    onError: light ? const Color(0xFFFFFFFF) : const Color(0xFF2A0A05),
    errorContainer: light ? const Color(0xFFFEF3F2) : const Color(0xFF3A1714),
    onErrorContainer: c.negativeFg,
    // The page; cards sit on surfaceContainerLow.
    surface: c.bg,
    onSurface: c.text,
    onSurfaceVariant: c.textMuted,
    outline: c.border,
    outlineVariant: c.borderSubtle,
    shadow: const Color(0xFF000000),
    scrim: const Color(0xFF000000),
    inverseSurface: c.text,
    onInverseSurface: c.surface,
    inversePrimary: c.accent,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.surface,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.neutralBg,
    surfaceContainerHighest: c.neutralBg,
  );

  // The sizes below build on the styles that already carry Inter and the
  // text colours (built on the plain Material ones they'd lose both).
  final baseText = (light ? ThemeData.light() : ThemeData.dark()).textTheme
      .apply(
        bodyColor: c.text,
        displayColor: c.text,
        fontFamily: Dt.font,
        fontFamilyFallback: const [
          'Segoe UI',
          'Roboto',
          'Helvetica Neue',
          'Arial',
          'sans-serif',
        ],
      );
  final textTheme = baseText.copyWith(
    displayLarge: baseText.displayLarge?.copyWith(
      fontSize: 56,
      fontWeight: FontWeight.w700,
      height: 1.05,
      letterSpacing: -1.1,
    ),
    displayMedium: baseText.displayMedium?.copyWith(
      fontSize: 44,
      fontWeight: FontWeight.w700,
      height: 1.05,
      letterSpacing: -0.9,
    ),
    // KPI number.
    displaySmall: baseText.displaySmall?.copyWith(
      fontSize: 30,
      fontWeight: FontWeight.w600,
      height: 1.1,
      letterSpacing: -0.9,
    ),
    headlineLarge: baseText.headlineLarge?.copyWith(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      height: 1.15,
      letterSpacing: -0.64,
    ),
    // Page title.
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontSize: 24,
      fontWeight: FontWeight.w600,
      height: 1.2,
      letterSpacing: -0.6,
    ),
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontSize: 22,
      fontWeight: FontWeight.w700,
      height: 1.2,
      letterSpacing: -0.3,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    // Card title.
    titleMedium: baseText.titleMedium?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.07,
    ),
    titleSmall: baseText.titleSmall?.copyWith(
      letterSpacing: 0,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: baseText.bodyLarge?.copyWith(
      letterSpacing: 0,
      fontSize: 15,
      height: 1.45,
    ),
    bodyMedium: baseText.bodyMedium?.copyWith(
      letterSpacing: 0,
      fontSize: 14,
      height: 1.45,
    ),
    bodySmall: baseText.bodySmall?.copyWith(
      letterSpacing: 0,
      fontSize: 12,
      height: 1.4,
      color: c.textMuted,
    ),
    labelLarge: baseText.labelLarge?.copyWith(
      letterSpacing: 0,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    ),
    labelMedium: baseText.labelMedium?.copyWith(
      letterSpacing: 0,
      fontSize: 13,
      fontWeight: FontWeight.w500,
    ),
    labelSmall: baseText.labelSmall?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
    ),
  );

  OutlineInputBorder fieldBorder({Color? color, double width = 1}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(Dt.rSm),
        borderSide: BorderSide(color: color ?? c.borderStrong, width: width),
      );

  const buttonText = TextStyle(
    fontFamily: Dt.font,
    fontSize: 13.5,
    fontWeight: FontWeight.w600,
  );
  // Menus: soft, wide shadows and a hairline edge, a little inset between
  // the edge and the rows.
  final menuShadow = Colors.black.withValues(alpha: light ? 0.12 : 0.5);
  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Dt.rMd),
    side: BorderSide(color: light ? c.border : c.borderStrong),
  );
  const menuText = TextStyle(fontFamily: Dt.font, fontSize: 13.5);
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Dt.rSm),
  );
  // Keyboard focus: a clear 2px ring (not only a faint tint), so it can
  // be seen where focus is.
  final focusRing = WidgetStateProperty.resolveWith<BorderSide?>(
    (s) => s.contains(WidgetState.focused)
        ? BorderSide(color: c.accent, width: 2)
        : null,
  );
  final controlOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.focused)) return c.focus;
    if (states.contains(WidgetState.pressed)) {
      return c.text.withValues(alpha: 0.08);
    }
    return null;
  });

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: Dt.font,
    colorScheme: scheme,
    textTheme: textTheme,
    extensions: [c],
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.surface,
    splashFactory: NoSplash.splashFactory,
    hoverColor: c.text.withValues(alpha: 0.04),
    highlightColor: c.text.withValues(alpha: 0.06),
    focusColor: c.focus,
    splashColor: Colors.transparent,
    // Pages pushed on top (a task, an article) slide in a little and fade,
    // the page underneath easing back: the same on Windows and Android.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),

    cardTheme: CardThemeData(
      elevation: 0,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rMd),
        side: BorderSide(color: c.border),
      ),
    ),

    dialogTheme: DialogThemeData(
      backgroundColor: c.surfaceRaised,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
        side: BorderSide(color: c.border),
      ),
      titleTextStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: c.text,
      ),
      contentTextStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 14,
        height: 1.45,
        color: c.textSecondary,
      ),
    ),

    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      dragHandleColor: c.borderStrong,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Dt.rLg)),
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      // Fields are sunk into the card on dark (the page colour), white on
      // light.
      fillColor: light ? c.surface : c.bg,
      hintStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 14,
        color: c.textMuted,
      ),
      labelStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 14,
        color: c.textMuted,
      ),
      // Grey, in the accent only while the field is being typed in.
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (states) => TextStyle(
          fontFamily: Dt.font,
          fontSize: 14,
          color: states.contains(WidgetState.error)
              ? c.negativeFg
              : states.contains(WidgetState.focused)
              ? c.accent
              : c.textMuted,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: fieldBorder(),
      enabledBorder: fieldBorder(color: c.border),
      focusedBorder: fieldBorder(color: c.accent, width: 1.5),
      errorBorder: fieldBorder(color: c.negativeFg),
      focusedErrorBorder: fieldBorder(color: c.negativeFg, width: 1.5),
      disabledBorder: fieldBorder(color: c.borderSubtle),
    ),

    // The main action: one per screen.
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? c.neutralBg
              : s.contains(WidgetState.hovered) ||
                    s.contains(WidgetState.pressed)
              ? c.accentHover
              : c.accent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted : c.onAccent,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? c.onAccent.withValues(alpha: 0.18)
              : null,
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? BorderSide(color: c.onAccent, width: 2)
              : BorderSide.none,
        ),
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14),
        ),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: const WidgetStatePropertyAll(buttonText),
        iconSize: const WidgetStatePropertyAll(16),
      ),
    ),
    // Secondary: Export, date pickers, filters.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.hovered)
              ? c.neutralBg
              : Colors.transparent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted : c.text,
        ),
        overlayColor: controlOverlay,
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.focused)
                ? c.accent
                : s.contains(WidgetState.disabled)
                ? c.border
                : c.borderStrong,
          ),
        ),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: Dt.font,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        iconSize: const WidgetStatePropertyAll(16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accent,
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        shape: buttonShape,
        textStyle: const TextStyle(
          fontFamily: Dt.font,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ).copyWith(side: focusRing),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: c.textMuted,
        iconSize: 18,
        minimumSize: const Size(36, 36),
        shape: buttonShape,
      ).copyWith(side: focusRing),
    ),

    // A soft pill group: a grey track, the chosen option a white chip.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        elevation: const WidgetStatePropertyAll(0),
        // A card-coloured track with the chosen segment raised inside it.
        side: WidgetStatePropertyAll(BorderSide(color: c.surface, width: 3)),
        shape: WidgetStatePropertyAll(buttonShape),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.selectedBg : c.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.text : c.textMuted,
        ),
        overlayColor: controlOverlay,
        textStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontFamily: Dt.font,
            fontSize: 13.5,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
          ),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14),
        ),
      ),
    ),

    chipTheme: ChipThemeData(
      backgroundColor: c.surface,
      selectedColor: c.selectedBg,
      side: BorderSide(color: c.border),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: c.textSecondary,
      ),
      secondaryLabelStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: c.text,
      ),
      checkmarkColor: c.text,
      padding: const EdgeInsets.symmetric(horizontal: 4),
    ),

    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(c.onAccent),
      side: BorderSide(color: c.borderStrong, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onAccent : c.borderStrong,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : c.track,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : c.borderStrong,
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : c.borderStrong,
      ),
    ),

    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.bg,
      // The open page: ink on a soft pill (as in the My week design).
      indicatorColor: c.selectedBg,
      indicatorShape: const StadiumBorder(),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 66,
      labelPadding: const EdgeInsets.only(top: 2),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontFamily: Dt.font,
          fontSize: 11.5,
          height: 1.2,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? c.text : c.textMuted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 22,
          color: s.contains(WidgetState.selected) ? c.text : c.textMuted,
        ),
      ),
    ),

    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.track,
      circularTrackColor: Colors.transparent,
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: c.text,
      ),
      iconTheme: IconThemeData(size: 20, color: c.textMuted),
    ),

    listTileTheme: ListTileThemeData(
      iconColor: c.textMuted,
      selectedColor: c.accent,
      contentPadding: const EdgeInsets.symmetric(horizontal: Dt.s12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
    ),

    popupMenuTheme: PopupMenuThemeData(
      color: c.surfaceRaised,
      elevation: 6,
      shadowColor: menuShadow,
      surfaceTintColor: Colors.transparent,
      shape: menuShape,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      textStyle: menuText.copyWith(color: c.text),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => menuText.copyWith(
          color: s.contains(WidgetState.disabled) ? c.textMuted : c.text,
        ),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surfaceRaised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: WidgetStatePropertyAll(menuShadow),
        shape: WidgetStatePropertyAll(menuShape),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      ),
    ),
    // A menu's rows: compact, a rounded highlight inside the menu's edge,
    // muted icons.
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, Dt.menuRow)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Dt.rSm)),
        ),
        textStyle: const WidgetStatePropertyAll(menuText),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted : c.text,
        ),
        iconColor: WidgetStatePropertyAll(c.textMuted),
        iconSize: const WidgetStatePropertyAll(16),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
              ? c.selectedBg
              : Colors.transparent,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surfaceRaised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: WidgetStatePropertyAll(menuShadow),
        shape: WidgetStatePropertyAll(menuShape),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      ),
    ),

    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
        side: BorderSide(color: c.border),
      ),
      headerBackgroundColor: c.surfaceRaised,
      headerForegroundColor: c.text,
      todayBorder: BorderSide(color: c.accent),
    ),

    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: c.text,
      contentTextStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 14,
        color: c.surface,
      ),
      actionTextColor: c.brandGold,
      closeIconColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
    ),

    badgeTheme: BadgeThemeData(
      backgroundColor: c.accent,
      textColor: c.onAccent,
    ),

    dividerTheme: DividerThemeData(
      color: c.borderSubtle,
      thickness: 1,
      space: 1,
    ),

    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      thumbVisibility: const WidgetStatePropertyAll(true),
      radius: const Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(c.borderStrong),
    ),

    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: light ? c.text : c.surfaceRaised,
        borderRadius: BorderRadius.circular(Dt.rSm),
        border: light ? null : Border.all(color: c.borderStrong),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      textStyle: TextStyle(
        fontFamily: Dt.font,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: light ? c.surface : c.text,
      ),
      waitDuration: const Duration(milliseconds: 400),
    ),
  );
}

/// Tablets (touch, not a mouse): every button, menu row and list row tall
/// enough for a finger (44 points or more, as Apple and Google advise),
/// with the same look.
ThemeData touchTargets(ThemeData t) {
  const tall = WidgetStatePropertyAll(Size(0, 44));
  ButtonStyle? taller(ButtonStyle? s) =>
      (s ?? const ButtonStyle()).copyWith(minimumSize: tall);
  return t.copyWith(
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: taller(t.filledButtonTheme.style),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: taller(t.elevatedButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: taller(t.outlinedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: taller(t.textButtonTheme.style),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: (t.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        iconSize: const WidgetStatePropertyAll(20),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: taller(t.menuButtonTheme.style),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: taller(t.segmentedButtonTheme.style),
      selectedIcon: t.segmentedButtonTheme.selectedIcon,
    ),
    listTileTheme: t.listTileTheme.copyWith(minTileHeight: 52),
    checkboxTheme: t.checkboxTheme.copyWith(
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
    switchTheme: t.switchTheme.copyWith(
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
    radioTheme: t.radioTheme.copyWith(
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
  );
}
