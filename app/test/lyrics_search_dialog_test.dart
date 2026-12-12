import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mync/core/mync_core.dart';
import 'package:mync/library/lyrics_online.dart';
import 'package:mync/library/track.dart';
import 'package:mync/ui/lyrics_search_dialog.dart';

class _Fake extends LyricsSearch {
  final calls = <String>[];
  @override
  Future<List<OnlineLyrics>> find({
    required String title,
    String? artist,
    String? album,
    Duration? duration,
  }) async {
    calls.add('$artist|$title|$album|${duration?.inSeconds}');
    return const [
      OnlineLyrics(
        id: 1,
        title: 'Lied',
        artist: 'Band',
        album: 'Platte',
        duration: Duration(seconds: 181),
        plain: 'Erste Zeile\nZweite Zeile',
        synced: '[00:10.00]Erste Zeile\n[00:15.00]Zweite Zeile',
      ),
      OnlineLyrics(
        id: 2,
        title: 'Lied (Live)',
        artist: 'Band',
        duration: Duration(seconds: 240),
        plain: 'Erste Zeile live',
      ),
    ];
  }
}

void main() {
  final track = Track(
    TrackInfo.fromJson({
      'file_id': 'x',
      'path': 'Band/Lied.mp3',
      'duration_ms': 180000,
      'added_ms': 0,
      'has_lyrics': false,
      'fields': {
        'title': ['Lied'],
        'artist': ['Band'],
        'album': ['Platte'],
      },
    }),
  );

  testWidgets('Suchdialog sucht sofort und übernimmt die Wahl', (t) async {
    t.view.physicalSize = const Size(800, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fake = _Fake();
    LyricsPick? got;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    got = await showLyricsSearch(context, track, search: fake),
                child: const Text('los'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
    expect(fake.calls, ['Band|Lied|Platte|180']);
    expect(find.text('Lied – Band'), findsOneWidget);
    expect(find.textContaining('Synchron · Platte · 3:01'), findsOneWidget);
    expect(find.textContaining('Nur Text · 4:00 (+60 s)'), findsOneWidget);
    // „Nur Text“ beim synchronen Treffer
    await t.tap(find.byTooltip('Nur Text übernehmen (ohne Zeiten)'));
    await t.pumpAndSettle();
    expect(got!.synced, isFalse);
    expect(got!.text, 'Erste Zeile\nZweite Zeile');
    // erneut, diesmal synchron
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
    await t.tap(find.text('Lied – Band'));
    await t.pumpAndSettle();
    expect(got!.synced, isTrue);
    expect(got!.text, startsWith('[00:10.00]'));
  });
}
