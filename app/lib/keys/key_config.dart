import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../log.dart';
import 'keymap.dart';

/// Die Tastenbelegung aus `keys.toml`:
///  - Linux: `$XDG_CONFIG_HOME/mync/keys.toml` (sonst `~/.config/mync/`),
///  - Android: im Datenordner der App (dort nur in der App bearbeitbar).
///
/// Fehlt die Datei, gilt die Vorlage „standard“. Änderungen an der Datei
/// (auch aus einem Editor, der sie ersetzt) werden sofort übernommen; ist
/// sie fehlerhaft, bleibt die letzte gültige Belegung und [error] sagt, was
/// nicht stimmt.
class KeyConfig extends ChangeNotifier {
  KeyConfig(this.file);

  final File file;
  Keymap keymap = Keymap.fromPreset('standard');

  /// Letzter Fehler beim Lesen (mit Zeile), null = alles gut.
  String? error;

  bool get exists => file.existsSync();

  static KeyConfig? instance;

  static File defaultFile(String dataDir) {
    if (Platform.isLinux) {
      final env = Platform.environment;
      final base = env['XDG_CONFIG_HOME'] ?? '${env['HOME'] ?? ''}/.config';
      return File('$base/mync/keys.toml');
    }
    return File('$dataDir/keys.toml');
  }

  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  Future<void> load() async {
    if (!await file.exists()) {
      keymap = Keymap.fromPreset('standard');
      error = null;
      notifyListeners();
      return;
    }
    try {
      keymap = Keymap.fromToml(await file.readAsString());
      error = null;
      logInfo('Tastenbelegung: ${file.path} (Vorlage ${keymap.preset})');
    } catch (e) {
      error = '$e';
      logWarning('Tastenbelegung fehlerhaft, bleibt bei der letzten: $e');
    }
    notifyListeners();
  }

  /// Auf Änderungen der Datei achten (Ordner beobachten: Editoren
  /// schreiben oft eine neue Datei und benennen sie um).
  void watch() {
    _watch?.cancel();
    final dir = file.parent;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _watch = dir.watch().listen((e) {
        if (!e.path.endsWith('/keys.toml') &&
            !(e is FileSystemMoveEvent &&
                (e.destination ?? '').endsWith('/keys.toml'))) {
          return;
        }
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 150), load);
      });
    } catch (e) {
      logWarning('Tastenbelegung: Ordner nicht beobachtet: $e');
    }
  }

  /// Prüft [text]; null = gültig, sonst die Fehlermeldung.
  static String? validate(String text) {
    try {
      Keymap.fromToml(text);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// Speichert [text] (vorher prüfen!) und lädt neu.
  Future<void> save(String text) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
    await load();
  }

  /// Inhalt der Datei, sonst eine kommentierte Vorlage.
  Future<String> text() async =>
      await file.exists() ? await file.readAsString() : template(keymap.preset);

  /// Vorlage wechseln: in der Datei nur die Zeile `preset = …` ändern
  /// (eigene Einträge und Kommentare bleiben), sonst neue Datei anlegen.
  Future<void> setPreset(String preset) async {
    var t = await text();
    final re = RegExp(r'^preset\s*=.*$', multiLine: true);
    t = re.hasMatch(t)
        ? t.replaceFirst(re, 'preset = "$preset"')
        : 'preset = "$preset"\n$t';
    await save(t);
  }

  /// Datei löschen = zurück zur Vorlage „standard“.
  Future<void> reset() async {
    if (await file.exists()) await file.delete();
    await load();
  }

  /// Kommentierte Datei für den Anfang.
  static String template(String preset) {
    final b = StringBuffer()
      ..writeln(
        '# Tastenbelegung von mync – Aufbau wie die config.toml von Helix.',
      )
      ..writeln('#')
      ..writeln('# preset: Vorlage, auf der die Einträge unten aufbauen:')
      ..writeln('#   "standard" – klassisch (Leertaste, Strg+F, Pfeiltasten …)')
      ..writeln(
        '#   "helix"    – modal: h/j/k/l, g … (goto), [ ] … (vor/zurück),',
      )
      ..writeln(
        '#                Leertaste öffnet ein Menü, ":" Befehle, "/" Suche',
      )
      ..writeln('#')
      ..writeln(
        '# Tasten: "C-f" (Strg), "A-x" (Alt), "S-left" (Umschalt), "space",',
      )
      ..writeln(
        '#   "ret", "esc", "tab", "backspace", "del", "up", "down", "left",',
      )
      ..writeln('#   "right", "home", "end", "pageup", "pagedown", "F1"…"F12",')
      ..writeln(
        '#   "minus", "menu", "media_play_pause", "media_next", "media_prev",',
      )
      ..writeln(
        '#   sonst das Zeichen selbst ("G", "/", "?" – Sonderzeichen in "").',
      )
      ..writeln('# Tastenfolgen: Untertabelle, z. B. [keys.normal.g] oder')
      ..writeln('#   g = { x = "befehl" }  → erst g, dann x.')
      ..writeln('# "no_op" entfernt eine Belegung der Vorlage.')
      ..writeln(
        '# [keys.menu]: gilt, solange ein Menü, Dialog oder Popover offen ist.',
      )
      ..writeln('#')
      ..writeln('# Befehle:');
    for (final c in keyCommands) {
      b.writeln('#   ${c.name.padRight(20)} ${c.title}');
    }
    b
      ..writeln()
      ..writeln('preset = "$preset"')
      ..writeln()
      ..writeln('[keys.normal]')
      ..writeln('# Beispiele:')
      ..writeln('# "C-q" = "quit"')
      ..writeln('# space = { n = "next_queue" }');
    return b.toString();
  }

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
