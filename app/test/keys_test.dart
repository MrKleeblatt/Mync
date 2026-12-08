import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mync/keys/key_config.dart';
import 'package:mync/keys/keymap.dart';
import 'package:mync/keys/toml.dart';

void main() {
  group('TOML', () {
    test('Tabellen, Schlüssel, Werte, Kommentare', () {
      final d = parseToml(r'''
# Kommentar
preset = "helix"   # dahinter auch
zahl = 42
an = true
liste = [ "a", 'b',
  "c", ]   # mehrzeilig, Komma am Ende

[keys.normal]
"C-f" = "search"
g = { g = "move_top", e = "move_bottom" }
a.b = 'wörtlich \n bleibt'
esc = "zeile\tmit \"escape\" ä"

[keys.normal."]"]
t = "next_track"
''');
      expect(d['preset'], 'helix');
      expect(d['zahl'], 42);
      expect(d['an'], true);
      expect(d['liste'], ['a', 'b', 'c']);
      final n = (d['keys']! as Map)['normal'] as Map;
      expect(n['C-f'], 'search');
      expect(n['g'], {'g': 'move_top', 'e': 'move_bottom'});
      expect((n['a'] as Map)['b'], r'wörtlich \n bleibt');
      expect(n['esc'], 'zeile\tmit "escape" ä');
      expect((n[']'] as Map)['t'], 'next_track');
    });

    test('Fehler mit Zeilennummer', () {
      Object? err(String t) {
        try {
          parseToml(t);
          return null;
        } catch (e) {
          return e;
        }
      }

      expect(
        err('a = "x"\nb = unquoted\n'),
        isA<TomlException>().having((e) => e.line, 'line', 2),
      );
      expect(
        err('a = 1\na = 2\n'),
        isA<TomlException>().having(
          (e) => e.message,
          'msg',
          contains('doppelt'),
        ),
      );
      expect(err('[a]\n[a]\n'), isA<TomlException>());
      expect(err('[[x]]\n'), isA<TomlException>());
      expect(err('a = "offen\n'), isA<TomlException>());
      expect(err('/ = "search"\n'), isA<TomlException>());
      expect(err('a = "x" b = "y"\n'), isA<TomlException>());
    });
  });

  group('Tasten', () {
    test('Schreibweise wird vereinheitlicht', () {
      expect(normalizeKey('C-F'), 'C-f');
      expect(normalizeKey('S-x'), 'X');
      expect(normalizeKey('S-left'), 'S-left');
      expect(normalizeKey('A-C-x'), 'C-A-x');
      expect(normalizeKey('minus'), '-');
      expect(normalizeKey('f5'), 'F5');
      expect(normalizeKey('Space'), 'space');
      expect(normalizeKey('G'), 'G');
      expect(normalizeKey('/'), '/');
      expect(() => normalizeKey('foo'), throwsA(isA<KeymapException>()));
      expect(() => normalizeKey('X-a'), throwsA(isA<KeymapException>()));
    });

    test('Anzeige', () {
      expect(formatSequence(['C-f']), 'Strg+F');
      expect(formatSequence(['g', 'q']), 'g q');
      expect(formatSequence(['space', 'f']), 'Leertaste f');
      expect(formatSequence(['S-right']), 'Umschalt+→');
    });

    testWidgets('Tastendrücke in dieselbe Schreibweise', (tester) async {
      final seen = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            autofocus: true,
            onKeyEvent: (_, e) {
              if (e is KeyDownEvent) seen.add(keyOfEvent(e));
              return KeyEventResult.handled;
            },
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pump();
      await simulateKeyDownEvent(LogicalKeyboardKey.keyJ, character: 'j');
      await simulateKeyUpEvent(LogicalKeyboardKey.keyJ);
      await simulateKeyDownEvent(LogicalKeyboardKey.space, character: ' ');
      await simulateKeyUpEvent(LogicalKeyboardKey.space);
      // „/“ auf deutscher Tastatur: Umschalt+7 – zählt nur das Zeichen
      await simulateKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await simulateKeyDownEvent(LogicalKeyboardKey.digit7, character: '/');
      await simulateKeyUpEvent(LogicalKeyboardKey.digit7);
      await simulateKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await simulateKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await simulateKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await simulateKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await simulateKeyDownEvent(LogicalKeyboardKey.keyF, character: 'f');
      await simulateKeyUpEvent(LogicalKeyboardKey.keyF);
      await simulateKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(seen.whereType<String>().toList(), [
        'j',
        'space',
        '/',
        'S-right',
        'C-f',
      ]);
    });
  });

  group('Belegung', () {
    test('beide Vorlagen sind gültig', () {
      final std = Keymap.fromPreset('standard');
      expect(std.root['space'], 'play_pause');
      expect(std.root['C-f'], 'search');
      final hx = Keymap.fromPreset('helix');
      expect(hx.root['j'], 'move_down');
      expect((hx.root['g']! as KeyTrie)['g'], 'move_top');
      expect((hx.root['space']! as KeyTrie)['f'], 'search');
      expect(hx.root['-'], 'volume_down');
      expect(formatSequence(hx.sequenceFor('goto_queues')!), 'g q');
    });

    test('Menü-Modus: Vorlagen und eigene Einträge', () {
      final hx = Keymap.fromPreset('helix');
      expect(hx.menu['j'], 'move_down');
      expect(hx.menu['h'], 'close');
      expect(hx.menu.containsKey('p'), isFalse, reason: 'kein Play im Menü');
      expect((hx.root['C-w']! as KeyTrie)['l'], 'pane_right');
      expect(hx.root['tab'], 'switch_pane');
      expect(hx.root['O'], 'open_menu');
      final std = Keymap.fromPreset('standard');
      expect(std.root['F6'], 'switch_pane');
      expect(std.root['S-F10'], 'open_menu');
      expect(std.menu['esc'], 'close');
      final k = Keymap.fromToml(
        'preset = "helix"\n[keys.menu]\nx = "close"\nq = "no_op"\n',
      );
      expect(k.menu['x'], 'close');
      expect(k.menu.containsKey('q'), isFalse);
      expect(k.menu['j'], 'move_down');
      expect(k.bindings(menu: true).any((b) => b.$2 == 'close'), isTrue);
    });

    test('eigene Einträge, no_op, Präfixe', () {
      final k = Keymap.fromToml('''
preset = "helix"
[keys.normal]
"C-q" = "quit"
p = "no_op"
[keys.normal.g]
x = "goto_sync"
''');
      expect(k.preset, 'helix');
      expect(k.root['C-q'], 'quit');
      expect(k.root.containsKey('p'), isFalse);
      final g = k.root['g']! as KeyTrie;
      expect(g['x'], 'goto_sync');
      expect(g['g'], 'move_top', reason: 'Rest der Vorlage bleibt');
    });

    test('verständliche Fehler', () {
      String? v(String t) => KeyConfig.validate(t);
      expect(v('preset = "vim"'), contains('gibt es nicht'));
      expect(v('[keys.normal]\nx = "fliegen"'), contains('Befehl „fliegen“'));
      expect(v('[keys.insert]\nx = "quit"'), contains('[keys.menu]'));
      expect(v('[keys.normal]\nfoo = "quit"'), contains('Taste'));
      expect(v('[keys.normal]\nx = 3'), contains('Befehlsname'));
      expect(v('farbe = "rot"'), contains('Unbekannter Eintrag'));
    });

    test('Vorlagendatei ist gültig und nennt alle Befehle', () {
      for (final p in keyPresets.keys) {
        final t = KeyConfig.template(p);
        expect(KeyConfig.validate(t), isNull, reason: p);
        expect(Keymap.fromToml(t).preset, p);
        for (final c in keyCommands) {
          expect(t, contains(c.name));
        }
      }
    });
  });
}
