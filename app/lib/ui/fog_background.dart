import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../log.dart';
import 'scope.dart';

/// Hintergrund unter Linux: ruhiger Nebel (`shaders/fog.frag`) hinter
/// leicht durchscheinenden Flächen. Er folgt nicht der Musik und bewegt
/// sich – je nach Einstellung – gar nicht oder sehr langsam; dafür reichen
/// 4 Bilder pro Sekunde (Timer statt Ticker, kein Dauerzeichnen mit 60 fps),
/// gerechnet in einem Viertel der Auflösung und weich hochgezogen – der
/// Nebel ist ohnehin unscharf, und so bleibt es auch auf schwacher Grafik leicht.
/// Verdeckt (Seite im Hintergrund) bleibt er stehen.
///
/// Anderswo, abgeschaltet oder ohne Shader: die schlichte Hintergrundfarbe.
class FogBackground extends StatefulWidget {
  const FogBackground({super.key, required this.child, this.strength = 1.0});

  final Widget child;

  /// Stärke dieses Hintergrunds (Wiedergabebildschirm etwas kräftiger).
  final double strength;

  static bool get supported => Platform.isLinux;

  @override
  State<FogBackground> createState() => _FogBackgroundState();
}

class _FogBackgroundState extends State<FogBackground> {
  static Future<ui.FragmentProgram?>? _program;

  static Future<ui.FragmentProgram?> _load() => _program ??= () async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/fog.frag');
    } catch (e) {
      logWarning('Nebel-Shader nicht geladen: $e');
      return null;
    }
  }();

  /// Gemeinsame Uhr, damit der Nebel beim Seitenwechsel nicht springt.
  static final _clock = Stopwatch()..start();
  static double _frozenAt = 0;

  ui.FragmentShader? _shader;
  final _time = ValueNotifier<double>(_frozenAt);
  Timer? _timer;
  ValueListenable<TickerModeData>? _tickerMode;

  @override
  void initState() {
    super.initState();
    if (FogBackground.supported) {
      _load().then((p) {
        if (!mounted || p == null) return;
        setState(() => _shader = p.fragmentShader());
        _update();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tm = TickerMode.getValuesNotifier(context);
    if (!identical(tm, _tickerMode)) {
      _tickerMode?.removeListener(_update);
      _tickerMode = tm..addListener(_update);
    }
    _update();
  }

  /// Timer an, wenn „langsam“ eingestellt und die Seite sichtbar ist.
  void _update() {
    if (!mounted) return;
    final slow =
        _shader != null &&
        context.settings.fog == 'slow' &&
        (_tickerMode?.value.enabled ?? true) &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (slow && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        _frozenAt = _clock.elapsedMilliseconds / 1000;
        _time.value = _frozenAt;
      });
    } else if (!slow && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tickerMode?.removeListener(_update);
    _time.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.settings;
    final base = Theme.of(context).colorScheme.surfaceDim;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, child) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _update());
        final shader = _shader;
        final Widget bg = shader == null || settings.fog == 'off'
            ? ColoredBox(color: base)
            : RepaintBoundary(
                child: CustomPaint(
                  painter: _FogPainter(
                    shader,
                    _time,
                    base,
                    Theme.of(context).colorScheme.primary,
                    widget.strength,
                  ),
                ),
              );
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: bg),
            child!,
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _FogPainter extends CustomPainter {
  _FogPainter(this.shader, this.time, this.base, this.accent, this.strength)
    : super(repaint: time);

  final ui.FragmentShader shader;
  final ValueNotifier<double> time;
  final Color base, accent;
  final double strength;

  /// Verkleinerung beim Rechnen (je Achse).
  static const _scale = 4;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = (size.width / _scale).ceil(), h = (size.height / _scale).ceil();
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    f(w.toDouble());
    f(h.toDouble());
    f(time.value);
    f(strength);
    for (final c in [base, accent]) {
      f(c.r);
      f(c.g);
      f(c.b);
    }
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..shader = shader,
    );
    final img = rec.endRecording().toImageSync(w, h);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    img.dispose();
  }

  @override
  bool shouldRepaint(_FogPainter old) =>
      old.shader != shader ||
      old.base != base ||
      old.accent != accent ||
      old.strength != strength;
}
