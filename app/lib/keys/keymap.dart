import 'package:flutter/services.dart';

import 'toml.dart';

/// Ein Befehl, den eine Taste auslösen kann (Name wie in der keys.toml).
class KeyCommand {
  const KeyCommand(this.name, this.title, {this.aliases = const []});
  final String name;
  final String title;

  /// Weitere Namen in der Befehlspalette (z. B. „q“ für quit).
  final List<String> aliases;
}

/// Alle Befehle – Namen bewusst wie bei Helix in snake_case.
const keyCommands = <KeyCommand>[
  // Wiedergabe
  KeyCommand('play_pause', 'Play / Pause'),
  KeyCommand('next_track', 'Nächster Titel'),
  KeyCommand('prev_track', 'Vorheriger Titel'),
  KeyCommand('seek_forward', 'Vorspulen (Schrittweite)'),
  KeyCommand('seek_backward', 'Zurückspulen (Schrittweite)'),
  KeyCommand('seek_forward_long', 'Vorspulen 1 min'),
  KeyCommand('seek_backward_long', 'Zurückspulen 1 min'),
  KeyCommand('next_chapter', 'Nächstes Kapitel'),
  KeyCommand('prev_chapter', 'Vorheriges Kapitel'),
  KeyCommand('volume_up', 'Lauter'),
  KeyCommand('volume_down', 'Leiser'),
  KeyCommand('cycle_repeat', 'Wiederholen umschalten'),
  KeyCommand('shuffle_queue', 'Warteschlange mischen'),
  KeyCommand('next_queue', 'Nächste Warteschlange'),
  KeyCommand('prev_queue', 'Vorherige Warteschlange'),
  KeyCommand('queue_picker', 'Warteschlange wählen'),
  KeyCommand('sound', 'Klang'),
  KeyCommand('speed', 'Tempo'),
  KeyCommand('sleep_timer', 'Sleeptimer'),
  KeyCommand('toggle_mini_player', 'Mini-Player'),
  KeyCommand('now_playing', 'Wiedergabebildschirm'),
  // Navigation
  KeyCommand('search', 'Suchen (im offenen Ordner)'),
  KeyCommand('rescan', 'Bibliothek einlesen'),
  KeyCommand('goto_library', 'Ordner'),
  KeyCommand('goto_queues', 'Warteschlangen'),
  KeyCommand('goto_stats', 'Statistik'),
  KeyCommand('goto_sync', 'Sync'),
  KeyCommand('goto_settings', 'Einstellungen'),
  KeyCommand('move_down', 'Auswahl nach unten'),
  KeyCommand('move_up', 'Auswahl nach oben'),
  KeyCommand('move_top', 'Zum Anfang'),
  KeyCommand('move_bottom', 'Zum Ende'),
  KeyCommand('half_page_down', 'Halbe Seite nach unten'),
  KeyCommand('half_page_up', 'Halbe Seite nach oben'),
  KeyCommand('activate', 'Öffnen / Abspielen'),
  KeyCommand('open_menu', 'Kontextmenü der Zeile'),
  KeyCommand('parent', 'Ordner nach oben (in der Warteschlange: zum Ordner)'),
  KeyCommand('goto_root', 'Zum Musikordner'),
  KeyCommand('switch_pane', 'Bereich wechseln (Ordner ↔ Warteschlange)'),
  KeyCommand('pane_left', 'Zum Ordner-Bereich'),
  KeyCommand('pane_right', 'Zum Warteschlangen-Bereich'),
  KeyCommand('close', 'Menü / Dialog schließen'),
  KeyCommand('escape', 'Zurück / Eingabe verlassen'),
  KeyCommand('command_palette', 'Befehlspalette'),
  KeyCommand('keymap_help', 'Tastenbelegung anzeigen'),
  KeyCommand('hide_window', 'In den Tray verstecken'),
  KeyCommand('quit', 'mync beenden', aliases: ['q', 'quit', 'q!']),
];

final keyCommandsByName = {for (final c in keyCommands) c.name: c};

/// Hebt eine Belegung der Vorlage auf (wie bei Helix).
const noOp = 'no_op';

/// Klassische Belegung (wie bisher).
const standardPresetToml = r'''
[keys.normal]
space = "play_pause"
media_play_pause = "play_pause"
"C-right" = "next_track"
"C-left" = "prev_track"
media_next = "next_track"
media_prev = "prev_track"
right = "seek_forward"
left = "seek_backward"
"S-right" = "seek_forward_long"
"S-left" = "seek_backward_long"
pagedown = "next_chapter"
pageup = "prev_chapter"
"C-up" = "volume_up"
"C-down" = "volume_down"
"C-r" = "cycle_repeat"
"C-s" = "shuffle_queue"
"C-m" = "toggle_mini_player"
"C-f" = "search"
F5 = "rescan"
"C-p" = "command_palette"
F1 = "keymap_help"
esc = "escape"
down = "move_down"
up = "move_up"
home = "move_top"
end = "move_bottom"
ret = "activate"
"S-F10" = "open_menu"
menu = "open_menu"
F6 = "switch_pane"

# in Menüs, Dialogen und Popovers
[keys.menu]
down = "move_down"
up = "move_up"
home = "move_top"
end = "move_bottom"
ret = "activate"
esc = "close"
''';

/// Helix-artig: modal, Bewegung mit h/j/k/l, Präfixe g (goto), [ und ]
/// (vorheriges/nächstes …), Leertaste öffnet ein Menü, „:“ die
/// Befehlspalette, „/“ sucht. Medientasten und Strg-Kürzel bleiben.
const helixPresetToml = r'''
[keys.normal]
j = "move_down"
k = "move_up"
h = "parent"
l = "activate"
down = "move_down"
up = "move_up"
ret = "activate"
o = "activate"
O = "open_menu"
G = "move_bottom"
"C-d" = "half_page_down"
"C-u" = "half_page_up"
tab = "switch_pane"
esc = "escape"
"/" = "search"
":" = "command_palette"
"?" = "keymap_help"
p = "play_pause"
w = "next_track"
b = "prev_track"
"." = "seek_forward"
"," = "seek_backward"
">" = "seek_forward_long"
"<" = "seek_backward_long"
"+" = "volume_up"
minus = "volume_down"
right = "seek_forward"
left = "seek_backward"
media_play_pause = "play_pause"
media_next = "next_track"
media_prev = "prev_track"
"C-f" = "search"
"C-m" = "toggle_mini_player"
F5 = "rescan"

[keys.normal.g]
g = "move_top"
e = "move_bottom"
h = "goto_root"
l = "goto_library"
q = "goto_queues"
s = "goto_stats"
y = "goto_sync"
o = "goto_settings"
p = "now_playing"

[keys.normal."]"]
t = "next_track"
c = "next_chapter"
q = "next_queue"

[keys.normal."["]
t = "prev_track"
c = "prev_chapter"
q = "prev_queue"

[keys.normal.space]
space = "play_pause"
f = "search"
b = "queue_picker"
r = "cycle_repeat"
s = "shuffle_queue"
m = "toggle_mini_player"
t = "sleep_timer"
v = "sound"
x = "speed"
"?" = "command_palette"
k = "keymap_help"

# Fenster wechseln wie in Helix (C-w): Ordner ↔ Warteschlange
[keys.normal."C-w"]
w = "switch_pane"
h = "pane_left"
l = "pane_right"

# in Menüs, Dialogen und Popovers – wie die Auswahllisten von Helix
[keys.menu]
j = "move_down"
k = "move_up"
down = "move_down"
up = "move_up"
l = "activate"
ret = "activate"
h = "close"
q = "close"
esc = "close"
g = "move_top"
G = "move_bottom"
''';

const keyPresets = {'standard': standardPresetToml, 'helix': helixPresetToml};

/// Knoten der Belegung: Befehlsname oder weitere Tasten (Präfix).
typedef KeyTrie = Map<String, Object>;

class KeymapException implements Exception {
  KeymapException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Fertige Belegung.
/// Modi der Belegung: „normal“ (Seiten) und „menu“ (offenes Menü,
/// Dialog oder Popover).
const keyModes = ['normal', 'menu'];

class Keymap {
  Keymap(this.preset, this.root, [KeyTrie? menu]) : menu = menu ?? {};
  final String preset;
  final KeyTrie root;

  /// Belegung, solange ein Menü, Dialog oder Popover offen ist.
  final KeyTrie menu;

  /// Belegung aus einer keys.toml: Vorlage (`preset`) plus eigene
  /// Einträge unter `[keys.normal]`. Wirft [TomlException] bzw.
  /// [KeymapException] mit verständlicher Meldung.
  static Keymap fromToml(String text, {String defaultPreset = 'standard'}) {
    final doc = parseToml(text);
    for (final k in doc.keys) {
      if (k != 'preset' && k != 'keys') {
        throw KeymapException(
          'Unbekannter Eintrag „$k“ (erlaubt: preset, keys)',
        );
      }
    }
    final preset = doc['preset'] ?? defaultPreset;
    if (preset is! String || !keyPresets.containsKey(preset)) {
      throw KeymapException(
        'preset = "$preset" gibt es nicht (erlaubt: ${keyPresets.keys.join(', ')})',
      );
    }
    final base = fromPreset(preset);
    final tries = {'normal': base.root, 'menu': base.menu};
    final keys = doc['keys'];
    if (keys != null) {
      if (keys is! Map<String, Object?>) {
        throw KeymapException('„keys“ muss eine Tabelle sein');
      }
      for (final e in keys.entries) {
        if (!keyModes.contains(e.key)) {
          throw KeymapException(
            'Modus „${e.key}“ gibt es nicht – Belegungen stehen unter '
            '[keys.normal] bzw. [keys.menu]',
          );
        }
        final v = e.value;
        if (v is! Map<String, Object?>) {
          throw KeymapException('[keys.${e.key}] muss eine Tabelle sein');
        }
        _merge(tries[e.key]!, v, const []);
      }
    }
    return Keymap(preset, base.root, base.menu);
  }

  static Keymap fromPreset(String name) {
    final doc = parseToml(keyPresets[name]!);
    final keys = doc['keys']! as Map;
    KeyTrie trie(String mode) {
      final t = <String, Object>{};
      final m = keys[mode];
      if (m != null) _merge(t, m as Map<String, Object?>, const []);
      return t;
    }

    return Keymap(name, trie('normal'), trie('menu'));
  }

  static void _merge(KeyTrie into, Map<String, Object?> from, List<String> at) {
    for (final e in from.entries) {
      final key = normalizeKey(e.key, at: at);
      final path = [...at, key];
      final v = e.value;
      if (v is String) {
        if (v == noOp) {
          into.remove(key);
        } else if (!keyCommandsByName.containsKey(v)) {
          throw KeymapException(
            '${formatSequence(path)}: Befehl „$v“ gibt es nicht',
          );
        } else {
          into[key] = v;
        }
      } else if (v is Map<String, Object?>) {
        final sub = into[key];
        final t = sub is KeyTrie ? sub : <String, Object>{};
        into[key] = t;
        _merge(t, v, path);
        if (t.isEmpty) into.remove(key);
      } else {
        throw KeymapException(
          '${formatSequence(path)}: Wert muss ein Befehlsname ("…") oder eine Tabelle sein',
        );
      }
    }
  }

  /// Alle Tastenfolgen mit Befehl, sortiert nach Befehl.
  /// Mit [menu] die Belegung in Menüs und Dialogen.
  List<(List<String>, String)> bindings({bool menu = false}) {
    final out = <(List<String>, String)>[];
    void walk(KeyTrie t, List<String> at) {
      for (final e in t.entries) {
        final v = e.value;
        if (v is String) {
          out.add(([...at, e.key], v));
        } else {
          walk(v as KeyTrie, [...at, e.key]);
        }
      }
    }

    walk(menu ? this.menu : root, const []);
    final order = {for (final (i, c) in keyCommands.indexed) c.name: i};
    out.sort((a, b) {
      final c = (order[a.$2] ?? 999).compareTo(order[b.$2] ?? 999);
      return c != 0 ? c : a.$1.length.compareTo(b.$1.length);
    });
    return out;
  }

  /// Kürzeste Tastenfolge für [command] (für Tooltips), sonst null.
  List<String>? sequenceFor(String command) {
    List<String>? best;
    for (final (seq, c) in bindings()) {
      if (c == command && (best == null || seq.length < best.length)) {
        best = seq;
      }
    }
    return best;
  }
}

// ─── Schreibweise der Tasten ─────────────────────────────────────────────

/// Benannte Tasten (wie bei Helix) und ihre Flutter-Tasten.
final Map<String, LogicalKeyboardKey> namedKeys = {
  'space': LogicalKeyboardKey.space,
  'ret': LogicalKeyboardKey.enter,
  'esc': LogicalKeyboardKey.escape,
  'tab': LogicalKeyboardKey.tab,
  'backspace': LogicalKeyboardKey.backspace,
  'del': LogicalKeyboardKey.delete,
  'ins': LogicalKeyboardKey.insert,
  'up': LogicalKeyboardKey.arrowUp,
  'down': LogicalKeyboardKey.arrowDown,
  'left': LogicalKeyboardKey.arrowLeft,
  'right': LogicalKeyboardKey.arrowRight,
  'home': LogicalKeyboardKey.home,
  'end': LogicalKeyboardKey.end,
  'pageup': LogicalKeyboardKey.pageUp,
  'pagedown': LogicalKeyboardKey.pageDown,
  'media_play_pause': LogicalKeyboardKey.mediaPlayPause,
  'media_next': LogicalKeyboardKey.mediaTrackNext,
  'media_prev': LogicalKeyboardKey.mediaTrackPrevious,
  'menu': LogicalKeyboardKey.contextMenu,
  for (var n = 1; n <= 12; n++)
    'F$n': LogicalKeyboardKey.findKeyByKeyId(
      LogicalKeyboardKey.f1.keyId + n - 1,
    )!,
};

final _namedByKey = {for (final e in namedKeys.entries) e.value: e.key};

/// Zeichen, die bei Helix Namen haben.
const _charNames = {'minus': '-', 'lt': '<', 'gt': '>'};

/// Vereinheitlicht eine Taste aus der Konfiguration: Reihenfolge der
/// Modifier C-A-S, benannte Tasten klein, „S-x“ = „X“. Wirft bei
/// Unbekanntem.
String normalizeKey(String raw, {List<String> at = const []}) {
  var rest = raw;
  var ctrl = false, alt = false, shift = false;
  while (rest.length > 2 && rest[1] == '-') {
    switch (rest[0]) {
      case 'C':
        ctrl = true;
      case 'A' || 'M':
        alt = true;
      case 'S':
        shift = true;
      default:
        throw KeymapException(
          '${formatSequence([...at, raw])}: Modifier „${rest[0]}-“ unbekannt (C-, A-, S-)',
        );
    }
    rest = rest.substring(2);
  }
  String base;
  final lower = rest.toLowerCase();
  if (_charNames.containsKey(lower)) {
    base = _charNames[lower]!;
  } else if (namedKeys.containsKey(rest)) {
    base = rest;
  } else if (namedKeys.containsKey(lower)) {
    base = lower;
  } else if (RegExp(r'^f([1-9]|1[0-2])$').hasMatch(lower)) {
    base = 'F${lower.substring(1)}';
  } else if (rest.runes.length == 1) {
    base = rest;
  } else {
    throw KeymapException(
      '${formatSequence([...at, raw])}: Taste „$rest“ unbekannt',
    );
  }
  final single = base.runes.length == 1;
  if (single && (ctrl || alt)) base = base.toLowerCase();
  if (shift && single && !ctrl && !alt) {
    base = base.toUpperCase();
    shift = false;
  }
  return '${ctrl ? 'C-' : ''}${alt ? 'A-' : ''}${shift ? 'S-' : ''}$base';
}

/// Taste eines Tastendrucks in derselben Schreibweise; null für reine
/// Modifier oder Unbekanntes. Druckbare Zeichen kommen so, wie die
/// Tastaturbelegung sie liefert (deutsches „/“ = Umschalt+7 → "/"), AltGr
/// zählt nicht als Alt.
String? keyOfEvent(KeyEvent e) {
  final hk = HardwareKeyboard.instance;
  final pressed = hk.logicalKeysPressed;
  final altGr =
      pressed.contains(LogicalKeyboardKey.altGraph) ||
      pressed.contains(LogicalKeyboardKey.altRight);
  final ctrl = hk.isControlPressed && !altGr;
  final alt = hk.isAltPressed && !altGr;
  final shift = hk.isShiftPressed;
  final named = _namedByKey[e.logicalKey];
  String base;
  var useShift = shift;
  if (named != null) {
    base = named;
  } else if (!ctrl && !alt) {
    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32 || ch == '\u007f') {
      return null;
    }
    base = ch;
    useShift = false; // steckt schon im Zeichen
  } else {
    final label = e.logicalKey.keyLabel;
    if (label.isEmpty || label.runes.length != 1) return null;
    base = label.toLowerCase();
    if (shift) {
      base = base.toUpperCase();
      useShift = false;
    }
  }
  return '${ctrl ? 'C-' : ''}${alt ? 'A-' : ''}${useShift ? 'S-' : ''}$base';
}

/// Für Anzeigen: „Strg+F“, „g q“, „Leertaste f“.
String formatSequence(List<String> seq) => seq.map(formatKey).join(' ');

String formatKey(String k) {
  final parts = <String>[];
  var rest = k;
  while (rest.length > 2 && rest[1] == '-') {
    parts.add(switch (rest[0]) {
      'C' => 'Strg',
      'A' => 'Alt',
      _ => 'Umschalt',
    });
    rest = rest.substring(2);
  }
  parts.add(switch (rest) {
    'space' => 'Leertaste',
    'ret' => 'Eingabe',
    'esc' => 'Esc',
    'tab' => 'Tab',
    'backspace' => 'Rücktaste',
    'del' => 'Entf',
    'ins' => 'Einfg',
    'up' => '↑',
    'down' => '↓',
    'left' => '←',
    'right' => '→',
    'home' => 'Pos1',
    'end' => 'Ende',
    'pageup' => 'Bild ↑',
    'pagedown' => 'Bild ↓',
    'media_play_pause' => 'Play-Taste',
    'media_next' => 'Weiter-Taste',
    'media_prev' => 'Zurück-Taste',
    'menu' => 'Menütaste',
    _ when rest.length == 1 && parts.isNotEmpty => rest.toUpperCase(),
    _ => rest,
  });
  return parts.join('+');
}
