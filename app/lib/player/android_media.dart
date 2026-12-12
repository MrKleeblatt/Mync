import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';

import '../library/track.dart';
import '../log.dart';
import 'player_controller.dart';

/// Android-Mediensitzung: Ohne sie erscheint mync weder in der
/// Medienausgabe noch in der Benachrichtigung, auf dem Sperrbildschirm oder
/// bei Kopfhörer-/Bluetooth-Tasten (media_kit spielt nur ab). Unter Linux
/// übernimmt das MPRIS (mpris.dart).
class AndroidMedia extends BaseAudioHandler with SeekHandler {
  AndroidMedia._(this.player);

  final PlayerController player;
  String? _itemFor;
  bool _lastPlaying = false;
  Duration _lastPos = Duration.zero;
  DateTime _lastAt = DateTime(0);
  StreamSubscription<Duration>? _posSub;

  /// Kanal „mync/media“ (MediaHelper.kt): Audiofokus und Toasts.
  static const _media = MethodChannel('mync/media');

  /// Wegen eines Anrufs o. Ä. angehalten: danach von selbst weiter.
  bool _pausedByFocus = false;

  /// Kurzer Fokusverlust (Benachrichtigungston): erst nur leiser; dauert
  /// er länger, dann doch anhalten.
  Timer? _duckTimer;
  static const _duckLimit = Duration(seconds: 5);

  static Future<AndroidMedia?> start(PlayerController player) async {
    logInfo('Mediensitzung: starte …');
    // AudioService.init wartet auf die Verbindung zum Wiedergabedienst und
    // kann dabei hängen, ohne Fehler – dann wenigstens im Logbuch sichtbar
    final slow = Timer(
      const Duration(seconds: 10),
      () => logWarning('Mediensitzung: Dienst antwortet nach 10 s nicht'),
    );
    try {
      final h = await AudioService.init(
        builder: () => AndroidMedia._(player),
        config: const AudioServiceConfig(
          androidNotificationChannelId:
              'com.github.mrkleeblatt.mync.wiedergabe',
          androidNotificationChannelName: 'Wiedergabe',
          androidNotificationIcon: 'drawable/ic_stat_mync',
          // im Vordergrund bleiben, damit Fortsetzen aus der Benachrichtigung
          // auch nach langer Pause klappt (Android 12+)
          androidStopForegroundOnPause: false,
          fastForwardInterval: Duration(seconds: 10),
          rewindInterval: Duration(seconds: 10),
        ),
      );
      slow.cancel();
      // audio_service fängt Fehler beim Anzeigen der Benachrichtigung bzw.
      // beim Wechsel in den Vordergrund ab und meldet sie nur hier
      AudioService.asyncError.listen(
        (e) => logError('Mediensitzung (audio_service): $e'),
      );
      h._attach();
      logInfo('Mediensitzung bereit');
      return h;
    } catch (e, st) {
      slow.cancel();
      logError('Mediensitzung nicht verfügbar', e, st);
      return null;
    }
  }

  void _attach() {
    _media.setMethodCallHandler(_onMedia);
    player.addListener(_sync);
    // Sprünge (Spulen, Kapitel) erkennen und weitergeben; den normalen
    // Fortschritt rechnet Android selbst aus Position + Zeit hoch.
    _posSub = player.player.stream.position.listen((p) {
      final expected =
          _lastPos +
          (player.playing
              ? DateTime.now().difference(_lastAt) * player.speed
              : Duration.zero);
      if ((p - expected).abs() > const Duration(seconds: 2)) _publishState();
    });
    _sync();
  }

  Future<void> _sync() async {
    final t = player.currentTrack;
    if (t?.path != _itemFor) {
      _itemFor = t?.path;
      if (t == null) {
        mediaItem.add(null);
      } else {
        final cover = await player.library.coverFor(t);
        if (_itemFor != t.path) return; // inzwischen gewechselt
        mediaItem.add(_item(t, cover));
      }
      _publishState();
    } else if (player.playing != _lastPlaying) {
      _publishState();
    }
  }

  MediaItem _item(Track t, String? cover) => MediaItem(
    id: t.path,
    title: t.title,
    artist: t.artist,
    album: t.album,
    duration: t.duration > Duration.zero ? t.duration : null,
    artUri: cover == null ? null : Uri.file(cover),
  );

  void _publishState() {
    if (player.playing != _lastPlaying) {
      logInfo('Mediensitzung: ${player.playing ? 'spielt' : 'pausiert'}');
      unawaited(_keepAwake(player.playing));
      if (player.playing) {
        _pausedByFocus = false;
        unawaited(_requestFocus());
        // kurz danach nachsehen, ob Android die Wiedergabe anzeigt
        Timer(const Duration(seconds: 3), () => unawaited(diagnose()));
      }
    }
    _lastPlaying = player.playing;
    _lastPos = player.position;
    _lastAt = DateTime.now();
    final empty = player.queue.isEmpty;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          MediaControl.rewind,
          player.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.fastForward,
          MediaControl.skipToNext,
        ],
        // kompakte Ansicht: zurück, Abspielen/Pause, weiter
        androidCompactActionIndices: const [0, 2, 4],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        processingState: empty
            ? AudioProcessingState.idle
            : AudioProcessingState.ready,
        playing: player.playing,
        updatePosition: player.position,
        speed: player.speed,
      ),
    );
  }

  // ─── Diagnose, Akku ───────────────────────────────────────────────────

  /// CPU wach halten, solange gespielt wird (MediaHelper.kt).
  Future<void> _keepAwake(bool on) async {
    try {
      await _media.invokeMethod('keepAwake', on);
    } catch (e, st) {
      logError('Wake-Lock ${on ? 'holen' : 'freigeben'} fehlgeschlagen', e, st);
    }
  }

  String? _lastDiagnosis;

  /// Schreibt ins Logbuch, ob Android die Wiedergabe als solche führt
  /// (Benachrichtigung, Vordergrunddienst) und was dagegen spricht – nur
  /// wenn sich etwas geändert hat.
  Future<void> diagnose() async {
    try {
      final d = Map<String, dynamic>.from(
        await _media.invokeMethod<Map>('diagnose') ?? const {},
      );
      final problems = [
        if (d['notifications'] == false) 'Benachrichtigungen aus',
        if (d['channel'] == 0) 'Kanal „Wiedergabe“ aus',
        if (d['service'] == false) 'Wiedergabedienst läuft nicht',
        if (d['service'] == true && d['foreground'] == false)
          'Dienst nicht im Vordergrund',
        if (d['mediaNotifications'] == 0) 'keine Medien-Benachrichtigung',
        if (d['batteryOptimized'] == true) 'Akku-Optimierung an',
        if (d['backgroundRestricted'] == true) 'Hintergrund eingeschränkt',
      ];
      final text =
          'Mediensitzung geprüft (${d['device']}, Android-API ${d['sdk']}): '
          '${problems.isEmpty ? 'alles in Ordnung' : problems.join(', ')}';
      if (text == _lastDiagnosis) return;
      _lastDiagnosis = text;
      if (problems.isEmpty) {
        logInfo(text);
      } else {
        final raw = Map.of(d)..remove('logcat');
        logWarning('$text – Rohdaten: $raw');
        final lc = d['logcat'] as String?;
        if (lc != null && lc.trim().isNotEmpty) {
          logWarning('Android-Protokoll (Auszug):\n$lc');
        }
      }
    } catch (e, st) {
      logError('Mediensitzung prüfen fehlgeschlagen', e, st);
    }
  }

  /// Bittet Android, mync nicht wegen Akku-Optimierung zu beenden; true,
  /// wenn das schon so ist.
  static Future<bool> ignoreBatteryOptimizations() async {
    try {
      return await _media.invokeMethod<bool>('ignoreBatteryOptimizations') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Ist mync von der Akku-Optimierung ausgenommen?
  static Future<bool> batteryUnrestricted() async {
    try {
      final d = await _media.invokeMethod<Map>('diagnose');
      return d?['batteryOptimized'] == false;
    } catch (_) {
      return true;
    }
  }

  // ─── Audiofokus (wie Musicolet) ───────────────────────────────────────

  /// Beim Abspielen den Audiofokus holen: Erst dann gilt mync für Android
  /// als die spielende Medien-App, und andere Apps verstummen.
  Future<void> _requestFocus() async {
    try {
      final ok = await _media.invokeMethod<bool>('requestFocus');
      if (ok != true) logWarning('Audiofokus nicht erhalten');
    } catch (e, st) {
      logError('Audiofokus anfordern fehlgeschlagen', e, st);
    }
  }

  Future<dynamic> _onMedia(MethodCall call) async {
    if (call.method == 'noisy') return _onNoisy();
    if (call.method != 'focus') return;
    final what = call.arguments as String;
    logInfo('Audiofokus: $what');
    if (what != 'lossTransient') {
      _duckTimer?.cancel();
      _duckTimer = null;
    }
    switch (what) {
      case 'loss': // andere App spielt jetzt: anhalten
        await player.duck(false);
        if (player.playing) await player.playPause();
      case 'lossTransientCall': // Anruf: anhalten, danach weiter
        await player.duck(false);
        await _pauseForFocus();
      case 'lossTransient':
        // meist der Ton einer Benachrichtigung, die eine App ohne Absenken
        // abspielt: nicht unterbrechen, nur leiser – erst wenn es länger
        // dauert (z. B. Sprachnachricht), anhalten und danach weiter
        if (!player.playing) break;
        await player.duck(true);
        _duckTimer?.cancel();
        _duckTimer = Timer(_duckLimit, () async {
          _duckTimer = null;
          await _pauseForFocus();
          await player.duck(false);
        });
      case 'gain':
        await player.duck(false);
        if (_pausedByFocus && !player.playing) {
          _pausedByFocus = false;
          await player.playPause();
        }
      // 'duck': Android senkt die Lautstärke selbst ab
    }
  }

  Future<void> _pauseForFocus() async {
    if (!player.playing) return;
    await player.playPause();
    _pausedByFocus = true;
  }

  /// Kopfhörer abgezogen bzw. Bluetooth getrennt: anhalten, damit es nicht
  /// über den Lautsprecher weiterspielt – und danach nicht von selbst
  /// weiter (weder nach einem Anruf noch beim Aufdrehen der Lautstärke).
  Future<void> _onNoisy() async {
    logInfo('Audioausgabe getrennt (Kopfhörer)');
    _pausedByFocus = false;
    if (!await player.onOutputLost()) return;
    unawaited(_toast('Pause, weil die Kopfhörer getrennt wurden'));
  }

  // ─── Medienbrowser (Karte „Wiedergabe fortsetzen“) ────────────────────
  //
  // Android fragt nach dem Neustart des Geräts oder der App über den
  // Medienbrowser nach dem zuletzt gespielten Titel (Wurzel „recent“). Eine
  // leere Antwort zeigt die Karte als Fehler („In mync ist ein Fehler
  // aufgetreten“) – deshalb hier den aktuellen Titel der Warteschlange.

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    logInfo('Medienbrowser: Inhalt von „$parentMediaId“ angefragt');
    final t = player.currentTrack;
    if (t == null) return const [];
    // ohne Cover: andere Apps (Systemoberfläche) dürfen die Datei im
    // privaten Speicher von mync nicht lesen
    return [_item(t, null)];
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    final t = player.library.byPath(mediaId);
    return t == null ? null : _item(t, null);
  }

  // ─── Befehle von Android ──────────────────────────────────────────────

  Future<void> _run(String what, Future<void> Function() body) async {
    logInfo('Mediensteuerung: $what');
    try {
      await body();
    } catch (e, st) {
      logError('Mediensteuerung „$what“ fehlgeschlagen', e, st);
      rethrow;
    } finally {
      _publishState();
    }
  }

  @override
  Future<void> prepare() => _run('vorbereiten', () async {});

  @override
  Future<void> play() => _run('abspielen', () async {
    if (!player.playing) await player.playPause();
  });

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _run('abspielen: $mediaId', () async {
    final i = player.queue.items.indexOf(mediaId);
    if (i >= 0 && i != player.queue.index) {
      await player.jumpTo(i);
    } else if (i < 0 && player.library.byPath(mediaId) != null) {
      await player.playTracks([mediaId]);
      return;
    }
    if (!player.playing) await player.playPause();
  });

  @override
  Future<void> pause() => _run('pausieren', () async {
    if (player.playing) await player.playPause();
  });

  @override
  Future<void> stop() => pause();

  @override
  Future<void> skipToNext() => _run('nächster Titel', player.next);

  @override
  Future<void> skipToPrevious() => _run('voriger Titel', player.previous);

  @override
  Future<void> seek(Duration position) => _run('springen', () async {
    await player.seek(position);
    _lastPos = position;
    _lastAt = DateTime.now();
  });

  @override
  Future<void> fastForward() => _run('vorspulen', () => player.skipBy(1));

  @override
  Future<void> rewind() => _run('zurückspulen', () => player.skipBy(-1));

  @override
  Future<void> onTaskRemoved() async {
    // App aus der Übersicht gewischt: angehalten lassen, Sitzung beenden
    if (!player.playing) await super.stop();
  }

  void dispose() {
    player.removeListener(_sync);
    unawaited(_posSub?.cancel());
  }
}

/// Medienlautstärke des Systems (Lautstärketasten des Handys, Kanal
/// „mync/volume“, SystemVolume.kt): bei 0 pausieren, beim Aufdrehen weiter.
void listenSystemVolume(PlayerController player) {
  const MethodChannel('mync/volume').setMethodCallHandler((call) async {
    if (call.method == 'musicVolume') {
      final wasPlaying = player.playing;
      await player.onSystemVolume((call.arguments as num).toInt());
      // wie Musicolet: kurz sagen, warum die Musik aufhört
      if (wasPlaying && !player.playing) {
        unawaited(_toast('Pause, weil der Ton stummgeschaltet ist'));
      }
    }
  });
}

/// Kurzer Hinweis als Toast (erscheint auch, wenn mync im Hintergrund ist).
Future<void> _toast(String text) async {
  try {
    await const MethodChannel('mync/media').invokeMethod('toast', text);
  } catch (e, st) {
    logError('Hinweis „$text“ nicht gezeigt', e, st);
  }
}
