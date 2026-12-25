import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../analysis/analysis_service.dart';
import '../log.dart';
import '../library/audiobooks.dart';
import '../library/chapters.dart';
import 'content_fds.dart';
import 'disc.dart';
import 'disc_info.dart';
import 'disc_watcher.dart';
import '../library/track_sort.dart';
import '../library/library.dart';
import '../library/track.dart';
import '../settings.dart';
import '../stats/history.dart';
import '../stats/stats.dart';
import 'queue.dart';
import 'state_store.dart';
import '../core/music_fs.dart';

/// Zähler aus Versionen vor dem Hörprotokoll (werden nur noch gelesen).
class PlayStat {
  PlayStat({this.plays = 0, this.lastPlayedMs = 0});
  int plays;
  int lastPlayedMs;

  Map<String, int> toJson() => {'plays': plays, 'last': lastPlayedMs};
  factory PlayStat.fromJson(Map<String, dynamic> j) => PlayStat(
    plays: j['plays'] as int? ?? 0,
    lastPlayedMs: j['last'] as int? ?? 0,
  );
}

/// Steuert die Wiedergabe (media_kit/libmpv) und verwaltet mehrere
/// Warteschlangen. Die mpv-Playlist entspricht immer der aktuellen
/// Warteschlange – so ist die Wiedergabe lückenlos und Änderungen an der
/// Warteschlange unterbrechen den laufenden Titel nicht.
class PlayerController extends ChangeNotifier {
  PlayerController(this.settings, this.library)
    : _store = StateStore(settings.stateFile),
      history = ListeningHistory(File('${settings.dataDir}/history.jsonl')),
      analysis = AnalysisService(settings.cacheDir);

  /// Wellenform und Applaus-Erkennung (im Hintergrund).
  final AnalysisService analysis;

  final AppSettings settings;
  final Library library;
  final StateStore _store;
  late final Player player;

  final List<PlayQueue> queues = [];
  int _current = 0;
  PlayQueue get queue => queues[_current];
  int get currentQueueIndex => _current;

  bool playing = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  String? error;

  /// Ist die aktuelle Warteschlange in mpv geladen?
  bool _loaded = false;
  bool _opening = false;
  final _subs = <StreamSubscription<Object?>>[];

  /// Alte Zähler (vor dem Hörprotokoll).
  final Map<String, PlayStat> stats = {};

  /// Gemerkte Positionen langer Dateien (Hörbücher): Pfad → ms.
  final Map<String, int> resume = {};

  /// Startposition, mit der ein Titel an mpv übergeben wurde.
  final Map<String, int> _startUsed = {};

  /// Tonhöhe ließ sich nicht einstellen (mpv/ffmpeg ohne rubberband).
  bool pitchUnavailable = false;

  /// Hörprotokoll: Grundlage für Statistik und Vorschläge.
  final ListeningHistory history;

  /// Wird bei jedem neuen Eintrag im Hörprotokoll erhöht.
  int historyVersion = 0;

  ListeningSession? _session;

  /// Der nächste Titelwechsel wurde vom Nutzer ausgelöst (→ ggf. „übersprungen“).
  bool _userSkip = false;

  /// Kapitel des aktuellen Titels (aus Tags oder Beschreibungstext).
  ChapterList chapters = ChapterList.empty;
  String? _chaptersFor;

  // ─── Hörbücher ─────────────────────────────────────────────────────────

  /// Hörbuch aus mehreren Dateien, zu dem der aktuelle Titel gehört: Dann
  /// sind die Dateien die Kapitel und die Zeitleiste umfasst das ganze Buch.
  Audiobook? get book {
    final p = queue.current;
    final b = p == null ? null : library.bookOf(p);
    return b != null && b.multiFile ? b : null;
  }

  Duration get _bookOffset {
    final b = book;
    if (b == null) return Duration.zero;
    final i = b.indexOf(queue.current!);
    return i < 0 ? Duration.zero : b.offsets[i];
  }

  /// Position auf der Zeitleiste: im Hörbuch die Buchzeit, sonst im Titel.
  Duration get timelinePosition => _bookOffset + position;

  /// Länge der Zeitleiste: ganzes Hörbuch bzw. der Titel.
  Duration get timelineDuration {
    final b = book;
    if (b != null) return b.total;
    return duration > Duration.zero
        ? duration
        : (currentTrack?.duration ?? Duration.zero);
  }

  /// Springt auf der Zeitleiste an [d] – im Hörbuch notfalls in eine andere
  /// Datei.
  Future<void> seekTimeline(Duration d) async {
    final b = book;
    if (b == null) return seek(d);
    final (i, into) = b.locate(d);
    final path = b.files[i].path;
    if (path == queue.current) return seek(into);
    // dieselbe Datei in der Warteschlange, am nächsten an der aktuellen
    var j = -1;
    for (var k = 0; k < queue.items.length; k++) {
      if (queue.items[k] == path &&
          (j < 0 || (k - queue.index).abs() < (j - queue.index).abs())) {
        j = k;
      }
    }
    if (j < 0) {
      await playTracks(b.paths, start: i, name: b.title);
    } else {
      await jumpTo(j);
    }
    if (into > Duration.zero) await _seekWhenLoaded(into);
  }

  /// Zuletzt gehörte Stelle je Hörbuch: Schlüssel → (Pfad, Position ms).
  final Map<String, (String, int)> bookAt = {};

  void _rememberBook(String cur, int ms) {
    final b = library.bookOf(cur);
    if (b != null && b.multiFile) bookAt[b.key] = (cur, ms);
  }

  /// Index des aktuellen Kapitels (-1 = keins).
  int get chapterIndex => chapters.indexAt(timelinePosition);
  Chapter? get currentChapter {
    final i = chapterIndex;
    return i < 0 ? null : chapters.chapters[i];
  }

  /// Lädt die Kapitel, wenn sich der aktuelle Titel geändert hat.
  void _syncChapters({bool force = false}) {
    _requestAnalysis();
    final path = queue.current;
    if (!force && path == _chaptersFor) return;
    _chaptersFor = path;
    chapters = ChapterList.empty;
    // Hörbuch aus mehreren Dateien: die Dateien sind die Kapitel
    final b = book;
    if (b != null) {
      chapters = b.chapters;
      return;
    }
    final t = path == null ? null : library.byPath(path);
    if (t == null) return;
    loadChapters(t, library.abs(t.path)).then((c) {
      if (_chaptersFor != path) return; // inzwischen anderer Titel
      chapters = c;
      notifyListeners();
    });
  }

  /// Springt zum Kapitel [i].
  Future<void> jumpToChapter(int i) async {
    if (i < 0 || i >= chapters.length) return;
    await seekTimeline(chapters.chapters[i].start);
    if (!playing) await playPause();
  }

  /// Nächstes Kapitel; am Ende: nächster Titel.
  Future<void> nextChapter() async {
    final i = chapterIndex;
    if (i + 1 < chapters.length) return jumpToChapter(i + 1);
    await next();
  }

  /// Zum Anfang des Kapitels – oder, in den ersten 3 s, zum vorherigen
  /// (vor dem ersten Kapitel: vorheriger Titel).
  Future<void> previousChapter() async {
    final i = chapterIndex;
    if (i < 0) return previous();
    final into = timelinePosition - chapters.chapters[i].start;
    if (into > const Duration(seconds: 3)) return jumpToChapter(i);
    if (i > 0) return jumpToChapter(i - 1);
    return previous();
  }

  Track? get currentTrack {
    final p = queue.current;
    return p == null ? null : trackOf(p);
  }

  /// Titel zu einem Eintrag der Warteschlange – auch für Tracks einer
  /// Audio-CD, die nicht in der Bibliothek stehen (siehe disc.dart).
  Track? trackOf(String path) {
    if (!isDiscPath(path)) return library.byPath(path);
    final (device, number) = splitDiscPath(path)!;
    final toc = discs.discIn(device);
    final length = toc?.track(number)?.length;
    // neu bauen, wenn sich Länge oder Namen (MusicBrainz) geändert haben
    final key = (length, DiscInfo.instance.version);
    final cached = _discTracks[path];
    if (cached != null && cached.$1 == key) return cached.$2;
    final t = discTrack(
      path,
      number: number,
      length: length,
      names: toc == null ? null : DiscInfo.instance.namesFor(toc, number),
    );
    _discTracks[path] = (key, t);
    return t;
  }

  final Map<String, ((Duration?, int), Track)> _discTracks = {};

  // ─── Audio-CD ──────────────────────────────────────────────────────────

  /// Erkennung eingelegter CDs (Linux).
  DiscWatcher get discs => DiscWatcher.instance;

  /// Spielt eine Audio-CD ([uri] wie `cdda:///dev/sr0#3`, siehe disc.dart)
  /// in der Warteschlange „Audio-CD“. null = gestartet, sonst der Grund,
  /// warum nicht.
  Future<String?> playDisc(String uri) async {
    final parsed = splitDiscPath(uri);
    if (parsed == null) return 'keine CD-Adresse: $uri';
    final (dev, track) = parsed;
    final device = dev.isEmpty ? discs.defaultDevice() : dev;
    final toc = await discs.tocOf(device);
    if (toc == null) {
      logWarning('Audio-CD: keine Audio-CD in $device');
      return 'keine Audio-CD in $device';
    }
    final start = toc.tracks.indexWhere((t) => t.number == track);
    await playTracks(toc.paths, start: max(0, start), name: discQueueName);
    return null;
  }

  /// Die CD in [device] ist weg (ausgeworfen oder gewechselt): ihre Tracks
  /// aus allen Warteschlangen nehmen; leere Warteschlangen fallen weg.
  Future<void> onDiscRemoved(String device) async {
    bool ofDevice(String p) => isDiscPath(p) && splitDiscPath(p)!.$1 == device;
    final current = queue;
    if (!queues.any((q) => q.items.any(ofDevice))) return;
    // lief eine Datei, läuft sie an derselben Stelle weiter
    final cur = current.current;
    final keepPlaying = playing && cur != null && !ofDevice(cur);
    if (_loaded) current.positionMs = position.inMilliseconds;
    final hit = _dropItems(ofDevice);
    _discTracks.removeWhere((p, _) => ofDevice(p));
    if (hit.contains(current) || !queues.contains(current)) {
      _markUserSkip();
      _loaded = false;
      await _openQueue(play: keepPlaying);
    }
    _save();
    notifyListeners();
  }

  /// Nimmt alle Einträge, für die [drop] zutrifft, aus den Warteschlangen;
  /// der laufende Titel bleibt der laufende, wenn er bleibt. Leere
  /// Warteschlangen fallen weg (eine bleibt immer). Gibt die geänderten
  /// Warteschlangen zurück.
  Set<PlayQueue> _dropItems(bool Function(String) drop) {
    final changed = <PlayQueue>{};
    for (final q in queues) {
      if (!q.items.any(drop)) continue;
      changed.add(q);
      final cur = q.current;
      final curDropped = cur != null && drop(cur);
      var i = q.index;
      // Index des laufenden Titels nach dem Entfernen
      final before = q.items.take(i).where(drop).length;
      q.items.removeWhere(drop);
      i = curDropped ? min(i - before, q.items.length - 1) : i - before;
      q.index = max(0, i);
      if (curDropped) q.positionMs = 0;
    }
    final current = queue;
    queues.removeWhere((q) => changed.contains(q) && q.isEmpty);
    if (queues.isEmpty) {
      queues.add(PlayQueue(id: _newId(), name: 'Warteschlange 1'));
    }
    _current = max(0, queues.indexOf(current));
    return changed;
  }

  String? get currentPath => queue.current;

  // ─── Start ─────────────────────────────────────────────────────────────

  Future<void> init() async {
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'mync',
        logLevel: MPVLogLevel.warn,
      ),
    );
    final native = player.platform;
    if (native is NativePlayer) {
      await native.setProperty(
        'vid',
        'no',
      ); // eingebettete Cover nicht als Video öffnen
      await native.setProperty('audio-display', 'no');
      await native.setProperty('gapless-audio', 'yes');
      await native.setProperty('prefetch-playlist', 'yes');
      await native.setProperty('audio-client-name', 'mync');
      await native.setProperty('replaygain', settings.replayGain);
      final ao = Platform.environment['MYNC_MPV_AO'];
      if (ao != null && ao.isNotEmpty) await native.setProperty('ao', ao);
    }
    await player.setVolume(settings.volume);
    await player.setRate(settings.speed);
    await applyAudioFilters();

    final state = await _store.load();
    for (final e in ((state['books'] as Map?) ?? const {}).entries) {
      final v = e.value as Map;
      bookAt[e.key as String] = (v['path'] as String, (v['ms'] as num).toInt());
    }
    for (final e in ((state['resume'] as Map?) ?? const {}).entries) {
      resume[e.key as String] = (e.value as num).toInt();
    }
    for (final q in (state['queues'] as List? ?? const [])) {
      queues.add(PlayQueue.fromJson(q as Map<String, dynamic>));
    }
    // Audio-CD nicht wiederherstellen: Sie liegt beim Start meist nicht mehr
    // im Laufwerk, und mpv hinge beim Öffnen am leeren Laufwerk
    if (queues.isEmpty) {
      queues.add(PlayQueue(id: _newId(), name: 'Warteschlange 1'));
    }
    _current = (state['current'] as int? ?? 0).clamp(0, queues.length - 1);
    _dropItems(isDiscPath);
    for (final e in ((state['stats'] as Map?) ?? const {}).entries) {
      stats[e.key as String] = PlayStat.fromJson(
        e.value as Map<String, dynamic>,
      );
    }

    await history.load();

    _subs.addAll([
      player.stream.playing.listen((v) {
        playing = v;
        if (v) barClosed = false; // läuft wieder: Leiste zurück
        _session?.resetAnchor();
        _trackSession();
        notifyListeners();
      }),
      player.stream.position.listen((p) {
        final prev = _prevPos;
        final (prevTrack, prevLen) = _prevOf;
        _prevPos = p;
        _prevOf = (queue.current, duration);
        if (_restartedEarly(prev, p, prevTrack, prevLen)) return;
        position = p;
        _trackSession();
        if (_loaded && !_opening) {
          queue.positionMs = p.inMilliseconds;
          final cur = queue.current;
          if (cur != null &&
              !_switching &&
              DateTime.now().difference(_switchedAt) >
                  const Duration(milliseconds: 1500) &&
              isLong(cur)) {
            resume[cur] = p.inMilliseconds;
          }
          if (cur != null && !_switching) _rememberBook(cur, p.inMilliseconds);
          _save(delay: const Duration(seconds: 5));
          _checkCrossfade();
          _checkApplause();
        }
      }),
      player.stream.duration.listen((d) {
        duration = d;
        final s = _session;
        if (s != null && d > Duration.zero && s.path == queue.current) {
          s.durationMs = d.inMilliseconds;
        }
        notifyListeners();
      }),
      player.stream.playlist.listen(_onPlaylist),
      player.stream.completed.listen(_onCompleted),
      player.stream.error.listen((e) {
        logError('Wiedergabe (mpv): $e');
        error = e;
        notifyListeners();
      }),
    ]);

    library.onRenamed = renamePaths;
    // Namen einer CD von MusicBrainz: Anzeige, MPRIS, Tray neu
    DiscInfo.instance.addListener(notifyListeners);
    analysis.addListener(notifyListeners);
    // Nach Scans/Tag-Änderungen: Kapitel des aktuellen Titels neu laden
    library.addListener(() {
      if (!library.scanning) _syncChapters(force: true);
    });
    await _openQueue(play: false);
    notifyListeners();
    // die übrigen Warteschlangen im Hintergrund vorbereiten (Android)
    unawaited(_prepare([for (final q in queues) ...q.items]));
  }

  static String _newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
      Random().nextInt(1 << 20).toRadixString(36);

  /// Android: Dateideskriptoren der Warteschlange (siehe [ContentFds]).
  final _fds = ContentFds();

  String _uriOf(String rel) {
    if (!isDiscPath(rel)) return MusicFs.mediaUri(library.abs(rel));
    // Track der CD: Ausschnitt des CD-Datenstroms (siehe disc.dart)
    final (device, number) = splitDiscPath(rel)!;
    final t = discs.discIn(device)?.track(number);
    return t == null ? 'cdda://$device' : discMediaUri(device, t);
  }

  /// Öffnet die Deskriptoren für [paths] im Hintergrund vor (Android).
  Future<void> _prepare(Iterable<String> paths) =>
      _fds.prepare(paths.map(_uriOf));

  Media _media(String rel) {
    if (isDiscPath(rel)) return Media(_uriOf(rel));
    final start = isLong(rel) ? (resume[rel] ?? 0) : 0;
    _startUsed[rel] = start;
    if (start > 0) _debug('Start bei $start ms: $rel');
    return Media(
      _fds.uriFor(_uriOf(rel)),
      start: start > 0 ? Duration(milliseconds: start) : null,
    );
  }

  static void _debug(String m) {
    logInfo(m);
    if (Platform.environment['MYNC_DEBUG'] != null) debugPrint('mync: $m');
  }

  /// Lange Datei (Hörbuch, Podcast …): Position wird je Datei gemerkt.
  bool isLong(String rel) {
    // CD: Position je Datei gibt es nicht, die CD kann gewechselt werden
    if (isDiscPath(rel)) return false;
    // Hörbuch aus mehreren Dateien: Stelle je Buch (bookAt), nicht je Datei –
    // sonst begänne ein früher angehörtes Kapitel mittendrin
    if (library.bookOf(rel)?.multiFile ?? false) return false;
    final min = settings.resumeMinutes;
    if (min <= 0) return false;
    var ms = library.byPath(rel)?.info.durationMs ?? -1;
    if (ms <= 0 && rel == queue.current) ms = duration.inMilliseconds;
    return ms >= min * 60000;
  }

  /// Gemerkte Position einer langen Datei (null = keine).
  Duration? resumePosition(String rel) {
    final ms = resume[rel];
    return ms == null || ms < 5000 ? null : Duration(milliseconds: ms);
  }

  /// Gemerkte Position verwerfen, wenn die Datei (fast) zu Ende gehört ist.
  void _forgetIfFinished(String rel) {
    // Hörbuch zu Ende (letzte Datei fast durch): nächstes Mal von vorn
    final b = library.bookOf(rel);
    if (b != null && b.multiFile && rel == b.files.last.path) {
      if (bookAt[b.key] case (final p, final at) when p == rel) {
        final total = b.files.last.info.durationMs;
        if (total > 0 && at >= total - 30000) bookAt.remove(b.key);
      }
    }
    final ms = resume[rel];
    if (ms == null) return;
    final total = library.byPath(rel)?.info.durationMs ?? 0;
    if (total > 0 && ms >= total - 30000) resume.remove(rel);
  }

  /// Während eines Titelwechsels keine Positionen speichern.
  bool _switching = false;
  DateTime _switchedAt = DateTime(0);

  // ─── mpv-Synchronisation ───────────────────────────────────────────────

  Future<void> _openQueue({required bool play}) async {
    final q = queue;
    if (q.isEmpty) {
      _loaded = false;
      await player.stop();
      position = Duration.zero;
      duration = Duration.zero;
      _syncChapters();
      notifyListeners();
      return;
    }
    _cancelCrossfade();
    final cur = q.current;
    if (q.positionMs == 0 && cur != null && isLong(cur)) {
      q.positionMs = resume[cur] ?? 0;
    }
    _switchedAt = DateTime.now();
    _opening = true;
    try {
      final sw = Stopwatch()..start();
      // neuen Titel/Warteschlange sofort zeigen, auch wenn das Vorbereiten
      // der Dateien noch dauert
      notifyListeners();
      await _prepare(q.items);
      final tPrep = sw.elapsedMilliseconds;
      // media_kit übergibt die Warteschlange als Playlist-Datei, und daraus
      // lädt mpv „unsichere“ Protokolle wie edl:// und cdda:// nicht. Die
      // Liste schreibt mync selbst aus der eigenen Warteschlange, erlaubt
      // wird es aber nur, solange eine Audio-CD darin steht.
      final native = player.platform;
      if (native is NativePlayer) {
        await native.setProperty(
          'load-unsafe-playlists',
          q.items.any(isDiscPath) ? 'yes' : 'no',
        );
      }
      await player.open(
        Playlist(q.items.map(_media).toList(), index: q.index),
        play: false,
      );
      // Deskriptoren aller Warteschlangen behalten (Wechsel ohne Warten),
      // die von nicht mehr vorhandenen freigeben
      _fds.retainOnly({
        for (final q in queues)
          for (final p in q.items) _uriOf(p),
      });
      final tOpen = sw.elapsedMilliseconds;
      await _applyRepeat();
      if (q.positionMs > 0) {
        try {
          await player.stream.duration
              .firstWhere((d) => d > Duration.zero)
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
        await player.seek(Duration(milliseconds: q.positionMs));
        position = Duration(milliseconds: q.positionMs);
      }
      _loaded = true;
      if (q.items.length > 50) {
        _debug(
          'Warteschlange geöffnet: ${q.items.length} Titel in '
          '${sw.elapsedMilliseconds} ms (Dateien $tPrep ms, '
          'mpv ${tOpen - tPrep} ms)',
        );
      }
      if (play) {
        await player.play();
      }
    } finally {
      _opening = false;
    }
    _syncChapters();
    notifyListeners();
  }

  void _onPlaylist(Playlist pl) {
    if (!_loaded || _opening) return;
    final skipped = _userSkip; // von Hand weiter: nicht anhalten
    final q = queue;
    if (_moving) {
      if (pl.index == q.index) {
        _moving = false;
        _movingTimer?.cancel();
      }
      return;
    }
    if (pl.index == q.index || pl.index < 0 || pl.index >= q.items.length) {
      return;
    }
    _switchedAt = DateTime.now();
    final old = q.current;
    if (old != null) _forgetIfFinished(old);
    q.index = pl.index;
    q.positionMs = 0;
    _syncChapters();
    final cur = q.current!;
    if (_fading) {
      unawaited(_finishCrossfade());
    } else {
      // Gemerkte Position hat sich seit dem Laden der Playlist geändert?
      final want = isLong(cur) ? (resume[cur] ?? 0) : 0;
      if ((want - (_startUsed[cur] ?? 0)).abs() > 2000) {
        unawaited(_seekWhenLoaded(Duration(milliseconds: want)));
      }
    }
    // „Nach diesem Titel anhalten“: der markierte Titel ist zu Ende
    if (old != null && _stopAfter == (q.id, old)) {
      _stopAfter = null;
      if (!skipped) {
        unawaited(player.pause());
        unawaited(player.seek(Duration.zero));
        _debug('Nach „$old“ angehalten');
      }
    }
    _save();
    notifyListeners();
  }

  /// Titel und Stelle des letzten vorzeitigen Endes.
  (String, Duration)? _lastEarlyEnd;

  /// Hat mpv den Titel „beendet“, obwohl noch viel übrig war (Datei nicht
  /// mehr lesbar, Ausgabe unterbrochen, Prozess eingefroren)? Ohne
  /// Wiederholung meldet mpv dann das Ende der Warteschlange.
  bool _endedEarly(String? cur) {
    final pos = position;
    if (cur == null || !_farFromEnd(pos)) return false;
    _recoverEarly(cur, pos, reopen: true);
    return true;
  }

  /// Mit Wiederholung springt mpv bei einem vorzeitigen Ende stattdessen
  /// an den Anfang desselben Titels: Position fällt von mitten im Titel
  /// auf ~0, ohne dass jemand gesprungen ist.
  bool _restartedEarly(
    Duration prev,
    Duration p,
    String? prevTrack,
    Duration prevLen,
  ) {
    final cur = queue.current;
    if (cur == null || !_loaded || _opening || _switching || _fading) {
      return false;
    }
    final now = DateTime.now();
    if (cur != prevTrack ||
        p > const Duration(seconds: 3) ||
        prev < const Duration(seconds: 30) ||
        !_farFromEnd(prev, prevLen) ||
        now.difference(_seekedAt) < const Duration(seconds: 3) ||
        now.difference(_switchedAt) < const Duration(seconds: 3)) {
      return false;
    }
    _prevPos = prev;
    _recoverEarly(cur, prev, reopen: false);
    return true;
  }

  bool _farFromEnd(Duration pos, [Duration? len]) {
    final l = len ?? duration;
    return l > Duration.zero && l - pos > const Duration(seconds: 30);
  }

  /// An der Stelle [pos] weiterspielen – höchstens einmal je Stelle, sonst
  /// dort angehalten lassen (z. B. Datei wirklich kürzer als angegeben).
  void _recoverEarly(String cur, Duration pos, {required bool reopen}) {
    logWarning(
      'Wiedergabe vorzeitig beendet bei ${_fmt(pos)} von ${_fmt(duration)}: '
      '$cur – weiter an dieser Stelle',
    );
    final again =
        _lastEarlyEnd != null &&
        _lastEarlyEnd!.$1 == cur &&
        (_lastEarlyEnd!.$2 - pos).abs() < const Duration(seconds: 10);
    _lastEarlyEnd = (cur, pos);
    _seekedAt = DateTime.now();
    position = pos;
    queue.positionMs = pos.inMilliseconds;
    if (isLong(cur)) resume[cur] = pos.inMilliseconds;
    _save();
    if (again) logWarning('Erneut an derselben Stelle beendet – angehalten');
    if (reopen) {
      _loaded = false;
      if (again) {
        playing = false;
        notifyListeners();
      } else {
        unawaited(_openQueue(play: true));
      }
    } else {
      () async {
        if (again) await player.pause();
        await player.seek(pos);
      }();
      notifyListeners();
    }
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  void _onCompleted(bool done) {
    if (!done || !_loaded) return;
    final q = queue;
    if (q.repeat == QueueRepeat.off && q.index >= q.items.length - 1) {
      if (_endedEarly(q.current)) return;
      _endSession(byUser: false, completed: true);
      final cur = q.current;
      if (cur != null) {
        resume.remove(cur);
        final b = library.bookOf(cur);
        if (b != null && cur == b.files.last.path) bookAt.remove(b.key);
      }
      // Ende der Warteschlange: zurück an den Anfang, angehalten
      q.index = 0;
      q.positionMs = 0;
      _loaded = false;
      playing = false;
      _save();
      notifyListeners();
    }
  }

  Future<void> _applyRepeat() => player.setPlaylistMode(switch (queue.repeat) {
    QueueRepeat.off => PlaylistMode.none,
    QueueRepeat.all => PlaylistMode.loop,
    QueueRepeat.one => PlaylistMode.single,
  });

  // ─── Hörprotokoll ──────────────────────────────────────────────────────

  /// Hält die laufende Messung mit dem aktuellen Titel synchron.
  void _trackSession() {
    if (_opening) return;
    final path = _loaded ? queue.current : null;
    final cur = _session;
    if (cur != null && cur.path != path) _endSession(byUser: _userSkip);
    if (path != null && _session == null && playing && !isDiscPath(path)) {
      final t = library.byPath(path);
      _session = ListeningSession(
        path: path,
        fileId: t?.fileId ?? '',
        durationMs: duration > Duration.zero
            ? duration.inMilliseconds
            : (t?.info.durationMs ?? 0),
      );
      _userSkip = false;
    }
    _session?.onPosition(position, playing: playing, rate: speed);
  }

  void _endSession({required bool byUser, bool completed = false}) {
    final s = _session;
    if (s == null) return;
    _session = null;
    _userSkip = false;
    if (s.listenedMs < 3000) return; // nur kurz angespielt
    final done =
        completed || (s.durationMs > 0 && s.listenedMs >= s.durationMs * 0.9);
    unawaited(
      history.append(s.finish(byUser: byUser && !done, completed: done)),
    );
    historyVersion++;
    notifyListeners();
  }

  /// Beim Beenden der App: laufende Messung abschließen.
  Future<void> endListening() async {
    if (frozen) return;
    _endSession(byUser: false);
    await saveNow();
  }

  /// Wie oft gespielt und wann zuletzt (Hörprotokoll + alte Zähler).
  (int plays, DateTime? last) playsFor(Track t) {
    final (p, last) = playsOf(history.events, t.fileId, t.path);
    final legacy = stats[t.path];
    final lastMs = [last ?? 0, legacy?.lastPlayedMs ?? 0].reduce(max);
    return (
      p + (legacy?.plays ?? 0),
      lastMs == 0 ? null : DateTime.fromMillisecondsSinceEpoch(lastMs),
    );
  }

  /// Markiert den nächsten Titelwechsel als Nutzeraktion.
  void _markUserSkip() {
    _userSkip = true;
    _seekedAt = DateTime.now();
  }

  /// Zuletzt von Hand oder intern gesprungen (Spulen, Kapitel, Wechsel).
  DateTime _seekedAt = DateTime(0);

  /// Vorige Position mit Titel und Länge (erkennt einen ungewollten
  /// Neustart desselben Titels).
  Duration _prevPos = Duration.zero;
  (String?, Duration) _prevOf = (null, Duration.zero);

  /// Nach dem Wiederherstellen eines Backups: nichts mehr speichern, damit
  /// die wiederhergestellten Dateien beim Beenden nicht überschrieben werden.
  bool frozen = false;

  void _save({Duration delay = const Duration(seconds: 1)}) {
    if (!frozen) _store.scheduleSave(_snapshot, delay: delay);
  }

  Map<String, Object?> _snapshot() => {
    'version': 1,
    'current': _current,
    'queues': [for (final q in queues) q.toJson()],
    'stats': {for (final e in stats.entries) e.key: e.value.toJson()},
    'resume': resume,
    'books': {
      for (final MapEntry(:key, value: (p, ms)) in bookAt.entries)
        key: {'path': p, 'ms': ms},
    },
  };

  Future<void> saveNow() {
    if (frozen) return Future.value();
    _store.scheduleSave(_snapshot);
    return _store.saveNow();
  }

  // ─── Wiedergabe ────────────────────────────────────────────────────────

  /// Spielt [paths] in der aktuellen Warteschlange ab [start] (ersetzt ihren Inhalt).
  /// Spielt [paths] ab [start] – in einer eigenen Warteschlange, damit keine
  /// bestehende überschrieben wird: Gibt es schon eine mit genau diesen
  /// Titeln, geht es dort weiter; ist die laufende leer, wird sie genutzt;
  /// sonst entsteht eine neue, benannt nach dem Ordner ([name] oder der
  /// gemeinsame Ordner der Titel).
  Future<void> playTracks(
    List<String> paths, {
    int start = 0,
    String? name,
  }) async {
    if (paths.isEmpty) return;
    _markUserSkip();
    if (_loaded) queue.positionMs = position.inMilliseconds;
    // ganzes Hörbuch von vorn gewählt: an der zuletzt gehörten Stelle weiter
    var resumeMs = 0;
    final b = library.bookOf(paths.first);
    if (start == 0 && b != null && listEquals(b.paths, paths)) {
      if (bookAt[b.key] case (final p, final ms)) {
        final i = paths.indexOf(p);
        if (i >= 0) (start, resumeMs) = (i, ms);
      }
    }
    if (isDiscPath(paths.first)) name ??= discQueueName;
    final same = queues.indexWhere((q) => listEquals(q.items, paths));
    if (same >= 0) {
      _current = same;
    } else if (queue.isEmpty) {
      queue.name = _uniqueQueueName(name ?? folderNameOf(paths), except: queue);
    } else {
      queues.add(
        PlayQueue(
          id: _newId(),
          name: _uniqueQueueName(name ?? folderNameOf(paths)),
        ),
      );
      _current = queues.length - 1;
    }
    queue.replace(paths, start: start);
    queue.positionMs = resumeMs;
    _loaded = false;
    await _openQueue(play: true);
    _save();
    notifyListeners();
  }

  /// Name des gemeinsamen Ordners von [paths] („Rock“ für „Rock/a.mp3“,
  /// „Rock/b.mp3“), null ohne gemeinsamen Ordner.
  static String? folderNameOf(List<String> paths) {
    List<String> dir(String p) {
      final parts = p.split('/');
      return parts.sublist(0, parts.length - 1);
    }

    var common = dir(paths.first);
    for (final p in paths.skip(1)) {
      final d = dir(p);
      var i = 0;
      while (i < common.length && i < d.length && common[i] == d[i]) {
        i++;
      }
      common = common.sublist(0, i);
      if (common.isEmpty) break;
    }
    return common.isEmpty ? null : common.last;
  }

  /// [base] oder, wenn schon vergeben, „[base] (2)“ usw.; ohne [base] die
  /// nächste „Warteschlange N“.
  String _uniqueQueueName(String? base, {PlayQueue? except}) {
    if (base == null || base.isEmpty) return _nextQueueName();
    bool taken(String n) => queues.any((q) => q != except && q.name == n);
    if (!taken(base)) return base;
    var n = 2;
    while (taken('$base ($n)')) {
      n++;
    }
    return '$base ($n)';
  }

  /// Wiedergabeleiste unten geschlossen (weggewischt): pausiert, Leiste
  /// verborgen, bis wieder etwas abgespielt wird.
  bool barClosed = false;

  /// Zählt das Schließen (Schlüssel der Leiste, damit sie neu erscheint).
  int barClosings = 0;

  Future<void> closeBar() async {
    barClosed = true;
    barClosings++;
    notifyListeners();
    if (playing) await player.pause();
    _debug('Wiedergabeleiste geschlossen');
  }

  Future<void> playPause() async {
    _cancelCrossfade();
    _pausedByVolume = false;
    if (queue.isEmpty) return;
    // stumm: erst wieder hörbar machen, sonst „spielt“ es lautlos
    if (!playing && volume <= 0) {
      await player.setVolume(50);
      await settings.setVolume(50);
    }
    if (!_loaded) {
      await _openQueue(play: true);
    } else {
      await player.playOrPause();
    }
  }

  /// Stopp: anhalten und zurück an den Anfang des Titels.
  Future<void> stop() async {
    _cancelCrossfade();
    if (playing) await player.pause();
    if (_loaded) await seek(Duration.zero);
  }

  Future<void> next() async {
    if (!_loaded) return;
    _cancelCrossfade();
    _markUserSkip();
    final n = queue.nextIndex(manual: true);
    if (n == null) return;
    if (n == queue.index) {
      // nur ein Titel: mpv ignoriert den Sprung auf denselben Eintrag
      await player.seek(Duration.zero);
      return;
    }
    if (n == 0 && queue.index == queue.items.length - 1) {
      await player.jump(0);
    } else {
      await player.next();
    }
  }

  /// Wie bei Musicolet: nach 3 s zurück an den Anfang, sonst vorheriger Titel.
  Future<void> previous() async {
    if (!_loaded) return;
    _cancelCrossfade();
    if (position > const Duration(seconds: 3) || queue.items.length == 1) {
      await player.seek(Duration.zero);
      return;
    }
    final p = queue.previousIndex();
    _markUserSkip();
    if (p == queue.index) {
      await player.seek(Duration.zero);
    } else {
      await player.jump(p);
    }
  }

  Future<void> seek(Duration d) async {
    _seekedAt = DateTime.now();
    _cancelCrossfade();
    if (!_loaded) {
      queue.positionMs = d.inMilliseconds;
      position = d;
      notifyListeners();
      return;
    }
    await player.seek(d);
  }

  /// Springt an [d], sobald die (gerade gewechselte) Datei geladen ist.
  Future<void> _seekWhenLoaded(Duration d) async {
    _switching = true;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      try {
        await player.stream.duration
            .firstWhere((x) => x > Duration.zero)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      await player.seek(d);
    } finally {
      _switching = false;
    }
  }

  /// Spult um die eingestellte Schrittweite (× [times], negativ = zurück).
  Future<void> skipBy(int times) =>
      seekRelative(Duration(seconds: settings.seekStep * times));

  Future<void> seekRelative(Duration delta) async {
    if (book != null) {
      // im Hörbuch auch über Dateigrenzen hinweg
      final target = timelinePosition + delta;
      final end = timelineDuration;
      await seekTimeline(
        target < Duration.zero
            ? Duration.zero
            : target > end
            ? end
            : target,
      );
      return;
    }
    final target = position + delta;
    await seek(target < Duration.zero ? Duration.zero : target);
  }

  Future<void> jumpTo(int index) async {
    _cancelCrossfade();
    if (index < 0 || index >= queue.items.length) return;
    _markUserSkip();
    if (!_loaded) {
      queue.index = index;
      queue.positionMs = 0;
      await _openQueue(play: true);
      return;
    }
    await player.jump(index);
    await player.play();
  }

  Future<void> setRepeat(QueueRepeat m) async {
    queue.repeat = m;
    await _applyRepeat();
    _save();
    notifyListeners();
  }

  Future<void> cycleRepeat() => setRepeat(
    QueueRepeat.values[(queue.repeat.index + 1) % QueueRepeat.values.length],
  );

  // ─── Warteschlange bearbeiten ──────────────────────────────────────────

  /// Fügt Titel direkt nach dem aktuellen ein (ohne Unterbrechung).
  Future<void> playNext(List<String> paths) async {
    if (paths.isEmpty) return;
    if (queue.isEmpty) {
      queue.replace(paths);
      await _openQueue(play: false);
      _save();
      return;
    }
    final at = queue.index + 1;
    final oldLen = queue.items.length;
    queue.playNext(paths);
    if (_loaded) {
      await _prepare(paths);
      for (final p in paths) {
        await player.add(_media(p));
      }
      for (var j = 0; j < paths.length; j++) {
        if (oldLen + j != at + j) await player.move(oldLen + j, at + j);
      }
    }
    _save();
    notifyListeners();
  }

  Future<void> append(List<String> paths) async {
    if (paths.isEmpty) return;
    final wasEmpty = queue.isEmpty;
    queue.append(paths);
    if (wasEmpty) {
      await _openQueue(play: false);
    } else if (_loaded) {
      await _prepare(paths);
      for (final p in paths) {
        await player.add(_media(p));
      }
    }
    _save();
    notifyListeners();
  }

  Future<void> removeAt(int i) async {
    if (i < 0 || i >= queue.items.length) return;
    final wasCurrent = i == queue.index;
    if (wasCurrent) _markUserSkip();
    final wasPlaying = playing;
    queue.removeAt(i);
    if (wasCurrent) {
      await _openQueue(play: wasPlaying);
    } else if (_loaded) {
      await player.remove(i);
    }
    _save();
    notifyListeners();
  }

  /// Verschiebt einen Eintrag; [to] ist der Zielindex nach dem Verschieben.
  /// Entfernt mehrere Titel (Indizes der aktuellen Warteschlange).
  Future<void> removeItems(Iterable<int> indices) async {
    final list = indices.toSet().toList()..sort((a, b) => b.compareTo(a));
    for (final i in list) {
      await removeAt(i);
    }
  }

  /// Setzt mehrere Titel direkt hinter den laufenden (Reihenfolge bleibt).
  Future<void> moveAfterCurrent(Iterable<int> indices) async {
    for (final (from, to) in planMoveAfter(
      queue.items.length,
      queue.index,
      indices,
    )) {
      await moveItem(from, to);
    }
  }

  /// Schritte (von, nach) für [moveAfterCurrent]; „nach“ ist die Position
  /// nach dem Herausnehmen (wie `PlayQueue.move`).
  @visibleForTesting
  static List<(int, int)> planMoveAfter(
    int length,
    int current,
    Iterable<int> indices,
  ) {
    // Positionen über eine Kennung je Eintrag verfolgen (Pfade können doppelt sein)
    final order = List<int>.generate(length, (i) => i);
    final sel = indices.where((i) => i != current).toSet().toList()..sort();
    final out = <(int, int)>[];
    var k = 0;
    for (final s in sel) {
      final from = order.indexOf(s);
      order.removeAt(from);
      final to = order.indexOf(current) + 1 + k;
      order.insert(to, s);
      out.add((from, to));
      k++;
    }
    return out;
  }

  /// Läuft gerade ein Verschieben? media_kit meldet dabei sofort die neue
  /// Reihenfolge, aber noch mit dem alten Index – das ist kein Titelwechsel.
  /// Erst mpvs Meldung mit dem neuen Index (oder die Zeitgrenze) beendet das.
  bool _moving = false;
  Timer? _movingTimer;

  Future<void> moveItem(int from, int to) async {
    if (from == to) return;
    queue.move(from, to);
    if (_loaded) {
      _moving = true;
      _movingTimer?.cancel();
      _movingTimer = Timer(const Duration(seconds: 1), () => _moving = false);
      await player.move(from, to > from ? to + 1 : to);
    }
    _save();
    notifyListeners();
  }

  /// Mischt die Warteschlange (aktueller Titel bleibt und läuft weiter).
  Future<void> shuffleQueue() async {
    if (queue.items.length < 2) return;
    final wasPlaying = playing;
    queue.positionMs = position.inMilliseconds;
    queue.shuffle();
    if (_loaded) await _openQueue(play: wasPlaying);
    _save();
    notifyListeners();
  }

  /// Sortiert die laufende Warteschlange; der laufende Titel spielt an
  /// derselben Stelle weiter.
  Future<void> sortQueue(TrackSort sort) async {
    if (queue.items.length < 2) return;
    final wasPlaying = playing;
    queue.positionMs = position.inMilliseconds;
    (String, int) key(String p) {
      final t = library.byPath(p);
      return (p.split('/').last, t?.info.addedMs ?? 0);
    }

    queue.sortBy((a, b) {
      final (na, aa) = key(a);
      final (nb, ab) = key(b);
      return sort.compare(na, aa, nb, ab);
    });
    if (_loaded) await _openQueue(play: wasPlaying);
    _save();
    notifyListeners();
  }

  Future<void> clearQueue() async {
    queue.replace([]);
    await _openQueue(play: false);
    _save();
    notifyListeners();
  }

  // ─── Mehrere Warteschlangen ────────────────────────────────────────────

  /// Wechselt die Warteschlange. Lief gerade etwas, wird pausiert – die
  /// andere Schlange startet erst auf ausdrücklichen Wunsch (Play).
  Future<void> switchQueue(int i) async {
    if (i == _current || i < 0 || i >= queues.length) return;
    _markUserSkip();
    if (playing) await player.pause();
    if (_loaded) queue.positionMs = position.inMilliseconds;
    _current = i;
    _loaded = false;
    await _openQueue(play: false);
    _save();
    notifyListeners();
  }

  String _nextQueueName() {
    var n = queues.length + 1;
    while (queues.any((q) => q.name == 'Warteschlange $n')) {
      n++;
    }
    return 'Warteschlange $n';
  }

  /// Legt eine neue Warteschlange an und wechselt zu ihr.
  Future<void> newQueue({
    List<String> paths = const [],
    String? name,
    bool play = true,
  }) async {
    final q = PlayQueue(
      id: _newId(),
      name: name ?? _nextQueueName(),
      items: [...paths],
    );
    queues.add(q);
    if (paths.isEmpty) {
      _save();
      notifyListeners();
      return;
    }
    if (_loaded) queue.positionMs = position.inMilliseconds;
    _markUserSkip();
    _current = queues.length - 1;
    _loaded = false;
    await _openQueue(play: play);
    _save();
    notifyListeners();
  }

  void renameQueue(int i, String name) {
    queues[i].name = name;
    _save();
    notifyListeners();
  }

  Future<void> deleteQueue(int i) async {
    if (queues.length == 1) {
      await clearQueue();
      return;
    }
    final deletingCurrent = i == _current;
    queues.removeAt(i);
    if (i < _current || _current >= queues.length) {
      _current = max(0, _current - 1);
    }
    notifyListeners(); // Liste sofort aktualisieren, nicht erst nach dem Laden
    if (deletingCurrent) {
      _loaded = false;
      await _openQueue(play: false);
    }
    _save();
    notifyListeners();
  }

  /// Nach einem Scan: umbenannte Dateien in allen Warteschlangen nachziehen.
  void renamePaths(Map<String, String> renames) {
    var currentChanged = false;
    for (final q in queues) {
      final cur = q.current;
      for (final e in renames.entries) {
        q.renamePath(e.key, e.value);
      }
      if (q == queue && cur != null && renames.containsKey(cur)) {
        currentChanged = true;
      }
    }
    history.renamePaths(renames);
    for (final e in renames.entries) {
      final s = stats.remove(e.key);
      if (s != null) stats[e.value] = s;
      final r = resume.remove(e.key);
      if (r != null) resume[e.value] = r;
    }
    // mpv kennt noch die alten Pfade: Playlist neu laden, Position bleibt erhalten
    if (_loaded && (currentChanged || queue.items.any(renames.containsValue))) {
      queue.positionMs = position.inMilliseconds;
      unawaited(_openQueue(play: playing));
    }
    _save();
    notifyListeners();
  }

  // ─── Klang ─────────────────────────────────────────────────────────────

  double get volume => settings.volume;

  /// Pausiert, weil die Lautstärke auf 0 gezogen wurde (geht beim
  /// Aufdrehen weiter – nicht, wenn der Nutzer selbst pausiert hat).
  bool _pausedByVolume = false;

  /// Lautstärke des Systems (Android: Medienlautstärke/Lautstärketasten,
  /// Linux: Standard-Ausgabegerät, stumm = 0) – bei 0 pausieren, beim
  /// Aufdrehen weiter (nur nach dieser Pause).
  Future<void> onSystemVolume(int level) async {
    if (level <= 0 && playing) {
      _pausedByVolume = true;
      await player.pause();
      _debug('Systemlautstärke 0: pausiert');
    } else if (level > 0 && _pausedByVolume) {
      _pausedByVolume = false;
      if (!playing) await playPause();
      _debug('Systemlautstärke $level: weiter');
    }
    notifyListeners();
  }

  /// Ausgabe weg (Kopfhörer abgezogen): anhalten und auch nach einer
  /// Pause wegen Lautstärke 0 nicht beim Aufdrehen weiterspielen – sonst
  /// käme die Musik aus dem Lautsprecher. Gibt zurück, ob angehalten wurde.
  Future<bool> onOutputLost() async {
    _pausedByVolume = false;
    if (!playing) return false;
    await playPause();
    _debug('Kopfhörer getrennt: pausiert');
    return true;
  }

  /// Gerade abgesenkt (Ton einer anderen App, siehe android_media.dart)?
  bool _ducked = false;

  /// Kurz leiser bzw. wieder normal laut, ohne die eingestellte Lautstärke
  /// zu ändern.
  Future<void> duck(bool on) async {
    if (_ducked == on) return;
    _ducked = on;
    if (_fading) return; // die Überblendung setzt die Lautstärke selbst
    await player.setVolume(on ? settings.volume * 0.2 : settings.volume);
  }

  Future<void> setVolume(double v) async {
    _ducked = false;
    await player.setVolume(v);
    await settings.setVolume(v);
    if (v <= 0 && playing) {
      _pausedByVolume = true;
      await player.pause();
      _debug('Lautstärke 0: pausiert');
    } else if (v > 0 && _pausedByVolume) {
      _pausedByVolume = false;
      if (!playing) await playPause();
    }
    notifyListeners();
  }

  double get speed => settings.speed;
  Future<void> setSpeed(double v) async {
    await player.setRate(v);
    await settings.setSpeed(v);
    notifyListeners();
  }

  Future<void> setReplayGain(String mode) async {
    await settings.setReplayGain(mode);
    final native = player.platform;
    if (native is NativePlayer) await native.setProperty('replaygain', mode);
    notifyListeners();
  }

  /// mpv-Audiofilter: Tonhöhe, Balance.
  String _filterChain({bool withPitch = true}) {
    final parts = <String>[];
    if (withPitch && settings.pitch != 0) {
      final scale = pow(2, settings.pitch / 12).toStringAsFixed(5);
      parts.add('rubberband=pitch=$scale:pitchq=quality');
    }
    final b = settings.balance;
    if (b != 0) parts.add('stereotools=balance_out=${b.toStringAsFixed(2)}');
    return parts.isEmpty ? '' : 'lavfi=[${parts.join(',')}]';
  }

  Future<void> _applyFiltersTo(Player p) async {
    final native = p.platform;
    if (native is! NativePlayer) return;
    var chain = _filterChain();
    await native.setProperty('af', chain);
    final wantPitch = settings.pitch != 0;
    if (wantPitch && !(await native.getProperty('af')).contains('rubberband')) {
      // mpv hat die Kette abgelehnt: ohne Tonhöhe erneut versuchen
      chain = _filterChain(withPitch: false);
      await native.setProperty('af', chain);
      pitchUnavailable = true;
    } else if (wantPitch) {
      pitchUnavailable = false;
    }
    if (Platform.environment['MYNC_DEBUG'] != null) {
      debugPrint('mync: af=${await native.getProperty('af')}');
    }
  }

  Future<void> applyAudioFilters() async {
    await _applyFiltersTo(player);
    final aux = _aux;
    if (aux != null) await _applyFiltersTo(aux);
  }

  double get pitch => settings.pitch;
  Future<void> setPitch(double semitones) async {
    await settings.setPitch(semitones);
    await applyAudioFilters();
    notifyListeners();
  }

  double get balance => settings.balance;
  Future<void> setBalance(double v) async {
    await settings.setBalance(v);
    await applyAudioFilters();
    notifyListeners();
  }

  // ─── Analyse: Wellenform und Applaus ──────────────────────────────────

  /// Analyse des laufenden und des nächsten Titels anstoßen.
  void _requestAnalysis() {
    if (queue.isEmpty) return;
    final q = queue;
    for (final (i, prio) in [(q.index, true), (q.nextIndex(), false)]) {
      if (i == null || i < 0 || i >= q.items.length) continue;
      final t = library.byPath(q.items[i]); // CD-Tracks: keine Analyse
      if (t == null) continue;
      unawaited(
        analysis.request(
          t.fileId,
          t.info.durationMs,
          library.abs(t.path),
          priority: prio,
        ),
      );
    }
  }

  /// Analyse des laufenden Titels (null = noch nicht fertig).
  TrackAnalysis? get currentAnalysis {
    final t = currentTrack;
    if (t == null) return null;
    return analysis.get(AnalysisService.keyOf(t.fileId, t.info.durationMs));
  }

  Duration get _length => duration > Duration.zero
      ? duration
      : (currentTrack?.duration ?? Duration.zero);

  /// Beginn des Applauses am Ende (null = keiner).
  Duration? get outroApplauseStart {
    final o = currentAnalysis?.outroApplause;
    if (o == null || _length <= Duration.zero) return null;
    return _length - o;
  }

  /// Läuft gerade erkannter Applaus, den man überspringen kann?
  bool get inApplause {
    final a = currentAnalysis;
    if (a == null || !_loaded) return false;
    final intro = a.introApplause;
    if (intro != null && position < intro - const Duration(milliseconds: 500)) {
      return true;
    }
    final out = outroApplauseStart;
    return out != null &&
        position >= out &&
        position < _length - const Duration(milliseconds: 500);
  }

  /// Applaus überspringen: am Anfang zum Musikbeginn, am Ende zum nächsten Titel.
  Future<void> skipApplause() async {
    final a = currentAnalysis;
    if (a == null) return;
    _debug(
      'Applaus überspringen bei $position (Wiederholen: ${queue.repeat.name})',
    );
    final intro = a.introApplause;
    if (intro != null && position < intro) {
      await seek(intro);
      return;
    }
    final out = outroApplauseStart;
    if (out != null && position >= out) {
      final last =
          queue.repeat == QueueRepeat.off &&
          queue.index >= queue.items.length - 1;
      if (last) {
        await seek(_length - const Duration(milliseconds: 200));
      } else {
        await next();
      }
    }
  }

  String?
  _autoSkipped; // „Pfad|intro“ bzw. „Pfad|outro“: schon einmal übersprungen
  bool _wasInApplause = false;

  void _checkApplause() {
    final now = inApplause;
    if (now != _wasInApplause) {
      _wasInApplause = now;
      notifyListeners(); // Knopf ein-/ausblenden
    }
    if (!now || !settings.autoSkipApplause || !playing) return;
    final cur = queue.current;
    final which = position < _length ~/ 2 ? 'intro' : 'outro';
    final tag = '$cur|$which';
    // nur einmal je Titel – wer zurückspult, will den Applaus hören
    if (_autoSkipped == tag) return;
    _autoSkipped = tag;
    unawaited(skipApplause());
  }

  // ─── Überblenden ───────────────────────────────────────────────────────
  //
  // Kurz vor dem Ende startet ein zweiter Player den nächsten Titel und die
  // Lautstärken werden gegenläufig geblendet. Wechselt die Haupt-Playlist
  // dann (lückenlos) zum nächsten Titel, springt sie an die Stelle des
  // zweiten Players und übernimmt.

  Player? _aux;
  bool _fading = false;
  Timer? _fadeTimer;
  int _fadeToken = 0;

  bool get crossfading => _fading;

  bool _sameAlbum(String a, String b) {
    final ta = library.byPath(a), tb = library.byPath(b);
    if (ta == null || tb == null || ta.folder != tb.folder) return false;
    return ta.album != null && ta.album == tb.album;
  }

  void _checkCrossfade() {
    final secs = settings.crossfadeSec;
    if (secs <= 0 || _fading || !playing || sleepAfterTrack) return;
    if (duration <= Duration.zero) return;
    final remaining = duration - position;
    if (remaining > Duration(seconds: secs) ||
        remaining < const Duration(milliseconds: 800)) {
      return;
    }
    final q = queue;
    if (q.repeat == QueueRepeat.one) return;
    final n = q.nextIndex();
    final cur = q.current;
    if (n == null || cur == null || n == q.index) return;
    final next = q.items[n];
    if (isLong(cur) || isLong(next)) return;
    // CD: lückenlos wie die CD selbst (die Blende öffnet nur Dateien)
    if (isDiscPath(cur) || isDiscPath(next)) return;
    if (settings.crossfadeSkipAlbum && _sameAlbum(cur, next)) return;
    unawaited(_startCrossfade(next, remaining));
  }

  Future<Player> _auxPlayer() async {
    final existing = _aux;
    if (existing != null) return existing;
    final p = Player(
      configuration: const PlayerConfiguration(
        title: 'mync-blende',
        logLevel: MPVLogLevel.warn,
      ),
    );
    final native = p.platform;
    if (native is NativePlayer) {
      await native.setProperty('vid', 'no');
      await native.setProperty('audio-display', 'no');
      await native.setProperty('audio-client-name', 'mync');
      await native.setProperty('replaygain', settings.replayGain);
      final ao = Platform.environment['MYNC_MPV_AO'];
      if (ao != null && ao.isNotEmpty) await native.setProperty('ao', ao);
    }
    _aux = p;
    await _applyFiltersTo(p);
    return p;
  }

  Future<void> _startCrossfade(String next, Duration remaining) async {
    _fading = true;
    final token = ++_fadeToken;
    final aux = await _auxPlayer();
    await aux.setRate(speed);
    await aux.setVolume(0);
    await aux.open(Media(MusicFs.mediaUri(library.abs(next))), play: true);
    if (token != _fadeToken) return;
    final started = DateTime.now();
    final total = remaining.inMilliseconds / speed;
    _debug('Überblenden: $next über ${total.round()} ms');
    _fadeTimer?.cancel();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final x = (DateTime.now().difference(started).inMilliseconds / total)
          .clamp(0.0, 1.0);
      final v = settings.volume;
      // gleiche Leistung: cos/sin-Kurve
      unawaited(player.setVolume(v * cos(x * pi / 2)));
      unawaited(aux.setVolume(v * sin(x * pi / 2)));
      if (x >= 1) t.cancel();
    });
    notifyListeners();
  }

  /// Die Haupt-Playlist ist beim nächsten Titel: Position übernehmen.
  Future<void> _finishCrossfade() async {
    final aux = _aux;
    final token = _fadeToken;
    _fadeTimer?.cancel();
    if (aux == null) return;
    _switching = true;
    try {
      await player.setVolume(0);
      // warten, bis die neue Datei läuft
      try {
        await player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (token != _fadeToken) return;
      const lead = Duration(milliseconds: 120);
      final target = aux.state.position + lead;
      await player.seek(target);
      try {
        await player.stream.position
            .firstWhere((p) => p >= target - const Duration(milliseconds: 250))
            .timeout(const Duration(seconds: 1));
      } catch (_) {}
      if (token != _fadeToken) return;
      await player.setVolume(settings.volume);
      await aux.setVolume(0);
      await aux.stop();
      _debug('Überblenden fertig: Ziel $target, jetzt $position');
    } finally {
      _switching = false;
      if (token == _fadeToken) _fading = false;
      notifyListeners();
    }
  }

  /// Nutzeraktion während des Überblendens: abbrechen.
  void _cancelCrossfade() {
    if (!_fading) return;
    _fadeToken++;
    _fading = false;
    _switching = false;
    _fadeTimer?.cancel();
    final aux = _aux;
    if (aux != null) unawaited(aux.stop());
    unawaited(player.setVolume(settings.volume));
  }

  // ─── Sleeptimer ────────────────────────────────────────────────────────

  Timer? _sleepTimer;
  DateTime? sleepAt;

  /// „Nach diesem Titel anhalten“: (Warteschlange, Pfad); null = aus.
  (String, String)? _stopAfter;

  /// Hält nach dem laufenden Titel an?
  bool get sleepAfterTrack =>
      _stopAfter != null && _stopAfter == (queue.id, queue.current);

  /// Hält nach [path] (in der aktuellen Warteschlange) an?
  bool stopsAfter(String path) => _stopAfter == (queue.id, path);

  /// Nach [path] anhalten (null = Markierung entfernen).
  void setStopAfter(String? path) {
    _stopAfter = path == null ? null : (queue.id, path);
    notifyListeners();
  }

  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepAt = null;
    if (d != null) {
      sleepAt = DateTime.now().add(d);
      _sleepTimer = Timer(d, _fadeOutAndPause);
    }
    notifyListeners();
  }

  void setSleepAfterTrack(bool v) => setStopAfter(v ? queue.current : null);

  Future<void> _fadeOutAndPause() async {
    sleepAt = null;
    _sleepTimer = null;
    final start = settings.volume;
    const steps = 40;
    for (var i = 1; i <= steps; i++) {
      await player.setVolume(start * (1 - i / steps));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await player.pause();
    await player.setVolume(start);
    notifyListeners();
  }

  // ─── Statistik ─────────────────────────────────────────────────────────

  @override
  Future<void> dispose() async {
    _sleepTimer?.cancel();
    _cancelCrossfade();
    await _aux?.dispose();
    for (final s in _subs) {
      await s.cancel();
    }
    await saveNow();
    await player.dispose();
    super.dispose();
  }
}
