import 'package:flutter_test/flutter_test.dart';
import 'package:mync/player/disc.dart';
import 'package:mync/player/disc_info.dart';

/// Eine echte CD aus der Datenbank von MusicBrainz (Disc-ID
/// eSYc6AlHqIoJuRcf47DZ9RQbxfQ-, „Nevermind“).
const _offsets = [
  192, 22777, 41897, 58327, 72110, 91385, //
  104660, 115395, 132185, 143942, 159877, 174607,
];
const _leadOut = 267237;
const _id = 'eSYc6AlHqIoJuRcf47DZ9RQbxfQ-';

DiscToc _example({bool extraDataTrack = false}) =>
    DiscToc.fromEntries('/dev/sr0', [
      for (var i = 0; i < _offsets.length; i++)
        TocEntry(i + 1, _offsets[i] - 150),
      if (extraDataTrack) TocEntry(13, _leadOut - 150 + 11400, data: true),
    ], _leadOut - 150 + (extraDataTrack ? 11400 + 20000 : 0));

void main() {
  test('Disc-ID wie bei MusicBrainz', () {
    expect(musicBrainzDiscId(_example()), _id);
  });

  test('CD-Extra: Datenspur zählt nicht zur Disc-ID', () {
    expect(musicBrainzDiscId(_example(extraDataTrack: true)), _id);
  });

  test('Inhaltsverzeichnis für die unscharfe Suche', () {
    expect(
      musicBrainzTocParam(_example()),
      '1+12+267237+192+22777+41897+58327+72110+91385+104660+115395+132185'
      '+143942+159877+174607',
    );
  });

  test('Antwort: genaue Treffer zuerst, Tracks nach Position', () {
    final releases = parseDiscLookup(
      {
        'releases': [
          {
            'id': 'r-aehnlich',
            'title': 'Anderes Album',
            'artist-credit': [
              {'name': 'Jemand'},
            ],
            'media': [
              {
                'position': 1,
                'track-count': 2,
                'discs': [
                  {'id': 'andere-id'},
                ],
                'tracks': [
                  {'position': 1, 'title': 'X'},
                  {'position': 2, 'title': 'Y'},
                ],
              },
            ],
          },
          {
            'id': 'r-genau',
            'title': 'Album',
            'date': '1997-05-01',
            'country': 'DE',
            'artist-credit': [
              {'name': 'A', 'joinphrase': ' & '},
              {'name': 'B'},
            ],
            'media': [
              {'position': 1, 'track-count': 9, 'discs': [], 'tracks': []},
              {
                'position': 2,
                'track-count': 2,
                'discs': [
                  {'id': 'die-id'},
                ],
                'tracks': [
                  {'position': 1, 'title': 'Eins'},
                  {
                    'position': 2,
                    'title': 'Zwei',
                    'artist-credit': [
                      {'name': 'Gast'},
                    ],
                  },
                ],
              },
            ],
          },
          {
            'id': 'r-passt-nicht',
            'title': 'Falsche Länge',
            'media': [
              {'position': 1, 'track-count': 5, 'tracks': []},
            ],
          },
        ],
      },
      discId: 'die-id',
      first: 1,
      trackCount: 2,
    );
    expect(releases.map((r) => r.id), ['r-genau', 'r-aehnlich']);
    final r = releases.first;
    expect(r.exact, isTrue);
    expect(r.title, 'Album (CD 2)');
    expect(r.artist, 'A & B');
    expect(r.tracks, {1: ('Eins', 'A & B'), 2: ('Zwei', 'Gast')});
    expect(r.label, 'Album (CD 2) – A & B (1997, DE)');
    expect(releases[1].exact, isFalse);
    // Zwischenspeicher
    final back = DiscRelease.fromJson(r.toJson());
    expect(back.tracks, r.tracks);
    expect(back.exact, isTrue);
  });

  test('Namen landen im Anzeige-Titel', () {
    final t = discTrack(
      'cdda:///dev/sr0#2',
      number: 2,
      names: const DiscTrackNames(
        title: 'Zwei',
        artist: 'Gast',
        album: 'Album',
        albumArtist: 'A & B',
        date: '1997',
      ),
    );
    expect(t.title, 'Zwei');
    expect(t.artist, 'Gast');
    expect(t.album, 'Album');
    expect(t.albumArtist, 'A & B');
    expect(t.year, 1997);
  });
}
