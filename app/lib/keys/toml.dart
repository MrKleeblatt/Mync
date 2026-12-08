/// Kleiner TOML-Leser für die Tastenbelegung (keys.toml).
///
/// Unterstützt, was eine Konfiguration wie die von Helix braucht:
/// Kommentare, Tabellen `[a.b."c"]`, gepunktete und gequotete Schlüssel,
/// Zeichenketten ("…" mit Escapes, '…' wörtlich), Zahlen, true/false,
/// Listen (auch mehrzeilig) und Inline-Tabellen `{ a = "x" }`.
/// Nicht unterstützt (mit verständlicher Meldung): Tabellen-Listen
/// `[[…]]`, mehrzeilige Zeichenketten, Datumswerte.
library;

class TomlException implements Exception {
  TomlException(this.message, this.line);
  final String message;

  /// Zeile (ab 1).
  final int line;

  @override
  String toString() => 'Zeile $line: $message';
}

/// Liest [text] und liefert die oberste Tabelle.
Map<String, Object?> parseToml(String text) => _Parser(text).parse();

class _Parser {
  _Parser(this.s);
  final String s;
  int i = 0;

  int get line =>
      '\n'.allMatches(s.substring(0, i.clamp(0, s.length))).length + 1;

  Never fail(String msg) => throw TomlException(msg, line);

  bool get atEnd => i >= s.length;
  String get c => s[i];

  Map<String, Object?> parse() {
    final root = <String, Object?>{};
    var table = root;
    final defined = <String>{};
    while (true) {
      _skipWsCommentsNewlines();
      if (atEnd) break;
      if (c == '[') {
        if (s.startsWith('[[', i)) {
          fail('Tabellen-Listen „[[…]]“ werden nicht unterstützt');
        }
        i++;
        _skipWs();
        final path = _keyPath();
        _skipWs();
        if (atEnd || c != ']') fail('„]“ erwartet');
        i++;
        final id = path.join('\u0000');
        if (!defined.add(id)) fail('Tabelle [${path.join('.')}] doppelt');
        table = _descend(root, path);
        _endOfLine();
        continue;
      }
      final path = _keyPath();
      _skipWs();
      if (atEnd || c != '=') fail('„=“ nach dem Schlüssel erwartet');
      i++;
      _skipWs();
      final v = _value();
      _assign(table, path, v);
      _endOfLine();
    }
    return root;
  }

  Map<String, Object?> _descend(Map<String, Object?> from, List<String> path) {
    var t = from;
    for (final k in path) {
      final next = t[k];
      if (next == null) {
        final m = <String, Object?>{};
        t[k] = m;
        t = m;
      } else if (next is Map<String, Object?>) {
        t = next;
      } else {
        fail('„$k“ ist schon ein Wert, keine Tabelle');
      }
    }
    return t;
  }

  void _assign(Map<String, Object?> table, List<String> path, Object? v) {
    final t = _descend(table, path.sublist(0, path.length - 1));
    final k = path.last;
    if (t.containsKey(k)) fail('Schlüssel „${path.join('.')}“ doppelt');
    t[k] = v;
  }

  List<String> _keyPath() {
    final parts = <String>[_key()];
    while (true) {
      _skipWs();
      if (!atEnd && c == '.') {
        i++;
        _skipWs();
        parts.add(_key());
      } else {
        return parts;
      }
    }
  }

  static final _bare = RegExp(r'[A-Za-z0-9_\-]');

  String _key() {
    if (atEnd) fail('Schlüssel erwartet');
    if (c == '"') return _basicString();
    if (c == "'") return _literalString();
    final start = i;
    while (!atEnd && _bare.hasMatch(c)) {
      i++;
    }
    if (i == start) {
      fail(
        'Schlüssel erwartet – Sonderzeichen in Anführungszeichen setzen, z. B. "/"',
      );
    }
    return s.substring(start, i);
  }

  Object? _value() {
    if (atEnd) fail('Wert erwartet');
    switch (c) {
      case '"':
        if (s.startsWith('"""', i)) {
          fail('Mehrzeilige Zeichenketten werden nicht unterstützt');
        }
        return _basicString();
      case "'":
        if (s.startsWith("'''", i)) {
          fail('Mehrzeilige Zeichenketten werden nicht unterstützt');
        }
        return _literalString();
      case '[':
        return _array();
      case '{':
        return _inlineTable();
    }
    if (s.startsWith('true', i)) {
      i += 4;
      return true;
    }
    if (s.startsWith('false', i)) {
      i += 5;
      return false;
    }
    final m = RegExp(r'[+-]?[0-9_]+(\.[0-9_]+)?([eE][+-]?[0-9]+)?')
        .matchAsPrefix(s, i);
    if (m != null) {
      i = m.end;
      final t = m[0]!.replaceAll('_', '');
      return int.tryParse(t) ?? double.parse(t);
    }
    fail('Unbekannter Wert – Text gehört in Anführungszeichen');
  }

  List<Object?> _array() {
    i++; // [
    final out = <Object?>[];
    while (true) {
      _skipWsCommentsNewlines();
      if (atEnd) fail('„]“ fehlt');
      if (c == ']') {
        i++;
        return out;
      }
      out.add(_value());
      _skipWsCommentsNewlines();
      if (atEnd) fail('„]“ fehlt');
      if (c == ',') {
        i++;
      } else if (c != ']') {
        fail('„,“ oder „]“ erwartet');
      }
    }
  }

  Map<String, Object?> _inlineTable() {
    i++; // {
    final t = <String, Object?>{};
    _skipWs();
    if (!atEnd && c == '}') {
      i++;
      return t;
    }
    while (true) {
      _skipWs();
      final path = _keyPath();
      _skipWs();
      if (atEnd || c != '=') fail('„=“ erwartet');
      i++;
      _skipWs();
      _assign(t, path, _value());
      _skipWs();
      if (atEnd) fail('„}“ fehlt');
      if (c == ',') {
        i++;
      } else if (c == '}') {
        i++;
        return t;
      } else {
        fail('„,“ oder „}“ erwartet (Inline-Tabellen stehen in einer Zeile)');
      }
    }
  }

  String _basicString() {
    i++; // "
    final b = StringBuffer();
    while (true) {
      if (atEnd || c == '\n') fail('Zeichenkette ohne schließendes "');
      final ch = c;
      i++;
      if (ch == '"') return b.toString();
      if (ch != r'\') {
        b.write(ch);
        continue;
      }
      if (atEnd) fail('Escape am Ende');
      final e = c;
      i++;
      switch (e) {
        case 'n':
          b.write('\n');
        case 't':
          b.write('\t');
        case 'r':
          b.write('\r');
        case '"':
          b.write('"');
        case r'\':
          b.write(r'\');
        case 'u' || 'U':
          final n = e == 'u' ? 4 : 8;
          if (i + n > s.length) fail('Unvollständiges \\$e');
          final code = int.tryParse(s.substring(i, i + n), radix: 16);
          if (code == null) fail('Ungültiges \\$e');
          b.writeCharCode(code);
          i += n;
        default:
          fail('Unbekanntes Escape \\$e');
      }
    }
  }

  String _literalString() {
    i++; // '
    final start = i;
    while (!atEnd && c != "'" && c != '\n') {
      i++;
    }
    if (atEnd || c != "'") fail("Zeichenkette ohne schließendes '");
    final v = s.substring(start, i);
    i++;
    return v;
  }

  void _skipWs() {
    while (!atEnd && (c == ' ' || c == '\t')) {
      i++;
    }
  }

  void _skipComment() {
    if (!atEnd && c == '#') {
      while (!atEnd && c != '\n') {
        i++;
      }
    }
  }

  void _skipWsCommentsNewlines() {
    while (!atEnd) {
      _skipWs();
      _skipComment();
      if (!atEnd && (c == '\n' || c == '\r')) {
        i++;
      } else {
        return;
      }
    }
  }

  /// Nach einem Eintrag darf nur noch ein Kommentar kommen.
  void _endOfLine() {
    _skipWs();
    _skipComment();
    if (atEnd) return;
    if (c == '\r') i++;
    if (atEnd) return;
    if (c != '\n') fail('Zeilenende erwartet');
    i++;
  }
}
