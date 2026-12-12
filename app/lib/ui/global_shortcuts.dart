import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../keys/key_config.dart';
import '../keys/keymap.dart';
import '../player/player_controller.dart';
import 'compact_window.dart';
import 'linux_popover.dart';
import 'pane.dart';
import 'tray.dart';

/// Wörtlicher Tastenhinweis für Tooltips, z. B. „ (Eingabe)“ – für Tasten,
/// die nicht zur einstellbaren Belegung gehören (etwa im LRC-Editor). Auf
/// dem Handy leer.
String keyHint(String keys) => Platform.isAndroid ? '' : ' ($keys)';

/// Hinweis auf die aktuelle Taste für [command] aus der Belegung, z. B.
/// „ (Strg+F)“ oder „ (g q)“; leer, wenn nicht belegt oder auf dem Handy.
String keyHintFor(String command) {
  if (Platform.isAndroid) return '';
  final seq = KeyConfig.instance?.keymap.sequenceFor(command);
  return seq == null ? '' : ' (${formatSequence(seq)})';
}

/// Was die Oberfläche für Tastenbefehle anbietet (setzt die HomeShell).
class AppCommands {
  /// BuildContext unterhalb von Navigator und MyncScope (für Dialoge).
  static BuildContext? Function()? context;
  static void Function(int tab)? goto;
  static VoidCallback? search;
  static VoidCallback? parent;
  static VoidCallback? root;
  static VoidCallback? rescan;
  static VoidCallback? nowPlaying;
  static Future<void> Function()? queuePicker;
  static Future<void> Function()? sound;
  static Future<void> Function()? speed;
  static Future<void> Function()? sleepTimer;
}

/// Tastenbelegung der ganzen App aus [KeyConfig] (keys.toml): einzelne
/// Tasten und Tastenfolgen wie bei Helix („g q“, „Leertaste f“). Nach einer
/// Präfix-Taste zeigt ein Fenster unten rechts, wie es weitergeht.
///
/// Solange in einem Textfeld getippt wird („INS“), gilt nur Esc (verlässt
/// das Feld); sonst („NOR“) die Belegung. Unbelegte Tasten gehen an
/// Flutter weiter (Pfeiltasten wandern durch Listen, Eingabe öffnet).
class GlobalShortcuts extends StatefulWidget {
  const GlobalShortcuts({
    super.key,
    required this.player,
    required this.config,
    required this.child,
  });

  final PlayerController player;
  final KeyConfig config;
  final Widget child;

  /// „NOR“ oder „INS“ – für eine Anzeige wie in der Statuszeile von Helix.
  static final mode = ValueNotifier<String>('NOR');

  /// Hat gerade ein Textfeld den Fokus?
  static bool isTyping() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  State<GlobalShortcuts> createState() => _GlobalShortcutsState();
}

class _GlobalShortcutsState extends State<GlobalShortcuts> {
  final _root = FocusNode(debugLabel: 'GlobalShortcuts');

  /// Bisher gedrückte Präfix-Tasten (leer = keine Folge offen).
  final _pending = <String>[];

  PlayerController get p => widget.player;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    ModalTracker.onKeyboardPopup = _focusFirstIn;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    ModalTracker.onKeyboardPopup = null;
    _root.dispose();
    super.dispose();
  }

  /// Maus benutzt: frisch geöffnete Menüs nicht vorauswählen.
  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent) ModalTracker.keyboard = false;
  }

  /// Menü per Tastatur geöffnet: erste Zeile wählen (nicht bei einem
  /// Eingabefeld wie der Befehlspalette).
  void _focusFirstIn(ModalRoute<dynamic> route) {
    _clearPending();
    if (GlobalShortcuts.isTyping()) return;
    final rows = _rowsIn(_scopeOf(route).descendants);
    if (rows.isNotEmpty) rows.first.requestFocus();
  }

  /// Fokusbereich einer Route (Menü/Dialog).
  static FocusNode _scopeOf(ModalRoute<dynamic> route) {
    final ctx = route.subtreeContext;
    return ctx == null ? FocusManager.instance.rootScope : FocusScope.of(ctx);
  }

  /// Ist gerade ein Menü, Dialog oder Popover offen?
  ModalRoute<dynamic>? get _popup => ModalTracker.instance.topPopup;

  void _onFocus() {
    GlobalShortcuts.mode.value = GlobalShortcuts.isTyping() ? 'INS' : 'NOR';
  }

  void _clearPending() {
    if (_pending.isEmpty) return;
    setState(_pending.clear);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = keyOfEvent(event);
    if (key == null) return KeyEventResult.ignored; // nur ein Modifier
    ModalTracker.keyboard = true;
    final popup = _popup;
    if (GlobalShortcuts.isTyping()) {
      // Einfügemodus: Esc kehrt in den Normalmodus zurück – in einem Menü
      // oder Dialog schließt es diesen gleich (wie ein Prompt in Helix)
      if (key == 'esc') {
        if (popup != null) {
          popup.navigator?.maybePop();
        } else {
          FocusManager.instance.primaryFocus?.unfocus();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final keymap = widget.config.keymap;
    KeyTrie level = popup != null ? keymap.menu : keymap.root;
    for (final k in _pending) {
      final next = level[k];
      if (next is! KeyTrie) {
        level = const {};
        break;
      }
      level = next;
    }
    final hit = level[key];
    if (hit == null) {
      if (_pending.isNotEmpty) {
        // angefangene Folge abbrechen (wie Helix), Taste verschlucken
        _clearPending();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (hit is KeyTrie) {
      // Wiederholung (Taste gehalten) öffnet kein weiteres Menü
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      setState(() => _pending.add(key));
      return KeyEventResult.handled;
    }
    _clearPending();
    unawaited(run(hit as String));
    return KeyEventResult.handled;
  }

  BuildContext? get _ctx => AppCommands.context?.call();

  /// Führt den Befehl [name] aus (auch aus der Befehlspalette).
  Future<void> run(String name) async {
    // Menüs aus der Tastatur mittig statt an der letzten Mausposition
    Popover.lastPointer = null;
    // Befehle für die Hauptansicht: liegt der Wiedergabebildschirm (oder
    // eine Unterseite) darüber, wirkten sie sonst unsichtbar dahinter –
    // „h“ ging z. B. im verdeckten Ordner eine Ebene hoch.
    if (name == 'parent' && await _closeOverlays(all: false)) return;
    if (_mainViewCommands.contains(name)) await _closeOverlays();
    await _runCommand(name);
  }

  Future<void> _runCommand(String name) async {
    switch (name) {
      case 'play_pause':
        await p.playPause();
      case 'next_track':
        await p.next();
      case 'prev_track':
        await p.previous();
      case 'seek_forward':
        await p.skipBy(1);
      case 'seek_backward':
        await p.skipBy(-1);
      case 'seek_forward_long':
        await p.seekRelative(const Duration(seconds: 60));
      case 'seek_backward_long':
        await p.seekRelative(const Duration(seconds: -60));
      case 'next_chapter':
        await p.nextChapter();
      case 'prev_chapter':
        await p.previousChapter();
      case 'volume_up':
        await p.setVolume((p.volume + 5).clamp(0, 100));
      case 'volume_down':
        await p.setVolume((p.volume - 5).clamp(0, 100));
      case 'cycle_repeat':
        await p.cycleRepeat();
      case 'shuffle_queue':
        await p.shuffleQueue();
      case 'next_queue' || 'prev_queue':
        final n = p.queues.length;
        if (n > 1) {
          final d = name == 'next_queue' ? 1 : -1;
          await p.switchQueue((p.currentQueueIndex + d + n) % n);
        }
      case 'queue_picker':
        await AppCommands.queuePicker?.call();
      case 'sound':
        await AppCommands.sound?.call();
      case 'speed':
        await AppCommands.speed?.call();
      case 'sleep_timer':
        await AppCommands.sleepTimer?.call();
      case 'toggle_mini_player':
        CompactWindow.instance.toggle();
      case 'now_playing':
        AppCommands.nowPlaying?.call();
      case 'search':
        AppCommands.search?.call();
      case 'rescan':
        AppCommands.rescan?.call();
      case 'goto_library':
        AppCommands.goto?.call(0);
      case 'goto_queues':
        AppCommands.goto?.call(1);
      case 'goto_stats':
        AppCommands.goto?.call(2);
      case 'goto_sync':
        AppCommands.goto?.call(3);
      case 'goto_settings':
        AppCommands.goto?.call(4);
      case 'move_down':
        _move(TraversalDirection.down);
      case 'move_up':
        _move(TraversalDirection.up);
      case 'move_top':
        _moveEdge(top: true);
      case 'move_bottom':
        _moveEdge(top: false);
      case 'half_page_down':
        _move(TraversalDirection.down, page: true);
      case 'half_page_up':
        _move(TraversalDirection.up, page: true);
      case 'activate':
        final ctx = FocusManager.instance.primaryFocus?.context;
        if (ctx == null) break;
        // erst „Öffnen“ der Zeile (Titel abspielen, Ordner betreten), sonst
        // wie ein Klick
        final open = Actions.maybeFind<OpenItemIntent>(ctx);
        if (open != null && open.isEnabled(const OpenItemIntent())) {
          Actions.invoke(ctx, const OpenItemIntent());
        } else {
          Actions.maybeInvoke(ctx, const ActivateIntent());
        }
      case 'open_menu':
        final ctx = FocusManager.instance.primaryFocus?.context;
        if (ctx != null) Actions.maybeInvoke(ctx, const ItemMenuIntent());
      case 'parent':
        // in der Warteschlange neben dem Ordner: nach links wechseln
        final pane = Pane.containing(FocusManager.instance.primaryFocus);
        if (pane?.id == 'queue' && (Pane.byId('main')?.visible ?? false)) {
          _focusPane('main');
        } else {
          AppCommands.parent?.call();
        }
      case 'goto_root':
        AppCommands.root?.call();
      case 'switch_pane':
        final cur = Pane.containing(FocusManager.instance.primaryFocus)?.id;
        _focusPane(cur == 'queue' ? 'main' : 'queue');
      case 'pane_left':
        _focusPane('main');
      case 'pane_right':
        _focusPane('queue');
      case 'close':
        await _popup?.navigator?.maybePop();
      case 'escape':
        final ctx = _ctx;
        if (ctx != null) await Navigator.of(ctx).maybePop();
      case 'command_palette':
        await _palette();
      case 'keymap_help':
        await _help();
      case 'hide_window':
        if (Tray.instance?.available ?? false) await WindowControl.hide();
      case 'quit':
        await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
    }
  }

  /// Befehle, die zur Hauptansicht (Ordner, Reiter, Bereiche) gehören.
  static const _mainViewCommands = {
    'goto_library',
    'goto_queues',
    'goto_stats',
    'goto_sync',
    'goto_settings',
    'goto_root',
    'switch_pane',
    'pane_left',
    'pane_right',
  };

  /// Schließt, was über der Hauptansicht liegt (Wiedergabebildschirm,
  /// Unterseiten) – mit [all] alles, sonst nur die oberste Seite. Wartet
  /// einen Frame, damit der Fokus wieder in der Hauptansicht ist. Gibt
  /// zurück, ob etwas geschlossen wurde.
  Future<bool> _closeOverlays({bool all = true}) async {
    final ctx = _ctx;
    if (ctx == null) return false;
    final nav = Navigator.of(ctx);
    if (!nav.canPop()) return false;
    if (all) {
      nav.popUntil((r) => r.isFirst);
    } else if (!await nav.maybePop()) {
      return false;
    }
    await WidgetsBinding.instance.endOfFrame;
    return true;
  }

  // ─── Bewegen in Listen ───────────────────────────────────────────────

  /// Eine „Zeile“: breites, fokussierbares, sichtbares Element in einer
  /// senkrechten Liste (Listeneintrag, Titel der Warteschlange, Regler) –
  /// nicht die kleinen Knöpfe darin, keine Textfelder, nichts Verdecktes.
  static bool _isRow(FocusNode n) {
    final ctx = n.context;
    if (ctx == null || !n.canRequestFocus || n.skipTraversal) return false;
    if (ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    if (!TickerMode.valuesOf(ctx).enabled) return false; // verdeckt
    final sc = Scrollable.maybeOf(ctx);
    if (sc == null || sc.position.axis != Axis.vertical) return false;
    final box = sc.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final r = n.rect;
    // neben dem Bildschirm (andere Seite der Wischansicht)
    final screen = MediaQuery.sizeOf(ctx);
    if (r.right <= 0 || r.left >= screen.width) return false;
    return r.width >= box.size.width * 0.6;
  }

  /// Zeilen aus [nodes]: die Liste von [ref], sonst die erste; sortiert.
  static List<FocusNode> _rowsIn(Iterable<FocusNode> nodes, [FocusNode? ref]) {
    final all = nodes.where(_isRow).toList();
    if (all.isEmpty) return all;
    ScrollableState? target;
    final refCtx = ref?.context;
    if (refCtx != null && all.contains(ref)) {
      target = Scrollable.maybeOf(refCtx);
    }
    target ??= Scrollable.maybeOf(all.first.context!);
    final rows = all
        .where((n) => Scrollable.maybeOf(n.context!) == target)
        .toList();
    rows.sort((a, b) => a.rect.top.compareTo(b.rect.top));
    return rows;
  }

  /// Zeilen, zwischen denen sich [ref] bewegt: im offenen Menü, sonst im
  /// Bereich (Ordner bzw. Warteschlange), in dem [ref] liegt.
  List<FocusNode> _rows(FocusNode? ref) {
    final popup = _popup;
    if (popup != null) return _rowsIn(_scopeOf(popup).descendants, ref);
    final pane = Pane.containing(ref) ?? Pane.byId('main');
    if (pane == null || !pane.mounted) {
      return _rowsIn(FocusManager.instance.rootScope.descendants, ref);
    }
    return _rowsIn(
      pane.node.descendants.where((n) => identical(Pane.containing(n), pane)),
      ref,
    );
  }

  static void _focusRow(
    FocusNode n, {
    required bool down,
    bool animate = true,
  }) {
    n.requestFocus();
    Scrollable.ensureVisible(
      n.context!,
      duration: animate ? const Duration(milliseconds: 90) : Duration.zero,
      alignmentPolicy: down
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  /// Eine Zeile weiter – mit [page] eine halbe Seite (C-d / C-u).
  void _move(TraversalDirection d, {bool page = false}) {
    final down = d == TraversalDirection.down;
    final cur = FocusManager.instance.primaryFocus;
    final rows = _rows(cur);
    if (rows.isEmpty) {
      // keine Liste: wie die Pfeiltasten
      cur?.focusInDirection(d);
      return;
    }
    // aktuelle Zeile: die fokussierte oder die, in der der Fokus steckt
    var i = cur == null ? -1 : rows.indexOf(cur);
    if (i < 0 && cur != null && cur != _root && cur.context != null) {
      final c = cur.rect.center;
      i = rows.indexWhere((r) => r.rect.top <= c.dy && c.dy <= r.rect.bottom);
    }
    if (i < 0) {
      _focusRow(down ? rows.first : rows.last, down: down);
      return;
    }
    var step = 1;
    if (page) {
      final pos = Scrollable.maybeOf(rows[i].context!)?.position;
      final h = rows[i].rect.height;
      if (pos != null && h > 0) {
        step = (pos.viewportDimension / 2 / h).floor().clamp(1, 50);
      }
    }
    final j = (i + (down ? step : -step)).clamp(0, rows.length - 1);
    if (j != i) _focusRow(rows[j], down: down, animate: !page);
  }

  void _moveEdge({required bool top}) {
    final rows = _rows(FocusManager.instance.primaryFocus);
    if (rows.isEmpty) return;
    final sc = Scrollable.maybeOf(rows.first.context!);
    final pos = sc?.position;
    pos?.jumpTo(top ? pos.minScrollExtent : pos.maxScrollExtent);
    // nach dem Springen sind andere Zeilen gebaut
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = _rows(FocusManager.instance.primaryFocus);
      if (now.isNotEmpty) {
        _focusRow(top ? now.first : now.last, down: !top, animate: false);
      }
    });
  }

  /// In den Bereich [id] wechseln, auf die dort zuletzt gewählte Zeile.
  /// Ist er nicht zu sehen (schmales Fenster), zur passenden Seite.
  void _focusPane(String id, {bool retry = true}) {
    final pane = Pane.byId(id);
    if (pane == null || !pane.visible) {
      if (!retry) return;
      AppCommands.goto?.call(id == 'queue' ? 1 : 0);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusPane(id, retry: false),
      );
      return;
    }
    final last = pane.last;
    if (last != null &&
        last.context != null &&
        last.canRequestFocus &&
        last.ancestors.contains(pane.node) &&
        _isRow(last)) {
      _focusRow(last, down: true);
      return;
    }
    final rows = _rows(pane.node);
    if (rows.isNotEmpty) _focusRow(rows.first, down: true);
  }

  // ─── Befehlspalette und Übersicht ────────────────────────────────────

  Future<void> _palette() async {
    final ctx = _ctx;
    if (ctx == null) return;
    final chosen = await showDialog<String>(
      context: ctx,
      builder: (_) => _CommandPalette(keymap: widget.config.keymap),
    );
    if (chosen != null) await run(chosen);
  }

  Future<void> _help() async {
    final ctx = _ctx;
    if (ctx == null) return;
    await showDialog<void>(
      context: ctx,
      builder: (_) => KeymapHelp(keymap: widget.config.keymap),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.config,
      builder: (context, child) => Focus(
        focusNode: _root,
        autofocus: true,
        onKeyEvent: _onKey,
        // expand: der Inhalt bekommt das ganze Fenster (feste Größe) – mit
        // losen Vorgaben schrumpft z. B. der Mini-Player auf 0×0
        child: Stack(
          fit: StackFit.expand,
          children: [
            child!,
            if (_pending.isNotEmpty)
              Positioned(
                right: 16,
                bottom: 96,
                child: _WhichKey(
                  prefix: _pending,
                  keymap: widget.config.keymap,
                ),
              ),
          ],
        ),
      ),
      child: widget.child,
    );
  }
}

/// Fenster nach einer Präfix-Taste: welche Tasten jetzt was tun.
class _WhichKey extends StatelessWidget {
  const _WhichKey({required this.prefix, required this.keymap});
  final List<String> prefix;
  final Keymap keymap;

  @override
  Widget build(BuildContext context) {
    KeyTrie t = keymap.root;
    for (final k in prefix) {
      final n = t[k];
      if (n is! KeyTrie) return const SizedBox.shrink();
      t = n;
    }
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final mono = theme.textTheme.bodyMedium?.copyWith(
      fontFamily: 'monospace',
      color: c.primary,
      fontWeight: FontWeight.w600,
    );
    final entries = t.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 120),
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - v)),
          child: child,
        ),
      ),
      child: GlassPanel(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320, maxHeight: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(formatSequence(prefix), style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Flexible(
                  child: SingleChildScrollView(
                    child: Table(
                      columnWidths: const {0: IntrinsicColumnWidth()},
                      children: [
                        for (final e in entries)
                          TableRow(
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(0, 2, 14, 2),
                                child: Text(formatKey(e.key), style: mono),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: Text(
                                  e.value is String
                                      ? keyCommandsByName[e.value]?.title ??
                                            '${e.value}'
                                      : '+ ${(e.value as KeyTrie).length} …',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Befehlspalette (wie „:“ bzw. „Leertaste ?“ in Helix): tippen filtert,
/// Pfeiltasten wählen, Eingabe führt aus.
class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.keymap});
  final Keymap keymap;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final _text = TextEditingController();
  int _sel = 0;

  List<KeyCommand> get _matches {
    final q = _text.text.trim().toLowerCase();
    if (q.isEmpty) return keyCommands;
    final exact = keyCommands.where(
      (c) => c.name == q || c.aliases.contains(q),
    );
    final rest = keyCommands.where(
      (c) =>
          !exact.contains(c) &&
          (c.name.contains(q.replaceAll(' ', '_')) ||
              c.title.toLowerCase().contains(q)),
    );
    // Namen, die so anfangen, vor bloßen Treffern mittendrin
    final starts = rest.where((c) => c.name.startsWith(q)).toList();
    return [...exact, ...starts, ...rest.where((c) => !starts.contains(c))];
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final m = _matches;
    if (m.isEmpty) return;
    Navigator.pop(context, m[_sel.clamp(0, m.length - 1)].name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = _matches;
    final sel = m.isEmpty ? -1 : _sel.clamp(0, m.length - 1);
    return Dialog(
      alignment: const Alignment(0, -0.6),
      child: SizedBox(
        width: 480,
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(10),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      setState(() => _sel = (sel + 1).clamp(0, m.length - 1)),
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      setState(() => _sel = (sel - 1).clamp(0, m.length - 1)),
                  const SingleActivator(LogicalKeyboardKey.tab): () =>
                      setState(() => _sel = (sel + 1) % m.length),
                },
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixText: ':',
                    hintText: 'Befehl …',
                  ),
                  onChanged: (_) => setState(() => _sel = 0),
                  onSubmitted: (_) => _submit(),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: m.length,
                itemBuilder: (context, i) {
                  final c = m[i];
                  final seq = widget.keymap.sequenceFor(c.name);
                  return ListTile(
                    dense: true,
                    selected: i == sel,
                    selectedTileColor: theme.colorScheme.primary.withValues(
                      alpha: 0.14,
                    ),
                    title: Text(c.title),
                    subtitle: Text(c.name),
                    trailing: seq == null
                        ? null
                        : Text(
                            formatSequence(seq),
                            style: theme.textTheme.bodySmall,
                          ),
                    onTap: () => Navigator.pop(context, c.name),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Übersicht der Belegung (auch in den Einstellungen).
class KeymapHelp extends StatelessWidget {
  const KeymapHelp({super.key, required this.keymap});
  final Keymap keymap;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Tastenbelegung · ${keymap.preset}'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(child: KeymapTable(keymap: keymap)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Schließen'),
      ),
    ],
  );
}

/// Tabelle aller Tastenfolgen der Belegung, nach Befehl geordnet.
class KeymapTable extends StatelessWidget {
  const KeymapTable({super.key, required this.keymap});
  final Keymap keymap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _table(context, keymap.bindings()),
        if (keymap.menu.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
            child: Text(
              'In Menüs, Dialogen und Popovers',
              style: theme.textTheme.titleSmall,
            ),
          ),
          _table(context, keymap.bindings(menu: true)),
        ],
      ],
    );
  }

  Widget _table(BuildContext context, List<(List<String>, String)> list) {
    final theme = Theme.of(context);
    // gleiche Befehle zusammenfassen: „j · ↓“
    final byCommand = <String, List<String>>{};
    for (final (seq, cmd) in list) {
      (byCommand[cmd] ??= []).add(formatSequence(seq));
    }
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth()},
      children: [
        for (final e in byCommand.entries)
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 3, 20, 3),
                child: Text(
                  e.value.join('  ·  '),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(keyCommandsByName[e.key]?.title ?? e.key),
              ),
            ],
          ),
      ],
    );
  }
}
