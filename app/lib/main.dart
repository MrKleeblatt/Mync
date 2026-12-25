import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'cli.dart';
import 'keys/key_config.dart';
import 'library/library.dart';
import 'log.dart';
import 'player/android_media.dart';
import 'player/disc_info.dart';
import 'player/disc_watcher.dart';
import 'player/linux_volume.dart';
import 'player/mpris.dart';
import 'player/player_controller.dart';
import 'settings.dart';
import 'ui/global_shortcuts.dart';
import 'ui/home_shell.dart';
import 'ui/app_theme.dart';
import 'ui/compact_window.dart';
import 'ui/linux_desktop.dart';
import 'ui/linux_popover.dart';
import 'ui/pane.dart';
import 'ui/tray.dart';
import 'ui/scope.dart';
import 'sync/discovery.dart';
import 'sync/keep_alive.dart';
import 'sync/library_sync_host.dart';
import 'sync/sync_service.dart';
import 'ui/sync_page.dart';
import 'update/update_service.dart';
import 'core/music_fs.dart';

bool? _lastUpdateCheck;

/// Für kurze Hinweise ohne eigenen BuildContext (z. B. Systemlautstärke).
final messengerKey = GlobalKey<ScaffoldMessengerState>();

void _hint(String text) => messengerKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  captureLogs();
  logInfo('mync startet (${Platform.operatingSystem})');
  MediaKit.ensureInitialized();
  final settings = await AppSettings.load();
  MusicFs.tempDir = settings.cacheDir;
  final library = Library(settings);
  final player = PlayerController(settings, library);
  await library.load();
  await player.init();
  final mpris = Mpris(player);
  unawaited(mpris.start());
  // Linux: Trayicon (Esc versteckt das Fenster dorthin)
  final tray = Tray(player);
  if (Platform.isLinux) {
    Tray.instance = tray;
    unawaited(tray.start());
  }
  // Android: Mediensitzung (Benachrichtigung, Medienausgabe, Tasten)
  if (Platform.isAndroid) {
    unawaited(AndroidMedia.start(player));
    listenSystemVolume(player);
  }
  // Linux: Lautstärke des Standard-Ausgabegeräts (PipeWire/PulseAudio/ALSA)
  LinuxSystemVolume? systemVolume;
  if (Platform.isLinux) {
    await LinuxDesktop.detect();
    Popover.install(); // Kontextmenüs an der Maus öffnen
    systemVolume = LinuxSystemVolume((level) async {
      final wasPlaying = player.playing;
      await player.onSystemVolume(level);
      if (wasPlaying && !player.playing) {
        _hint('Pause, weil der Ton stummgeschaltet ist');
      }
    });
    unawaited(systemVolume.start());
  }
  if (settings.scanOnStart) unawaited(library.refresh());

  // Audio-CDs erkennen (Linux): eigener Reiter, Tracks fliegen beim
  // Auswerfen aus den Warteschlangen
  if (DiscWatcher.supported) {
    final discs = DiscWatcher.instance;
    discs.onRemoved = (device) => unawaited(player.onDiscRemoved(device));
    discs.start();
    // Namen und Cover von MusicBrainz (abschaltbar)
    DiscInfo.instance
      ..init(settings)
      ..addListener(() => library.coverVersion++);
  }
  // Kommandozeile: beim Start und von weiteren Starts (siehe cli.dart)
  void runCommandLine(List<String> a) {
    final cmd = parseCommandLine(a);
    if (cmd == null) return;
    logInfo('Kommandozeile: $cmd');
    switch (cmd) {
      case PlayDiscCommand(:final uri):
        unawaited(
          player.playDisc(uri).then((err) {
            if (err != null) _hint('Audio-CD: $err');
          }),
        );
    }
  }

  WindowControl.onCommandLine = runCommandLine;
  runCommandLine(args);

  // Sync mit gekoppelten Geräten im Heimnetz
  final sync = SyncService(
    dataDir: settings.dataDir,
    host: LibrarySyncHost(library, settings),
    deviceName: await localDeviceName(),
    // Abgleich auch bei gesperrtem Bildschirm / ohne Ruhezustand
    keepAlive: SyncKeepAlive(),
  );
  SyncScope.service = sync;
  await sync.init();
  if (settings.syncEnabled) unawaited(sync.startServer());

  // Teil-Updates über GitHub-Releases (nur Linux)
  final updates = UpdateService(settings, beforeRestart: player.endListening);
  UpdateService.instance = updates;
  await updates.auth.load();
  updates.start();
  settings.addListener(() {
    // Einstellung „Nach Updates suchen“ geändert → Zeitplan neu
    if (settings.updateCheck != _lastUpdateCheck) {
      _lastUpdateCheck = settings.updateCheck;
      updates.start();
    }
  });
  _lastUpdateCheck = settings.updateCheck;

  // Zustand beim Beenden sichern
  AppLifecycleListener(
    onExitRequested: () async {
      await player.endListening();
      await mpris.stop();
      await tray.stop();
      await systemVolume?.stop();
      return AppExitResponse.exit;
    },
    onPause: player.saveNow,
    onHide: player.saveNow,
  );

  // Tastenbelegung (keys.toml, wird bei Änderungen neu geladen)
  final keys = KeyConfig(KeyConfig.defaultFile(settings.dataDir));
  KeyConfig.instance = keys;
  await keys.load();
  keys.watch();

  runApp(MyncApp(settings: settings, library: library, player: player));
}

class MyncApp extends StatelessWidget {
  const MyncApp({
    super.key,
    required this.settings,
    required this.library,
    required this.player,
  });

  final AppSettings settings;
  final Library library;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'mync',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: messengerKey,
        // Menü-Modus der Tastenbelegung: ist ein Menü/Dialog offen?
        navigatorObservers: [ModalTracker.instance],
        // ein einziges Design: „Graphit“ – unter Linux an den Desktop angepasst
        theme: Platform.isLinux
            ? LinuxDesktop.current.theme()
            : graphiteTheme(amoled: true),
        themeMode: ThemeMode.dark,
        // MyncScope auch über dem Navigator: Overlays (z. B. die gezogene
        // Zeile beim Verschieben in der Warteschlange) liegen sonst außerhalb
        builder: (context, child) => MyncScope(
          settings: settings,
          library: library,
          player: player,
          child: GlobalShortcuts(
            player: player,
            config: KeyConfig.instance!,
            child: ListenableBuilder(
              listenable: CompactWindow.instance,
              builder: (context, _) {
                final compact = CompactWindow.instance.active;
                // Das große Fenster bleibt erhalten (Offstage), damit offene
                // Seiten und Zustände beim Zurückschalten noch da sind.
                return Stack(
                  // Offstage meldet 0×0 – die Größe kommt vom Fenster
                  fit: StackFit.expand,
                  children: [
                    Offstage(offstage: compact, child: child),
                    if (compact)
                      Positioned.fill(
                        child: Overlay(
                          initialEntries: [
                            OverlayEntry(
                              builder: (_) => MyncScope(
                                settings: settings,
                                library: library,
                                player: player,
                                // eigener Fokus, damit Tastenkürzel ankommen
                                child: Focus(
                                  autofocus: true,
                                  child: CompactPlayerView(player: player),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        home: MyncScope(
          settings: settings,
          library: library,
          player: player,
          child: const HomeShell(),
        ),
      ),
    );
  }
}
