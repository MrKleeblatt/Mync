import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../log.dart';
import 'disc.dart';
import 'disc_drive.dart';

/// Erkennt eingelegte Audio-CDs (nur Linux): fragt die Laufwerke alle paar
/// Sekunden ab. Das kostet nichts – das Laufwerk meldet nur, ob eine CD
/// darin liegt; das Inhaltsverzeichnis wird nur nach dem Einlegen gelesen.
class DiscWatcher extends ChangeNotifier {
  DiscWatcher._();
  static final instance = DiscWatcher._();

  /// Für Tests und andere Plattformen: keine Abfrage.
  static bool get supported => Platform.isLinux;

  /// Eingelegte Audio-CDs je Laufwerk.
  final Map<String, DiscToc> _discs = {};

  /// Laufwerk liest gerade eine eingelegte CD ein.
  final Set<String> _spinningUp = {};

  /// „Leer“ in Folge je Laufwerk (eine einzelne Fehlmeldung, z. B. während
  /// das Laufwerk beschäftigt ist, wirft die CD nicht gleich hinaus).
  final Map<String, int> _emptyCount = {};

  /// Wird aufgerufen, wenn die CD aus einem Laufwerk verschwunden ist oder
  /// durch eine andere ersetzt wurde.
  void Function(String device)? onRemoved;

  Timer? _timer;
  bool _busy = false;

  List<DiscToc> get discs => _discs.values.toList();
  DiscToc? get first => _discs.isEmpty ? null : _discs.values.first;
  DiscToc? discIn(String device) => _discs[device];
  bool get spinningUp => _spinningUp.isNotEmpty;

  void start() {
    if (!supported || _timer != null) return;
    unawaited(poll());
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Fragt alle Laufwerke einmal ab.
  Future<void> poll() async {
    if (_busy) return;
    _busy = true;
    try {
      var changed = false;
      final devices = discDevices();
      for (final d in [..._discs.keys]) {
        if (!devices.contains(d)) changed |= _remove(d);
      }
      for (final d in devices) {
        changed |= await _check(d);
      }
      if (changed) notifyListeners();
    } catch (e) {
      logWarning('CD-Laufwerk: $e');
    } finally {
      _busy = false;
    }
  }

  Future<bool> _check(String device) async {
    final known = _discs[device];
    // CD bekannt: nur fragen, ob sie noch da ist (kein Inhaltsverzeichnis)
    final s = await readDrive(device, toc: known == null);
    final wasSpinning = _spinningUp.contains(device);
    switch (s.status) {
      case DriveStatus.empty || DriveStatus.other:
        _spinningUp.remove(device);
        if (known == null) return wasSpinning;
        final n = (_emptyCount[device] ?? 0) + 1;
        _emptyCount[device] = n;
        if (n < 2 && s.status == DriveStatus.empty) return false;
        return _remove(device);
      case DriveStatus.notReady:
        // mpv liest gerade: Laufwerk beschäftigt, CD bleibt
        if (known != null) return false;
        return _spinningUp.add(device);
      case DriveStatus.audio:
        _emptyCount.remove(device);
        _spinningUp.remove(device);
        final toc = s.toc;
        if (known != null || toc == null) return wasSpinning;
        _discs[device] = toc;
        logInfo('Audio-CD in $device: ${toc.tracks.length} Tracks');
        return true;
    }
  }

  bool _remove(String device) {
    _emptyCount.remove(device);
    _spinningUp.remove(device);
    if (_discs.remove(device) == null) return false;
    logInfo('Audio-CD aus $device entfernt');
    onRemoved?.call(device);
    return true;
  }

  /// Inhaltsverzeichnis der CD in [device], notfalls direkt gelesen und bis
  /// zu [wait] darauf gewartet (Laufwerk läuft nach dem Einlegen erst an).
  Future<DiscToc?> tocOf(
    String device, {
    Duration wait = const Duration(seconds: 30),
  }) async {
    final until = DateTime.now().add(wait);
    while (true) {
      final known = _discs[device];
      if (known != null) return known;
      final s = await readDrive(device);
      if (s.status == DriveStatus.audio && s.toc != null) {
        _discs[device] = s.toc!;
        _spinningUp.remove(device);
        notifyListeners();
        return s.toc;
      }
      if (s.status != DriveStatus.notReady || DateTime.now().isAfter(until)) {
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// Laufwerk für `cdda://` ohne Gerät: das erste mit Audio-CD, sonst
  /// das erste überhaupt.
  String defaultDevice() {
    final f = first;
    if (f != null) return f.device;
    final all = discDevices();
    return all.isEmpty ? defaultDiscDevice : all.first;
  }

  @visibleForTesting
  void debugSet(DiscToc toc) {
    _discs[toc.device] = toc;
    notifyListeners();
  }
}
