// Android: mpv liest content://-Adressen über Dateideskriptoren. media_kit
// öffnet sie selbst, aber einzeln und synchron auf dem UI-Thread – bei einem
// Ordner mit Hunderten Titeln stand die App dann sekundenlang, und Tippen
// wirkte erst danach (auf eine inzwischen andere Ansicht). Hier werden die
// Deskriptoren gesammelt im Hintergrund geöffnet und mpv bekommt `fd://N`.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

/// Dateideskriptoren für content:// über die Hilfsbibliothek von media_kit
/// (dieselbe, die media_kit selbst nutzt, aber ohne dessen Zwischenspeicher).
abstract final class AndroidFd {
  static final _lib = DynamicLibrary.open('libmediakitandroidhelper.so');
  static final _open = _lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>),
        int Function(Pointer<Utf8>)
      >('MediaKitAndroidHelperOpenFileDescriptor');
  static final _close = _lib
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'MediaKitAndroidHelperCloseFileDescriptor',
      );

  /// Neuer Deskriptor (≤ 0: nicht lesbar).
  static int open(String uri) {
    final s = uri.toNativeUtf8();
    try {
      return _open(s);
    } finally {
      malloc.free(s);
    }
  }

  static void close(int fd) => _close(fd);
}

/// Deskriptoren der Wiedergabe, je content://-Adresse einer.
class ContentFds {
  final _fds = <String, int>{};

  static bool _isContent(String uri) =>
      Platform.isAndroid && uri.startsWith('content://');

  /// Öffnet die noch fehlenden Deskriptoren für [uris] in einem
  /// Hintergrund-Isolate (die Oberfläche bleibt bedienbar).
  Future<void> prepare(Iterable<String> uris) async {
    final missing = {
      for (final u in uris)
        if (_isContent(u) && !_fds.containsKey(u)) u,
    }.toList();
    if (missing.isEmpty) return;
    // Jede Freigabe ist ein Aufruf beim Speicheranbieter (~10 ms); der
    // beantwortet mehrere gleichzeitig – daher in Blöcken parallel
    const workers = 8;
    final size = (missing.length / workers).ceil();
    final chunks = [
      for (var i = 0; i < missing.length; i += size)
        missing.sublist(i, min(i + size, missing.length)),
    ];
    final fds = [
      for (final r in await Future.wait([
        for (final c in chunks)
          Isolate.run(() => [for (final u in c) AndroidFd.open(u)]),
      ]))
        ...r,
    ];
    for (final (i, fd) in fds.indexed) {
      if (fd <= 0) continue;
      // inzwischen von einem anderen Aufruf geöffnet: doppelten schließen
      final old = _fds[missing[i]];
      if (old != null) {
        AndroidFd.close(fd);
      } else {
        _fds[missing[i]] = fd;
      }
    }
  }

  /// Adresse für mpv: `fd://N`, wenn vorbereitet; sonst unverändert (dann
  /// öffnet media_kit den Deskriptor selbst).
  String uriFor(String uri) => switch (_fds[uri]) {
    final int fd => 'fd://$fd',
    null => uri,
  };

  /// Schließt alle Deskriptoren außer denen für [keep].
  void retainOnly(Set<String> keep) {
    _fds.removeWhere((uri, fd) {
      if (keep.contains(uri)) return false;
      AndroidFd.close(fd);
      return true;
    });
  }
}
