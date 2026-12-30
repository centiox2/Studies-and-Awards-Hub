import 'package:flutter/material.dart';

import 'app_sizes.dart';
import 'app_text.dart';
import 'button_styles.dart';
import 'clarity.dart';

export 'app_icons.dart';
export 'app_sizes.dart';
export 'app_text.dart';
export 'button_styles.dart';
export 'clarity.dart';

/// Design system for S&A Hub: "Clarity".
///
/// Calm and data-focused: a quiet menu beside a warm neutral page, one
/// accent, and colour kept for data and for what needs a person. The parts
/// live in lib/widgets/parts; Settings › Help › Design system shows every
/// one of them. The rules each page follows:
///
///  1. **Numbers first.** The key figure on a card is the biggest thing on
///     it; labels are small and grey. Numbers use tabular figures ([Dt.tab]).
///  2. **One accent.** [Clarity.accent] fills the one main button, and marks
///     the open tab, ticks and simple bars. Nothing else.
///  3. **Data colours mean data.** Orange is always new clients, blue is
///     always existing clients, never decoration.
///  4. **Status is spelled out.** A colour always has a word beside it. In
///     lists it is a dot and a word; a tint is kept for what stops until a
///     person acts.
///  5. **Empty is not zero.** A day not yet entered shows "–".
///  6. **Only what floats has a shadow**: menus, windows, messages.
abstract final class Dt {
  // ---- Corners ------------------------------------------------------------
  static const double rTag = 4; // tags, tick boxes
  static const double rInner = 6; // small buttons, inside a switch
  static const double rSm = 8; // buttons, fields, menu rows
  static const double rMd = 12; // cards, menus, bubbles
  static const double rLg = 16; // windows, sheets, the floating button
  static const double rPill = 999; // chips, people, counts

  /// A menu row: compact, as in desktop apps.
  static const double menuRow = 34;

  // ---- Spacing (4px grid) -------------------------------------------------
  static const double s2 = 2;
  static const double s4 = 4;
  static const double s6 = 6;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s40 = 40;
  static const double s44 = 44;
  static const double s48 = 48;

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
  static const String font = AppText.font;

  // ---- Brand ----------------------------------------------------------------

  /// Studies and Awards Limited navy and gold, from the logo (for the logo
  /// and exported documents; screens use [Clarity.accent]).
  static const Color brandNavy = Color(0xFF001A45);
  static const Color brandGold = Clarity.gold;

  /// The accent: the brand navy on light, the brand gold on dark.
  static Color brand(Brightness b) => Clarity.forBrightness(b).accent;

  /// Money: revenue bars and figures.
  static Color money(Brightness b) => Clarity.forBrightness(b).seriesThird;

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

  /// The faintest words (placeholders, a zero): still readable. For a
  /// decorating icon use [Clarity.faint].
  static Color textFaint(ThemeData theme) => Clarity.of(theme).textMuted;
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

/// A small heading over a group. Never in capitals.
TextStyle microLabel(ThemeData theme, {Color? color}) =>
    AppText.micro.copyWith(color: color ?? Dt.textMuted(theme));

/// A field's edge while it's typed in: the accent, with a soft ring round.
class FieldRing extends OutlineInputBorder {
  const FieldRing({
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
    required this.ring,
  });

  final Color ring;
  static const _width = 3.0;

  @override
  FieldRing copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => FieldRing(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
    gapPadding: gapPadding ?? this.gapPadding,
    ring: ring,
  );

  /// The ring comes in with the edge.
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    final edge = super.lerpFrom(a, t);
    if (edge is! OutlineInputBorder) return edge;
    return FieldRing(
      borderSide: edge.borderSide,
      borderRadius: edge.borderRadius,
      gapPadding: edge.gapPadding,
      ring: ring.withValues(alpha: ring.a * t),
    );
  }

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    final outer = borderRadius.resolve(textDirection).toRRect(rect);
    canvas.drawDRRect(outer.inflate(_width), outer, Paint()..color = ring);
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FieldRing && super == other && other.ring == ring;

  @override
  int get hashCode => Object.hash(super.hashCode, ring);
}

/// The app's theme for [brightness]: Flutter's own widgets in the design
/// system's looks. [touch] makes everything big enough for a finger;
/// [compact] fits more on a computer's screen.
ThemeData buildAppTheme(
  Brightness brightness, {
  bool touch = false,
  bool compact = false,
}) {
  final light = brightness == Brightness.light;
  final c = Clarity.forBrightness(brightness);
  final z = touch
      ? AppSizes.touch
      : compact
      ? AppSizes.compact
      : AppSizes.computer;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: c.selectedBg,
    onPrimaryContainer: c.text,
    secondary: c.textSecondary,
    onSecondary: c.surface,
    secondaryContainer: c.neutralBg,
    onSecondaryContainer: c.text,
    tertiary: c.seriesNew,
    onTertiary: c.surface,
    tertiaryContainer: c.neutralBg,
    onTertiaryContainer: c.text,
    error: c.red.fg,
    onError: light ? c.surface : c.bg,
    errorContainer: c.red.bg,
    onErrorContainer: c.red.fg,
    // The page; cards sit on surfaceContainerLow.
    surface: c.bg,
    onSurface: c.text,
    onSurfaceVariant: c.textMuted,
    outline: c.border,
    outlineVariant: c.borderSubtle,
    shadow: Colors.black,
    scrim: Colors.black,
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

  final textTheme = AppText.theme(
    text: c.text,
    muted: c.textMuted,
    touch: touch,
  );
  final body = textTheme.bodyMedium!;
  final fieldText = touch ? AppText.fieldTouch : AppText.field;
  final label = touch ? AppText.labelTouch : AppText.label;
  final button = touch ? AppText.buttonTouch : AppText.label;

  RoundedRectangleBorder rounded(double r, [Color? edge]) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(r),
        side: edge == null ? BorderSide.none : BorderSide(color: edge),
      );
  OutlineInputBorder fieldBorder(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(z.radius),
        borderSide: BorderSide(color: color, width: width),
      );
  FieldRing fieldRing(Color color, Color ring) => FieldRing(
    borderRadius: BorderRadius.circular(z.radius),
    borderSide: BorderSide(color: color),
    ring: ring,
  );

  // What floats: a soft, wide shadow and a hairline edge.
  final floatShadow = Colors.black.withValues(alpha: light ? 0.12 : 0.5);
  final floatEdge = light ? c.border : c.borderStrong;
  final menuShape = rounded(Dt.rMd, floatEdge);
  final menuStyle = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(c.surfaceRaised),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(8),
    shadowColor: WidgetStatePropertyAll(floatShadow),
    shape: WidgetStatePropertyAll(menuShape),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
  );
  // Keyboard focus: a clear 2 px ring, so it can be seen where focus is.
  final focusRing = WidgetStateProperty.resolveWith<BorderSide?>(
    (s) => s.contains(WidgetState.focused)
        ? BorderSide(color: c.accent, width: 2)
        : null,
  );
  bool on(Set<WidgetState> s) => s.contains(WidgetState.selected);
  bool off(Set<WidgetState> s) => s.contains(WidgetState.disabled);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: AppText.font,
    fontFamilyFallback: AppText.fallback,
    colorScheme: scheme,
    textTheme: textTheme,
    extensions: [c, z],
    visualDensity: touch ? VisualDensity.standard : null,
    materialTapTargetSize: touch ? MaterialTapTargetSize.padded : null,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.surface,
    splashFactory: NoSplash.splashFactory,
    hoverColor: c.hover,
    highlightColor: c.press,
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
      shape: rounded(Dt.rMd, c.border),
    ),

    dialogTheme: DialogThemeData(
      backgroundColor: c.surfaceRaised,
      elevation: 24,
      shadowColor: Colors.black.withValues(alpha: light ? 0.2 : 0.6),
      surfaceTintColor: Colors.transparent,
      barrierColor: c.scrim,
      shape: rounded(Dt.rLg, floatEdge),
      titleTextStyle: AppText.section.copyWith(color: c.text),
      contentTextStyle: body.copyWith(color: c.textSecondary),
    ),

    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: c.scrim,
      elevation: 0,
      dragHandleColor: c.borderStrong,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Dt.rLg)),
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      visualDensity: VisualDensity.standard,
      isDense: true,
      filled: true,
      fillColor: c.sunk,
      hoverColor: c.hover,
      hintStyle: fieldText.copyWith(color: c.textMuted),
      labelStyle: fieldText.copyWith(color: c.textMuted),
      helperStyle: textTheme.bodySmall,
      errorStyle: textTheme.bodySmall!.copyWith(color: c.red.fg),
      // Grey, in the accent only while the field is being typed in.
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (s) => fieldText.copyWith(
          color: s.contains(WidgetState.error)
              ? c.red.fg
              : s.contains(WidgetState.focused)
              ? c.accent
              : c.textMuted,
        ),
      ),
      prefixIconColor: c.textMuted,
      suffixIconColor: c.textMuted,
      prefixIconConstraints: BoxConstraints(
        minWidth: z.control,
        minHeight: z.control,
      ),
      suffixIconConstraints: BoxConstraints(
        minWidth: z.control,
        minHeight: z.control,
      ),
      // An outline adds its own gap of 4 at the sides: 16 and 12 in all.
      contentPadding: touch
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 13)
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      border: fieldBorder(c.control),
      enabledBorder: fieldBorder(c.control),
      focusedBorder: fieldRing(c.accent, c.focus),
      errorBorder: fieldBorder(c.red.solid),
      focusedErrorBorder: fieldRing(c.red.solid, c.red.bg),
      disabledBorder: fieldBorder(c.border),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: buttonStyle(c, z, ButtonKind.main),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: buttonStyle(c, z, ButtonKind.second),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle(c, z, ButtonKind.second),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle(c, z, ButtonKind.quiet),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => off(s)
              ? c.faint
              : on(s) || s.contains(WidgetState.hovered)
              ? c.text
              : c.textMuted,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => on(s) ? c.selectedBg : null,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered)
              ? c.press
              : Colors.transparent,
        ),
        iconSize: WidgetStatePropertyAll(z.iconButton),
        minimumSize: WidgetStatePropertyAll(Size.square(z.control)),
        shape: WidgetStatePropertyAll(rounded(z.radius)),
        side: focusRing,
      ),
    ),

    // A grey track with the chosen part raised in it. Its letters keep
    // their weight, so nothing moves.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.standard,
        elevation: const WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(BorderSide(color: c.neutralBg, width: 3)),
        shape: WidgetStatePropertyAll(rounded(z.radius)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => on(s) ? (light ? c.surface : c.borderStrong) : c.neutralBg,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => on(s) ? c.text : c.textMuted,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? c.focus
              : s.contains(WidgetState.pressed)
              ? c.press
              : null,
        ),
        textStyle: WidgetStatePropertyAll(button),
        minimumSize: WidgetStatePropertyAll(Size(0, z.control)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    ),

    // The chosen one: a strong edge and word on grey, so it doesn't rely
    // on colour. No tick, which would push the others aside.
    chipTheme: ChipThemeData(
      showCheckmark: false,
      color: WidgetStateProperty.resolveWith(
        (s) => on(s) ? c.selectedBg : c.surface,
      ),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: off(s)
              ? c.border
              : on(s)
              ? c.text
              : c.borderStrong,
        ),
      ),
      shape: const StadiumBorder(),
      labelStyle: label.copyWith(
        color: WidgetStateColor.resolveWith(
          (s) => off(s)
              ? c.textMuted
              : on(s)
              ? c.text
              : c.textSecondary,
        ),
      ),
      secondaryLabelStyle: label.copyWith(color: c.text),
      deleteIconColor: c.textMuted,
      iconTheme: IconThemeData(size: 16, color: c.textMuted),
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: touch ? 7 : 8),
    ),

    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => off(s)
            ? c.neutralBg
            : on(s)
            ? c.accent
            : c.sunk,
      ),
      checkColor: WidgetStateProperty.resolveWith(
        (s) => off(s) ? c.textMuted : c.onAccent,
      ),
      side: BorderSide(color: c.control, width: 1.5),
      shape: rounded(Dt.rTag),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => on(s) && !off(s) ? c.onAccent : c.control,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => on(s) && !off(s) ? c.accent : c.track,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => off(s)
            ? c.borderStrong
            : on(s)
            ? c.accent
            : c.control,
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => on(s) && !off(s) ? c.accent : c.control,
      ),
    ),

    // The bottom bar: the open page's icon on a grey pill, its word at full
    // strength.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.bg,
      indicatorColor: c.selectedBg,
      indicatorShape: const StadiumBorder(),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 64,
      labelPadding: const EdgeInsets.only(top: 2),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => AppText.smallest.copyWith(color: on(s) ? c.text : c.textMuted),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(size: 24, color: on(s) ? c.text : c.textMuted),
      ),
    ),

    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.track,
      circularTrackColor: Colors.transparent,
      strokeCap: StrokeCap.round,
      borderRadius: BorderRadius.circular(Dt.rPill),
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: AppText.section.copyWith(color: c.text),
      iconTheme: IconThemeData(size: z.iconButton, color: c.textMuted),
    ),

    listTileTheme: ListTileThemeData(
      iconColor: c.textMuted,
      selectedColor: c.text,
      selectedTileColor: c.selectedBg,
      contentPadding: const EdgeInsets.symmetric(horizontal: Dt.s12),
      minTileHeight: touch ? 52 : null,
      shape: rounded(Dt.rSm),
    ),

    popupMenuTheme: PopupMenuThemeData(
      color: c.surfaceRaised,
      elevation: 8,
      shadowColor: floatShadow,
      surfaceTintColor: Colors.transparent,
      shape: menuShape,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      textStyle: button.copyWith(fontWeight: FontWeight.w400, color: c.text),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => button.copyWith(
          fontWeight: FontWeight.w400,
          color: off(s) ? c.textMuted : c.text,
        ),
      ),
    ),
    menuTheme: MenuThemeData(style: menuStyle),
    // A menu's rows: compact, a rounded highlight inside the menu's edge,
    // muted icons.
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, touch ? 48 : z.menuRow)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8),
        ),
        shape: WidgetStatePropertyAll(rounded(Dt.rSm)),
        textStyle: WidgetStatePropertyAll(
          button.copyWith(fontWeight: FontWeight.w400),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => off(s) ? c.textMuted : c.text,
        ),
        iconColor: WidgetStatePropertyAll(c.textMuted),
        iconSize: WidgetStatePropertyAll(z.icon),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
              ? c.selectedBg
              : Colors.transparent,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menuStyle),

    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: rounded(Dt.rLg, floatEdge),
      headerBackgroundColor: c.surfaceRaised,
      headerForegroundColor: c.text,
      todayBorder: BorderSide(color: c.accent),
    ),

    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: c.text,
      contentTextStyle: AppText.body.copyWith(color: c.surface),
      actionTextColor: c.brandGold,
      closeIconColor: c.surface,
      shape: rounded(Dt.rMd),
    ),

    badgeTheme: BadgeThemeData(
      backgroundColor: c.accent,
      textColor: c.onAccent,
      textStyle: AppText.smallest.copyWith(fontWeight: FontWeight.w600),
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
        color: c.tipBg,
        borderRadius: BorderRadius.circular(Dt.rInner),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      textStyle: AppText.caption.copyWith(color: c.tipFg),
      waitDuration: const Duration(milliseconds: 400),
    ),
  );
}

/// [t] with everything big enough for a finger (48 points for a button or a
/// field), with the same look.
ThemeData touchTargets(ThemeData t) => buildAppTheme(t.brightness, touch: true);
