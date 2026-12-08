import 'package:flutter_test/flutter_test.dart';
import 'package:mync/core/mync_core.dart';
import 'package:mync/library/audiobooks.dart';
import 'package:mync/library/track.dart';
import 'package:mync/stats/history.dart';
import 'package:mync/stats/stats.dart';

Track tr(
  String path, {
  int durMs = 600000,
  String? genre,
  String? album,
  String? track,
}) => Track(
  TrackInfo.fromJson({
    'file_id': path,
    'path': path,
    'duration_ms': durMs,
    'added_ms': 0,
    'has_lyrics': false,
    'fields': {
      if (genre != null) 'genre': [genre],
      if (album != null) 'album': [album],
      if (track != null) 'track': [track],
      'albumartist': ['Autorin'],
    },
  }),
);

PlayEvent ev(String path, DateTime t, int ms) => PlayEvent(
  startMs: t.millisecondsSinceEpoch,
  path: path,
  fileId: path,
  listenedMs: ms,
  durationMs: 600000,
);

void main() {
  test('Erkennung: .m4b, Genre, markierter Ordner', () {
    expect(isAudiobookTrack(tr('a/Buch.m4b'), const []), isTrue);
    expect(isAudiobookTrack(tr('a/1.mp3', genre: 'Hörbuch'), const []), isTrue);
    expect(
      isAudiobookTrack(tr('a/1.mp3', genre: 'Audiobook'), const []),
      isTrue,
    );
    expect(
      isAudiobookTrack(tr('a/1.mp3', genre: 'Hörspiel'), const []),
      isTrue,
    );
    expect(
      isAudiobookTrack(tr('a/1.mp3', genre: 'Klassik'), const []),
      isFalse,
    );
    expect(isAudiobookTrack(tr('Bücher/X/1.mp3'), const ['Bücher']), isTrue);
    expect(isAudiobookTrack(tr('Büchereien/1.mp3'), const ['Bücher']), isFalse);
  });

  test('Gruppierung: Ordner + Album, Hörreihenfolge nach Tracknummer', () {
    final books = groupAudiobooks([
      tr('B/03.mp3', genre: 'Hörbuch', album: 'Buch', track: '3'),
      tr('B/01.mp3', genre: 'Hörbuch', album: 'Buch', track: '1'),
      tr('B/02.mp3', genre: 'Hörbuch', album: 'Buch', track: '2'),
      tr('B/Anderes.m4b', album: 'Anderes'),
      tr('Musik/x.mp3'),
    ], const []);
    final b = books['B/01.mp3']!;
    expect(b.paths, ['B/01.mp3', 'B/02.mp3', 'B/03.mp3']);
    expect(b.multiFile, isTrue);
    expect(b.title, 'Buch');
    expect(b.author, 'Autorin');
    expect(books['B/Anderes.m4b']!.multiFile, isFalse);
    expect(books.containsKey('Musik/x.mp3'), isFalse);
  });

  test('Buchzeit: Kapitel-Anfänge und Datei zu einer Position', () {
    final b = groupAudiobooks([
      tr('B/1.mp3', genre: 'Hörbuch', track: '1', durMs: 60000),
      tr('B/2.mp3', genre: 'Hörbuch', track: '2', durMs: 120000),
      tr('B/3.mp3', genre: 'Hörbuch', track: '3', durMs: 30000),
    ], const [])['B/1.mp3']!;
    expect(b.total, const Duration(seconds: 210));
    expect(b.chapters.chapters.map((c) => c.start.inSeconds), [0, 60, 180]);
    expect(b.locate(const Duration(seconds: 59)), (
      0,
      const Duration(seconds: 59),
    ));
    expect(b.locate(const Duration(seconds: 60)), (1, Duration.zero));
    expect(b.locate(const Duration(seconds: 200)), (
      2,
      const Duration(seconds: 20),
    ));
  });

  test('Statistik: Hörbuch = ein Eintrag, eine Sitzung = eine Wiedergabe', () {
    final t0 = DateTime(2026, 12, 1, 20);
    final events = [
      // Sitzung 1: drei Kapitel hintereinander
      ev('B/1.mp3', t0, 600000),
      ev('B/2.mp3', t0.add(const Duration(minutes: 10)), 600000),
      ev('B/3.mp3', t0.add(const Duration(minutes: 20)), 5000),
      // Sitzung 2: am nächsten Tag weiter
      ev('B/3.mp3', t0.add(const Duration(days: 1)), 600000),
      // Musik zählt wie bisher
      ev('M/song.mp3', t0, 200000),
    ];
    final s = summarize(
      events,
      StatsRange.all,
      groupOf: (e) => e.path.startsWith('B/') ? 'buch' : null,
    );
    final book = s.top.firstWhere((t) => t.group == 'buch');
    expect(book.plays, 2);
    expect(book.listenedMs, 1805000);
    expect(s.plays, 3);
    expect(s.distinctTracks, 2);
    expect(s.skips, 0);
  });
}
