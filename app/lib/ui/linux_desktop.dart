import 'dart:io';

import 'package:flutter/material.dart';

import '../log.dart';
import '../player/linux_volume.dart' show toolEnvironment;
import 'app_theme.dart';

/// Was sich vom Linux-Desktop übernehmen lässt: Schrift, Festbreitenschrift
/// und Akzentfarbe – aus KDE (`kdeglobals`), GNOME (`gsettings`), den
/// GTK-Einstellungen (z. B. unter i3 mit lxappearance gesetzt) und
/// zuletzt fontconfig.
class LinuxDesktop {
  LinuxDesktop({this.font, this.mono, this.accent, this.desktop = ''});

  /// Schriftfamilie der Oberfläche (null = Flutter-Vorgabe).
  final String? font;

  /// Festbreitenschrift, z. B. für Zeitangaben.
  final String? mono;

  /// Akzentfarbe des Desktops (null = Kupfer von „Graphit“).
  final Color? accent;

  /// `XDG_CURRENT_DESKTOP`, z. B. „KDE“ oder „i3“.
  final String desktop;

  static LinuxDesktop current = LinuxDesktop();

  static Future<LinuxDesktop> detect() async {
    final env = Platform.environment;
    final desk = env['XDG_CURRENT_DESKTOP'] ?? env['DESKTOP_SESSION'] ?? '';
    final home = env['HOME'] ?? '';
    final config = env['XDG_CONFIG_HOME'] ?? '$home/.config';
    String? font;
    Color? accent;

    final kde = _ini(File('$config/kdeglobals'));
    if (kde.isNotEmpty) {
      font = kdeFontFamily(kde['General']?['font']);
      accent = kdeAccent(kde['General']?['AccentColor']);
    }
    if (desk.toUpperCase().contains('GNOME') && accent == null) {
      accent = gnomeAccent(
        await _out('gsettings', [
          'get',
          'org.gnome.desktop.interface',
          'accent-color',
        ]),
      );
    }
    font ??= gtkFontFamily(
      _ini(File('$config/gtk-3.0/settings.ini'))['Settings']?['gtk-font-name'],
    );
    font ??= await _fcMatch('sans-serif');
    final mono = await _fcMatch('monospace');
    final d = LinuxDesktop(
      font: font,
      mono: mono,
      accent: accent,
      desktop: desk,
    );
    logInfo(
      'Desktop: ${desk.isEmpty ? '?' : desk}, Schrift ${font ?? '-'}, '
      'Festbreite ${mono ?? '-'}, Akzent ${accent == null ? 'Kupfer' : '#${accent.toARGB32().toRadixString(16)}'}',
    );
    return current = d;
  }

  ThemeData theme() => _theme ??= linuxTheme(this);
  ThemeData? _theme;

  static Future<String?> _fcMatch(String pattern) async {
    final f = await _out('fc-match', ['-f', '%{family[0]}', pattern]);
    return f == null || f.trim().isEmpty ? null : f.trim();
  }

  static Future<String?> _out(String exe, List<String> args) async {
    try {
      final r = await Process.run(
        exe,
        args,
        environment: toolEnvironment(),
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 2));
      return r.exitCode == 0 ? r.stdout as String : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, Map<String, String>> _ini(File f) {
    try {
      if (!f.existsSync()) return const {};
      return parseIni(f.readAsStringSync());
    } catch (_) {
      return const {};
    }
  }
}

/// Einfacher INI-Leser (Abschnitte → Schlüssel → Wert).
Map<String, Map<String, String>> parseIni(String text) {
  final out = <String, Map<String, String>>{};
  var section = '';
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      section = line.substring(1, line.length - 1);
      continue;
    }
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    (out[section] ??= {})[line.substring(0, eq).trim()] = line
        .substring(eq + 1)
        .trim();
  }
  return out;
}

/// KDE: `font=Noto Sans,10,-1,5,400,…` → „Noto Sans“.
String? kdeFontFamily(String? v) {
  if (v == null) return null;
  final f = v.split(',').first.trim();
  return f.isEmpty ? null : f;
}

/// KDE: `AccentColor=61,174,233` (oder `#3daee9`).
Color? kdeAccent(String? v) {
  if (v == null || v.isEmpty) return null;
  if (v.startsWith('#') && v.length == 7) {
    final n = int.tryParse(v.substring(1), radix: 16);
    return n == null ? null : Color(0xFF000000 | n);
  }
  final p = v.split(',').map((e) => int.tryParse(e.trim())).toList();
  if (p.length < 3 || p.take(3).any((e) => e == null)) return null;
  return Color.fromARGB(255, p[0]!, p[1]!, p[2]!);
}

/// GTK: `gtk-font-name=Noto Sans 10` bzw. `"Cantarell Bold 11"` → Familie.
String? gtkFontFamily(String? v) {
  if (v == null) return null;
  var f = v.replaceAll('"', '').trim();
  f = f.replaceFirst(RegExp(r'\s+\d+(\.\d+)?$'), '');
  f = f.replaceFirst(
    RegExp(r'\s+(Bold|Italic|Regular|Medium|Light|Oblique)(\s+.*)?$'),
    '',
  );
  return f.isEmpty ? null : f;
}

/// GNOME 47+: `'blue'`, `'teal'` … → Farbe von libadwaita.
Color? gnomeAccent(String? v) {
  if (v == null) return null;
  return switch (v.replaceAll("'", '').trim()) {
    'blue' => const Color(0xFF3584E4),
    'teal' => const Color(0xFF2190A4),
    'green' => const Color(0xFF3A944A),
    'yellow' => const Color(0xFFC88800),
    'orange' => const Color(0xFFED5B00),
    'red' => const Color(0xFFE62D42),
    'pink' => const Color(0xFFD56199),
    'purple' => const Color(0xFF9141AC),
    'slate' => const Color(0xFF6F8396),
    _ => null,
  };
}

/// Oberfläche für den Linux-Desktop: lehnt sich nur noch lose an
/// „Graphit“ an – neutrale, kühlere Grautöne wie Breeze/Adwaita dunkel,
/// Schrift und Akzent des Systems, alles etwas kleiner und eckiger als auf
/// dem Handy (Maus statt Finger), Flächen leicht durchscheinend getönt wie
/// die Seitenleiste.
ThemeData linuxTheme(LinuxDesktop d) {
  final g = graphiteTheme(accent: d.accent, fontFamily: d.font);
  const bg = Color(0xFF17191C);
  const surface = Color(0xFF1C1E22);
  const ink = Color(0xFFE4E6EA); // neutrales Weiß statt warmem
  const muted = Color(0xFF979CA4);
  const line = Color(0xFF2C2F35);
  const edge = Color(0xFF3A3E45);
  final c = g.colorScheme.copyWith(
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceDim: bg,
    surfaceContainerLowest: bg,
    surfaceContainerLow: const Color(0xFF1A1C20),
    surfaceContainer: const Color(0xFF1E2024),
    // Inhaltsflächen (Karten, Kacheln) leicht durchscheinend über dem
    // Nebel; Dialoge, Menüs usw. haben unten eigene, deckende Farben
    surfaceContainerHigh: Colors.white.withValues(alpha: 0.045),
    surfaceContainerHighest: Colors.white.withValues(alpha: 0.07),
    secondary: const Color(0xFFADB2BA),
    secondaryContainer: const Color(0xFF272A2F),
    onSecondaryContainer: const Color(0xFFCDD1D7),
    outline: const Color(0xFF474B52),
    outlineVariant: line,
    inverseSurface: ink,
  );
  // dezente Tönung wie die Seitenleiste
  final tint = Colors.white.withValues(alpha: 0.035);
  BorderRadius r(double v) => BorderRadius.circular(v);
  RoundedRectangleBorder rr(double v, [BorderSide side = BorderSide.none]) =>
      RoundedRectangleBorder(borderRadius: r(v), side: side);
  final text = desktopTextTheme(g.textTheme, ink);
  return g.copyWith(
    colorScheme: c,
    // durchscheinend: dahinter liegt der Nebel (FogBackground)
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: bg,
    textTheme: text,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    splashFactory: NoSplash.splashFactory, // Desktop: Hervorhebung statt Welle
    // Tastatur-Auswahl überall gleich: Akzent, leicht durchscheinend
    focusColor: c.primary.withValues(alpha: 0.18),
    hoverColor: Colors.white.withValues(alpha: 0.05),
    iconTheme: const IconThemeData(size: 20, color: muted),
    dividerTheme: const DividerThemeData(color: line, space: 1, thickness: 1),
    navigationRailTheme: g.navigationRailTheme.copyWith(
      backgroundColor: Colors.transparent,
      indicatorShape: rr(4),
    ),
    navigationBarTheme: g.navigationBarTheme.copyWith(
      backgroundColor: Colors.black.withValues(alpha: 0.22),
      indicatorShape: rr(4),
    ),
    cardTheme: g.cardTheme.copyWith(
      color: tint,
      shape: rr(4, const BorderSide(color: line)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      toolbarHeight: 46,
      titleTextStyle: text.titleSmall,
    ),
    listTileTheme: g.listTileTheme.copyWith(
      titleTextStyle: text.bodyMedium,
      subtitleTextStyle: text.bodySmall?.copyWith(color: muted),
      leadingAndTrailingTextStyle: text.bodySmall?.copyWith(color: muted),
      shape: rr(3),
      selectedTileColor: c.primary.withValues(alpha: 0.12),
      selectedColor: c.primary,
      iconColor: muted,
      // nicht „dense“: Titel und Untertitel brauchen etwas Luft
      // (zweizeilig 64 px, einzeilig 48 px – mit der kompakten Dichte)
      dense: false,
      minVerticalPadding: 8,
      minLeadingWidth: 24,
      horizontalTitleGap: 16,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    ),
    dialogTheme: g.dialogTheme.copyWith(
      backgroundColor: const Color(0xFF1F2125),
      shape: rr(6, const BorderSide(color: edge)),
      titleTextStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
    bottomSheetTheme: g.bottomSheetTheme.copyWith(
      backgroundColor: const Color(0xFF1F2125),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
      ),
    ),
    popupMenuTheme: g.popupMenuTheme.copyWith(
      color: const Color(0xFF202226),
      shape: rr(5, const BorderSide(color: edge)),
      textStyle: text.bodyMedium,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Color(0xFF202226)),
        shape: WidgetStatePropertyAll(rr(5, const BorderSide(color: edge))),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 20,
        minimumSize: const Size(32, 32),
        padding: const EdgeInsets.all(6),
        shape: rr(4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: rr(4),
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: rr(4),
        minimumSize: const Size(0, 30),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: rr(4),
        minimumSize: const Size(0, 32),
        side: const BorderSide(color: edge),
        textStyle: text.labelLarge,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: rr(4),
        side: const BorderSide(color: edge),
        foregroundColor: const Color(0xFFCDD1D7),
        selectedBackgroundColor: c.primary.withValues(alpha: 0.18),
        selectedForegroundColor: c.primary,
        visualDensity: VisualDensity.compact,
      ),
    ),
    chipTheme: g.chipTheme.copyWith(
      shape: rr(4),
      side: const BorderSide(color: edge),
      backgroundColor: tint,
      labelStyle: text.bodySmall,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tint,
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: r(4),
        borderSide: const BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: r(4),
        borderSide: const BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: r(4),
        borderSide: BorderSide(color: c.primary, width: 1.5),
      ),
    ),
    searchBarTheme: g.searchBarTheme.copyWith(
      backgroundColor: WidgetStatePropertyAll(tint),
      constraints: const BoxConstraints(minHeight: 40, maxHeight: 40),
      textStyle: WidgetStatePropertyAll(text.bodyMedium),
      hintStyle: WidgetStatePropertyAll(
        text.bodyMedium?.copyWith(color: muted),
      ),
      shape: WidgetStateProperty.resolveWith(
        (s) => rr(
          4,
          BorderSide(color: s.contains(WidgetState.focused) ? c.primary : line),
        ),
      ),
    ),
    sliderTheme: g.sliderTheme.copyWith(
      trackHeight: 2,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      inactiveTrackColor: const Color(0xFF3A3E45),
    ),
    switchTheme: g.switchTheme.copyWith(
      trackOutlineColor: const WidgetStatePropertyAll(edge),
    ),
    snackBarTheme: g.snackBarTheme.copyWith(
      backgroundColor: const Color(0xFF2B2E33),
      contentTextStyle: text.bodyMedium,
      shape: rr(4),
    ),
    // dünne Bildlaufleisten wie bei Breeze, beim Überfahren breiter
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.hovered) ? 8 : 4,
      ),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.dragged)
            ? c.primary
            : muted.withValues(alpha: 0.45),
      ),
      crossAxisMargin: 2,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF2B2E33),
        borderRadius: r(3),
        border: Border.all(color: edge),
      ),
      textStyle: text.bodySmall?.copyWith(color: ink),
      waitDuration: const Duration(milliseconds: 450),
    ),
    // Seitenwechsel: kurz überblenden und leicht anheben statt Android-Schub
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.linux: FadeForwardsPageTransitionsBuilder()},
    ),
  );
}

/// Schriftgrößen wie auf dem Desktop üblich: eine Grundgröße (≈ 10 pt) für
/// Text, Listen, Eingaben, Knöpfe und Menüs, eine kleinere für
/// Nebensächliches; hervorgehoben wird mit Fettdruck statt mit Größe. Nur
/// Überschriften sind größer. (Die Material-Skala hat dafür sechs
/// verschiedene Größen, die nebeneinander unruhig wirken.)
TextTheme desktopTextTheme(TextTheme base, Color ink) {
  const normal = 13.5, small = 12.0;
  final b = Typography.englishLike2021.merge(base);
  TextStyle st(TextStyle? t, double size, FontWeight w) =>
      (t ?? const TextStyle()).copyWith(
        fontSize: size,
        fontWeight: w,
        height: 1.35,
        letterSpacing: 0,
        color: ink,
      );
  return b.copyWith(
    displayLarge: st(b.displayLarge, 32, FontWeight.w400),
    displayMedium: st(b.displayMedium, 28, FontWeight.w400),
    displaySmall: st(b.displaySmall, 24, FontWeight.w400),
    headlineLarge: st(b.headlineLarge, 22, FontWeight.w600),
    headlineMedium: st(b.headlineMedium, 20, FontWeight.w600),
    headlineSmall: st(b.headlineSmall, 18, FontWeight.w600),
    titleLarge: st(b.titleLarge, 16, FontWeight.w600),
    titleMedium: st(b.titleMedium, normal, FontWeight.w500),
    titleSmall: st(b.titleSmall, normal, FontWeight.w600),
    bodyLarge: st(b.bodyLarge, normal, FontWeight.w400),
    bodyMedium: st(b.bodyMedium, normal, FontWeight.w400),
    bodySmall: st(b.bodySmall, small, FontWeight.w400),
    labelLarge: st(b.labelLarge, normal, FontWeight.w500),
    labelMedium: st(b.labelMedium, small, FontWeight.w500),
    labelSmall: st(b.labelSmall, small, FontWeight.w500),
  );
}
