import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../keys/key_config.dart';
import '../player/disc_watcher.dart';
import 'app_theme.dart';
import 'disc_page.dart';
import 'fog_background.dart';
import 'global_shortcuts.dart';
import 'pane.dart';
import 'sound_sheets.dart';
import 'library_page.dart';
import 'now_playing.dart';
import 'stats_page.dart';
import 'sync_page.dart';
import 'update_widgets.dart';
import 'queues_page.dart';
import 'scope.dart';
import 'settings_page.dart';
import 'tray.dart';

class _Dest {
  const _Dest(this.label, this.icon, this.selected);
  final String label;
  final IconData icon;
  final IconData selected;
}

const _dests = [
  _Dest('Ordner', Icons.folder_outlined, Icons.folder),
  _Dest('Warteschlangen', Icons.queue_music_outlined, Icons.queue_music),
  _Dest('Statistik', Icons.insights_outlined, Icons.insights),
  _Dest('Sync', Icons.sync_alt_outlined, Icons.sync_alt),
  _Dest('Einstellungen', Icons.settings_outlined, Icons.settings),
];

/// Reiter „Audio-CD“: nur am PC und nur, solange eine CD erkannt ist.
const _discDest = _Dest('Audio-CD', Icons.album_outlined, Icons.album);
const _discIndex = 5;

/// Die Reiter, die gerade zu sehen sind.
List<_Dest> _shownDests() => [
  ..._dests,
  if (DiscWatcher.supported && DiscWatcher.instance.discs.isNotEmpty) _discDest,
];

/// Grundgerüst: Navigation links (Desktop) bzw. unten (Handy), Wiedergabe-
/// leiste am unteren Rand, auf breiten Fenstern die Warteschlange rechts.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  final _libraryKey = GlobalKey<LibraryPageState>();
  final _queuesKey = GlobalKey<QueuesPageState>();

  /// Handy: Reiter per Wischen nach links/rechts wechseln. Die Statistik
  /// hat zwei Seiten (Hörgewohnheiten, Vorschläge), damit das Wischen
  /// durchläuft: Seite → Reiter unten.
  final _pages = PageController();
  static const _statsPage = 2;

  static int _destOf(int page) => page <= _statsPage
      ? page
      : page == _statsPage + 1
      ? _statsPage
      : page - 1;

  static int _pageOf(int dest) => dest <= _statsPage ? dest : dest + 1;

  /// Seiten der Wischreihe (Handy).
  List<Widget> _swipePages() => [
    _page(0),
    _page(1),
    StatsPage(
      view: 0,
      pages: _pages,
      firstPage: _statsPage,
      onSelectView: (v) => _goPage(_statsPage + v),
    ),
    StatsPage(
      view: 1,
      pages: _pages,
      firstPage: _statsPage,
      onSelectView: (v) => _goPage(_statsPage + v),
    ),
    _page(3),
    _page(4),
    if (_shownDests().length > _discIndex) _page(_discIndex),
  ];

  /// War die Bildschirmtastatur zuletzt offen?
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registerCommands();
    DiscWatcher.instance.addListener(_onDiscs);
  }

  /// CD eingelegt/ausgeworfen: Reiter „Audio-CD“ ein-/ausblenden.
  void _onDiscs() {
    if (!mounted) return;
    setState(() {});
    if (_index >= _shownDests().length) _go(0);
  }

  /// Was die Tastenbelegung (GlobalShortcuts) von der Oberfläche braucht.
  void _registerCommands() {
    AppCommands.context = () => mounted ? context : null;
    AppCommands.goto = _go;
    AppCommands.search = _search;
    AppCommands.rescan = () => context.library.refresh();
    AppCommands.root = () {
      _go(0);
      _libraryKey.currentState?.goRoot();
    };
    AppCommands.parent = () {
      if (_index == 0) _libraryKey.currentState?.handleBack();
    };
    AppCommands.nowPlaying = () {
      if (context.player.currentTrack != null) _openNowPlaying();
    };
    AppCommands.queuePicker = () => showQueuePicker(context, context.player);
    AppCommands.sound = () => showSoundSheet(context);
    AppCommands.speed = () => showSpeedDialog(context);
    AppCommands.sleepTimer = () => showSleepTimer(context);
  }

  /// Suche im gerade offenen Ordner (Strg+F bzw. „/“).
  void _search() {
    // ggf. den Wiedergabebildschirm o. Ä. schließen
    Navigator.of(context).popUntil((r) => r.isFirst);
    _go(0);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _libraryKey.currentState?.focusSearch(),
    );
  }

  /// Tastatur zugeklappt (z. B. per Zurück-Taste): Cursor aus dem Textfeld
  /// nehmen, sonst springt die Tastatur später (etwa nach dem Schließen des
  /// Wiedergabebildschirms) von selbst wieder auf.
  @override
  void didChangeMetrics() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final open = views.first.viewInsets.bottom > 0;
    if (_keyboard && !open) unfocusTextInput();
    _keyboard = open;
  }

  void _go(int i) => _goPage(_pageOf(i));

  void _goPage(int page) {
    setState(() => _index = _destOf(page));
    if (_pages.hasClients && (_pages.page?.round() ?? page) != page) {
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// Zurücktaste (Android): im Ordner eine Ebene nach oben bis zum
  /// Musikordner; aus einem anderen Reiter zurück zu „Ordner“; sonst Ende.
  void _back() {
    if (_index == 0 && (_libraryKey.currentState?.handleBack() ?? false)) {
      return;
    }
    if (_index == 1 && (_queuesKey.currentState?.handleBack() ?? false)) {
      return;
    }
    if (_index != 0) return _go(0);
    // PC: in den Tray statt beenden (nur, wenn es ein Trayicon gibt, über
    // das sich das Fenster zurückholen lässt)
    if (Tray.instance?.available ?? false) {
      unawaited(WindowControl.hide());
      return;
    }
    SystemNavigator.pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DiscWatcher.instance.removeListener(_onDiscs);
    _pages.dispose();
    super.dispose();
  }

  void _openNowPlaying() => openNowPlaying(context);

  Widget _page(int index) => switch (index) {
    0 => LibraryPage(key: _libraryKey),
    1 => Pane(
      id: 'queue',
      child: QueuesPage(key: _queuesKey),
    ),
    2 => const StatsPage(),
    3 => const SyncPage(),
    4 => const SettingsPage(),
    _ => const DiscPage(),
  };

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 720;
    final sidePanel = width >= 1200 && _index == 0;
    final mini = MiniPlayer(onOpen: _openNowPlaying);
    // Wiedergabebildschirm geht über den Reitern auf
    bottomTabsHeight = wide
        ? 0
        : _BottomTabs.height + MediaQuery.viewPaddingOf(context).bottom;

    if (!wide) {
      // z. B. Fenster schmaler gezogen: Seite zum gewählten Reiter
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pages.hasClients && _destOf(_pages.page?.round() ?? 0) != _index) {
          _pages.jumpToPage(_pageOf(_index));
        }
      });
    }
    final linux = Platform.isLinux;
    final dests = _shownDests();
    Widget body = wide
        ? (linux
              ? _FadeIn(key: ValueKey(_index), child: _page(_index))
              : _page(_index))
        : ScrollConfiguration(
            // Wischen auch mit Maus/Touchpad (schmales Fenster am PC)
            behavior: ScrollConfiguration.of(context)
                .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            // Senkrechtes Scrollen in den Listen hat Vorrang: Der Wechsel
            // zwischen den Reitern beginnt erst nach deutlich mehr
            // waagerechtem Weg (die Seiten selbst behalten die normale
            // Schwelle), sonst springt man beim schrägen Scrollen um
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                gestureSettings: const DeviceGestureSettings(touchSlop: 44),
              ),
              child: PageView(
                controller: _pages,
                onPageChanged: (p) => setState(() => _index = _destOf(p)),
                children: [
                  for (final p in _swipePages())
                    MediaQuery(
                      data: MediaQuery.of(context),
                      child: _KeepAlive(p),
                    ),
                ],
              ),
            ),
          );
    if (sidePanel) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: body),
          const SizedBox(width: 24),
          // Warteschlange als abgesetzte Karte neben der Bibliothek
          SizedBox(
            width: 360,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              // eigener Bereich (Tab, C-w l …); aktiv = Rahmen in Akzentfarbe
              child: Pane(
                id: 'queue',
                builder: (context, active, child) => Card.filled(
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(linux ? 4 : 12),
                    side: active
                        ? BorderSide(
                            color: Theme.of(context).colorScheme.primary,
                            width: 1.5,
                          )
                        : BorderSide.none,
                  ),
                  child: child,
                ),
                child: const QueuesPage(compact: true),
              ),
            ),
          ),
        ],
      );
    }
    if (wide) {
      // Inhalt nicht an die Fensterränder kleben: mittig mit begrenzter Breite
      body = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: sidePanel ? 1400 : 980),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: width >= 1000 ? 40 : 16),
            child: body,
          ),
        ),
      );
    }

    final scaffold = wide
        ? Scaffold(
            body: Column(
              children: [
                const UpdateBanner(),
                SyncBanner(onOpen: () => setState(() => _index = 3)),
                Expanded(
                  child: Row(
                    children: [
                      if (linux)
                        _Sidebar(
                          dests: dests,
                          selected: _index,
                          onSelect: (i) => setState(() => _index = i),
                        )
                      else
                        NavigationRail(
                          selectedIndex: _index,
                          onDestinationSelected: (i) =>
                              setState(() => _index = i),
                          labelType: NavigationRailLabelType.all,
                          groupAlignment: 0, // Navigation senkrecht mittig
                          destinations: [
                            for (final d in dests)
                              NavigationRailDestination(
                                icon: Tooltip(
                                  message: d.label,
                                  child: Icon(d.icon),
                                ),
                                selectedIcon: Tooltip(
                                  message: d.label,
                                  child: Icon(d.selected),
                                ),
                                label: Text(d.label),
                              ),
                          ],
                        ),
                      Expanded(
                        child: Pane(id: 'main', child: body),
                      ),
                    ],
                  ),
                ),
                mini,
              ],
            ),
          )
        : Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  const UpdateBanner(),
                  SyncBanner(onOpen: () => _go(3)),
                  Expanded(
                    child: Pane(id: 'main', child: body),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: ColoredBox(
              color: amoledBar,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    mini,
                    _BottomTabs(dests: dests, selected: _index, onSelect: _go),
                  ],
                ),
              ),
            ),
          );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      // Linux: ruhiger Nebel hinter dem ganzen Fenster
      child: FogBackground(child: scaffold),
    );
  }
}

/// Neue Seite blendet kurz ein und rückt dabei ein Stück nach oben.
class _FadeIn extends StatelessWidget {
  const _FadeIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, v, child) => Opacity(
      opacity: v,
      // Bei Deckkraft 0 ließe Flutter die Semantik aus – wandert dann eine
      // Seite mit GlobalKey herein (schmal → breit), bricht das Bild mit
      // einer Assertion ab.
      alwaysIncludeSemantics: true,
      child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child),
    ),
  );
}

/// Seitenleiste unter Linux (wie die „Orte“ in Dolphin/Nautilus): Symbol
/// und Name nebeneinander, die Auswahl gleitet als Markierung mit.
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.dests,
    required this.selected,
    required this.onSelect,
  });
  final List<_Dest> dests;
  final int selected;
  final ValueChanged<int> onSelect;

  static const _rowHeight = 38.0;
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Container(
      width: 208,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.18),
        border: Border(right: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 0, 14),
            child: Row(
              children: [
                Icon(Icons.graphic_eq, color: c.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'mync',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
          Stack(
            children: [
              // gleitende Markierung hinter dem gewählten Eintrag
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                top: selected * (_rowHeight + _gap),
                left: 0,
                right: 0,
                height: _rowHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                    border: Border(
                      left: BorderSide(color: c.primary, width: 3),
                    ),
                  ),
                ),
              ),
              Column(
                children: [
                  for (final (i, d) in dests.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: _gap),
                      child: _SidebarItem(
                        dest: d,
                        selected: i == selected,
                        height: _rowHeight,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const Spacer(),
          const _ModeBadge(),
        ],
      ),
    );
  }
}

/// Modus wie in der Statuszeile von Helix („NOR“ / „INS“) und eine gerade
/// angefangene Tastenfolge – nur mit der Vorlage „helix“.
class _ModeBadge extends StatelessWidget {
  const _ModeBadge();

  @override
  Widget build(BuildContext context) {
    final cfg = KeyConfig.instance;
    if (cfg == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([cfg, GlobalShortcuts.mode]),
      builder: (context, _) {
        if (cfg.keymap.preset != 'helix') return const SizedBox.shrink();
        final theme = Theme.of(context);
        final c = theme.colorScheme;
        final ins = GlobalShortcuts.mode.value == 'INS';
        final bg = ins ? c.tertiary : c.primary;
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  GlobalShortcuts.mode.value,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: ins ? c.onTertiary : c.onPrimary,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                ins ? 'Esc: Normalmodus' : '? Hilfe · : Befehle',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SidebarItem extends StatefulWidget {
  const _SidebarItem({
    required this.dest,
    required this.selected,
    required this.height,
    required this.onTap,
  });
  final _Dest dest;
  final bool selected;
  final double height;
  final VoidCallback onTap;

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final sel = widget.selected;
    final fg = sel ? c.primary : (_hover ? c.onSurface : c.onSurfaceVariant);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: widget.height,
          padding: EdgeInsets.only(left: _hover && !sel ? 16 : 12),
          decoration: BoxDecoration(
            color: _hover && !sel
                ? c.onSurface.withValues(alpha: 0.05)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, a) =>
                    ScaleTransition(scale: a, child: child),
                child: Icon(
                  sel ? widget.dest.selected : widget.dest.icon,
                  key: ValueKey(sel),
                  size: 20,
                  color: fg,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 150),
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: fg,
                    fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                  ),
                  child: Text(
                    widget.dest.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reiter unten (Handy) wie bei nativen Playern: nur Symbole, darüber ein
/// schmaler Strich in Akzentfarbe, der zum gewählten Reiter gleitet – keine
/// Material-3-Pille, keine Beschriftung (lang drücken zeigt den Namen).
class _BottomTabs extends StatelessWidget {
  const _BottomTabs({
    required this.dests,
    required this.selected,
    required this.onSelect,
  });
  final List<_Dest> dests;
  final int selected;
  final ValueChanged<int> onSelect;

  static const height = 52.0;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth / dests.length;
        return SizedBox(
          height: height,
          child: Stack(
            children: [
              // durchgehende feine Linie, darauf der Strich der Auswahl
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(height: 1, color: c.outlineVariant),
              ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                top: 0,
                left: selected * w + w * 0.2,
                width: w * 0.6,
                height: 3,
                child: ColoredBox(color: c.primary),
              ),
              Row(
                children: [
                  for (final (i, d) in dests.indexed)
                    Expanded(
                      child: Tooltip(
                        message: d.label,
                        child: Semantics(
                          selected: i == selected,
                          button: true,
                          label: d.label,
                          excludeSemantics: true,
                          child: InkResponse(
                            onTap: () => onSelect(i),
                            radius: 32,
                            child: SizedBox.expand(
                              child: Icon(
                                i == selected ? d.selected : d.icon,
                                size: 26,
                                color: i == selected
                                    ? c.onSurface
                                    : c.onSurfaceVariant.withValues(
                                        alpha: 0.75,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Hält eine Seite im PageView am Leben (Ordnerposition, Scrollstand).
class _KeepAlive extends StatefulWidget {
  const _KeepAlive(this.child);
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
