import 'dart:io';
import 'dart:math' show min;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/mync_core.dart';
import '../library/library.dart';
import '../library/lrc.dart';
import '../library/track.dart';
import '../player/disc.dart';
import '../player/player_controller.dart';
import '../player/queue.dart';
import 'cover_art.dart';
import 'fog_background.dart';
import 'linux_desktop.dart';
import 'app_theme.dart';
import 'compact_window.dart';
import 'lrc_editor.dart';
import 'menu_sheet.dart';
import 'visualizer.dart';
import 'global_shortcuts.dart';
import 'scope.dart';
import 'sound_sheets.dart';
import 'track_actions.dart';
import '../core/music_fs.dart';

/// Spul-Knopf passend zur eingestellten Schrittweite.
class SeekButton extends StatelessWidget {
  const SeekButton({super.key, required this.forward, this.size});
  final bool forward;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final p = context.player;
    final step = context.settings.seekStep;
    final icon = forward
        ? switch (step) {
            5 => Icons.forward_5,
            10 => Icons.forward_10,
            30 => Icons.forward_30,
            _ => Icons.fast_forward,
          }
        : switch (step) {
            5 => Icons.replay_5,
            10 => Icons.replay_10,
            30 => Icons.replay_30,
            _ => Icons.fast_rewind,
          };
    return IconButton(
      iconSize: size,
      tooltip: forward
          ? '+$step s${keyHintFor('seek_forward')}'
          : '−$step s${keyHintFor('seek_backward')}',
      onPressed: p.queue.isEmpty ? null : () => p.skipBy(forward ? 1 : -1),
      icon: Icon(icon),
    );
  }
}

/// Öffnet den großen Wiedergabebildschirm (von unten eingeschoben).
void openNowPlaying(BuildContext context) => _pushNowPlaying(context);

/// Höhe der Reiter unten (Handy, samt Systemleiste), gesetzt von HomeShell;
/// 0, wenn es keine gibt (breites Fenster).
double bottomTabsHeight = 0;

/// Höhe der Wiedergabeleiste (Zeitleiste + Zeile), siehe [MiniPlayer].
const miniBarHeight = 6.0 + 24 + 60;

/// Abstand der Oberkante der Wiedergabeleiste vom unteren Rand – dort
/// beginnt der Wiedergabebildschirm beim Aufziehen (Handy). 0 = einfach von
/// unten einschieben (breites Fenster, keine Leiste).
double _sheetFrom(BuildContext context) {
  if (MediaQuery.sizeOf(context).width >= 720) return 0;
  if (MyncScope.of(context).player.barClosed) return 0;
  // Startseite: über den Reitern; Unterseiten (Album …): ganz unten
  final below = (ModalRoute.of(context)?.isFirst ?? true)
      ? bottomTabsHeight
      : MediaQuery.viewPaddingOf(context).bottom;
  return below + miniBarHeight;
}

/// Übergang Wiedergabeleiste ↔ Wiedergabebildschirm: Der Bildschirm wächst
/// aus der Leiste heraus (die Reiter darunter verschwinden erst nach und
/// nach), die Leiste blendet aus, der große Bildschirm ein, und das Cover
/// fliegt von der Leiste an seinen Platz.
class _SheetFrame extends StatefulWidget {
  const _SheetFrame({
    required this.from,
    required this.position,
    required this.scope,
    required this.child,
  });

  /// siehe [_sheetFrom]
  final double from;
  final Animation<double> position;
  final MyncScope scope;
  final Widget child;

  @override
  State<_SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<_SheetFrame> {
  final _origin = GlobalKey();

  /// Platz des großen Covers auf der Seite (von [_CoverSlot] gemeldet);
  /// anfangs der zuletzt gemeldete, damit das Cover beim Übergang von der
  /// Vorschau (Finger) zur echten Seite nicht kurz springt.
  late final ValueNotifier<Rect?> _cover = ValueNotifier<Rect?>(_lastCover)
    ..addListener(() => _lastCover = _cover.value ?? _lastCover);
  static Rect? _lastCover;

  @override
  void dispose() {
    _cover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.from <= 0) {
      return SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(widget.position),
        child: widget.child,
      );
    }
    final page = _SheetScope(
      origin: _origin,
      cover: _cover,
      position: widget.position,
      child: KeyedSubtree(key: _origin, child: widget.child),
    );
    final s = widget.scope;
    return LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight;
        return AnimatedBuilder(
          animation: widget.position,
          child: page,
          builder: (context, page) {
            final t = widget.position.value.clamp(0.0, 1.0);
            // Oberkante: von der Leiste bis ganz oben; Unterkante: von der
            // Unterkante der Leiste bis zum Rand (deckt die Reiter zu)
            final top = (h - widget.from) * (1 - t);
            final gap = (widget.from - miniBarHeight) * (1 - t);
            final showPage = const Interval(0.1, 0.55).transform(t);
            final showBar = 1 - const Interval(0, 0.3).transform(t);
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: top,
                  bottom: gap,
                  child: ClipRect(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(color: amoledBar),
                        ),
                        // Seite in voller Größe, nur der Ausschnitt ist zu sehen
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: h,
                          child: Opacity(opacity: showPage, child: page),
                        ),
                        if (showBar > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 0,
                            height: miniBarHeight,
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: showBar,
                                child: MyncScope(
                                  settings: s.settings,
                                  library: s.library,
                                  player: s.player,
                                  child: MiniPlayer(onOpen: () {}),
                                ),
                              ),
                            ),
                          ),
                        if (t < 1) _FlyingCover(t: t, target: _cover, scope: s),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Teilt der Seite mit, wo sie steckt und wie weit sie aufgezogen ist.
class _SheetScope extends InheritedWidget {
  const _SheetScope({
    required this.origin,
    required this.cover,
    required this.position,
    required super.child,
  });
  final GlobalKey origin;
  final ValueNotifier<Rect?> cover;
  final Animation<double> position;

  static _SheetScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SheetScope>();

  @override
  bool updateShouldNotify(_SheetScope old) =>
      origin != old.origin || cover != old.cover || position != old.position;
}

/// Platz des großen Covers: meldet seine Lage an den Übergang und bleibt
/// unsichtbar, solange das fliegende Cover unterwegs ist.
class _CoverSlot extends StatefulWidget {
  const _CoverSlot({required this.child});
  final Widget child;

  @override
  State<_CoverSlot> createState() => _CoverSlotState();
}

class _CoverSlotState extends State<_CoverSlot> {
  @override
  Widget build(BuildContext context) {
    final scope = _SheetScope.maybeOf(context);
    if (scope == null) return widget.child;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      final origin = scope.origin.currentContext?.findRenderObject();
      if (box is! RenderBox || origin is! RenderBox) return;
      if (!box.attached || !origin.attached || !box.hasSize) return;
      final at = box.localToGlobal(Offset.zero, ancestor: origin);
      scope.cover.value = at & box.size;
    });
    return AnimatedBuilder(
      animation: scope.position,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: scope.position.value >= 1 || scope.cover.value == null ? 1 : 0,
        child: child,
      ),
    );
  }
}

/// Das Cover auf dem Weg zwischen Leiste und großem Bildschirm.
class _FlyingCover extends StatelessWidget {
  const _FlyingCover({
    required this.t,
    required this.target,
    required this.scope,
  });
  final double t;
  final ValueNotifier<Rect?> target;
  final MyncScope scope;

  /// Cover in der Wiedergabeleiste (vgl. MiniPlayer: 12 vom Rand, 44 groß,
  /// mittig in der 60 hohen Zeile unter der Zeitleiste).
  static const _start = Rect.fromLTWH(12, 6 + 24 + 8, 44, 44);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Rect?>(
    valueListenable: target,
    builder: (context, end, _) {
      final track = scope.player.currentTrack;
      if (end == null || track == null) return const SizedBox.shrink();
      final r = Rect.lerp(_start, end, Curves.easeInOutCubic.transform(t))!;
      return Positioned.fromRect(
        rect: r,
        child: IgnorePointer(
          // in Endgröße laden und nur skalieren (kein Neuladen je Bild)
          child: FittedBox(
            fit: BoxFit.fill,
            child: MyncScope(
              settings: scope.settings,
              library: scope.library,
              player: scope.player,
              child: CoverArt(
                track: track,
                size: end.width,
                radius: 0,
                whole: scope.settings.coverFit == 'whole',
              ),
            ),
          ),
        ),
      );
    },
  );
}

_NowPlayingRoute _pushNowPlaying(BuildContext context) {
  // Sonst landet der Fokus beim Schließen wieder im Suchfeld und die
  // Tastatur geht von selbst auf.
  unfocusTextInput();
  final s = MyncScope.of(context);
  final route = _NowPlayingRoute(
    from: _sheetFrom(context),
    scope: s,
    (_) => MyncScope(
      settings: s.settings,
      library: s.library,
      player: s.player,
      child: const NowPlayingPage(),
    ),
  );
  Navigator.of(context).push(route);
  return route;
}

/// Nimmt einem Textfeld den Fokus (Cursor weg, Tastatur zu).
void unfocusTextInput() {
  final f = FocusManager.instance.primaryFocus;
  if (f?.context?.findAncestorWidgetOfExactType<EditableText>() != null ||
      f?.context?.widget is EditableText) {
    f!.unfocus();
  }
}

/// Route des Wiedergabebildschirms; lässt sich mit dem Finger hochziehen
/// (aus der Wiedergabeleiste) und wieder herunterwischen.
class _NowPlayingRoute extends PageRoute<void> {
  _NowPlayingRoute(this.builder, {this.from = 0, required this.scope});
  final WidgetBuilder builder;

  /// siehe [_sheetFrom]
  final double from;
  final MyncScope scope;

  /// Beim Übergang aus der Leiste bleibt die Seite darunter sichtbar.
  @override
  bool get opaque => from <= 0;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  AnimationController get sheet => controller!;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Beim Ziehen folgt die Seite genau dem Finger (ohne Kurve).
    final dragging = navigator?.userGestureInProgress ?? false;
    return _SheetFrame(
      from: from,
      scope: scope,
      position: dragging
          ? animation
          : CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      child: child,
    );
  }
}

/// Bleibt der Wiedergabebildschirm nach dem Loslassen bei [value] (0 = zu,
/// 1 = offen) und Geschwindigkeit [vy] (Pixel/s, nach unten positiv) offen?
/// Ein kurzer Wisch reicht: Schon ein Viertel des Wegs (oder ein Schwung in
/// die Richtung) zieht die Seite ganz auf bzw. zu.
bool sheetShouldOpen(double value, double vy, {required bool opening}) =>
    vy.abs() >= 300
    ? vy < 0
    : opening
    ? value > 0.25
    : value > 0.75;

/// Eine laufende Wischgeste, die den Wiedergabebildschirm auf- bzw. zuzieht.
class _SheetDrag {
  _SheetDrag(this.route, this.height, {required this.opening})
    : nav = route.navigator! {
    nav.didStartUserGesture();
  }

  /// Aus der Wiedergabeleiste aufziehen (sonst: zuziehen).
  final bool opening;
  final _NowPlayingRoute route;
  final NavigatorState nav;
  final double height;
  AnimationController get _c => route.sheet;

  /// [dy]: Fingerbewegung nach unten in Pixeln (nach oben negativ).
  void update(double dy) => _c.value -= dy / height;

  /// [vy]: Geschwindigkeit beim Loslassen (Pixel/s, nach unten positiv).
  void end(double vy) {
    final open = sheetShouldOpen(_c.value, vy, opening: opening);
    if (open) {
      final ms = (300 * (1 - _c.value)).round().clamp(1, 300);
      _c.animateTo(
        1,
        duration: Duration(milliseconds: ms),
        curve: Curves.easeOut,
      );
    } else if (route.isCurrent) {
      nav.pop();
    } else if (route.isActive) {
      nav.removeRoute(route);
    }
    if (_c.isAnimating) {
      late final AnimationStatusListener l;
      l = (status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          _c.removeStatusListener(l);
          nav.didStopUserGesture();
        }
      };
      _c.addStatusListener(l);
    } else {
      nav.didStopUserGesture();
    }
  }
}

/// Wiedergabeleiste für Unterseiten (Album, Künstler, Playlist).
class PageMiniPlayer extends StatelessWidget {
  const PageMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: MiniPlayer(onOpen: () => openNowPlaying(context)),
  );
}

/// Schmale Wiedergabeleiste am unteren Rand. Antippen oder Hochziehen
/// öffnet den Wiedergabebildschirm, seitlich Wegwischen schließt sie.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with SingleTickerProviderStateMixin {
  // Hochziehen: Solange der Finger zieht, folgt eine Vorschau des
  // Wiedergabebildschirms im Overlay. Die echte Seite wird erst beim
  // Loslassen geöffnet – der Navigator bricht beim Öffnen einer Seite alle
  // laufenden Berührungen ab, die Geste wäre sonst sofort zu Ende.
  late final _peek = AnimationController(vsync: this);
  OverlayEntry? _entry;
  double _height = 1;

  void _dragStart(DragStartDetails _) {
    if (context.player.currentTrack == null || _entry != null) return;
    unfocusTextInput();
    final from = _sheetFrom(context);
    _height = MediaQuery.sizeOf(context).height - from;
    _peek.value = 0;
    final s = MyncScope.of(context);
    final entry = OverlayEntry(
      builder: (_) => _SheetFrame(
        from: from,
        scope: s,
        position: _peek,
        child: IgnorePointer(
          child: MyncScope(
            settings: s.settings,
            library: s.library,
            player: s.player,
            child: const NowPlayingPage(),
          ),
        ),
      ),
    );
    _entry = entry;
    Overlay.of(context).insert(entry);
  }

  void _dragUpdate(DragUpdateDetails e) {
    if (_entry != null) _peek.value -= e.delta.dy / _height;
  }

  void _dragEnd(DragEndDetails e) => _release(e.velocity.pixelsPerSecond.dy);

  void _dragCancel() => _release(1000); // abgebrochen: wieder zu

  Future<void> _release(double vy) async {
    final entry = _entry;
    if (entry == null) return;
    if (sheetShouldOpen(_peek.value, vy, opening: true) && mounted) {
      // echte Seite an derselben Stelle übernehmen und fertig aufziehen
      final route = _pushNowPlaying(context);
      route.sheet.value = _peek.value;
      _SheetDrag(route, _height, opening: true).end(-1000);
      WidgetsBinding.instance.addPostFrameCallback((_) => _removeEntry(entry));
    } else {
      final ms = (300 * _peek.value).round().clamp(1, 300);
      await _peek.animateTo(
        0,
        duration: Duration(milliseconds: ms),
        curve: Curves.easeOut,
      );
      _removeEntry(entry);
    }
  }

  void _removeEntry(OverlayEntry entry) {
    entry.remove();
    entry.dispose();
    if (_entry == entry) _entry = null;
  }

  @override
  void dispose() {
    final e = _entry;
    if (e != null) _removeEntry(e);
    _peek.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        if (player.barClosed) return const SizedBox.shrink();
        // seitlich wegwischen schließt die Leiste (wie die Benachrichtigung)
        return Dismissible(
          key: ValueKey('mini-${player.barClosings}'),
          direction: player.currentTrack == null
              ? DismissDirection.none
              : DismissDirection.horizontal,
          onDismissed: (_) => player.closeBar(),
          child: GestureDetector(
            onVerticalDragStart: _dragStart,
            onVerticalDragUpdate: _dragUpdate,
            onVerticalDragEnd: _dragEnd,
            onVerticalDragCancel: _dragCancel,
            child: _buildBar(context),
          ),
        );
      },
    );
  }

  Widget _buildBar(BuildContext context) {
    final onOpen = widget.onOpen;
    final player = context.player;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final t = player.currentTrack;
        final wide = MediaQuery.sizeOf(context).width >= 720;
        final info = Row(
          children: [
            CoverArt(track: t, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    player.book?.title ?? t?.title ?? '–',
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
                          ch == null
                              ? t.artist
                              : '${player.book?.author ?? t.artist} · ${ch.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        );
        final controls = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Vorheriger${keyHintFor('prev_track')}',
              onPressed: player.previous,
              icon: const Icon(Icons.skip_previous),
            ),
            if (wide) const SeekButton(forward: false),
            // Android: schlichtes Symbol wie bei nativen Playern
            if (Platform.isLinux)
              IconButton.filled(
                tooltip: 'Play/Pause${keyHintFor('play_pause')}',
                onPressed: player.queue.isEmpty ? null : player.playPause,
                icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
              )
            else
              IconButton(
                iconSize: 36,
                tooltip: 'Play/Pause${keyHintFor('play_pause')}',
                onPressed: player.queue.isEmpty ? null : player.playPause,
                icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
              ),
            if (wide) const SeekButton(forward: true),
            IconButton(
              tooltip: 'Nächster${keyHintFor('next_track')}',
              onPressed: player.next,
              icon: const Icon(Icons.skip_next),
            ),
          ],
        );
        final Widget row;
        if (wide) {
          row = Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: 16),
                    controls,
                    const SizedBox(width: 16),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (player.inApplause)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: SkipApplauseButton(
                                player: player,
                                compact: true,
                              ),
                            ),
                          PositionText(controller: player),
                          const SizedBox(width: 8),
                          _RepeatButton(player: player),
                          SizedBox(
                            width: 120,
                            child: _VolumeSlider(player: player),
                          ),
                          if (CompactWindow.instance.supported)
                            IconButton(
                              tooltip:
                                  'Mini-Player${keyHintFor('toggle_mini_player')}',
                              onPressed: CompactWindow.instance.toggle,
                              icon: const Icon(Icons.picture_in_picture_alt),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        } else {
          row = Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(child: info),
                if (player.inApplause)
                  IconButton(
                    tooltip: 'Applaus überspringen',
                    onPressed: player.skipApplause,
                    icon: const Icon(Icons.sign_language),
                  ),
                controls,
              ],
            ),
          );
        }
        return Material(
          // Linux: getönt wie die Seitenleiste, mit feiner Kante oben
          color: Platform.isLinux
              ? Colors.black.withValues(alpha: 0.22)
              : amoledBar,
          shape: Platform.isLinux
              ? Border(top: BorderSide(color: theme.dividerColor))
              : null,
          child: InkWell(
            onTap: t == null ? null : onOpen,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: wide ? 1132 : double.infinity,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        wide ? 24 : 0,
                        6,
                        wide ? 24 : 0,
                        0,
                      ),
                      child: SizedBox(
                        height: 24,
                        child: PositionSlider(
                          controller: player,
                          compact: true,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 60, child: row),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// „Applaus überspringen“ (erscheint nur, während erkannter Applaus läuft).
class SkipApplauseButton extends StatelessWidget {
  const SkipApplauseButton({
    super.key,
    required this.player,
    this.compact = false,
  });
  final PlayerController player;

  /// Kurze Beschriftung (für die Wiedergabeleiste).
  final bool compact;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Applaus überspringen',
    child: FilledButton.tonalIcon(
      onPressed: player.skipApplause,
      icon: const Icon(Icons.sign_language, size: 18),
      label: Text(compact ? 'Applaus' : 'Applaus überspringen'),
    ),
  );
}

/// Fortschrittsbalken mit eigener Aktualisierung (ohne den ganzen Baum neu zu bauen).
class PositionSlider extends StatefulWidget {
  const PositionSlider({
    super.key,
    required this.controller,
    this.compact = false,
  });
  final PlayerController controller;
  final bool compact;

  @override
  State<PositionSlider> createState() => _PositionSliderState();
}

/// Zeichnet kurze senkrechte Striche an den Kapitelanfängen.
class _ChapterTicks extends CustomPainter {
  _ChapterTicks(this.fractions, this.color);
  final List<double> fractions;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    for (final f in fractions) {
      final x = size.width * f.clamp(0.0, 1.0);
      canvas.drawLine(Offset(x, mid - 9), Offset(x, mid - 5), paint);
    }
  }

  @override
  bool shouldRepaint(_ChapterTicks old) =>
      old.fractions != fractions || old.color != color;
}

class _PositionSliderState extends State<PositionSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return StreamBuilder<Duration>(
      stream: c.player.stream.position,
      builder: (context, _) {
        // groß: Zeitleiste (im Hörbuch das ganze Buch); klein: der Titel
        final full = !widget.compact;
        final dur = full
            ? c.timelineDuration
            : c.duration > Duration.zero
            ? c.duration
            : (c.currentTrack?.duration ?? Duration.zero);
        final max = dur.inMilliseconds.toDouble();
        final now = full ? c.timelinePosition : c.position;
        final pos = (_drag ?? now.inMilliseconds.toDouble()).clamp(
          0.0,
          max <= 0 ? 0.0 : max,
        );
        if (widget.compact) {
          // Streifen mit Visualisierung, unten eine dünne Fortschrittslinie;
          // Antippen springt an die Stelle
          return LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              // onTapUp statt onTapDown: Ein Wisch nach oben, der hier
              // beginnt, soll den Wiedergabebildschirm öffnen und nicht
              // vorher schon spulen
              onTapUp: max <= 0
                  ? null
                  : (d) => c.seek(
                      Duration(
                        milliseconds:
                            (max *
                                    (d.localPosition.dx / box.maxWidth).clamp(
                                      0.0,
                                      1.0,
                                    ))
                                .round(),
                      ),
                    ),
              child: Stack(
                children: [
                  Positioned.fill(
                    bottom: 3,
                    child: TrackVisualizer(
                      controller: c,
                      height: box.maxHeight - 3,
                      barWidth: 2,
                      mirrored: false,
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(
                      value: max <= 0 ? 0 : pos / max,
                      minHeight: 3,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final starts = [
          for (final ch in c.chapters.chapters)
            if (ch.start > Duration.zero && max > 0)
              ch.start.inMilliseconds / max,
        ];
        return Column(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                // Visualisierung hinter der Leiste (rein dekorativ; im
                // Hörbuch passt die Wellenform einer Datei nicht zur
                // Zeitleiste des ganzen Buchs)
                if (c.book == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: TrackVisualizer(controller: c, height: 64),
                  )
                else
                  const SizedBox(height: 64),
                // Kapitelanfänge als kleine Striche über der Leiste
                if (starts.isNotEmpty)
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: CustomPaint(
                        painter: _ChapterTicks(
                          starts,
                          Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                Slider(
                  value: pos,
                  max: max <= 0 ? 1 : max,
                  onChanged: max <= 0 ? null : (v) => setState(() => _drag = v),
                  onChangeEnd: (v) async {
                    await c.seekTimeline(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Text(formatDuration(Duration(milliseconds: pos.round()))),
                  const Spacer(),
                  Text(formatDuration(dur)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class PositionText extends StatelessWidget {
  const PositionText({super.key, required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: controller.player.stream.position,
      builder: (context, _) {
        return Text(
          '${formatDuration(controller.timelinePosition)} / '
          '${formatDuration(controller.timelineDuration)}',
          // Linux: Festbreitenschrift des Systems, damit nichts zappelt
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontFamily: Platform.isLinux ? LinuxDesktop.current.mono : null,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

class _RepeatButton extends StatelessWidget {
  const _RepeatButton({required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final mode = player.queue.repeat;
    final (icon, tip) = switch (mode) {
      QueueRepeat.off => (Icons.repeat, 'Wiederholen: aus'),
      QueueRepeat.all => (Icons.repeat_on, 'Wiederholen: alle'),
      QueueRepeat.one => (Icons.repeat_one_on, 'Wiederholen: Titel'),
    };
    return IconButton(
      tooltip: tip,
      onPressed: player.cycleRepeat,
      icon: Icon(icon),
    );
  }
}

class _VolumeSlider extends StatelessWidget {
  const _VolumeSlider({required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(player.volume == 0 ? Icons.volume_off : Icons.volume_up, size: 20),
        Expanded(
          child: Slider(
            value: player.volume,
            max: 100,
            onChanged: player.setVolume,
          ),
        ),
      ],
    );
  }
}

// ─── Großer Wiedergabebildschirm ────────────────────────────────────────

class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  /// Was anstelle des Covers gezeigt wird.
  _Panel _panel = _Panel.cover;

  /// Cover und Liedtext als zwei Seiten nebeneinander: seitlich wischen
  /// blättert (folgt dem Finger), Knopf/Antippen des Covers ebenso.
  final _pages = PageController();

  /// Für welchen Titel der Liedtext aufgeschlagen wurde: Wechselt der
  /// Titel zu einem ohne Liedtext, geht es zurück zum Bild (sonst bliebe
  /// „Keine Lyrics“ stehen). Bewusst geöffnet (zum Anlegen) bleibt er offen.
  String? _lyricsFor;

  void _show(_Panel p) {
    if (p == _Panel.lyrics) _lyricsFor = context.player.currentTrack?.path;
    setState(() => _panel = p);
    if (_pages.hasClients) {
      _pages.animateToPage(
        p.index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Herunterwischen zum Schließen.
  _SheetDrag? _drag;

  void _dragBy(double dy) {
    if (_drag == null) {
      final route = ModalRoute.of(context);
      if (route is! _NowPlayingRoute || !route.isCurrent) return;
      _drag = _SheetDrag(
        route,
        MediaQuery.sizeOf(context).height - route.from,
        opening: false,
      );
    }
    _drag!.update(dy);
  }

  void _dragEnd(double vy) {
    _drag?.end(vy);
    _drag = null;
  }

  /// Ist der Inhalt scrollbar, zieht Überscrollen am oberen Rand die Seite.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _dragBy(-n.overscroll);
    } else if (n is ScrollEndNotification && _drag != null) {
      _dragEnd(n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final player = context.player;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final t = player.currentTrack;
        final book = player.book;
        final size = MediaQuery.sizeOf(context);
        final wide = size.width >= 900;
        // Handy: so groß, dass alles ohne Scrollen passt
        final coverSize =
            (wide
                    ? size.height * 0.5
                    : min(size.width * 0.75, size.height - 500))
                .clamp(160.0, 460.0);
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              book?.title ?? t?.title ?? '–',
              style: theme.textTheme.headlineSmall,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              book?.author ?? (t == null ? '' : t.artist),
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (book != null)
              Text(
                'Hörbuch · ${book.files.length} Kapitel · '
                '${formatDuration(book.total)}',
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              )
            else if (t?.album != null)
              Text(
                t!.album!,
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            if (!player.chapters.isEmpty)
              StreamBuilder<Duration>(
                stream: player.player.stream.position,
                builder: (context, _) {
                  final i = player.chapterIndex;
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip:
                              'Vorheriges Kapitel${keyHintFor('prev_chapter')}',
                          onPressed: player.previousChapter,
                          icon: const Icon(Icons.keyboard_double_arrow_left),
                        ),
                        Flexible(
                          child: TextButton(
                            onPressed: () => showChapterSheet(context),
                            child: Text(
                              i < 0
                                  ? '${player.chapters.length} Kapitel'
                                  : '${i + 1}/${player.chapters.length} · ${player.chapters.chapters[i].title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip:
                              'Nächstes Kapitel${keyHintFor('next_chapter')}',
                          onPressed: player.nextChapter,
                          icon: const Icon(Icons.keyboard_double_arrow_right),
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SizedBox(height: 16),
            PositionSlider(controller: player),
            // Platz fest reservieren, damit nichts springt
            SizedBox(
              height: 44,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: player.inApplause
                    ? SkipApplauseButton(player: player)
                    : const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 8),
            // Passt sich der Breite an: auf dem Handy werden alle Knöpfe
            // gleichmäßig kleiner, statt über den Rand zu ragen
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Warteschlange mischen',
                      onPressed: player.shuffleQueue,
                      icon: const Icon(Icons.shuffle),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      iconSize: 36,
                      tooltip: 'Vorheriger Titel',
                      onPressed: player.previous,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    const SeekButton(forward: false, size: 30),
                    const SizedBox(width: 4),
                    if (Platform.isLinux)
                      IconButton.filled(
                        iconSize: 48,
                        onPressed: player.queue.isEmpty
                            ? null
                            : player.playPause,
                        icon: Icon(
                          player.playing ? Icons.pause : Icons.play_arrow,
                        ),
                      )
                    else
                      // Android: großes schlichtes Symbol (wie Musicolet)
                      IconButton(
                        iconSize: 64,
                        onPressed: player.queue.isEmpty
                            ? null
                            : player.playPause,
                        icon: Icon(
                          player.playing ? Icons.pause : Icons.play_arrow,
                        ),
                      ),
                    const SizedBox(width: 4),
                    const SeekButton(forward: true, size: 30),
                    IconButton(
                      iconSize: 36,
                      tooltip: 'Nächster Titel',
                      onPressed: player.next,
                      icon: const Icon(Icons.skip_next),
                    ),
                    const SizedBox(width: 8),
                    _RepeatButton(player: player),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 4,
              children: [
                // Audio-CD: keine Datei, also weder Lyrics noch Tags
                if (!isDiscPath(t?.path))
                  IconButton(
                    tooltip: 'Lyrics',
                    isSelected: _panel == _Panel.lyrics,
                    onPressed: () => _show(
                      _panel == _Panel.lyrics ? _Panel.cover : _Panel.lyrics,
                    ),
                    icon: const Icon(Icons.lyrics_outlined),
                    selectedIcon: const Icon(Icons.lyrics),
                  ),
                if (!player.chapters.isEmpty)
                  IconButton(
                    tooltip: 'Kapitel',
                    onPressed: () => showChapterSheet(context),
                    icon: const Icon(Icons.list_alt),
                  ),
                IconButton(
                  tooltip: 'Klang',
                  onPressed: () => showSoundSheet(context),
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Geschwindigkeit',
                  onPressed: () => showSpeedDialog(context),
                  icon: const Icon(Icons.speed),
                ),
                IconButton(
                  tooltip: 'Sleeptimer',
                  onPressed: () => showSleepTimer(context),
                  icon: Icon(
                    player.sleepAt != null || player.sleepAfterTrack
                        ? Icons.timer
                        : Icons.timer_outlined,
                  ),
                ),
                if (t != null && !isDiscPath(t.path))
                  Builder(
                    builder: (c) => IconButton(
                      tooltip: 'Mehr',
                      onPressed: () => showTrackMenu(c, [t]),
                      icon: const Icon(Icons.more_vert),
                    ),
                  ),
              ],
            ),
            if (wide)
              SizedBox(width: 360, child: _VolumeSlider(player: player)),
          ],
        );
        // Antippen des Bildes zeigt den Liedtext (nur, wenn es welchen gibt)
        Widget coverOf({required bool lyrics}) => GestureDetector(
          onTap: lyrics ? () => _show(_Panel.lyrics) : null,
          child: _CoverSlot(
            child: CoverArt(
              track: t,
              size: coverSize,
              radius: Platform.isLinux ? 16 : 0,
              whole: context.settings.coverFit == 'whole',
            ),
          ),
        );
        // Liedtext: Antippen einer Zeile springt im Lied; seitlich wischen
        // blättert zwischen Bild und Text – nur, wenn es Liedtext gibt (der
        // Knopf unten öffnet ihn trotzdem, etwa zum Anlegen)
        final art = SizedBox(
          width: wide ? coverSize * 1.2 : size.width - 48,
          height: coverSize,
          child: t == null
              ? Center(child: coverOf(lyrics: false))
              // neu nachsehen, wenn sich Liedtexte ändern (Editor)
              : ListenableBuilder(
                  listenable: context.library,
                  builder: (context, _) => FutureBuilder<Lyrics?>(
                    future: loadLyrics(context.library, t),
                    builder: (context, snap) {
                      // erst nach dem Laden entscheiden – sonst gälte kurz
                      // noch das Ergebnis des vorigen Titels
                      final ready =
                          snap.connectionState == ConnectionState.done;
                      final has = ready && snap.data != null;
                      if (ready &&
                          !has &&
                          _panel == _Panel.lyrics &&
                          _lyricsFor != t.path) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted || _panel != _Panel.lyrics) return;
                          setState(() => _panel = _Panel.cover);
                          if (_pages.hasClients) _pages.jumpToPage(0);
                        });
                      }
                      return PageView(
                        controller: _pages,
                        // ohne Liedtext nicht umblättern – außer zurück
                        physics: has || _panel == _Panel.lyrics
                            ? null
                            : const NeverScrollableScrollPhysics(),
                        onPageChanged: (i) => setState(() {
                          _panel = _Panel.values[i];
                          if (_panel == _Panel.lyrics) _lyricsFor = t.path;
                        }),
                        children: [
                          Center(
                            child: _LyricsPeek(
                              show: has,
                              pages: _pages,
                              radius: Platform.isLinux ? 16 : 2,
                              child: coverOf(lyrics: has),
                            ),
                          ),
                          LyricsView(track: t, controller: player),
                        ],
                      );
                    },
                  ),
                ),
        );
        // Linux: ruhiger Nebel hinter dem Wiedergabebildschirm
        return FogBackground(
          strength: 1.3,
          // Zurück (Handy-Taste, Esc) zeigt erst wieder das Bild, dann
          // schließt es den Bildschirm
          child: PopScope(
            canPop: _panel == _Panel.cover,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _show(_Panel.cover);
            },
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    Navigator.maybePop(context),
              },
              child: Focus(
                autofocus: true,
                child: GestureDetector(
                  onVerticalDragUpdate: (e) => _dragBy(e.delta.dy),
                  onVerticalDragEnd: (e) =>
                      _dragEnd(e.velocity.pixelsPerSecond.dy),
                  onVerticalDragCancel: () => _dragEnd(-1000),
                  child: _withBackdrop(
                    t,
                    Scaffold(
                      backgroundColor: Platform.isLinux
                          ? null
                          : Colors.transparent,
                      appBar: AppBar(
                        backgroundColor: Platform.isLinux
                            ? null
                            : Colors.transparent,
                        leading: IconButton(
                          tooltip: 'Schließen${keyHintFor('escape')}',
                          icon: const Icon(Icons.expand_more),
                          onPressed: () => Navigator.pop(context),
                        ),
                        title: Text(
                          player.queue.name,
                          style: theme.textTheme.titleSmall,
                        ),
                        centerTitle: true,
                      ),
                      body: Center(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onScroll,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: wide
                                ? Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      art,
                                      const SizedBox(width: 48),
                                      SizedBox(width: 460, child: controls),
                                    ],
                                  )
                                : Column(
                                    children: [
                                      art,
                                      const SizedBox(height: 24),
                                      controls,
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _Panel { cover, lyrics }

/// Gibt es Liedtext, schauen rechts hinter dem Cover zwei Blätter hervor –
/// als läge der Text dahinter; beim Umblättern verschwinden sie.
class _LyricsPeek extends StatelessWidget {
  const _LyricsPeek({
    required this.show,
    required this.pages,
    required this.radius,
    required this.child,
  });
  final bool show;
  final PageController pages;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!show) return child;
    return AnimatedBuilder(
      animation: pages,
      child: child,
      builder: (context, child) {
        final page = pages.hasClients && pages.position.haveDimensions
            ? pages.page ?? 0
            : 0.0;
        final o = (1 - page).clamp(0.0, 1.0);
        Widget sheet(double out, double inset, double alpha) => Positioned(
          top: inset,
          bottom: inset,
          right: -out * o,
          left: out * o,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: alpha * o),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12 * o),
              ),
            ),
          ),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [sheet(20, 18, 0.06), sheet(10, 9, 0.12), child!],
        );
      },
    );
  }
}

/// Android: das Cover stark verwischt und abgedunkelt hinter dem
/// Wiedergabebildschirm (wie Musicolet) – unter Linux bleibt der Nebel.
Widget _withBackdrop(Track? t, Widget child) {
  if (Platform.isLinux) return child;
  return Stack(
    fit: StackFit.expand,
    children: [
      _CoverBackdrop(track: t),
      child,
    ],
  );
}

class _CoverBackdrop extends StatefulWidget {
  const _CoverBackdrop({required this.track});
  final Track? track;

  @override
  State<_CoverBackdrop> createState() => _CoverBackdropState();
}

class _CoverBackdropState extends State<_CoverBackdrop> {
  Future<String?>? _future;
  String? _forPath;

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    if (_future == null || t?.path != _forPath) {
      _forPath = t?.path;
      _future = t == null ? Future.value(null) : cachedCoverFor(context, t);
    }
    return FutureBuilder<String?>(
      future: _future,
      // schon bekannt: sofort zeigen (sonst kurz schwarz beim Loslassen)
      initialData: coverCache[t?.path],
      builder: (context, snap) {
        final path = snap.data;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 400),
          child: KeyedSubtree(
            key: ValueKey(path),
            child: path == null
                ? const ColoredBox(color: Colors.black)
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: Colors.black),
                      // abschneiden: die Unschärfe reicht sonst über den
                      // Rand hinaus (heller Streifen beim Aufziehen)
                      ClipRect(
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: 40,
                            sigmaY: 40,
                            tileMode: TileMode.mirror,
                          ),
                          // klein laden: wird ohnehin verwischt
                          child: Image.file(
                            File(path),
                            fit: BoxFit.cover,
                            cacheWidth: 96,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      // abdunkeln, damit weiße Schrift und Knöpfe lesbar bleiben
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x99000000),
                              Color(0x8C000000),
                              Color(0xB3000000),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// Kapitel-Menü: oben das laufende Kapitel mit eigener Zeitleiste (spulen
/// innerhalb des Kapitels, auch bei stundenlangen Aufnahmen fein genug),
/// darunter alle Kapitel. Antippen springt hin, das Menü bleibt offen;
/// Zurück oder Herunterwischen schließt es.
Future<void> showChapterSheet(BuildContext context) {
  final player = context.player;
  return showMenuSheet<void>(
    context,
    title: 'Kapitel',
    subtitle: '${player.chapters.length} Kapitel',
    icon: Icons.list_alt,
    width: 420,
    builder: (_) => _ChapterSheet(controller: player),
  );
}

class _ChapterSheet extends StatefulWidget {
  const _ChapterSheet({required this.controller});
  final PlayerController controller;

  @override
  State<_ChapterSheet> createState() => _ChapterSheetState();
}

class _ChapterSheetState extends State<_ChapterSheet> {
  static const _rowHeight = 52.0;
  late final ScrollController _scroll;

  /// Position im Kapitel während des Ziehens.
  double? _drag;

  @override
  void initState() {
    super.initState();
    // laufendes Kapitel als zweite Zeile sichtbar
    final i = widget.controller.chapterIndex;
    _scroll = ScrollController(
      initialScrollOffset: ((i - 1) * _rowHeight).clamp(0, double.infinity),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Anfang und Ende des Kapitels [i] (-1: vor dem ersten Kapitel).
  (Duration, Duration) _range(int i) {
    final c = widget.controller;
    final list = c.chapters.chapters;
    final dur = c.timelineDuration;
    if (i < 0) return (Duration.zero, list.first.start);
    final ch = list[i];
    final end = ch.end ?? (i + 1 < list.length ? list[i + 1].start : dur);
    return (ch.start, end < ch.start ? ch.start : end);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    final list = c.chapters;
    return StreamBuilder<Duration>(
      stream: c.player.stream.position,
      builder: (context, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        final cur = c.chapterIndex;
        final (start, end) = _range(cur);
        final len = (end - start).inMilliseconds.toDouble();
        final at =
            (_drag ?? (c.timelinePosition - start).inMilliseconds.toDouble())
                .clamp(0.0, len <= 0 ? 0.0 : len);
        final title = cur < 0
            ? 'Vor dem ersten Kapitel'
            : '${cur + 1}/${list.length} · ${list.chapters[cur].title}';
        final mono = theme.textTheme.bodySmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        final height = (MediaQuery.sizeOf(context).height * 0.4).clamp(
          _rowHeight * 3,
          _rowHeight * list.length,
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            Slider(
              value: at,
              max: len <= 0 ? 1 : len,
              onChanged: len <= 0 ? null : (v) => setState(() => _drag = v),
              onChangeEnd: (v) async {
                await c.seekTimeline(start + Duration(milliseconds: v.round()));
                if (mounted) setState(() => _drag = null);
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Text(
                    formatDuration(Duration(milliseconds: at.round())),
                    style: mono,
                  ),
                  const Spacer(),
                  Text(
                    '−${formatDuration(Duration(milliseconds: (len - at).round()))}',
                    style: mono,
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Vorheriges Kapitel${keyHintFor('prev_chapter')}',
                  onPressed: c.previousChapter,
                  icon: const Icon(Icons.skip_previous),
                ),
                const SeekButton(forward: false),
                IconButton.filled(
                  tooltip: 'Play/Pause${keyHintFor('play_pause')}',
                  onPressed: c.playPause,
                  icon: Icon(c.playing ? Icons.pause : Icons.play_arrow),
                ),
                const SeekButton(forward: true),
                IconButton(
                  tooltip: 'Nächstes Kapitel${keyHintFor('next_chapter')}',
                  onPressed: c.nextChapter,
                  icon: const Icon(Icons.skip_next),
                ),
              ],
            ),
            const Divider(),
            SizedBox(
              height: height,
              child: ListView.builder(
                controller: _scroll,
                itemCount: list.length,
                itemExtent: _rowHeight,
                itemBuilder: (context, i) {
                  final ch = list.chapters[i];
                  final active = i == cur;
                  return ListTile(
                    dense: true,
                    selected: active,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: SizedBox(
                      width: 64,
                      child: Text(formatDuration(ch.start), style: mono),
                    ),
                    title: Text(
                      ch.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: active
                          ? const TextStyle(fontWeight: FontWeight.w600)
                          : null,
                    ),
                    trailing: active
                        ? Icon(
                            c.playing ? Icons.graphic_eq : Icons.pause,
                            size: 18,
                          )
                        : null,
                    onTap: () => c.jumpToChapter(i),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Liedtext eines Titels (`.lrc` daneben, sonst aus den Tags), je Titel und
/// Stand der Liedtexte nur einmal gelesen – auch der Wiedergabebildschirm
/// fragt danach (umblättern nur mit Liedtext).
Future<Lyrics?> loadLyrics(Library lib, Track t) {
  final key = '${t.path}#${lib.lyricsVersion}';
  if (_lyricsCache.length > 50) _lyricsCache.clear();
  return _lyricsCache[key] ??= _readLyrics(lib, t);
}

final _lyricsCache = <String, Future<Lyrics?>>{};

Future<Lyrics?> _readLyrics(Library lib, Track t) async {
  final lrc = await MusicFs.tryReadString(
    lib.abs('${t.folder.isEmpty ? '' : '${t.folder}/'}${t.baseName}.lrc'),
  );
  if (lrc != null) {
    final l = Lyrics.parse(lrc);
    if (l != null) return l;
  }
  try {
    final tags = await readTags(lib.abs(t.path));
    return Lyrics.parse(tags.fields['lyrics']?.join('\n'));
  } catch (_) {
    return null;
  }
}

/// Lyrics: `.lrc` neben der Datei (bevorzugt) oder eingebettet.
/// Synchronisierte Lyrics laufen mit; Antippen einer Zeile springt dorthin.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.track, required this.controller});
  final Track track;
  final PlayerController controller;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  Future<Lyrics?>? _future;
  String? _for;
  int _version = -1;
  final _scroll = ScrollController();
  int _lastIndex = -2;

  Future<Lyrics?> _load(Track t) => loadLyrics(context.library, t);

  @override
  Widget build(BuildContext context) {
    final version = context.library.lyricsVersion;
    if (_for != widget.track.path || version != _version) {
      _for = widget.track.path;
      _version = version;
      _future = _load(widget.track);
      _lastIndex = -2;
    }
    final theme = Theme.of(context);
    return Stack(
      children: [
        Positioned.fill(child: _content(theme)),
        Positioned(
          top: 0,
          right: 0,
          child: IconButton(
            tooltip: 'Lyrics',
            icon: const Icon(Icons.edit_note),
            onPressed: () => showLrcEditor(context, widget.track),
          ),
        ),
      ],
    );
  }

  Widget _content(ThemeData theme) {
    return FutureBuilder<Lyrics?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final l = snap.data;
        if (l == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lyrics_outlined,
                  size: 48,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 8),
                const Text('Kein Liedtext'),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  // der Editor sucht gleich im Netz
                  onPressed: () => showLrcEditor(context, widget.track),
                  icon: const Icon(Icons.travel_explore),
                  label: const Text('Im Internet suchen'),
                ),
              ],
            ),
          );
        }
        if (!l.synced) {
          return SingleChildScrollView(
            child: Text(
              l.plain!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
            ),
          );
        }
        return StreamBuilder<Duration>(
          stream: widget.controller.player.stream.position,
          builder: (context, _) {
            final idx = l.indexAt(widget.controller.position);
            if (idx != _lastIndex) {
              _lastIndex = idx;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_scroll.hasClients && idx >= 0) {
                  _scroll.animateTo(
                    (idx * 56.0 - 120).clamp(
                      0,
                      _scroll.position.maxScrollExtent,
                    ),
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  );
                }
              });
            }
            return ListView.builder(
              controller: _scroll,
              itemCount: l.lines.length,
              itemExtent: 56,
              itemBuilder: (context, i) {
                final active = i == idx;
                return InkWell(
                  onTap: () => widget.controller.seek(l.lines[i].time),
                  child: Center(
                    child: Text(
                      l.lines[i].text.isEmpty ? '♪' : l.lines[i].text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (active
                                  ? theme.textTheme.titleMedium
                                  : theme.textTheme.bodyLarge)
                              ?.copyWith(
                                color: active
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}
