import 'package:flutter_test/flutter_test.dart';
import 'package:mync/cli.dart';
import 'package:mync/player/disc.dart';

void main() {
  group('Adressen', () {
    test('Gerät und Track', () {
      expect(splitDiscPath('cdda:///dev/sr1#3'), ('/dev/sr1', 3));
      expect(discTrackPath('/dev/sr1', 3), 'cdda:///dev/sr1#3');
    });

    test('ohne Track bzw. ohne Gerät', () {
      expect(splitDiscPath('cdda:///dev/sr0'), ('/dev/sr0', 0));
      expect(splitDiscPath('cdda://'), ('', 0));
      expect(splitDiscPath('cdda://#5'), ('', 5));
    });

    test('ungültiger Track zählt als keiner', () {
      expect(splitDiscPath('cdda:///dev/sr0#x'), ('/dev/sr0', 0));
      expect(splitDiscPath('cdda:///dev/sr0#-2'), ('/dev/sr0', 0));
    });

    test('andere Adressen sind keine CD', () {
      expect(splitDiscPath('file:///musik/a.mp3'), isNull);
      expect(isDiscPath('Rock/a.mp3'), isFalse);
      expect(isDiscPath(null), isFalse);
    });
  });

  group('Inhaltsverzeichnis', () {
    test('Tracks beginnen beim ersten Audio-Track (2 s Vorlauf)', () {
      // 150 Sektoren Vorlauf vor Track 1, wie auf jeder CD
      final toc = DiscToc.fromEntries('/dev/sr0', const [
        TocEntry(1, 150),
        TocEntry(2, 150 + 75 * 60),
        TocEntry(3, 150 + 75 * 100),
      ], 150 + 75 * 130);
      expect(toc.tracks, const [
        DiscTrack(1, Duration.zero, Duration(seconds: 60)),
        DiscTrack(2, Duration(seconds: 60), Duration(seconds: 40)),
        DiscTrack(3, Duration(seconds: 100), Duration(seconds: 30)),
      ]);
      expect(toc.total, const Duration(seconds: 130));
      expect(toc.paths, [
        'cdda:///dev/sr0#1',
        'cdda:///dev/sr0#2',
        'cdda:///dev/sr0#3',
      ]);
    });

    test('CD-Extra: Datenspur fällt weg, ohne die Lücke davor', () {
      final toc = DiscToc.fromEntries('/dev/sr0', const [
        TocEntry(1, 0),
        TocEntry(2, 75 * 60),
        TocEntry(3, 75 * 120 + 11400, data: true),
      ], 75 * 200);
      expect(toc.tracks.map((t) => t.number), [1, 2]);
      expect(toc.tracks[1].length, const Duration(seconds: 60));
    });

    test('Mixed Mode: Datenspur vorn, Zeit ab dem ersten Audio-Track', () {
      final toc = DiscToc.fromEntries('/dev/sr0', const [
        TocEntry(1, 0, data: true),
        TocEntry(2, 75 * 300),
        TocEntry(3, 75 * 360),
      ], 75 * 400);
      expect(
        toc.tracks.first,
        const DiscTrack(2, Duration.zero, Duration(seconds: 60)),
      );
      expect(toc.track(3)!.start, const Duration(seconds: 60));
    });

    test('nur Daten: keine Tracks', () {
      final toc = DiscToc.fromEntries('/dev/sr0', const [
        TocEntry(1, 0, data: true),
      ], 75 * 400);
      expect(toc.isEmpty, isTrue);
    });

    test('gleiche CD erkennen', () {
      DiscToc make(int len) =>
          DiscToc.fromEntries('/dev/sr0', [const TocEntry(1, 0)], len);
      expect(make(7500).sameAs(make(7500)), isTrue);
      expect(make(7500).sameAs(make(7575)), isFalse);
    });
  });

  test('mpv öffnet einen Ausschnitt des CD-Datenstroms', () {
    expect(
      discMediaUri(
        '/dev/sr0',
        const DiscTrack(
          2,
          Duration(seconds: 60),
          Duration(milliseconds: 40500),
        ),
      ),
      'edl://%15%cdda:///dev/sr0,60.000000,40.500000',
    );
  });

  test('Anzeige-Titel', () {
    final t = discTrack(
      'cdda:///dev/sr0#4',
      number: 4,
      length: const Duration(minutes: 5),
    );
    expect(t.title, 'Track 4');
    expect(t.trackNo, 4);
    expect(t.album, 'Audio-CD');
    expect(t.duration, const Duration(minutes: 5));
    expect(t.fileId, isNotEmpty);
    expect(discTrack('cdda:///dev/sr0#4', number: 4).duration, Duration.zero);
  });

  group('Kommandozeile', () {
    test('--cd allein: erstes Laufwerk, ab Track 1', () {
      expect(parseCommandLine(['--cd']), const PlayDiscCommand('cdda://'));
    });

    test('--cd mit Gerät und Track', () {
      expect(
        parseCommandLine(['--cd', '/dev/sr1', '--track', '3']),
        const PlayDiscCommand('cdda:///dev/sr1#3'),
      );
      expect(
        parseCommandLine(['--cd=/dev/sr1', '--track=3']),
        const PlayDiscCommand('cdda:///dev/sr1#3'),
      );
      expect(
        parseCommandLine(['--track', '2', '--cd']),
        const PlayDiscCommand('cdda://#2'),
      );
    });

    test('Adresse direkt', () {
      expect(
        parseCommandLine(['cdda:///dev/sr0#5']),
        const PlayDiscCommand('cdda:///dev/sr0#5'),
      );
    });

    test('nichts oder Unbekanntes: kein Befehl', () {
      expect(parseCommandLine([]), isNull);
      expect(parseCommandLine(['--irgendwas']), isNull);
      expect(parseCommandLine(['--track', '3']), isNull);
    });
  });
}
