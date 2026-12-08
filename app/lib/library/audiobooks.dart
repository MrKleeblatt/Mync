// Hörbücher: erkannt an der Endung .m4b (das übliche Format: eine Datei mit
// Kapiteln), am Genre („Hörbuch“, „Hörspiel“, „Audiobook“, „Spoken Word“)
// oder an einem von Hand markierten Ordner. Alle Dateien eines Hörbuchs –
// gleicher Ordner, gleiches Album – bilden ein Werk: im Player eine
// Zeitleiste mit den Dateien als Kapiteln, in der Statistik ein Eintrag.
import 'chapters.dart';
import 'track.dart';

final _genre = RegExp(
  r'h(ö|oe)r(buch|bücher|buecher|spiel)|audio\s*-?\s*books?|spoken\s*-?\s*word',
  caseSensitive: false,
);

/// Gehört [t] zu einem Hörbuch? [marked]: von Hand markierte Ordner.
bool isAudiobookTrack(Track t, Iterable<String> marked) {
  if (t.extension.toLowerCase() == 'm4b') return true;
  if (t.genres.any(_genre.hasMatch)) return true;
  for (final m in marked) {
    if (t.path.startsWith('$m/')) return true;
  }
  return false;
}

/// Ein Hörbuch aus einer oder mehreren Dateien (in Hörreihenfolge).
class Audiobook {
  Audiobook(this.key, this.files)
    : offsets = _offsets(files),
      total = files.fold(Duration.zero, (a, t) => a + _len(t));

  /// Eindeutig je Ordner und Album.
  final String key;
  final List<Track> files;

  /// Beginn jeder Datei im Buch.
  final List<Duration> offsets;
  final Duration total;

  static Duration _len(Track t) =>
      t.info.durationMs > 0 ? t.duration : Duration.zero;

  static List<Duration> _offsets(List<Track> files) {
    final out = <Duration>[];
    var at = Duration.zero;
    for (final t in files) {
      out.add(at);
      at += _len(t);
    }
    return out;
  }

  String get title {
    final a = files.first.album;
    if (a != null && a.isNotEmpty) return a;
    final f = files.first.folder;
    return f.isEmpty ? files.first.title : f.split('/').last;
  }

  String get author => files.first.albumArtist;

  /// Aus mehreren Dateien (dann sind die Dateien die Kapitel).
  bool get multiFile => files.length > 1;

  List<String> get paths => [for (final t in files) t.path];

  int indexOf(String path) => files.indexWhere((t) => t.path == path);

  /// Dateien als Kapitel, Anfänge in Buchzeit.
  ChapterList get chapters => ChapterList([
    for (final (i, t) in files.indexed)
      Chapter(offsets[i], t.hasTitle ? t.title : t.baseName),
  ], ChapterSource.tags);

  /// Datei und Position darin für die Buchzeit [d].
  (int, Duration) locate(Duration d) {
    var i = 0;
    while (i + 1 < files.length && offsets[i + 1] <= d) {
      i++;
    }
    final into = d - offsets[i];
    return (i, into < Duration.zero ? Duration.zero : into);
  }
}

/// Fasst die Hörbuch-Titel aus [tracks] zu Hörbüchern zusammen; Ergebnis:
/// Pfad → Hörbuch.
Map<String, Audiobook> groupAudiobooks(
  Iterable<Track> tracks,
  Iterable<String> marked,
) {
  final groups = <String, List<Track>>{};
  for (final t in tracks) {
    if (!isAudiobookTrack(t, marked)) continue;
    final key = '${t.folder}\u0000${t.album ?? ''}';
    (groups[key] ??= []).add(t);
  }
  final out = <String, Audiobook>{};
  for (final MapEntry(:key, :value) in groups.entries) {
    value.sort(compareAlbumOrder);
    final b = Audiobook(key, value);
    for (final t in value) {
      out[t.path] = b;
    }
  }
  return out;
}
