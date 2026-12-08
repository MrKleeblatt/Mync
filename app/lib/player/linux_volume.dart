import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../log.dart';

/// Lautstärke des Standard-Ausgabegeräts unter Linux beobachten (wie
/// SystemVolume.kt unter Android): meldet Änderungen als Prozent, stumm
/// geschaltet zählt als 0.
///
/// Es gibt keine gemeinsame D-Bus-Schnittstelle dafür, daher über die
/// Werkzeuge des Soundservers, je nachdem, was installiert ist:
///  1. `pactl subscribe` (PulseAudio und PipeWire mit pipewire-pulse,
///     z. B. Arch mit KDE): meldet jede Änderung sofort.
///  2. `wpctl` (PipeWire mit WirePlumber, z. B. NixOS ohne pactl): ohne
///     Ereignisse, daher jede Sekunde nachsehen.
///  3. `amixer` (reines ALSA): ebenso abfragen.
class LinuxSystemVolume {
  LinuxSystemVolume(this.onChange);

  /// Neue Lautstärke in Prozent (0 = stumm oder ganz leise).
  final Future<void> Function(int percent) onChange;

  Process? _sub;
  Timer? _poll;
  Timer? _debounce;
  int? _last;
  bool _stopped = false;
  bool _reading = false;

  static const _pollEvery = Duration(seconds: 1);

  Future<void> start() async {
    _stopped = false;
    if (_which('pactl') != null && await _readPactl() != null) {
      logInfo('Systemlautstärke: über pactl');
      await _report(await _readPactl());
      await _subscribe();
    } else if (_which('wpctl') != null && await _readWpctl() != null) {
      logInfo('Systemlautstärke: über wpctl (jede Sekunde)');
      _startPolling(_readWpctl);
    } else if (_which('amixer') != null && await _readAmixer() != null) {
      logInfo('Systemlautstärke: über amixer (jede Sekunde)');
      _startPolling(_readAmixer);
    } else {
      logInfo('Systemlautstärke: weder pactl, wpctl noch amixer gefunden');
    }
  }

  Future<void> stop() async {
    _stopped = true;
    _poll?.cancel();
    _debounce?.cancel();
    _sub?.kill();
    _sub = null;
  }

  // ─── pactl ─────────────────────────────────────────────────────────────

  Future<void> _subscribe() async {
    if (_stopped) return;
    try {
      final p = await Process.start(
        'pactl',
        const ['subscribe'],
        environment: toolEnvironment(),
        includeParentEnvironment: false,
      );
      _sub = p;
      unawaited(p.stderr.drain<void>());
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
        line,
      ) {
        // „Event 'change' on sink #56“; „server“ = anderes Standardgerät
        if (isPactlVolumeEvent(line)) _scheduleRead();
      });
      final code = await p.exitCode;
      if (_stopped) return;
      logWarning('pactl subscribe beendet (Code $code), neuer Versuch in 5 s');
    } catch (e) {
      logWarning('pactl subscribe nicht gestartet: $e');
    }
    _sub = null;
    if (_stopped) return;
    await Future<void>.delayed(const Duration(seconds: 5));
    if (_stopped) return;
    await _report(await _readPactl());
    unawaited(_subscribe());
  }

  /// Mehrere Ereignisse kurz hintereinander (Lautstärkerad) nur einmal lesen.
  void _scheduleRead() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 80), () async {
      await _report(await _readPactl());
    });
  }

  Future<int?> _readPactl() async {
    final mute = await _run('pactl', const ['get-sink-mute', '@DEFAULT_SINK@']);
    final vol = await _run('pactl', const [
      'get-sink-volume',
      '@DEFAULT_SINK@',
    ]);
    if (mute == null || vol == null) return null;
    return parsePactl(mute, vol);
  }

  // ─── wpctl / amixer ────────────────────────────────────────────────────

  Future<int?> _readWpctl() async {
    final out = await _run('wpctl', const [
      'get-volume',
      '@DEFAULT_AUDIO_SINK@',
    ]);
    return out == null ? null : parseWpctl(out);
  }

  Future<int?> _readAmixer() async {
    final out = await _run('amixer', const ['get', 'Master']);
    return out == null ? null : parseAmixer(out);
  }

  void _startPolling(Future<int?> Function() read) {
    _poll?.cancel();
    Future<void> tick() async {
      if (_reading || _stopped) return;
      _reading = true;
      try {
        await _report(await read());
      } finally {
        _reading = false;
      }
    }

    unawaited(tick());
    _poll = Timer.periodic(_pollEvery, (_) => tick());
  }

  // ─── gemeinsam ─────────────────────────────────────────────────────────

  Future<void> _report(int? v) async {
    if (v == null || v == _last || _stopped) return;
    final first = _last == null;
    _last = v;
    // Beim Start nicht reagieren, wenn schon stumm (erst auf Änderungen)
    if (first && v > 0) return;
    try {
      await onChange(v);
    } catch (e, st) {
      logError('Systemlautstärke $v % nicht verarbeitet', e, st);
    }
  }

  Future<String?> _run(String exe, List<String> args) async {
    try {
      final r = await Process.run(
        exe,
        args,
        environment: toolEnvironment(),
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      return r.stdout as String;
    } catch (_) {
      return null;
    }
  }

  static String? _which(String exe) {
    final path = Platform.environment['PATH'] ?? '/usr/bin:/bin';
    for (final dir in path.split(':')) {
      if (dir.isEmpty) continue;
      final f = File('$dir/$exe');
      if (f.existsSync()) return f.path;
    }
    return null;
  }
}

/// Umgebung für Systemwerkzeuge: Aus dem AppImage heraus zeigt
/// LD_LIBRARY_PATH auf die mitgelieferten Bibliotheken, die zu pactl &
/// Co. des Systems nicht passen müssen – diese Einträge entfernen.
Map<String, String> toolEnvironment([Map<String, String>? env]) {
  final e = Map<String, String>.of(env ?? Platform.environment);
  final appDir = e['APPDIR'];
  final ld = e['LD_LIBRARY_PATH'];
  if (appDir != null && appDir.isNotEmpty && ld != null) {
    final rest = ld
        .split(':')
        .where((p) => p.isNotEmpty && !p.startsWith(appDir))
        .join(':');
    if (rest.isEmpty) {
      e.remove('LD_LIBRARY_PATH');
    } else {
      e['LD_LIBRARY_PATH'] = rest;
    }
  }
  // Ausgaben auf Englisch, damit sie sich lesen lassen
  e['LC_ALL'] = 'C';
  return e;
}

/// Betrifft eine Zeile von `pactl subscribe` die Lautstärke des Ausgabegeräts?
bool isPactlVolumeEvent(String line) =>
    line.contains("'change'") &&
    (RegExp(r' on sink #').hasMatch(line) || line.contains(' on server'));

/// `pactl get-sink-mute` („Mute: yes“) und `get-sink-volume`
/// („Volume: front-left: 0 /   0% / -inf dB, …“) → Prozent (lautester Kanal).
int? parsePactl(String mute, String volume) {
  if (RegExp(r'Mute:\s*yes', caseSensitive: false).hasMatch(mute)) return 0;
  final first = volume.split('\n').first; // zweite Zeile: „balance …“
  final ps = RegExp(r'(\d+)%').allMatches(first).map((m) => int.parse(m[1]!));
  if (ps.isEmpty) return null;
  return ps.reduce(max);
}

/// `wpctl get-volume` → „Volume: 0.40“ bzw. „Volume: 0.40 [MUTED]“.
int? parseWpctl(String out) {
  final m = RegExp(r'Volume:\s*([\d.]+)').firstMatch(out);
  if (m == null) return null;
  if (out.contains('[MUTED]')) return 0;
  return (double.parse(m[1]!) * 100).round();
}

/// `amixer get Master` → „… [40%] [on]“ (bzw. „[off]“ = stumm).
int? parseAmixer(String out) {
  final ms = RegExp(r'\[(\d+)%\](?:\s*\[[^\]]*dB\])?\s*\[(on|off)\]')
      .allMatches(out)
      .toList();
  if (ms.isEmpty) return null;
  if (ms.every((m) => m[2] == 'off')) return 0;
  return ms.map((m) => int.parse(m[1]!)).reduce(max);
}
