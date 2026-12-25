import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui show AppExitType, ImageByteFormat, instantiateImageCodec;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';

import '../log.dart';
import '../player/player_controller.dart';

/// Fenster verstecken und wieder zeigen (Linux, GTK-Runner, Kanal
/// `mync/window`).
class WindowControl {
  static const channel = MethodChannel('mync/window');

  static Future<void> _call(String method) async {
    if (!Platform.isLinux) return;
    try {
      await channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Test oder anderer Runner
    }
  }

  /// Kommandozeile eines weiteren Starts (`mync --cd` …, siehe cli.dart).
  static void Function(List<String> args)? onCommandLine;

  static Future<void> hide() => _call('hide');
  static Future<void> show() => _call('show');
  static Future<void> toggle() => _call('toggle');
}

/// Was das Trayicon gerade zeigt.
class TrayState {
  const TrayState({required this.playing, this.title, this.artist});

  final bool playing;
  final String? title;
  final String? artist;

  /// Kurztext für Tooltip und erste Menüzeile, z. B. „Titel – Interpret“.
  String? get nowPlaying {
    final t = title;
    if (t == null || t.isEmpty) return null;
    final a = artist;
    return a == null || a.isEmpty ? t : '$t – $a';
  }

  String get tooltip => nowPlaying ?? 'mync';

  @override
  bool operator ==(Object other) =>
      other is TrayState &&
      other.playing == playing &&
      other.title == title &&
      other.artist == artist;

  @override
  int get hashCode => Object.hash(playing, title, artist);
}

/// Ein Eintrag im Traymenü.
class TrayMenuItem {
  const TrayMenuItem(this.id, this.label, {this.action, this.enabled = true})
    : separator = false;
  const TrayMenuItem.separator(this.id)
    : label = '',
      action = null,
      enabled = true,
      separator = true;

  final int id;
  final String label;

  /// Befehl beim Anklicken: play_pause, next, stop, show, quit.
  final String? action;
  final bool enabled;
  final bool separator;
}

/// Das Traymenü zu [s] (für das D-Bus-Menü; das XEmbed-Icon baut dasselbe
/// in C nach, siehe linux/runner/my_application.cc).
List<TrayMenuItem> trayMenu(TrayState s) => [
  if (s.nowPlaying != null) ...[
    TrayMenuItem(1, s.nowPlaying!, enabled: false),
    const TrayMenuItem.separator(2),
  ],
  TrayMenuItem(3, s.playing ? 'Pause' : 'Abspielen', action: 'play_pause'),
  const TrayMenuItem(4, 'Nächster Titel', action: 'next'),
  const TrayMenuItem(5, 'Stopp', action: 'stop'),
  const TrayMenuItem.separator(6),
  const TrayMenuItem(7, 'mync anzeigen', action: 'show'),
  const TrayMenuItem.separator(8),
  const TrayMenuItem(9, 'Beenden', action: 'quit'),
];

/// Trayicon unter Linux: Wiedergabe pausieren, nächster Titel, Stopp und
/// das (mit Esc versteckte) Fenster wieder zeigen.
///
/// Bevorzugt StatusNotifierItem über D-Bus (KDE, GNOME mit AppIndicator-
/// Erweiterung, waybar …); gibt es dafür keinen Empfänger, das klassische
/// XEmbed-Trayicon von GTK (i3bar, polybar, XFCE …).
class Tray {
  Tray(this.player);

  final PlayerController player;

  static Tray? instance;

  /// Gibt es ein Trayicon, über das sich das Fenster zurückholen lässt?
  bool get available => _sni != null || _statusIcon;

  DBusClient? _client;
  _StatusNotifierItem? _sni;
  _DBusMenu? _menu;
  bool _statusIcon = false;
  TrayState? _last;
  StreamSubscription<DBusNameOwnerChangedEvent>? _watcherSub;

  static const _watcher = 'org.kde.StatusNotifierWatcher';

  TrayState get _state {
    final t = player.currentTrack;
    return TrayState(
      playing: player.playing,
      title: t?.title,
      artist: t == null
          ? null
          : (t.artists.isEmpty ? t.artist : t.artists.join(', ')),
    );
  }

  Future<void> start() async {
    if (!Platform.isLinux) return;
    WindowControl.channel.setMethodCallHandler((call) async {
      if (call.method == 'trayAction') await run(call.arguments as String);
      if (call.method == 'commandLine') {
        WindowControl.onCommandLine?.call(
          (call.arguments as List).cast<String>(),
        );
      }
      return null;
    });
    final icon = await _iconName();
    if (!await _startSni(icon)) {
      try {
        _statusIcon =
            await WindowControl.channel.invokeMethod<bool>('statusIcon') ??
            false;
      } on MissingPluginException {
        _statusIcon = false;
      }
    }
    logInfo(
      _sni != null
          ? 'Trayicon: StatusNotifierItem'
          : (_statusIcon ? 'Trayicon: XEmbed' : 'Trayicon: keins verfügbar'),
    );
    player.addListener(_onChange);
    _onChange();
  }

  /// „mync“ aus dem Icon-Thema, sonst leer (dann [_iconPixmap]).
  Future<String> _iconName() async {
    try {
      return await WindowControl.channel.invokeMethod<String>('iconName') ?? '';
    } on MissingPluginException {
      return 'mync';
    }
  }

  /// assets/tray.png als StatusNotifierItem-Pixmap (ARGB32, Big Endian).
  static Future<DBusValue> _iconPixmap() async {
    try {
      final data = await rootBundle.load('assets/tray.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final image = (await codec.getNextFrame()).image;
      final rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!.buffer.asUint8List();
      final argb = Uint8List(rgba.length);
      for (var i = 0; i < rgba.length; i += 4) {
        argb[i] = rgba[i + 3];
        argb[i + 1] = rgba[i];
        argb[i + 2] = rgba[i + 1];
        argb[i + 3] = rgba[i + 2];
      }
      return DBusArray(DBusSignature('(iiay)'), [
        DBusStruct([
          DBusInt32(image.width),
          DBusInt32(image.height),
          DBusArray.byte(argb),
        ]),
      ]);
    } catch (e) {
      logInfo('Trayicon-Bild nicht geladen: $e');
      return DBusArray(DBusSignature('(iiay)'));
    }
  }

  Future<bool> _startSni(String icon) async {
    try {
      final client = DBusClient.session();
      if (!await client.nameHasOwner(_watcher)) {
        await client.close();
        return false;
      }
      final busName = 'org.kde.StatusNotifierItem-$pid-1';
      await client.requestName(busName);
      final menu = _DBusMenu(this);
      final sni = _StatusNotifierItem(
        this,
        icon,
        icon.isEmpty ? await _iconPixmap() : DBusArray(DBusSignature('(iiay)')),
      );
      await client.registerObject(menu);
      await client.registerObject(sni);
      _client = client;
      _menu = menu;
      _sni = sni;
      await _register(busName);
      // Leiste neu gestartet: wieder anmelden
      _watcherSub = client.nameOwnerChanged
          .where((e) => e.name == _watcher && e.newOwner != null)
          .listen((_) => unawaited(_register(busName)));
      return true;
    } catch (e) {
      logInfo('StatusNotifierItem nicht möglich: $e');
      await _client?.close();
      _client = null;
      _sni = null;
      _menu = null;
      return false;
    }
  }

  Future<void> _register(String busName) async {
    try {
      await _client?.callMethod(
        destination: _watcher,
        path: DBusObjectPath('/StatusNotifierWatcher'),
        interface: _watcher,
        name: 'RegisterStatusNotifierItem',
        values: [DBusString(busName)],
        replySignature: DBusSignature(''),
      );
    } catch (e) {
      logInfo('Trayicon nicht angemeldet: $e');
    }
  }

  void _onChange() {
    final s = _state;
    if (s == _last) return;
    _last = s;
    _menu?.update();
    _sni?.update();
    if (_statusIcon) {
      unawaited(
        WindowControl.channel
            .invokeMethod<void>('statusIconUpdate', {
              'playing': s.playing,
              'tooltip': s.tooltip,
            })
            .catchError((_) {}),
      );
    }
  }

  /// Führt einen Befehl aus dem Traymenü aus.
  Future<void> run(String action) async {
    switch (action) {
      case 'play_pause':
        await player.playPause();
      case 'next':
        await player.next();
      case 'stop':
        await player.stop();
      case 'show':
        await WindowControl.show();
      case 'toggle':
        await WindowControl.toggle();
      case 'quit':
        await ServicesBinding.instance.exitApplication(
          ui.AppExitType.cancelable,
        );
    }
  }

  Future<void> stop() async {
    player.removeListener(_onChange);
    await _watcherSub?.cancel();
    await _client?.close();
  }
}

const _sniIf = 'org.kde.StatusNotifierItem';

class _StatusNotifierItem extends DBusObject {
  _StatusNotifierItem(this.tray, this.icon, this.pixmap)
    : super(DBusObjectPath('/StatusNotifierItem'));

  final Tray tray;

  /// Name im Icon-Thema oder leer – dann gilt [pixmap].
  final String icon;
  final DBusValue pixmap;

  DBusValue get _toolTip => DBusStruct([
    DBusString(icon),
    pixmap,
    const DBusString('mync'),
    DBusString(tray._last?.nowPlaying ?? ''),
  ]);

  Map<String, DBusValue> _props() => {
    'Category': const DBusString('ApplicationStatus'),
    'Id': const DBusString('mync'),
    'Title': const DBusString('mync'),
    'Status': const DBusString('Active'),
    'WindowId': const DBusInt32(0),
    'IconName': DBusString(icon),
    'IconPixmap': pixmap,
    'OverlayIconName': const DBusString(''),
    'AttentionIconName': const DBusString(''),
    'ToolTip': _toolTip,
    'ItemIsMenu': const DBusBoolean(false),
    'Menu': DBusObjectPath('/MenuBar'),
  };

  void update() {
    unawaited(emitSignal(_sniIf, 'NewToolTip').catchError((_) {}));
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _sniIf) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'Activate':
        await tray.run('toggle');
      case 'SecondaryActivate': // mittlere Maustaste
        await tray.run('play_pause');
      case 'Scroll':
        final delta = call.values[0].asInt32();
        final p = tray.player;
        await p.setVolume((p.volume + (delta > 0 ? 5 : -5)).clamp(0, 100));
      case 'ContextMenu':
        break; // Menü zeigt der Host über /MenuBar
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final v = interface == _sniIf ? _props()[name] : null;
    if (v == null) return DBusMethodErrorResponse.unknownProperty();
    return DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(interface == _sniIf ? _props() : {});
}

const _menuIf = 'com.canonical.dbusmenu';

/// Menü nach dem dbusmenu-Protokoll (das liest der Host des Trayicons).
class _DBusMenu extends DBusObject {
  _DBusMenu(this.tray) : super(DBusObjectPath('/MenuBar'));

  final Tray tray;
  int _revision = 1;

  List<TrayMenuItem> get _items =>
      trayMenu(tray._last ?? const TrayState(playing: false));

  void update() {
    _revision++;
    unawaited(
      emitSignal(_menuIf, 'LayoutUpdated', [
        DBusUint32(_revision),
        const DBusInt32(0),
      ]).catchError((_) {}),
    );
  }

  static Map<String, DBusValue> _itemProps(TrayMenuItem i) => i.separator
      ? {'type': const DBusVariant(DBusString('separator'))}
      : {
          'label': DBusVariant(DBusString(i.label)),
          'enabled': DBusVariant(DBusBoolean(i.enabled)),
          'visible': const DBusVariant(DBusBoolean(true)),
        };

  static DBusStruct _node(
    int id,
    Map<String, DBusValue> props,
    List<DBusValue> children,
  ) => DBusStruct([
    DBusInt32(id),
    DBusDict(DBusSignature('s'), DBusSignature('v'), {
      for (final e in props.entries) DBusString(e.key): e.value,
    }),
    DBusArray(DBusSignature('v'), children),
  ]);

  DBusStruct _layout() => _node(
    0,
    {'children-display': const DBusVariant(DBusString('submenu'))},
    [for (final i in _items) DBusVariant(_node(i.id, _itemProps(i), const []))],
  );

  Map<String, DBusValue>? _propsOf(int id) {
    if (id == 0) {
      return {'children-display': const DBusVariant(DBusString('submenu'))};
    }
    for (final i in _items) {
      if (i.id == id) return _itemProps(i);
    }
    return null;
  }

  Future<void> _clicked(int id) async {
    for (final i in _items) {
      if (i.id == id && i.action != null && i.enabled) {
        await tray.run(i.action!);
      }
    }
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _menuIf) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'GetLayout':
        return DBusMethodSuccessResponse([DBusUint32(_revision), _layout()]);
      case 'GetGroupProperties':
        final ids = call.values[0].asInt32Array();
        final out = <DBusValue>[];
        for (final id in ids.isEmpty ? [0, ..._items.map((i) => i.id)] : ids) {
          final p = _propsOf(id);
          if (p == null) continue;
          out.add(
            DBusStruct([
              DBusInt32(id),
              DBusDict(DBusSignature('s'), DBusSignature('v'), {
                for (final e in p.entries) DBusString(e.key): e.value,
              }),
            ]),
          );
        }
        return DBusMethodSuccessResponse([
          DBusArray(DBusSignature('(ia{sv})'), out),
        ]);
      case 'GetProperty':
        final v = _propsOf(
          call.values[0].asInt32(),
        )?[call.values[1].asString()];
        return DBusMethodSuccessResponse([
          v ?? const DBusVariant(DBusString('')),
        ]);
      case 'Event':
        if (call.values[1].asString() == 'clicked') {
          unawaited(_clicked(call.values[0].asInt32()));
        }
        return DBusMethodSuccessResponse();
      case 'EventGroup':
        for (final e in call.values[0].asArray()) {
          final s = e.asStruct();
          if (s[1].asString() == 'clicked') unawaited(_clicked(s[0].asInt32()));
        }
        return DBusMethodSuccessResponse([DBusArray.int32(const [])]);
      case 'AboutToShow':
        return DBusMethodSuccessResponse([const DBusBoolean(false)]);
      case 'AboutToShowGroup':
        return DBusMethodSuccessResponse([
          DBusArray.int32(const []),
          DBusArray.int32(const []),
        ]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Map<String, DBusValue> _props() => {
    'Version': const DBusUint32(3),
    'TextDirection': const DBusString('ltr'),
    'Status': const DBusString('normal'),
    'IconThemePath': DBusArray.string(const []),
  };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final v = interface == _menuIf ? _props()[name] : null;
    if (v == null) return DBusMethodErrorResponse.unknownProperty();
    return DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(interface == _menuIf ? _props() : {});
}
