import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../log.dart';
import '../player/linux_volume.dart' show toolEnvironment;

/// Hält das Gerät wach, solange ein Abgleich läuft (auch nachdem dieses
/// Gerät fertig ist und nur noch auf das andere wartet):
///  - Android: Vordergrunddienst mit Benachrichtigung, Wake- und WLAN-Lock
///    (SyncKeepAlive.kt) – der Abgleich läuft bei gesperrtem Bildschirm
///    weiter. Erlaubt Android den Dienst nicht, bleibt stattdessen der
///    Bildschirm an.
///  - Linux: `systemd-inhibit` verhindert Ruhezustand und Leerlauf-Sperre.
abstract class KeepAlive {
  Future<void> acquire(String peerName);
  Future<void> release();
}

/// Für Tests und Plattformen ohne Bedarf.
class NoKeepAlive implements KeepAlive {
  const NoKeepAlive();
  @override
  Future<void> acquire(String peerName) async {}
  @override
  Future<void> release() async {}
}

class SyncKeepAlive implements KeepAlive {
  static const _ch = MethodChannel('mync/sync');
  bool _held = false;
  bool _screen = false;
  Process? _inhibit;

  @override
  Future<void> acquire(String peerName) async {
    if (_held) return;
    _held = true;
    try {
      if (Platform.isAndroid) {
        final ok = await _ch.invokeMethod<bool>('start', peerName) ?? false;
        if (!ok) {
          logInfo(
            'Sync: Hintergrunddienst nicht erlaubt – Bildschirm bleibt an',
          );
          _screen = true;
          await _ch.invokeMethod<void>('keepScreenOn', true);
        }
      } else if (Platform.isLinux) {
        // `cat` endet, sobald mync endet (stdin zu) – die Sperre hängt
        // also nie nach einem Absturz weiter
        _inhibit = await Process.start(
          'systemd-inhibit',
          [
            '--what=sleep:idle',
            '--who=mync',
            '--why=Abgleich mit $peerName',
            '--mode=block',
            'cat',
          ],
          environment: toolEnvironment(),
          includeParentEnvironment: false,
        );
        unawaited(_inhibit!.stdout.drain<void>());
        unawaited(_inhibit!.stderr.drain<void>());
      }
    } catch (e) {
      logWarning('Sync: Gerät nicht wach gehalten: $e');
    }
  }

  @override
  Future<void> release() async {
    if (!_held) return;
    _held = false;
    try {
      if (Platform.isAndroid) {
        await _ch.invokeMethod<void>('stop');
        if (_screen) await _ch.invokeMethod<void>('keepScreenOn', false);
        _screen = false;
      }
      final p = _inhibit;
      _inhibit = null;
      if (p != null) {
        await p.stdin.close();
        p.kill();
      }
    } catch (e) {
      logWarning('Sync: Wachhalten nicht beendet: $e');
    }
  }
}
