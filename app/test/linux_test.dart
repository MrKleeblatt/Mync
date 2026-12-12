import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mync/player/linux_volume.dart';
import 'package:mync/ui/compact_window.dart';
import 'package:mync/ui/linux_desktop.dart';
import 'package:mync/ui/tray.dart';

void main() {
  group('Traymenü', () {
    test('ohne Titel: Abspielen, Nächster, Stopp, Anzeigen, Beenden', () {
      final m = trayMenu(const TrayState(playing: false));
      expect(m.where((i) => !i.separator).map((i) => i.action), [
        'play_pause',
        'next',
        'stop',
        'show',
        'quit',
      ]);
      expect(m.first.label, 'Abspielen');
      expect(m.map((i) => i.id).toSet().length, m.length);
    });

    test('mit Titel: Zeile oben (nicht anklickbar), Pause', () {
      const s = TrayState(playing: true, title: 'Lied', artist: 'Band');
      expect(s.tooltip, 'Lied – Band');
      final m = trayMenu(s);
      expect(m.first.label, 'Lied – Band');
      expect(m.first.enabled, isFalse);
      expect(m.firstWhere((i) => i.action == 'play_pause').label, 'Pause');
      expect(const TrayState(playing: false).tooltip, 'mync');
    });
  });

  group('Systemlautstärke', () {
    test('pactl: Prozent des lautesten Kanals, stumm = 0', () {
      const vol =
          'Volume: front-left: 26214 /  40% / -23.88 dB,   front-right: 29491 /  45% / -20.81 dB\n'
          '        balance 0.10\n';
      expect(parsePactl('Mute: no\n', vol), 45);
      expect(parsePactl('Mute: yes\n', vol), 0);
      expect(
        parsePactl('Mute: no', 'Volume: front-left: 0 /   0% / -inf dB'),
        0,
      );
      expect(parsePactl('Mute: no', 'Fehler'), isNull);
    });

    test('pactl subscribe: nur Ausgabegerät und Server', () {
      expect(isPactlVolumeEvent("Event 'change' on sink #56"), isTrue);
      expect(isPactlVolumeEvent("Event 'change' on server #0"), isTrue);
      expect(isPactlVolumeEvent("Event 'change' on sink-input #91"), isFalse);
      expect(isPactlVolumeEvent("Event 'new' on sink #57"), isFalse);
      expect(isPactlVolumeEvent("Event 'change' on source #3"), isFalse);
    });

    test('wpctl', () {
      expect(parseWpctl('Volume: 0.40\n'), 40);
      expect(parseWpctl('Volume: 0.40 [MUTED]\n'), 0);
      expect(parseWpctl('Volume: 0.00\n'), 0);
      expect(parseWpctl('Volume: 1.25\n'), 125);
      expect(parseWpctl(''), isNull);
    });

    test('amixer', () {
      const on =
          "Simple mixer control 'Master',0\n"
          '  Front Left: Playback 26 [40%] [-30.00dB] [on]\n'
          '  Front Right: Playback 26 [42%] [-30.00dB] [on]\n';
      expect(parseAmixer(on), 42);
      expect(parseAmixer(on.replaceAll('[on]', '[off]')), 0);
      expect(parseAmixer('  Mono: Playback 0 [0%] [on]'), 0);
      expect(parseAmixer('nichts'), isNull);
    });

    test('AppImage-Bibliotheken nicht an Systemwerkzeuge weitergeben', () {
      final e = toolEnvironment({
        'APPDIR': '/tmp/.mount_mync',
        'LD_LIBRARY_PATH': '/tmp/.mount_mync/usr/lib:/opt/lib',
        'PATH': '/usr/bin',
      });
      expect(e['LD_LIBRARY_PATH'], '/opt/lib');
      expect(e['PATH'], '/usr/bin');
      expect(e['LC_ALL'], 'C');
      final only = toolEnvironment({
        'APPDIR': '/tmp/.mount_mync',
        'LD_LIBRARY_PATH': '/tmp/.mount_mync/usr/lib',
      });
      expect(only.containsKey('LD_LIBRARY_PATH'), isFalse);
    });
  });

  group('Desktop', () {
    test('KDE: Schrift und Akzentfarbe', () {
      final ini = parseIni(
        '[General]\nAccentColor=61,174,233\n'
        'font=Noto Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1\n'
        '[KDE]\nSingleClick=false\n',
      );
      expect(kdeFontFamily(ini['General']!['font']), 'Noto Sans');
      expect(
        kdeAccent(ini['General']!['AccentColor']),
        const Color(0xFF3DAEE9),
      );
      expect(kdeAccent('#3daee9'), const Color(0xFF3DAEE9));
      expect(kdeAccent('kaputt'), isNull);
      expect(ini['KDE']!['SingleClick'], 'false');
    });

    test('GTK-Schrift ohne Größe und Schnitt', () {
      expect(gtkFontFamily('Noto Sans 10'), 'Noto Sans');
      expect(gtkFontFamily('"Cantarell Bold 11"'), 'Cantarell');
      expect(gtkFontFamily('JetBrains Mono 10.5'), 'JetBrains Mono');
    });

    test('GNOME-Akzent', () {
      expect(gnomeAccent("'blue'\n"), const Color(0xFF3584E4));
      expect(gnomeAccent("'unbekannt'"), isNull);
    });

    test('Linux-Theme übernimmt Akzent und Schrift', () {
      final t = linuxTheme(
        LinuxDesktop(font: 'Noto Sans', accent: const Color(0xFF3DAEE9)),
      );
      expect(t.colorScheme.primary, const Color(0xFF3DAEE9));
      expect(t.textTheme.bodyMedium?.fontFamily, 'Noto Sans');
    });
  });

  test('i3: Fenster im Baum finden, auch unter den schwebenden', () {
    final tree = {
      'window': null,
      'nodes': [
        {
          'window': null,
          'nodes': [
            {'window': 11, 'floating': 'auto_off', 'nodes': []},
          ],
          'floating_nodes': [
            {
              'nodes': [
                {'window': 42, 'floating': 'user_on'},
              ],
            },
          ],
        },
      ],
    };
    expect(i3FindWindow(tree, 11)?['floating'], 'auto_off');
    expect(i3FindWindow(tree, 42)?['floating'], 'user_on');
    expect(i3FindWindow(tree, 7), isNull);
    expect(i3FindWindow('kein Baum', 7), isNull);
  });
}
