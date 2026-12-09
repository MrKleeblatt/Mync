import 'dart:io';

import 'package:flutter/material.dart';

import '../library/track.dart';
import 'scope.dart';

/// Coverbild eines Titels (eingebettet oder aus dem Ordner), sonst ein Platzhalter.
class CoverArt extends StatefulWidget {
  const CoverArt({
    super.key,
    required this.track,
    this.size = 48,
    this.radius,
    this.whole = false,
  });

  final Track? track;
  final double size;

  /// Eckenrundung; ohne Angabe unter Android fast eckig (wie native
  /// Player), sonst leicht gerundet.
  final double? radius;

  double get _radius => radius ?? (Platform.isAndroid ? 2 : 6);

  /// Ganzes Bild zeigen (nicht quadratische Bilder mit Rand) statt das
  /// Quadrat auszufüllen.
  final bool whole;

  @override
  State<CoverArt> createState() => _CoverArtState();
}

/// Zuletzt gefundene Cover (Titelpfad → Bilddatei): So steht das Bild
/// schon im ersten Bild da, wenn derselbe Titel neu gezeigt wird (z. B.
/// Wiedergabebildschirm nach dem Aufziehen), statt kurz den Platzhalter.
final coverCache = <String, String?>{};

Future<String?> cachedCoverFor(BuildContext context, Track t) =>
    context.library.coverFor(t).then((p) {
      if (coverCache.length > 400) coverCache.clear();
      coverCache[t.path] = p;
      return p;
    });

class _CoverArtState extends State<CoverArt> {
  Future<String?>? _future;
  String? _forPath;
  int _version = -1;

  void _resolve() {
    final t = widget.track;
    final version = context.library.coverVersion;
    if (t?.path == _forPath && _future != null && version == _version) return;
    _forPath = t?.path;
    _version = version;
    _future = t == null ? Future.value(null) : cachedCoverFor(context, t);
  }

  @override
  Widget build(BuildContext context) {
    _resolve();
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(widget._radius),
      ),
      child: Icon(
        Icons.music_note,
        size: widget.size * 0.5,
        color: scheme.onSecondaryContainer,
      ),
    );
    return FutureBuilder<String?>(
      future: _future,
      initialData: coverCache[widget.track?.path],
      builder: (context, snap) {
        final path = snap.data;
        if (path == null) return placeholder;
        if (widget.whole) {
          // ohne feste Größe behält das Bild sein Seitenverhältnis; die
          // Rundung folgt dem Bild, nicht dem Quadrat
          final px = (widget.size * MediaQuery.devicePixelRatioOf(context))
              .round();
          return SizedBox.square(
            dimension: widget.size,
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget._radius),
                child: Image.file(
                  File(path),
                  fit: BoxFit.contain,
                  cacheWidth: px,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => placeholder,
                ),
              ),
            ),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget._radius),
          child: Image.file(
            File(path),
            width: widget.size,
            height: widget.size,
            fit: BoxFit.cover,
            cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context))
                .round(),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => placeholder,
          ),
        );
      },
    );
  }
}
