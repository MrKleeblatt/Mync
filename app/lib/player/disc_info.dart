import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../log.dart';
import '../settings.dart';
import 'disc.dart';
import 'disc_watcher.dart';

// Namen für Audio-CDs von MusicBrainz (musicbrainz.org, frei, ohne
// Anmeldung). Gesendet wird nur das Inhaltsverzeichnis der CD (Disc-ID und
// Startzeiten der Tracks). Die Treffer passen nicht immer – darum lässt sich
// das in den Einstellungen ganz und im Reiter „Audio-CD“ für jede CD
// einzeln abschalten, und bei mehreren Ausgaben eine andere wählen.

/// Einträge des Inhaltsverzeichnisses so, wie MusicBrainz sie zählt: alle
/// Tracks, nur eine Datenspur der zweiten Sitzung (CD-Extra) nicht – dann
/// endet die CD vor deren Aus-/Einlaufzone. (erster, letzter Track,
/// Auslaufzone, Starts; alles in Sektoren ab 0, ohne den Vorlauf von 150.)
(int, int, int, List<int>)? _mbToc(DiscToc toc) {
  var entries = toc.entries;
  var leadOut = toc.leadOut;
  if (entries.length > 1 && entries.last.data) {
    leadOut = entries.last.lba - 11400;
    entries = entries.sublist(0, entries.length - 1);
  }
  if (entries.isEmpty) return null;
  return (
    entries.first.number,
    entries.last.number,
    leadOut,
    [for (final e in entries) e.lba],
  );
}

/// Disc-ID nach MusicBrainz (SHA-1 über das Inhaltsverzeichnis, Base64 mit
/// `._-` statt `+/=`). null ohne Inhaltsverzeichnis.
String? musicBrainzDiscId(DiscToc toc) {
  final t = _mbToc(toc);
  if (t == null) return null;
  final (first, last, leadOut, starts) = t;
  String hex(int v, int w) => v.toRadixString(16).toUpperCase().padLeft(w, '0');
  final b = StringBuffer()
    ..write(hex(first, 2))
    ..write(hex(last, 2))
    ..write(hex(leadOut + 150, 8));
  // je Track-Nummer 1–99 ihr Start (0 = gibt es nicht)
  for (var n = 1; n < 100; n++) {
    final k = n - first;
    final has = n >= first && n <= last && k < starts.length;
    b.write(hex(has ? starts[k] + 150 : 0, 8));
  }
  return base64
      .encode(sha1.convert(ascii.encode(b.toString())).bytes)
      .replaceAll('+', '.')
      .replaceAll('/', '_')
      .replaceAll('=', '-');
}

/// Inhaltsverzeichnis für die unscharfe Suche (`toc=1+12+…`), falls die
/// Disc-ID unbekannt ist.
String? musicBrainzTocParam(DiscToc toc) {
  final t = _mbToc(toc);
  if (t == null) return null;
  final (first, last, leadOut, starts) = t;
  return [
    first,
    last,
    leadOut + 150,
    for (final s in starts) s + 150,
  ].join('+');
}

/// Eine Ausgabe (Release) mit den Namen der Tracks dieser CD.
class DiscRelease {
  const DiscRelease({
    required this.id,
    required this.title,
    required this.artist,
    required this.tracks,
    this.date,
    this.country,
    this.exact = false,
  });

  final String id;

  /// Albumtitel, bei mehreren CDs mit „(CD 2)“.
  final String title;
  final String artist;
  final String? date;
  final String? country;

  /// Track-Nummer der CD → (Titel, Interpret).
  final Map<int, (String, String)> tracks;

  /// Passt die Disc-ID genau (sonst nur ähnliches Inhaltsverzeichnis).
  final bool exact;

  /// Kurzbeschreibung zum Auswählen: „Album – Künstler (1997, DE)“.
  String get label {
    final extra = [?date?.split('-').first, ?country].join(', ');
    return '$title – $artist${extra.isEmpty ? '' : ' ($extra)'}';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'date': date,
    'country': country,
    'exact': exact,
    'tracks': {
      for (final e in tracks.entries) '${e.key}': [e.value.$1, e.value.$2],
    },
  };

  factory DiscRelease.fromJson(Map<String, dynamic> j) => DiscRelease(
    id: j['id'] as String,
    title: j['title'] as String,
    artist: j['artist'] as String,
    date: j['date'] as String?,
    country: j['country'] as String?,
    exact: j['exact'] as bool? ?? false,
    tracks: {
      for (final e in (j['tracks'] as Map).entries)
        int.parse(e.key as String): (
          (e.value as List)[0] as String,
          (e.value as List)[1] as String,
        ),
    },
  );
}

String _credit(Object? ac) {
  if (ac is! List) return '';
  return [
    for (final c in ac)
      if (c is Map) '${c['name'] ?? ''}${c['joinphrase'] ?? ''}',
  ].join().trim();
}

/// Liest die Antwort von MusicBrainz (`/ws/2/discid/…`): die Ausgaben, auf
/// denen die CD vorkommt – genaue Treffer zuerst. Tracks werden über ihre
/// Position der Track-Nummer zugeordnet (Position 1 = erster Track [first]).
@visibleForTesting
List<DiscRelease> parseDiscLookup(
  Map<String, dynamic> j, {
  required String discId,
  required int first,
  required int trackCount,
}) {
  final out = <DiscRelease>[];
  for (final r in (j['releases'] as List? ?? const [])) {
    if (r is! Map) continue;
    final media = (r['media'] as List? ?? const []).whereType<Map>().toList();
    // das Medium mit dieser Disc-ID, sonst eins mit passender Trackzahl
    Map? medium;
    var exact = false;
    for (final m in media) {
      final discs = (m['discs'] as List? ?? const []).whereType<Map>();
      if (discs.any((d) => d['id'] == discId)) {
        medium = m;
        exact = true;
        break;
      }
    }
    medium ??= media
        .where((m) => (m['track-count'] ?? m['tracks']?.length) == trackCount)
        .firstOrNull;
    if (medium == null) continue;
    final albumArtist = _credit(r['artist-credit']);
    final tracks = <int, (String, String)>{};
    for (final t in (medium['tracks'] as List? ?? const [])) {
      if (t is! Map) continue;
      final pos = t['position'];
      final title = (t['title'] ?? (t['recording'] as Map?)?['title'])
          ?.toString()
          .trim();
      if (pos is! int || title == null || title.isEmpty) continue;
      final artist = _credit(
        t['artist-credit'] ?? (t['recording'] as Map?)?['artist-credit'],
      );
      tracks[first + pos - 1] = (title, artist.isEmpty ? albumArtist : artist);
    }
    if (tracks.isEmpty) continue;
    var title = (r['title'] ?? '').toString().trim();
    if (media.length > 1 && medium['position'] is int) {
      title = '$title (CD ${medium['position']})';
    }
    String? str(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    out.add(
      DiscRelease(
        id: r['id'] as String,
        title: title,
        artist: albumArtist,
        date: str(r['date']),
        country: str(r['country']),
        tracks: tracks,
        exact: exact,
      ),
    );
  }
  // genaue Treffer zuerst, sonst Reihenfolge von MusicBrainz
  final exact = out.where((r) => r.exact).toList();
  return [...exact, ...out.where((r) => !r.exact)];
}

enum DiscLookupStatus { off, loading, found, notFound, failed }

/// Was über eine CD bekannt ist.
class DiscLookup {
  DiscLookup(this.discId, this.status, [this.releases = const []]);
  final String discId;
  DiscLookupStatus status;
  List<DiscRelease> releases;
}

/// Holt und merkt sich die Namen eingelegter CDs von MusicBrainz.
class DiscInfo extends ChangeNotifier {
  DiscInfo._();
  static final instance = DiscInfo._();

  static const _base = 'https://musicbrainz.org/ws/2';
  static const _coverBase = 'https://coverartarchive.org';

  late AppSettings _settings;
  late String _dir;
  bool _ready = false;
  final Map<String, DiscLookup> _lookups = {};
  final Map<String, String?> _covers = {};

  /// Wird bei jeder Änderung erhöht (Namen, Auswahl, Cover).
  int version = 0;

  void init(AppSettings settings) {
    _settings = settings;
    _dir = '${settings.cacheDir}${Platform.pathSeparator}musicbrainz';
    _ready = true;
    DiscWatcher.instance.addListener(_onDiscs);
    settings.addListener(_onDiscs);
    _onDiscs();
  }

  @override
  void notifyListeners() {
    version++;
    super.notifyListeners();
  }

  bool get enabled => _ready && _settings.musicBrainz;

  /// Für diese CD abgeschaltet („passt nicht“)?
  bool disabledFor(String discId) =>
      _ready && _settings.musicBrainzOff.contains(discId);

  Future<void> setEnabledFor(String discId, bool on) async {
    await _settings.setMusicBrainzOff(discId, !on);
    notifyListeners();
  }

  DiscLookup? lookupOf(DiscToc toc) {
    final id = musicBrainzDiscId(toc);
    return id == null ? null : _lookups[id];
  }

  /// Gewählte Ausgabe (sonst die erste) – null, wenn nichts gefunden oder
  /// abgeschaltet.
  DiscRelease? releaseOf(DiscToc toc) {
    if (!enabled) return null;
    final id = musicBrainzDiscId(toc);
    if (id == null || disabledFor(id)) return null;
    final l = _lookups[id];
    if (l == null || l.releases.isEmpty) return null;
    final want = _settings.musicBrainzChoice(id);
    return l.releases.where((r) => r.id == want).firstOrNull ??
        l.releases.first;
  }

  Future<void> choose(DiscToc toc, String releaseId) async {
    final id = musicBrainzDiscId(toc);
    if (id == null) return;
    await _settings.setMusicBrainzChoice(id, releaseId);
    notifyListeners();
    unawaited(_loadCover(releaseId));
  }

  /// Namen für Track [number] der CD (null = keine).
  DiscTrackNames? namesFor(DiscToc toc, int number) {
    final r = releaseOf(toc);
    final t = r?.tracks[number];
    if (r == null || t == null) return null;
    return DiscTrackNames(
      title: t.$1,
      artist: t.$2,
      album: r.title,
      albumArtist: r.artist,
      date: r.date,
    );
  }

  /// Coverbild der gewählten Ausgabe (null = keins oder noch nicht geladen).
  String? coverOf(DiscToc toc) {
    final r = releaseOf(toc);
    return r == null ? null : _covers[r.id];
  }

  /// Sucht nochmal (z. B. nach einem Netzwerkfehler).
  Future<void> retry(DiscToc toc) async {
    final id = musicBrainzDiscId(toc);
    if (id == null) return;
    _lookups.remove(id);
    await _lookup(toc, id, cache: false);
  }

  void _onDiscs() {
    if (!enabled) return;
    for (final toc in DiscWatcher.instance.discs) {
      final id = musicBrainzDiscId(toc);
      if (id == null || disabledFor(id) || _lookups.containsKey(id)) continue;
      unawaited(_lookup(toc, id));
    }
  }

  File _cacheFile(String discId) =>
      File('$_dir${Platform.pathSeparator}$discId.json');

  Future<void> _lookup(DiscToc toc, String id, {bool cache = true}) async {
    final l = DiscLookup(id, DiscLookupStatus.loading);
    _lookups[id] = l;
    notifyListeners();
    try {
      final f = _cacheFile(id);
      if (cache && f.existsSync()) {
        final list = jsonDecode(await f.readAsString()) as List;
        l.releases = [
          for (final r in list) DiscRelease.fromJson(r as Map<String, dynamic>),
        ];
      } else {
        l.releases = await _fetch(toc, id);
        // „nicht gefunden“ nicht merken: Vielleicht trägt es jemand nach
        if (l.releases.isNotEmpty) {
          await f.parent.create(recursive: true);
          await f.writeAsString(
            jsonEncode([for (final r in l.releases) r.toJson()]),
          );
        }
      }
      l.status = l.releases.isEmpty
          ? DiscLookupStatus.notFound
          : DiscLookupStatus.found;
      logInfo('MusicBrainz $id: ${l.releases.length} Ausgabe(n)');
    } catch (e) {
      logWarning('MusicBrainz $id: $e');
      l.status = DiscLookupStatus.failed;
    }
    notifyListeners();
    final r = releaseOf(toc);
    if (r != null) unawaited(_loadCover(r.id));
  }

  HttpClient _client() => HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..userAgent = 'mync/1 (Musikplayer, CD-Erkennung)'
    ..connectionTimeout = const Duration(seconds: 15);

  Future<List<DiscRelease>> _fetch(DiscToc toc, String id) async {
    final tocParam = musicBrainzTocParam(toc);
    final uri = Uri.parse(
      '$_base/discid/$id?fmt=json&cdstubs=no&inc=recordings+artist-credits'
      '${tocParam == null ? '' : '&toc=$tocParam'}',
    );
    final client = _client();
    try {
      late HttpClientResponse res;
      late String body;
      // überlastet (503, MusicBrainz erlaubt etwa 1 Anfrage/s): kurz warten
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 3));
        final req = await client.getUrl(uri);
        req.headers.set(HttpHeaders.acceptHeader, 'application/json');
        res = await req.close().timeout(const Duration(seconds: 20));
        body = await res.transform(utf8.decoder).join();
        if (res.statusCode != 503) break;
      }
      if (res.statusCode == 404) return const [];
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final (first, _, _, starts) = _mbToc(toc)!;
      return parseDiscLookup(
        jsonDecode(body) as Map<String, dynamic>,
        discId: id,
        first: first,
        trackCount: starts.length,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _loadCover(String releaseId) async {
    if (_covers.containsKey(releaseId)) return;
    _covers[releaseId] = null;
    final f = File('$_dir${Platform.pathSeparator}$releaseId.jpg');
    try {
      if (!f.existsSync()) {
        final client = _client();
        try {
          final req = await client.getUrl(
            Uri.parse('$_coverBase/release/$releaseId/front-500'),
          );
          final res = await req.close().timeout(const Duration(seconds: 30));
          if (res.statusCode != 200) {
            await res.drain<void>();
            return; // kein Cover hinterlegt
          }
          await f.parent.create(recursive: true);
          final tmp = File('${f.path}.part');
          await res.pipe(tmp.openWrite());
          await tmp.rename(f.path);
        } finally {
          client.close(force: true);
        }
      }
      _covers[releaseId] = f.path;
      notifyListeners();
    } catch (e) {
      logWarning('Cover von MusicBrainz ($releaseId): $e');
    }
  }
}
