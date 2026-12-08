import 'package:flutter/material.dart';

/// „Öffnen“ einer Zeile per Taste (l / Eingabe): Ordner betreten, Titel
/// abspielen – ohne den Umweg über das Menü, das ein Mausklick zeigt.
class OpenItemIntent extends Intent {
  const OpenItemIntent();
}

/// Kontextmenü einer Zeile per Taste (O, Umschalt+F10, Menütaste).
class ItemMenuIntent extends Intent {
  const ItemMenuIntent();
}

/// Sagt der Tastenbelegung, was „Öffnen“ und „Menü“ für diese Zeile heißt.
class RowActions extends StatelessWidget {
  const RowActions({super.key, this.onOpen, this.onMenu, required this.child});
  final VoidCallback? onOpen;
  final VoidCallback? onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      if (onOpen != null)
        OpenItemIntent: CallbackAction<OpenItemIntent>(
          onInvoke: (_) => onOpen!(),
        ),
      if (onMenu != null)
        ItemMenuIntent: CallbackAction<ItemMenuIntent>(
          onInvoke: (_) => onMenu!(),
        ),
    },
    child: child,
  );
}

/// Ein Bereich des Fensters, zwischen denen man per Taste wechselt
/// (Ordner ↔ Warteschlange, wie Fenster in Helix). Merkt sich die zuletzt
/// gewählte Zeile und meldet, ob er gerade den Fokus hat.
class Pane extends StatefulWidget {
  const Pane({super.key, required this.id, required this.child, this.builder});

  /// „main“ (Seite links) oder „queue“ (Warteschlange).
  final String id;
  final Widget child;

  /// Darstellung abhängig davon, ob der Bereich aktiv ist (z. B. Rahmen).
  final Widget Function(BuildContext context, bool active, Widget child)?
  builder;

  static final _all = <String, PaneState>{};

  /// Der Bereich, in dem [node] liegt (innerster), sonst null.
  static PaneState? containing(FocusNode? node) {
    if (node == null) return null;
    PaneState? best;
    for (final p in _all.values) {
      if (node == p._node || node.ancestors.contains(p._node)) {
        // innerster: dessen Knoten selbst unter dem anderen liegt
        if (best == null || p._node.ancestors.contains(best._node)) best = p;
      }
    }
    return best;
  }

  static PaneState? byId(String id) => _all[id];

  /// Hat [id] gerade den Fokus? (für den Rahmen der Warteschlange)
  static bool isActive(String id) => _all[id]?.active.value ?? false;

  @override
  State<Pane> createState() => PaneState();
}

class PaneState extends State<Pane> {
  final _node = FocusNode(
    debugLabel: 'Pane',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Liegt der Fokus in diesem Bereich?
  final active = ValueNotifier(false);

  /// Zuletzt gewählte Zeile – beim Zurückwechseln wieder dort.
  FocusNode? last;

  String get id => widget.id;
  FocusNode get node => _node;

  @override
  void initState() {
    super.initState();
    Pane._all[widget.id] = this;
    FocusManager.instance.addListener(_track);
  }

  void _track() {
    final f = FocusManager.instance.primaryFocus;
    final inside = f != null && f.ancestors.contains(_node);
    // nur für den innersten Bereich mitschreiben
    if (inside && identical(Pane.containing(f), this)) last = f;
    final act = inside && identical(Pane.containing(f), this);
    if (active.value != act) active.value = act;
  }

  /// Ist der Bereich zu sehen (nicht verdeckt oder neben dem Bildschirm)?
  bool get visible {
    if (!mounted) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    final screen = MediaQuery.sizeOf(context);
    final r = box.localToGlobal(Offset.zero) & box.size;
    return r.width > 0 &&
        r.height > 0 &&
        r.left < screen.width &&
        r.right > 0 &&
        r.top < screen.height &&
        r.bottom > 0;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_track);
    if (identical(Pane._all[widget.id], this)) Pane._all.remove(widget.id);
    _node.dispose();
    active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    child: widget.builder == null
        ? widget.child
        : ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, a, child) => widget.builder!(context, a, child!),
            child: widget.child,
          ),
  );
}

/// Merkt sich, ob gerade ein Menü, Dialog oder Popover offen ist (für den
/// Menü-Modus der Tastenbelegung), und ob zuletzt die Tastatur benutzt
/// wurde – dann ist in einem frisch geöffneten Menü gleich die erste Zeile
/// gewählt (wie in den Auswahllisten von Helix).
class ModalTracker extends NavigatorObserver {
  ModalTracker._();
  static final instance = ModalTracker._();

  final _stack = <Route<dynamic>>[];

  /// Zuletzt eine Taste statt der Maus?
  static bool keyboard = false;

  /// Die oberste Route, wenn sie ein Menü/Dialog/Popover ist.
  ModalRoute<dynamic>? get topPopup {
    if (_stack.isEmpty) return null;
    final r = _stack.last;
    return r is PopupRoute ? r : null;
  }

  /// Wird gerufen, wenn per Tastatur ein Menü aufgeht (setzt GlobalShortcuts).
  static void Function(ModalRoute<dynamic> route)? onKeyboardPopup;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    if (route is PopupRoute && keyboard) {
      // erst nach dem Aufbau des Inhalts
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route.isActive) onKeyboardPopup?.call(route);
        });
      });
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0 && newRoute != null) {
      _stack[i] = newRoute;
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
  }
}
