import '../core/mync_core.dart';
import '../library/track.dart';

/// Audio-CDs: Jeder Track der CD ist ein eigener Eintrag der Warteschlange
/// (`cdda:///dev/sr0#3`), so sehen Warteschlange, Wiedergabe und Medien-
/// tasten aus wie bei Dateien. Die CD kommt dafür nicht in die Bibliothek
/// (die nur Dateien kennt) und wird nicht kopiert: mpv liest den Track als
/// Ausschnitt des CD-Datenstroms direkt vom Laufwerk ([discMediaUri]).
///
/// Adresse von außen (MPRIS `OpenUri`, `mync --cd`): `cdda://<Gerät>[#<Track>]`,
/// z. B. `cdda:///dev/sr0#3` – die ganze CD, Start bei Track 3. Ohne Gerät:
/// das erste Laufwerk mit Audio-CD.
const discScheme = 'cdda://';
const defaultDiscDevice = '/dev/sr0';

/// Name der Warteschlange, in der eine CD abgespielt wird.
const discQueueName = 'Audio-CD';

/// CD-Sektoren („Frames“) je Sekunde.
const discFramesPerSecond = 75;

bool isDiscPath(String? p) => p != null && p.startsWith(discScheme);

/// Eintrag der Warteschlange für Track [number] (1 = erster) der CD in [device].
String discTrackPath(String device, int number) => '$discScheme$device#$number';

/// Gerät und Track eines Eintrags (`cdda:///dev/sr0#3` → (`/dev/sr0`, 3)).
/// Track 0 = keiner angegeben; Gerät leer = keins angegeben.
(String device, int track)? splitDiscPath(String p) {
  if (!isDiscPath(p)) return null;
  var rest = p.substring(discScheme.length);
  var track = 0;
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    track = int.tryParse(rest.substring(hash + 1)) ?? 0;
    rest = rest.substring(0, hash);
  }
  return (Uri.decodeFull(rest), track < 0 ? 0 : track);
}

/// Ein Track der CD: Beginn im Datenstrom von mpv (0 = erster Audio-Track)
/// und Länge.
class DiscTrack {
  const DiscTrack(this.number, this.start, this.length);
  final int number;
  final Duration start;
  final Duration length;

  @override
  bool operator ==(Object other) =>
      other is DiscTrack &&
      other.number == number &&
      other.start == start &&
      other.length == length;

  @override
  int get hashCode => Object.hash(number, start, length);
}

/// Ein Eintrag des Inhaltsverzeichnisses, wie das Laufwerk ihn meldet.
class TocEntry {
  const TocEntry(this.number, this.lba, {this.data = false});
  final int number;

  /// Erster Sektor (logische Blockadresse).
  final int lba;

  /// Datenspur (CD-Extra, Mixed Mode) – wird nicht abgespielt.
  final bool data;
}

/// Inhaltsverzeichnis einer Audio-CD im Laufwerk [device].
class DiscToc {
  DiscToc(
    this.device,
    this.tracks, {
    this.entries = const [],
    this.leadOut = 0,
  });

  /// Aus den Einträgen des Laufwerks und dem Beginn der Auslaufzone
  /// ([leadOut]); Datenspuren fallen weg.
  factory DiscToc.fromEntries(
    String device,
    List<TocEntry> entries,
    int leadOut,
  ) {
    final audio = entries.where((e) => !e.data).toList();
    if (audio.isEmpty) {
      return DiscToc(device, const [], entries: entries, leadOut: leadOut);
    }
    // mpv beginnt den Datenstrom beim ersten Audio-Track
    final first = audio.first.lba;
    Duration at(int frames) =>
        Duration(microseconds: frames * 1000000 ~/ discFramesPerSecond);
    final tracks = <DiscTrack>[];
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (e.data) continue;
      final next = i + 1 < entries.length ? entries[i + 1] : null;
      var end = next?.lba ?? leadOut;
      // CD-Extra: vor der Datenspur der zweiten Sitzung liegen Aus- und
      // Einlaufzone (11400 Sektoren), die gehören nicht zum Track
      if (next != null && next.data && end - e.lba > 11400) end -= 11400;
      tracks.add(DiscTrack(e.number, at(e.lba - first), at(end - e.lba)));
    }
    return DiscToc(device, tracks, entries: entries, leadOut: leadOut);
  }

  final String device;
  final List<DiscTrack> tracks;

  /// Inhaltsverzeichnis, wie das Laufwerk es meldet (für die Disc-ID bei
  /// MusicBrainz, siehe disc_info.dart).
  final List<TocEntry> entries;
  final int leadOut;

  bool get isEmpty => tracks.isEmpty;

  Duration get total => tracks.fold(Duration.zero, (a, t) => a + t.length);

  DiscTrack? track(int number) {
    for (final t in tracks) {
      if (t.number == number) return t;
    }
    return null;
  }

  /// Einträge der Warteschlange für alle Tracks.
  List<String> get paths => [
    for (final t in tracks) discTrackPath(device, t.number),
  ];

  /// Gleiche CD (gleiche Tracks) im gleichen Laufwerk?
  bool sameAs(DiscToc? o) =>
      o != null &&
      o.device == device &&
      o.tracks.length == tracks.length &&
      [for (var i = 0; i < tracks.length; i++) o.tracks[i] == tracks[i]]
          .every((x) => x);
}

/// Was mpv für Track [t] öffnet: ein Ausschnitt (EDL) des CD-Datenstroms.
/// So beginnt die Zeit des Tracks bei 0 und seine Länge stimmt.
String discMediaUri(String device, DiscTrack t) {
  final src = '$discScheme$device';
  String sec(Duration d) => (d.inMicroseconds / 1e6).toStringAsFixed(6);
  // %Länge% schützt Kommas o. Ä. im Gerätenamen
  return 'edl://%${src.length}%$src,${sec(t.start)},${sec(t.length)}';
}

/// Namen eines Tracks (z. B. von MusicBrainz).
class DiscTrackNames {
  const DiscTrackNames({
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.date,
  });
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? date;
}

/// Anzeige-Titel für einen Track der CD: ohne [names] Titel „Track 3“,
/// Album „Audio-CD“. [length] null = unbekannt (CD nicht mehr im Laufwerk).
Track discTrack(
  String path, {
  required int number,
  Duration? length,
  DiscTrackNames? names,
}) {
  List<String>? one(String? v) => v == null || v.isEmpty ? null : [v];
  return Track(
    TrackInfo.fromJson({
      // nie leer: daraus entsteht u. a. die MPRIS-Track-ID
      'file_id': 'cdda$number',
      'path': path,
      'duration_ms': length?.inMilliseconds ?? 0,
      'added_ms': 0,
      'has_lyrics': false,
      'fields': {
        'title': one(names?.title) ?? ['Track $number'],
        'album': one(names?.album) ?? [discQueueName],
        'track': ['$number'],
        'artist': ?one(names?.artist),
        'albumartist': ?one(names?.albumArtist),
        'date': ?one(names?.date),
      },
    }),
  );
}
