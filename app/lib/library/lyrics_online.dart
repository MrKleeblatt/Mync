import 'dart:convert';
import 'dart:io';

/// Ein Liedtext aus dem Netz (LRCLIB, frei und ohne Anmeldung).
class OnlineLyrics {
  const OnlineLyrics({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.duration,
    this.plain,
    this.synced,
    this.instrumental = false,
  });

  factory OnlineLyrics.fromJson(Map<String, dynamic> j) {
    String? str(String k) {
      final v = j[k];
      return v is String && v.trim().isNotEmpty ? v : null;
    }

    final secs = j['duration'];
    return OnlineLyrics(
      id: (j['id'] as num?)?.toInt() ?? 0,
      title: str('trackName') ?? str('name') ?? '',
      artist: str('artistName') ?? '',
      album: str('albumName'),
      duration: secs is num
          ? Duration(milliseconds: (secs * 1000).round())
          : null,
      plain: str('plainLyrics'),
      synced: str('syncedLyrics'),
      instrumental: j['instrumental'] == true,
    );
  }

  final int id;
  final String title;
  final String artist;
  final String? album;
  final Duration? duration;
  final String? plain;
  final String? synced;
  final bool instrumental;

  bool get hasText => plain != null || synced != null;
}

/// Sucht Liedtexte bei LRCLIB (`lrclib.net`). Gesendet werden nur Titel,
/// Interpret, Album und Länge des gesuchten Stücks.
class LyricsSearch {
  LyricsSearch({
    HttpClient Function()? client,
    this.base = 'https://lrclib.net',
  }) : _client = client ?? _defaultClient;

  final String base;
  final HttpClient Function() _client;

  static HttpClient _defaultClient() => HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..userAgent = 'mync (Musikplayer, Liedtext-Suche)'
    ..connectionTimeout = const Duration(seconds: 15);

  /// Treffer, bester zuerst: genauer Treffer (Titel, Interpret, Album,
  /// Länge), dann die Suche – mit Text vor instrumental, synchron vor
  /// reinem Text, passende Länge vor abweichender.
  Future<List<OnlineLyrics>> find({
    required String title,
    String? artist,
    String? album,
    Duration? duration,
  }) async {
    title = title.trim();
    artist = artist?.trim();
    if (title.isEmpty) return [];
    final out = <OnlineLyrics>[];
    final hasArtist = artist != null && artist.isNotEmpty;
    if (hasArtist && duration != null && duration > Duration.zero) {
      final exact = await _getJson('/api/get', {
        'track_name': title,
        'artist_name': artist,
        'album_name': ?album,
        'duration': '${duration.inSeconds}',
      });
      if (exact is Map<String, dynamic>) out.add(OnlineLyrics.fromJson(exact));
    }
    final found = await _getJson(
      '/api/search',
      hasArtist ? {'track_name': title, 'artist_name': artist} : {'q': title},
    );
    if (found is List) {
      final rest = [
        for (final j in found)
          if (j is Map<String, dynamic>) OnlineLyrics.fromJson(j),
      ];
      final seen = {for (final o in out) o.id};
      rest.removeWhere((o) => !seen.add(o.id));
      rest.sort((a, b) => _rank(a, duration).compareTo(_rank(b, duration)));
      out.addAll(rest);
    }
    return out.take(30).toList();
  }

  static int _rank(OnlineLyrics o, Duration? want) {
    var r = 0;
    if (!o.hasText) r += 100000;
    if (o.synced == null) r += 10000;
    if (want != null && o.duration != null) {
      final diff = (o.duration! - want).inSeconds.abs();
      r += diff <= 2 ? 0 : 1000 + diff.clamp(0, 999);
    } else {
      r += 1000;
    }
    return r;
  }

  Future<Object?> _getJson(String path, Map<String, String> query) async {
    final c = _client();
    try {
      final uri = Uri.parse('$base$path').replace(queryParameters: query);
      final req = await c.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) {
        throw HttpException('LRCLIB antwortet mit ${res.statusCode}', uri: uri);
      }
      return jsonDecode(body);
    } finally {
      c.close(force: true);
    }
  }
}
