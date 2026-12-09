/// Lyrics: unsynchronisiert oder synchronisiert im LRC-Format.
///
/// LRC-Zeilen: `[mm:ss.xx]Text`, mehrere Zeitstempel pro Zeile möglich,
/// `[offset:+/-ms]` verschiebt alle Zeiten.
class Lyrics {
  Lyrics._(this.lines, this.plain);

  /// Synchronisierte Zeilen (sortiert), leer bei unsynchronisierten Lyrics.
  final List<LyricLine> lines;

  /// Unsynchronisierter Text (null bei synchronisierten Lyrics).
  final String? plain;

  bool get synced => lines.isNotEmpty;

  static Lyrics? parse(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final draft = lrcDraftFrom(text);
    final timed = [
      for (final l in draft)
        if (l.time != null) LyricLine(l.time!, l.text),
    ];
    // Erst wenn jede Textzeile eine Zeit hat, läuft der Text mit; bis dahin
    // (teilweise synchronisiert) erscheint er als schlichter Text.
    // Reiner Text bleibt, wie er ist (mit Leerzeilen zwischen Strophen).
    if (timed.isEmpty) return Lyrics._(const [], text.trim());
    final untimed = draft.any((l) => l.time == null && !l.isPause);
    if (untimed) {
      final plain = [
        for (final l in draft)
          if (!l.isPause) l.text,
      ].join('\n');
      return Lyrics._(const [], plain);
    }
    timed.sort((a, b) => a.time.compareTo(b.time));
    return Lyrics._(timed, null);
  }

  /// Index der aktuellen Zeile zur Position [pos], -1 vor der ersten Zeile.
  int indexAt(Duration pos) {
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time <= pos) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}

class LyricLine {
  const LyricLine(this.time, this.text);
  final Duration time;
  final String text;
}

/// Eine Zeile im LRC-Editor (Zeit noch offen = null). Leerer Text ist ein
/// Platzhalter: Hier wird nicht gesungen (Vorspiel, Zwischenspiel).
class LrcDraftLine {
  LrcDraftLine(this.text, [this.time]);
  LrcDraftLine.pause([this.time]) : text = '';
  String text;
  Duration? time;
  bool get isPause => text.trim().isEmpty;
}

final _stampRe = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _offsetRe = RegExp(r'^\[offset:\s*([+-]?\d+)\]', caseSensitive: false);
final _metaRe = RegExp(r'^\[[a-z]+:.*\]$', caseSensitive: false);

/// Zerlegt Liedtext in Editor-Zeilen, in der Reihenfolge des Textes.
/// Zeilen mit Zeitstempel behalten ihre Zeit (`[offset:]` eingerechnet),
/// Zeilen ohne bleiben offen, leere Zeilen mit Zeit sind Platzhalter.
List<LrcDraftLine> lrcDraftFrom(String? text) {
  if (text == null || text.trim().isEmpty) return [];
  var offset = 0;
  final out = <LrcDraftLine>[];
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final off = _offsetRe.firstMatch(line);
    if (off != null) {
      offset = int.parse(off.group(1)!);
      continue;
    }
    final stamps = <Duration>[];
    var rest = line;
    while (true) {
      final m = _stampRe.matchAsPrefix(rest);
      if (m == null) break;
      final frac = m.group(3) ?? '0';
      final ms = int.parse(frac.padRight(3, '0').substring(0, 3));
      stamps.add(
        Duration(
          minutes: int.parse(m.group(1)!),
          seconds: int.parse(m.group(2)!),
          milliseconds: ms,
        ),
      );
      rest = rest.substring(m.end);
    }
    if (stamps.isEmpty) {
      if (_metaRe.hasMatch(line)) continue; // [ar:…], [ti:…]
      out.add(LrcDraftLine(line));
      continue;
    }
    for (final s in stamps) {
      out.add(LrcDraftLine(rest.trim(), s));
    }
  }
  if (offset != 0) {
    // Positiver Offset = Liedtext früher anzeigen
    for (final l in out) {
      final t = l.time;
      if (t == null) continue;
      final v = t.inMilliseconds - offset;
      l.time = Duration(milliseconds: v < 0 ? 0 : v);
    }
  }
  // Mehrfach-Zeitstempel (Refrain) in zeitliche Reihenfolge bringen
  if (out.every((l) => l.time != null)) {
    out.sort((a, b) => a.time!.compareTo(b.time!));
  }
  return out;
}

/// Platzhalter für das Vorspiel, wenn der Text noch keine Zeiten hat und
/// nicht schon mit einem beginnt (der Gesang setzt fast immer später ein).
List<LrcDraftLine> withIntroPause(List<LrcDraftLine> lines) {
  if (lines.isEmpty || lines.first.isPause) return lines;
  if (lines.any((l) => l.time != null)) return lines;
  return [LrcDraftLine.pause(Duration.zero), ...lines];
}

String _stamp(Duration d) {
  final cs = (d.inMilliseconds / 10).round();
  final m = cs ~/ 6000, s = (cs ~/ 100) % 60, c = cs % 100;
  return '[${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${c.toString().padLeft(2, '0')}]';
}

/// Liedtext aus den Editor-Zeilen, in deren Reihenfolge: Zeilen mit Zeit als
/// LRC, Zeilen ohne Zeit als schlichter Text (bleiben so erhalten, bis sie
/// synchronisiert sind). Ganz ohne Zeiten entsteht reiner Text; Platzhalter
/// ohne Zeit fallen weg.
String formatLrc(List<LrcDraftLine> lines, {String? title, String? artist}) {
  final kept = [
    for (final l in lines)
      if (!(l.isPause && l.time == null)) l,
  ];
  if (kept.isEmpty) return '';
  final b = StringBuffer();
  if (kept.every((l) => l.time == null)) {
    for (final l in kept) {
      b.writeln(l.text.trim());
    }
    return b.toString();
  }
  if (artist != null && artist.isNotEmpty) b.writeln('[ar:$artist]');
  if (title != null && title.isNotEmpty) b.writeln('[ti:$title]');
  for (final l in kept) {
    final t = l.time;
    b.writeln(t == null ? l.text.trim() : '${_stamp(t)}${l.text.trim()}');
  }
  return b.toString();
}
