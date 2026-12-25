import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'disc.dart';

/// Zustand eines CD-Laufwerks.
enum DriveStatus {
  /// keine CD, Lade offen, oder das Gerät lässt sich nicht öffnen
  empty,

  /// CD liegt ein, wird aber noch eingelesen (Laufwerk läuft an)
  notReady,

  /// Audio-CD (auch CD-Extra / Mixed Mode mit Audio-Tracks)
  audio,

  /// CD ohne Audio-Tracks (Daten, DVD …)
  other,
}

class DriveState {
  const DriveState(this.status, [this.toc]);
  final DriveStatus status;
  final DiscToc? toc;
}

/// CD-Laufwerke des Systems (`/dev/sr0`, `/dev/sr1` …), nur Linux.
List<String> discDevices() {
  if (!Platform.isLinux) return const [];
  try {
    final names = [
      for (final e in Directory('/sys/class/block').listSync())
        e.path.split('/').last,
    ].where((n) => RegExp(r'^sr\d+$').hasMatch(n)).toList()..sort();
    return [for (final n in names) '/dev/$n'];
  } catch (_) {
    return const [];
  }
}

/// Liest Zustand und Inhaltsverzeichnis des Laufwerks [device] – in einem
/// eigenen Isolate, weil das Laufwerk dabei kurz blockieren kann. Mit
/// [toc] false nur, ob eine CD einliegt (dann [DriveStatus.audio] ohne
/// Inhaltsverzeichnis, auch für andere CDs).
Future<DriveState> readDrive(String device, {bool toc = true}) =>
    Isolate.run(() => _readDrive(device, toc));

/// Wirft die CD in [device] aus. false = ging nicht.
Future<bool> ejectDisc(String device) => Isolate.run(
  () => _withDevice(device, (fd) => _ioctlInt(fd, _eject, 0) == 0) ?? false,
);

// ─── Linux-ioctl (linux/cdrom.h) ─────────────────────────────────────────

const _oNonblock = 0x800; // O_RDONLY | O_NONBLOCK: Lade nicht schließen
const _readTocHeader = 0x5305;
const _readTocEntry = 0x5306;
const _eject = 0x5309;
const _driveStatus = 0x5326;
const _discStatus = 0x5327;
const _slotCurrent = 0x7fffffff; // CDSL_CURRENT

const _cdsNoDisc = 1, _cdsTrayOpen = 2, _cdsDriveNotReady = 3, _cdsDiscOk = 4;
const _cdsAudio = 100, _cdsMixed = 105;
const _leadOut = 0xAA;
const _formatLba = 0x01;
const _dataTrack = 0x04;

final _libc = DynamicLibrary.process();

final _open = _libc
    .lookupFunction<
      Int Function(Pointer<Utf8>, Int, VarArgs<(Int,)>),
      int Function(Pointer<Utf8>, int, int)
    >('open');
final _close = _libc.lookupFunction<Int Function(Int), int Function(int)>(
  'close',
);
final _ioctlPtr = _libc
    .lookupFunction<
      Int Function(Int, UnsignedLong, VarArgs<(Pointer<Void>,)>),
      int Function(int, int, Pointer<Void>)
    >('ioctl');
final _ioctlLong = _libc
    .lookupFunction<
      Int Function(Int, UnsignedLong, VarArgs<(Long,)>),
      int Function(int, int, int)
    >('ioctl');

int _ioctlInt(int fd, int request, int arg) => _ioctlLong(fd, request, arg);

T? _withDevice<T>(String device, T Function(int fd) f) {
  final path = device.toNativeUtf8();
  try {
    final fd = _open(path, _oNonblock, 0);
    if (fd < 0) return null;
    try {
      return f(fd);
    } finally {
      _close(fd);
    }
  } finally {
    calloc.free(path);
  }
}

DriveState _readDrive(String device, bool withToc) =>
    _withDevice(device, (fd) {
      switch (_ioctlInt(fd, _driveStatus, _slotCurrent)) {
        case _cdsNoDisc || _cdsTrayOpen:
          return const DriveState(DriveStatus.empty);
        case _cdsDriveNotReady:
          return const DriveState(DriveStatus.notReady);
        case _cdsDiscOk:
          if (!withToc) return const DriveState(DriveStatus.audio);
        default:
          // Laufwerk ohne Statusabfrage: einfach das Inhaltsverzeichnis lesen
          break;
      }
      final disc = _ioctlInt(fd, _discStatus, 0);
      if (disc != _cdsAudio && disc != _cdsMixed) {
        return const DriveState(DriveStatus.other);
      }
      final toc = _readToc(fd, device);
      if (toc == null) return const DriveState(DriveStatus.notReady);
      if (toc.isEmpty) return const DriveState(DriveStatus.other);
      return DriveState(DriveStatus.audio, toc);
    }) ??
    const DriveState(DriveStatus.empty);

DiscToc? _readToc(int fd, String device) {
  final header = calloc<Uint8>(2); // struct cdrom_tochdr {u8 first, last}
  final entry = calloc<Uint8>(12); // struct cdrom_tocentry
  try {
    if (_ioctlPtr(fd, _readTocHeader, header.cast()) != 0) return null;
    final first = header[0], last = header[1];
    if (first < 1 || last < first || last > 99) return null;
    // (lba, data) oder null bei Fehler; Eintrag 0xAA = Auslaufzone
    (int, bool)? read(int track) {
      for (var i = 0; i < 12; i++) {
        entry[i] = 0;
      }
      entry[0] = track; // cdte_track
      entry[2] = _formatLba; // cdte_format
      if (_ioctlPtr(fd, _readTocEntry, entry.cast()) != 0) return null;
      // Byte 1: cdte_adr (untere 4 Bit), cdte_ctrl (obere 4 Bit)
      final ctrl = entry[1] >> 4;
      final lba = entry.cast<Int32>()[1]; // cdte_addr.lba (Offset 4)
      return (lba, ctrl & _dataTrack != 0);
    }

    final entries = <TocEntry>[];
    for (var n = first; n <= last; n++) {
      final e = read(n);
      if (e == null) return null;
      entries.add(TocEntry(n, e.$1, data: e.$2));
    }
    final out = read(_leadOut);
    if (out == null) return null;
    return DiscToc.fromEntries(device, entries, out.$1);
  } finally {
    calloc.free(header);
    calloc.free(entry);
  }
}
