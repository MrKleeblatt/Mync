import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mync/library/lrc.dart';
import 'package:mync/library/lyrics_online.dart';

void main() {
  group('Platzhalter und teilweise Synchronisation', () {
    test('Pausen bleiben als leere Zeilen mit Zeit erhalten', () {
      final lines = [
        LrcDraftLine.pause(Duration.zero),
        LrcDraftLine('Erste', const Duration(seconds: 12)),
        LrcDraftLine.pause(const Duration(seconds: 30)),
        LrcDraftLine('Zweite', const Duration(seconds: 45)),
      ];
      final lrc = formatLrc(lines);
      expect(
        lrc,
        '[00:00.00]\n[00:12.00]Erste\n[00:30.00]\n[00:45.00]Zweite\n',
      );
      final l = Lyrics.parse(lrc)!;
      expect(l.synced, isTrue);
      expect(l.lines.map((e) => e.text), ['', 'Erste', '', 'Zweite']);
      // im Vorspiel und Zwischenspiel steht die Pause, nicht die Zeile davor
      expect(l.indexAt(const Duration(seconds: 5)), 0);
      expect(l.indexAt(const Duration(seconds: 35)), 2);
      final back = lrcDraftFrom(lrc);
      expect(back.map((e) => e.isPause), [true, false, true, false]);
    });

    test('Zeilen ohne Zeit gehen beim Speichern nicht verloren', () {
      final lines = withIntroPause(lrcDraftFrom('Eins\nZwei\n\nDrei'));
      expect(lines.length, 4);
      expect(lines.first.isPause, isTrue);
      expect(lines.first.time, Duration.zero);
      lines[1].time = const Duration(seconds: 7);
      final lrc = formatLrc(lines, title: 'T');
      expect(lrc, '[ti:T]\n[00:00.00]\n[00:07.00]Eins\nZwei\nDrei\n');
      // zurück in den Editor: Reihenfolge und offene Zeilen bleiben
      final back = lrcDraftFrom(lrc);
      expect(back.map((e) => e.text), ['', 'Eins', 'Zwei', 'Drei']);
      expect(back.map((e) => e.time?.inSeconds), [0, 7, null, null]);
      // anzeigen: noch nicht fertig synchronisiert → als Text
      final l = Lyrics.parse(lrc)!;
      expect(l.synced, isFalse);
      expect(l.plain, 'Eins\nZwei\nDrei');
    });

    test('Vorspiel-Platzhalter nur bei Text ohne Zeiten', () {
      expect(withIntroPause([]), isEmpty);
      final synced = lrcDraftFrom('[00:03.00]A');
      expect(withIntroPause(synced).length, 1);
      final started = [LrcDraftLine.pause(), LrcDraftLine('A')];
      expect(withIntroPause(started).length, 2);
    });

    test('reiner Text behält Strophen-Abstände in der Anzeige', () {
      final l = Lyrics.parse('A\nB\n\nC\n')!;
      expect(l.plain, 'A\nB\n\nC');
      expect(formatLrc(lrcDraftFrom('A\nB\n\nC\n')), 'A\nB\nC\n');
    });

    test('ungetaktete Pausen fallen weg', () {
      expect(formatLrc([LrcDraftLine.pause(), LrcDraftLine('A')]), 'A\n');
    });
  });

  group('Suche bei LRCLIB', () {
    late HttpServer server;
    final requests = <Uri>[];

    Map<String, Object?> hit(
      int id,
      String title, {
      double duration = 200,
      String? synced,
      String? plain = 'Text',
      bool instrumental = false,
    }) => {
      'id': id,
      'trackName': title,
      'artistName': 'Künstler',
      'albumName': 'Album',
      'duration': duration,
      'instrumental': instrumental,
      'plainLyrics': plain,
      'syncedLyrics': synced,
    };

    setUp(() async {
      requests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        requests.add(req.uri);
        final res = req.response..headers.contentType = ContentType.json;
        if (req.uri.path == '/api/get') {
          if (req.uri.queryParameters['track_name'] == 'Gibt es') {
            res.write(jsonEncode(hit(1, 'Gibt es', synced: '[00:01.00]A')));
          } else {
            res.statusCode = 404;
            res.write('{"code":404}');
          }
        } else if (req.uri.path == '/api/search') {
          res.write(
            jsonEncode([
              hit(1, 'Gibt es', synced: '[00:01.00]A'),
              hit(2, 'Lang', duration: 260),
              hit(3, 'Ohne', plain: null, instrumental: true),
              hit(4, 'Passend', duration: 201, synced: '[00:02.00]B'),
              hit(5, 'Nur Text', duration: 199),
            ]),
          );
        } else {
          res.statusCode = 500;
        }
        await res.close();
      });
    });

    tearDown(() => server.close(force: true));

    LyricsSearch search() =>
        LyricsSearch(base: 'http://127.0.0.1:${server.port}');

    test('genauer Treffer zuerst, dann nach Güte, ohne Doppelte', () async {
      final r = await search().find(
        title: 'Gibt es',
        artist: 'Künstler',
        album: 'Album',
        duration: const Duration(seconds: 200),
      );
      expect(r.map((e) => e.id), [1, 4, 5, 2, 3]);
      expect(r.first.synced, '[00:01.00]A');
      expect(r.first.duration, const Duration(seconds: 200));
      final get = requests.firstWhere((u) => u.path == '/api/get');
      expect(get.queryParameters, {
        'track_name': 'Gibt es',
        'artist_name': 'Künstler',
        'album_name': 'Album',
        'duration': '200',
      });
    });

    test('ohne Interpret nur freie Suche', () async {
      final r = await search().find(title: 'Irgendwas');
      expect(r, hasLength(5));
      expect(requests.map((u) => u.path), ['/api/search']);
      expect(requests.single.queryParameters, {'q': 'Irgendwas'});
    });

    test('kein genauer Treffer: Suche reicht', () async {
      final r = await search().find(
        title: 'Fehlt',
        artist: 'Künstler',
        duration: const Duration(seconds: 200),
      );
      // gleich gut (synchron, Länge passt) vor reinem Text
      expect(r.take(2).map((e) => e.id).toSet(), {1, 4});
      expect(r.last.id, 3);
    });

    test('Serverfehler wird gemeldet', () async {
      final s = LyricsSearch(base: 'http://127.0.0.1:${server.port}/kaputt');
      expect(s.find(title: 'x'), throwsA(isA<HttpException>()));
    });
  });
}
