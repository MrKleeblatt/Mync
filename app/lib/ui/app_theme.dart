import 'package:flutter/material.dart';

/// Akzentfarbe von „Graphit“.
const graphiteCopper = Color(0xFFD9A35B);

/// Hintergrund der unteren Leiste (Wiedergabe + Reiter) im AMOLED-Design.
const amoledBar = Color(0xFF161616);

/// „Graphit“: fast schwarz, warme Grautöne, Kupfer als Akzent, flache
/// Formen. Bewusst kein automatisch erzeugtes Farbschema und keine
/// Pastell-Flächen.
///
/// [accent] ersetzt das Kupfer (unter Linux die Akzentfarbe des Desktops),
/// [fontFamily] die Schrift (unter Linux die des Systems).
///
/// [amoled] (Android): wie native Player à la Musicolet – reines Schwarz,
/// neutrale Grautöne, kaum Rundungen, flache Felder und Leisten statt der
/// typischen Material-3-Pillen und getönten Flächen.
ThemeData graphiteTheme({
  Color? accent,
  String? fontFamily,
  bool amoled = false,
}) {
  final bg = amoled ? Colors.black : const Color(0xFF111214);
  final surface = amoled ? const Color(0xFF0D0D0D) : const Color(0xFF16171A);
  final ink = amoled ? const Color(0xFFF5F5F5) : const Color(0xFFE7E3DC);
  final muted = amoled ? const Color(0xFFA6A6A6) : const Color(0xFF9D978D);
  final copper = accent ?? graphiteCopper;
  final line = amoled ? const Color(0xFF2A2A2A) : const Color(0xFF2B2D31);
  final edge = amoled ? const Color(0xFF3A3A3A) : const Color(0xFF3A3D42);
  final raised = amoled ? const Color(0xFF1A1A1A) : const Color(0xFF1C1D20);
  final field = amoled ? const Color(0xFF121212) : const Color(0xFF1B1C1F);
  // nativ (Android) eher eckig
  final r = amoled ? 4.0 : 8.0;
  final custom = accent != null && accent != graphiteCopper;
  final scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: copper,
    onPrimary: custom ? _onColor(copper) : const Color(0xFF1C1407),
    primaryContainer: custom
        ? Color.lerp(bg, copper, 0.28)!
        : const Color(0xFF3B2C17),
    onPrimaryContainer: custom
        ? Color.lerp(copper, Colors.white, 0.55)!
        : const Color(0xFFF3D6AC),
    secondary: amoled ? const Color(0xFFBDBDBD) : const Color(0xFFB4ADA2),
    onSecondary: const Color(0xFF1B1A18),
    secondaryContainer: amoled
        ? const Color(0xFF222222)
        : const Color(0xFF26282C),
    onSecondaryContainer: amoled
        ? const Color(0xFFD6D6D6)
        : const Color(0xFFCFC8BD),
    tertiary: const Color(0xFF8FB0C4),
    onTertiary: const Color(0xFF0E1A22),
    tertiaryContainer: const Color(0xFF1F2E38),
    onTertiaryContainer: const Color(0xFFC9DDEA),
    error: const Color(0xFFE5776E),
    onError: const Color(0xFF2A0B08),
    errorContainer: const Color(0xFF4A1F1B),
    onErrorContainer: const Color(0xFFFAD3CE),
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceDim: bg,
    surfaceBright: amoled ? const Color(0xFF2C2C2C) : const Color(0xFF2E3136),
    surfaceContainerLowest: bg,
    surfaceContainerLow: amoled
        ? const Color(0xFF111111)
        : const Color(0xFF191A1D),
    surfaceContainer: amoled
        ? const Color(0xFF161616)
        : const Color(0xFF1D1F22),
    surfaceContainerHigh: amoled
        ? const Color(0xFF1C1C1C)
        : const Color(0xFF232529),
    surfaceContainerHighest: amoled
        ? const Color(0xFF242424)
        : const Color(0xFF2A2D31),
    outline: amoled ? const Color(0xFF4A4A4A) : const Color(0xFF45484D),
    outlineVariant: line,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: ink,
    onInverseSurface: const Color(0xFF1B1C1E),
    inversePrimary: custom
        ? Color.lerp(copper, Colors.black, 0.45)!
        : const Color(0xFF7A5420),
    surfaceTint: Colors.transparent, // keine Einfärbung erhöhter Flächen
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  final small = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(amoled ? 3 : 6),
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: fontFamily,
  );
  return base.copyWith(
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    splashFactory: InkRipple.splashFactory, // ruhiger als das M3-Funkeln
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    appBarTheme: amoled
        ? AppBarTheme(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            elevation: 0,
          )
        : null,
    textTheme: base.textTheme
        .apply(bodyColor: ink, displayColor: ink)
        .copyWith(
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            color: ink,
          ),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
            color: ink,
          ),
          titleSmall: base.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
    iconTheme: amoled ? IconThemeData(color: ink) : null,
    iconButtonTheme: amoled
        ? IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: ink))
        : null,
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: bg,
      indicatorColor: copper.withValues(alpha: 0.14),
      indicatorShape: shape,
      selectedIconTheme: IconThemeData(color: copper),
      unselectedIconTheme: IconThemeData(color: muted),
      selectedLabelTextStyle: TextStyle(color: copper, fontSize: 12),
      unselectedLabelTextStyle: TextStyle(color: muted, fontSize: 12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: copper.withValues(alpha: 0.14),
      indicatorShape: shape,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? copper : muted,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: amoled ? const Color(0xFF111111) : const Color(0xFF1A1B1E),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(amoled ? 4 : 10),
        side: BorderSide(color: line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(amoled ? 6 : 12),
        side: BorderSide(color: line),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(amoled ? 6 : 12),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: amoled ? const Color(0xFF1E1E1E) : const Color(0xFF202226),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(r),
        side: BorderSide(color: line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: BorderSide(color: edge),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: shape),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: small,
        side: BorderSide(color: edge),
        foregroundColor: scheme.onSecondaryContainer,
        selectedBackgroundColor: copper.withValues(alpha: 0.18),
        selectedForegroundColor: copper,
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: small,
      side: BorderSide(color: edge),
      backgroundColor: surface,
      selectedColor: copper.withValues(alpha: 0.18),
    ),
    inputDecorationTheme: amoled
        // nativ: Linie unter dem Feld statt einer gefüllten Fläche
        // (nur `border`: Felder mit InputBorder.none bleiben ohne Linie)
        ? const InputDecorationTheme(
            filled: false,
            border: UnderlineInputBorder(),
          )
        : InputDecorationTheme(filled: true, fillColor: field),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(field),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      // nativ: flache, niedrige Zeile ohne Rahmen
      shape: WidgetStatePropertyAll(
        amoled
            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(2))
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: line),
              ),
      ),
      constraints: amoled
          ? const BoxConstraints(minHeight: 44, maxHeight: 44)
          : null,
      textStyle: amoled
          ? WidgetStatePropertyAll(TextStyle(color: ink, fontSize: 16))
          : null,
      hintStyle: amoled
          ? WidgetStatePropertyAll(TextStyle(color: muted, fontSize: 16))
          : null,
    ),
    sliderTheme: base.sliderTheme.copyWith(
      trackHeight: 3,
      activeTrackColor: amoled ? ink : copper,
      inactiveTrackColor: amoled
          ? Colors.white.withValues(alpha: 0.22)
          : const Color(0xFF34373C),
      thumbColor: amoled ? Colors.white : const Color(0xFFF0E6D6),
      overlayColor: (amoled ? Colors.white : copper).withValues(alpha: 0.12),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: amoled ? 9 : 7),
      year2023: true, // klassischer Regler statt M3-Balken mit Lücke
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: copper,
      linearTrackColor: const Color(0xFF2A2C30),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? copper
            : (amoled ? const Color(0xFF262626) : const Color(0xFF2A2C30)),
      ),
      trackOutlineColor: WidgetStatePropertyAll(edge),
    ),
    // Android: dichtere Listen (mehr Einträge auf einen Blick)
    listTileTheme: amoled
        ? ListTileThemeData(
            iconColor: muted,
            selectedColor: copper,
            visualDensity: const VisualDensity(vertical: -3),
            minVerticalPadding: 2,
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            titleTextStyle: base.textTheme.bodyLarge?.copyWith(
              color: ink,
              fontSize: 16,
            ),
            subtitleTextStyle: base.textTheme.bodyMedium?.copyWith(
              color: muted,
              fontSize: 13.5,
            ),
          )
        : ListTileThemeData(iconColor: muted, selectedColor: copper),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: amoled
          ? const Color(0xFF262626)
          : const Color(0xFF2A2D31),
      contentTextStyle: TextStyle(color: ink),
      behavior: SnackBarBehavior.floating,
      shape: amoled ? shape : null,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: amoled ? const Color(0xFF2C2C2C) : const Color(0xFF2E3136),
        borderRadius: BorderRadius.circular(amoled ? 3 : 6),
      ),
      textStyle: TextStyle(color: ink, fontSize: 12),
    ),
  );
}

/// Gut lesbare Schriftfarbe auf [c].
Color _onColor(Color c) =>
    c.computeLuminance() > 0.35 ? const Color(0xFF15130F) : Colors.white;
