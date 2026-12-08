import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../log.dart';
import '../player/linux_volume.dart' show toolEnvironment;
import '../player/player_controller.dart';
import 'global_shortcuts.dart';
import 'cover_art.dart';
import 'now_playing.dart';

/// Schaltet das Fenster in einen kompakten Mini-Player (immer im
/// Vordergrund) und zurück. Nur unter Linux (GTK-Runner, Kanal
/// `mync/window`); unter Wayland entscheidet der Compositor, ob
/// „immer im Vordergrund“ befolgt wird.
///
/// Unter i3 wird das Fenster dafür erst schwebend gemacht: ein gekacheltes
/// Fenster behält seine Größe, und GTK wartet dann vergeblich auf die
/// Bestätigung der Größenänderung – bis dahin zeigt es kein neues Bild
/// mehr an (die Anzeige „friert ein“).
class CompactWindow extends ChangeNotifier {
  CompactWindow._();
  static final instance = CompactWindow._();
  static const _channel = MethodChannel('mync/window');

  bool get supported => Platform.isLinux;
  bool active = false;

  final _i3 = _I3Window(_channel);

  Future<void> toggle() => set(!active);

  Future<void> set(bool v) async {
    if (!supported || v == active) return;
    try {
      // i3: erst schweben lassen, dann befolgt i3 die Größe von GTK;
      // zurück erst die Größe, dann wieder kacheln
      if (v) await _i3.float();
      await _channel.invokeMethod<bool>('setMini', v);
      if (!v) await _i3.restore();
    } on MissingPluginException {
      return;
    }
    active = v;
    notifyListeners();
  }
}

/// Das mync-Fenster unter i3 (X11), gesteuert über `i3-msg`.
class _I3Window {
  _I3Window(this._channel);
  final MethodChannel _channel;

  int? _xid;

  /// Hat [float] das Fenster schwebend gemacht (war es vorher gekachelt)?
  bool _floated = false;

  static bool get _running {
    final env = Platform.environment;
    // sway setzt I3SOCK auch, läuft aber unter Wayland – dort gibt es
    // keine X11-Fensternummer, und es bleibt beim Weg über GTK
    return (env['I3SOCK'] ?? '').isNotEmpty ||
        (env['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase().contains('i3');
  }

  Future<int> _window() async =>
      _xid ??= await _channel.invokeMethod<int>('x11Window') ?? 0;

  /// Schwebend und auf allen Arbeitsflächen sichtbar machen.
  Future<void> float() async {
    _floated = false;
    if (!_running) return;
    final xid = await _window();
    if (xid == 0) return;
    final tree = await _msg(['-t', 'get_tree']);
    if (tree == null) return;
    final node = i3FindWindow(jsonDecode(tree), xid);
    if (node == null) return;
    final floating = '${node['floating']}'.endsWith('_on');
    if (await _msg(['[id=$xid] floating enable, sticky enable']) == null) {
      return;
    }
    _floated = !floating;
  }

  /// Wieder kacheln, wenn [float] es schwebend gemacht hat.
  Future<void> restore() async {
    if (!_running) return;
    final xid = await _window();
    if (xid == 0) return;
    await _msg([
      _floated
          ? '[id=$xid] sticky disable, floating disable'
          : '[id=$xid] sticky disable',
    ]);
    _floated = false;
  }

  static Future<String?> _msg(List<String> args) async {
    try {
      final r = await Process.run(
        'i3-msg',
        args,
        environment: toolEnvironment(),
        includeParentEnvironment: false,
      ).timeout(const Duration(seconds: 3));
      if (r.exitCode == 0) return r.stdout as String;
      logWarning('i3-msg ${args.join(' ')}: ${r.stderr}'.trim());
    } catch (e) {
      logWarning('i3-msg nicht ausgeführt: $e');
    }
    return null;
  }
}

/// Knoten des X11-Fensters [xid] im Baum von `i3-msg -t get_tree`.
Map<String, dynamic>? i3FindWindow(Object? node, int xid) {
  if (node is! Map<String, dynamic>) return null;
  if (node['window'] == xid) return node;
  for (final key in const ['nodes', 'floating_nodes']) {
    final children = node[key];
    if (children is! List) continue;
    for (final c in children) {
      final hit = i3FindWindow(c, xid);
      if (hit != null) return hit;
    }
  }
  return null;
}

/// Inhalt des Mini-Player-Fensters.
class CompactPlayerView extends StatelessWidget {
  const CompactPlayerView({super.key, required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          final t = player.currentTrack;
          return Column(
            children: [
              SizedBox(
                height: 4,
                child: PositionSlider(controller: player, compact: true),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 0),
                  child: Row(
                    children: [
                      CoverArt(track: t, size: 64),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t?.title ?? '–',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            if (t != null)
                              StreamBuilder<Duration>(
                                stream: player.player.stream.position,
                                builder: (context, _) {
                                  final ch = player.currentChapter;
                                  return Text(
                                    ch == null ? t.artist : ch.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall,
                                  );
                                },
                              ),
                            PositionText(controller: player),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Groß${keyHintFor('toggle_mini_player')}',
                        onPressed: CompactWindow.instance.toggle,
                        icon: const Icon(Icons.open_in_full),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Vorheriger',
                    onPressed: player.previous,
                    icon: const Icon(Icons.skip_previous),
                  ),
                  const SeekButton(forward: false),
                  IconButton.filled(
                    tooltip: 'Abspielen/Pause',
                    onPressed: player.queue.isEmpty ? null : player.playPause,
                    icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
                  ),
                  const SeekButton(forward: true),
                  IconButton(
                    tooltip: 'Nächster',
                    onPressed: player.next,
                    icon: const Icon(Icons.skip_next),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          );
        },
      ),
    );
  }
}
