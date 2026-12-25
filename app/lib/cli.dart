import 'player/disc.dart';

// Kommandozeile von mync (Linux). Der Runner (linux/runner) gibt sie beim
// ersten Start an `main` und reicht sie von jedem weiteren Start an das
// laufende mync weiter (es gibt nur eine Instanz).
//
//     mync --cd [GERÄT] [--track N]   Audio-CD abspielen
//     mync cdda:///dev/sr0#3          dasselbe als Adresse
//
// Die Hilfe (`--help`) gibt der Runner selbst aus (my_application.cc).

/// Was die Kommandozeile verlangt.
sealed class CliCommand {
  const CliCommand();
}

/// Audio-CD abspielen ([uri] wie `cdda:///dev/sr0#3`; ohne Gerät:
/// `cdda://#3`).
class PlayDiscCommand extends CliCommand {
  const PlayDiscCommand(this.uri);
  final String uri;

  @override
  bool operator ==(Object other) =>
      other is PlayDiscCommand && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;

  @override
  String toString() => 'PlayDiscCommand($uri)';
}

/// Liest die Kommandozeile. Unbekanntes wird ignoriert (Flutter/GTK hängen
/// eigene Optionen an); null = nichts zu tun.
CliCommand? parseCommandLine(List<String> args) {
  String? device;
  var cd = false;
  int? track;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    String? value() {
      final eq = a.indexOf('=');
      if (eq >= 0) return a.substring(eq + 1);
      if (i + 1 < args.length && !args[i + 1].startsWith('-')) {
        return args[++i];
      }
      return null;
    }

    if (isDiscPath(a)) return PlayDiscCommand(a);
    if (a == '--cd' || a.startsWith('--cd=')) {
      cd = true;
      // „--cd 3“ wäre ein Track, kein Gerät: nur Pfade als Gerät nehmen
      if (a.contains('=')) {
        device = value();
      } else if (i + 1 < args.length && args[i + 1].startsWith('/')) {
        device = args[++i];
      }
    } else if (a == '--track' || a.startsWith('--track=') || a == '-t') {
      track = int.tryParse(value() ?? '');
    }
  }
  if (!cd) return null;
  final dev = (device == null || device.isEmpty) ? '' : device;
  final n = track != null && track > 0 ? track : 0;
  return PlayDiscCommand('$discScheme$dev${n > 0 ? '#$n' : ''}');
}
