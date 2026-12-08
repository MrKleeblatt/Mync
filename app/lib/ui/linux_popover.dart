import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Kontextmenüs und Popover unter Linux: statt eines Blatts von unten ein
/// kompaktes Milchglas-Panel direkt an der Maus (Rechtsklick, Antippen
/// einer Zeile) bzw. unter dem Knopf, der es geöffnet hat – wie die
/// Kontextmenüs von KDE und GTK.
class Popover {
  /// Wo zuletzt geklickt wurde (logische Koordinaten des Fensters).
  static Offset? lastPointer;

  static bool _installed = false;

  /// Merkt sich jeden Klick (einmal beim Start aufrufen).
  static void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent) lastPointer = e.position;
    });
  }

  /// Ankerpunkt für ein Popover, das aus [context] heraus geöffnet wird:
  /// Ist [context] ein kleiner Knopf, unter dessen rechter Kante, sonst an
  /// der Maus. Liefert dazu, ob es links vom Punkt aufgehen soll.
  static (Offset, bool) anchorFor(BuildContext context) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final s = box.size;
      if (s.width <= 120 && s.height <= 72) {
        return (box.localToGlobal(Offset(s.width, s.height)), true);
      }
    }
    final p = lastPointer;
    if (p != null) return (p, false);
    final size = MediaQuery.sizeOf(context);
    return (Offset(size.width / 2 - 140, size.height / 3), false);
  }
}

/// Öffnet [child] als Popover (Escape oder Klick daneben schließt).
Future<T?> showPopover<T>(
  BuildContext context, {
  required Widget child,
  double width = 280,
}) {
  final (anchor, leftward) = Popover.anchorFor(context);
  return Navigator.of(context).push(
    _PopoverRoute<T>(
      anchor: anchor,
      leftward: leftward,
      width: width,
      child: child,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: Navigator.of(context).context,
      ),
    ),
  );
}

class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({
    required this.anchor,
    required this.leftward,
    required this.width,
    required this.child,
    required this.capturedThemes,
  });

  final Offset anchor;
  final bool leftward;
  final double width;
  final Widget child;
  final CapturedThemes capturedThemes;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Schließen';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 130);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 90);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return capturedThemes.wrap(
      CustomSingleChildLayout(
        delegate: _PopoverLayout(anchor, leftward, width),
        child: GlassPanel(
          child: Focus(autofocus: true, skipTraversal: true, child: child),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final a = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeIn,
    );
    return FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(begin: 0.96, end: 1.0).animate(a),
        alignment: leftward ? Alignment.topRight : Alignment.topLeft,
        child: child,
      ),
    );
  }
}

/// Legt das Panel an den Anker und hält es im Fenster (klappt bei Platz-
/// mangel nach links bzw. oben um).
class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout(this.anchor, this.leftward, this.width);
  final Offset anchor;
  final bool leftward;
  final double width;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
    maxWidth: min(width, c.maxWidth - 2 * _margin),
    minWidth: min(width, c.maxWidth - 2 * _margin),
    maxHeight: max(0, c.maxHeight - 2 * _margin),
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = leftward ? anchor.dx - child.width : anchor.dx;
    if (x + child.width > size.width - _margin) x = anchor.dx - child.width;
    x = x.clamp(_margin, max(_margin, size.width - child.width - _margin));
    var y = anchor.dy + 2;
    if (y + child.height > size.height - _margin) {
      y = anchor.dy - child.height - 2;
    }
    y = y.clamp(_margin, max(_margin, size.height - child.height - _margin));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      old.anchor != anchor || old.leftward != leftward || old.width != width;
}

/// Milchglas: Hintergrund verschwommen, halbdurchsichtig getönt, feiner
/// heller Rand und weicher Schatten.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 6,
    this.tint = const Color(0xFF1E2024),
    this.opacity = 0.78,
  });

  final Widget child;
  final double radius;
  final Color tint;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tint.withValues(alpha: opacity),
              borderRadius: r,
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}

/// Eintrag eines Linux-Kontextmenüs: flach, kompakt, Hervorhebung beim
/// Überfahren und mit der Tastatur (Pfeiltasten, Enter).
class PopoverItem extends StatelessWidget {
  const PopoverItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final fg = selected ? c.primary : c.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        hoverColor: c.primary.withValues(alpha: 0.16),
        focusColor: c.primary.withValues(alpha: 0.18),
        splashFactory: NoSplash.splashFactory,
        child: SizedBox(
          height: 30,
          child: Row(
            children: [
              const SizedBox(width: 8),
              Icon(
                icon,
                size: 17,
                color: selected ? c.primary : c.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: fg),
                ),
              ),
              if (selected) Icon(Icons.check, size: 15, color: c.primary),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
