import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/mync_core.dart';
import '../log.dart';
import '../library/lrc.dart';
import 'lyrics_search_dialog.dart';
import '../library/track.dart';
import 'global_shortcuts.dart';
import 'scope.dart';
import 'status_line.dart';
import '../core/music_fs.dart';

Future<void> showLrcEditor(BuildContext context, Track track) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MyncScope(
        settings: context.settings,
        library: context.library,
        player: context.player,
        child: LrcEditor(track: track),
      ),
    );

/// Pfad der `.lrc`-Datei neben einem Titel.
String lrcPathFor(BuildContext context, Track t) => context.library.abs(
  '${t.folder.isEmpty ? '' : '${t.folder}/'}${t.baseName}.lrc',
);

String _fmt(Duration d) {
  final cs = (d.inMilliseconds / 10).round();
  return '${(cs ~/ 6000).toString().padLeft(2, '0')}:'
      '${((cs ~/ 100) % 60).toString().padLeft(2, '0')}.'
      '${(cs % 100).toString().padLeft(2, '0')}';
}

/// Liedtext anlegen und synchronisieren: Text aus dem Netz laden oder
/// eingeben, dann Zeile für Zeile beim Hören einen Zeitstempel setzen
/// (Eingabetaste), Pausen als Platzhalter. Gespeichert wird in den Tags;
/// nur wo das Format keine Tags schreiben kann, als `.lrc` daneben.
class LrcEditor extends StatefulWidget {
  const LrcEditor({super.key, required this.track});
  final Track track;

  @override
  State<LrcEditor> createState() => _LrcEditorState();
}

class _LrcEditorState extends State<LrcEditor> {
  List<LrcDraftLine>? _lines;
  int _target = 0;
  bool _saving = false;
  bool _writable = true;
  OpStatus? _status;
  final _scroll = ScrollController();
  final _focus = FocusNode();
  static const _rowHeight = 48.0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? text;
    final lrc = lrcPathFor(context, widget.track);
    final abs = context.library.abs(widget.track.path);
    text = await MusicFs.tryReadString(lrc);
    try {
      final tags = await readTags(abs);
      _writable = tags.writable;
      text ??= tags.fields['lyrics']?.join('\n');
    } catch (_) {
      _writable = false;
    }
    if (!mounted) return;
    setState(() {
      _lines = lrcDraftFrom(text);
      _target = _lines!.indexWhere((l) => l.time == null);
      if (_target < 0) _target = 0;
    });
    // noch kein Liedtext: gleich im Netz nachsehen statt abtippen
    if (_lines!.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchOnline();
      });
    }
  }

  Future<void> _searchOnline() async {
    final pick = await showLyricsSearch(context, widget.track);
    if (pick == null || !mounted) return;
    final lines = withIntroPause(lrcDraftFrom(pick.text));
    setState(() {
      _lines = lines;
      _target = lines.indexWhere((l) => l.time == null);
      if (_target < 0) _target = 0;
      _status = OpStatus.ok(
        pick.synced
            ? 'Synchronen Liedtext übernommen – Zeiten bitte prüfen'
            : 'Liedtext übernommen – jetzt synchronisieren',
      );
    });
    logInfo(
      'Liedtext aus dem Netz übernommen (${pick.synced ? 'synchron' : 'Text'}): '
      '${widget.track.path}',
    );
    _reveal();
    _focus.requestFocus();
  }

  /// Platzhalter vor der gewählten Zeile: Hier wird nicht gesungen. Läuft
  /// der Titel, bekommt er gleich die aktuelle Zeit (wie „Zeit setzen“).
  void _pause() {
    final lines = _lines ??= [];
    setState(() {
      final at = lines.isEmpty ? 0 : _target;
      lines.insert(
        at,
        LrcDraftLine.pause(_isCurrent ? context.player.position : null),
      );
      _target = _isCurrent && lines.length > at + 1 ? at + 1 : at;
    });
    _reveal();
  }

  bool get _isCurrent => context.player.queue.current == widget.track.path;

  Future<void> _playThis() async {
    final p = context.player;
    await p.playNext([widget.track.path]);
    await p.next();
  }

  void _stamp() {
    final lines = _lines;
    if (lines == null || lines.isEmpty || !_isCurrent) return;
    setState(() {
      lines[_target].time = context.player.position;
      if (_target < lines.length - 1) _target++;
    });
    _reveal();
  }

  void _back() {
    final lines = _lines;
    if (lines == null || lines.isEmpty) return;
    setState(() {
      if (_target > 0 && lines[_target].time == null) _target--;
      lines[_target].time = null;
    });
    _reveal();
  }

  void _select(int i) {
    setState(() => _target = i.clamp(0, (_lines?.length ?? 1) - 1));
    _reveal();
  }

  void _shift(int ms) {
    final l = _lines?[_target];
    if (l?.time == null) return;
    setState(() {
      final v = l!.time!.inMilliseconds + ms;
      l.time = Duration(milliseconds: v < 0 ? 0 : v);
    });
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        (_target * _rowHeight - 2 * _rowHeight).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  /// Zeilen einzeln hinzufügen: Das Feld bleibt nach jeder Zeile offen
  /// (Eingabe = nächste Zeile), neue Zeilen kommen hinter die gewählte.
  Future<void> _addLines() async {
    final ctrl = TextEditingController();
    final field = FocusNode();
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        void add() {
          final text = ctrl.text.trim();
          if (text.isEmpty) return;
          setState(() {
            final lines = _lines ??= [];
            final at = lines.isEmpty ? 0 : _target + 1;
            lines.insert(at, LrcDraftLine(text));
            _target = at;
          });
          ctrl.clear();
          field.requestFocus();
          _reveal();
        }

        return AlertDialog(
          title: const Text('Zeile hinzufügen'),
          content: SizedBox(
            width: 520,
            child: TextField(
              controller: ctrl,
              focusNode: field,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                hintText: 'Text der Zeile',
                helperText: 'Eingabe: nächste Zeile',
              ),
              // Feld bleibt offen und fokussiert für die nächste Zeile
              onSubmitted: (_) => add(),
              onEditingComplete: () {},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fertig'),
            ),
            FilledButton(onPressed: add, child: const Text('Hinzufügen')),
          ],
        );
      },
    );
    // nicht sofort entsorgen: der Dialog blendet noch aus
    Future<void>.delayed(const Duration(seconds: 1), () {
      ctrl.dispose();
      field.dispose();
    });
    if (mounted) _focus.requestFocus();
  }

  /// Eine Zeile ändern oder löschen (ihr Zeitstempel bleibt erhalten).
  Future<void> _editLine(int i) async {
    final lines = _lines;
    if (lines == null || i < 0 || i >= lines.length) return;
    _select(i);
    final ctrl = TextEditingController(
      text: lines[i].isPause ? '♪' : lines[i].text,
    );
    final time = lines[i].time;
    // null = abbrechen, '' = löschen, sonst neuer Text
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Expanded(
              child: Text(time == null ? 'Zeile' : 'Zeile · ${_fmt(time)}'),
            ),
            IconButton(
              tooltip: 'Zeile löschen',
              onPressed: () => Navigator.pop(ctx, ''),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Übernehmen'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
    if (result == null || !mounted) return;
    setState(() {
      if (result.isEmpty) {
        lines.removeAt(i);
        _target = lines.isEmpty ? 0 : _target.clamp(0, lines.length - 1);
      } else {
        lines[i].text = result == '♪' ? '' : result;
      }
    });
    _focus.requestFocus();
  }

  Future<void> _editText() async {
    final old = _lines ?? [];
    // Platzhalter erscheinen als „♪“ und bleiben so erhalten
    final ctrl = TextEditingController(
      text: old.map((l) => l.isPause ? '♪' : l.text).join('\n'),
    );
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Text'),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            minLines: 12,
            maxLines: 20,
            decoration: const InputDecoration(
              hintText: '…',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Übernehmen'),
          ),
        ],
      ),
    );
    // nicht sofort entsorgen: der Dialog blendet noch aus
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
    if (text == null || !mounted) return;
    final rows = [
      for (final l in text.split(RegExp(r'\r?\n')))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    setState(() {
      // Zeiten bleiben je Zeilennummer erhalten
      _lines = withIntroPause([
        for (var i = 0; i < rows.length; i++)
          LrcDraftLine(
            rows[i] == '♪' ? '' : rows[i],
            i < old.length ? old[i].time : null,
          ),
      ]);
      _target = _lines!.indexWhere((l) => l.time == null);
      if (_target < 0) _target = 0;
    });
    _focus.requestFocus();
  }

  Future<void> _save() async {
    final lines = _lines!;
    final t = widget.track;
    final lib = context.library;
    final text = formatLrc(
      lines,
      title: t.hasTitle ? t.title : null,
      artist: t.artists.isEmpty ? null : t.artist,
    );
    setState(() {
      _saving = true;
      _status = const OpStatus.busy('Speichere …');
    });
    try {
      final lrc = lrcPathFor(context, t);
      final toTags = _writable;
      if (toTags) {
        final abs = lib.abs(t.path);
        final tags = await readTags(abs);
        await writeTags(abs, {
          ...tags.fields,
          'lyrics': [text.trimRight()],
        });
        // eine alte .lrc hätte Vorrang – entfernen
        if (await MusicFs.exists(lrc)) await MusicFs.delete(lrc);
        await lib.refresh();
      } else {
        await MusicFs.writeString(lrc, text);
      }
      lib.lyricsChanged();
      logInfo(
        'Liedtext gespeichert (${toTags ? 'Tags' : '.lrc, Format ohne Tags'}): '
        '${t.path}, ${lines.where((l) => l.time != null).length} von '
        '${lines.length} Zeilen mit Zeit',
      );
      if (mounted) Navigator.pop(context);
    } catch (e, st) {
      logError('Lyrics speichern fehlgeschlagen: ${t.path}', e, st);
      setState(() {
        _saving = false;
        _status = OpStatus.error(shortError(e, 'Fehlgeschlagen'));
      });
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    switch (e.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _stamp();
      case LogicalKeyboardKey.backspace:
        _back();
      case LogicalKeyboardKey.keyP:
        _pause();
      case LogicalKeyboardKey.arrowUp:
        _select(_target - 1);
      case LogicalKeyboardKey.arrowDown:
        _select(_target + 1);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        _shift(-100);
      case LogicalKeyboardKey.add ||
          LogicalKeyboardKey.numpadAdd ||
          LogicalKeyboardKey.equal:
        _shift(100);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final player = context.player;
    final lines = _lines;
    final timed = lines?.where((l) => l.time != null).length ?? 0;
    // Handy: ganzer Bildschirm statt eines zu schmalen Dialogs
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final Widget content = lines == null
        ? const Center(child: CircularProgressIndicator())
        : ListenableBuilder(
            listenable: player,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_isCurrent)
                  Card(
                    color: theme.colorScheme.secondaryContainer,
                    child: ListTile(
                      title: const Text('Titel abspielen'),
                      trailing: FilledButton.icon(
                        onPressed: _playThis,
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Abspielen'),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    IconButton(
                      tooltip: '5 s zurück',
                      onPressed: _isCurrent
                          ? () =>
                                player.seekRelative(const Duration(seconds: -5))
                          : null,
                      icon: const Icon(Icons.replay_5),
                    ),
                    IconButton.filled(
                      tooltip: 'Wiedergabe/Pause${keyHint('Leertaste')}',
                      onPressed: _isCurrent ? player.playPause : null,
                      icon: Icon(
                        player.playing ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                    IconButton(
                      tooltip: '5 s vor',
                      onPressed: _isCurrent
                          ? () =>
                                player.seekRelative(const Duration(seconds: 5))
                          : null,
                      icon: const Icon(Icons.forward_5),
                    ),
                    const SizedBox(width: 8),
                    StreamBuilder<Duration>(
                      stream: player.player.stream.position,
                      builder: (context, _) => Text(
                        _isCurrent ? _fmt(player.position) : '--:--.--',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$timed / ${lines.length}',
                      style: theme.textTheme.bodySmall,
                    ),
                    IconButton(
                      tooltip: 'Liedtext im Internet suchen',
                      onPressed: _searchOnline,
                      icon: const Icon(Icons.travel_explore),
                    ),
                    if (!narrow)
                      IconButton(
                        tooltip: 'Zeile hinzufügen',
                        onPressed: _addLines,
                        icon: const Icon(Icons.playlist_add),
                      ),
                    IconButton(
                      tooltip: 'Ganzen Text bearbeiten',
                      onPressed: _editText,
                      icon: const Icon(Icons.edit_note),
                    ),
                  ],
                ),
                const Divider(height: 8),
                Expanded(
                  // noch kein Text: Zeilen einzeln oder alles auf einmal
                  child: lines.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Noch kein Text',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _searchOnline,
                                icon: const Icon(Icons.travel_explore),
                                label: const Text('Im Internet suchen'),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _addLines,
                                icon: const Icon(Icons.playlist_add),
                                label: const Text('Zeile hinzufügen'),
                              ),
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _editText,
                                icon: const Icon(Icons.edit_note),
                                label: const Text('Ganzen Text einfügen'),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: _scroll,
                          itemCount: lines.length,
                          itemExtent: _rowHeight,
                          itemBuilder: (context, i) {
                            final l = lines[i];
                            final active = i == _target;
                            return Material(
                              color: active
                                  ? theme.colorScheme.primaryContainer
                                  : Colors.transparent,
                              child: InkWell(
                                onTap: () => _select(i),
                                onLongPress: () => _editLine(i),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 96,
                                      child: TextButton(
                                        onPressed: l.time == null || !_isCurrent
                                            ? null
                                            : () => player.seek(l.time!),
                                        child: Text(
                                          l.time == null ? '–' : _fmt(l.time!),
                                          style: const TextStyle(
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        l.isPause ? '♪  Pause' : l.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            (active
                                                    ? theme.textTheme.titleSmall
                                                    : theme
                                                          .textTheme
                                                          .bodyMedium)
                                                ?.copyWith(
                                                  fontStyle: l.isPause
                                                      ? FontStyle.italic
                                                      : null,
                                                  color: l.isPause
                                                      ? theme
                                                            .colorScheme
                                                            .onSurfaceVariant
                                                      : null,
                                                ),
                                      ),
                                    ),
                                    if (active)
                                      IconButton(
                                        tooltip: 'Zeile bearbeiten',
                                        onPressed: () => _editLine(i),
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                    if (active && l.time != null) ...[
                                      IconButton(
                                        tooltip: '0,1 s früher (−)',
                                        onPressed: () => _shift(-100),
                                        icon: const Icon(Icons.remove),
                                      ),
                                      IconButton(
                                        tooltip: '0,1 s später (+)',
                                        onPressed: () => _shift(100),
                                        icon: const Icon(Icons.add),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 8),
                // auf dem Handy: „Zeit setzen“ antippen statt Tasten
                Flex(
                  direction: narrow ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: narrow
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.center,
                  children: [
                    if (narrow)
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _isCurrent && lines.isNotEmpty
                                  ? _stamp
                                  : null,
                              icon: const Icon(Icons.timer_outlined),
                              label: const Text('Zeit setzen'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _pause,
                            icon: const Icon(Icons.music_off_outlined),
                            label: const Text('Pause'),
                          ),
                          const SizedBox(width: 8),
                          IconButton.outlined(
                            tooltip: 'Zurück',
                            onPressed: lines.isEmpty ? null : _back,
                            icon: const Icon(Icons.undo),
                          ),
                        ],
                      )
                    else ...[
                      FilledButton.icon(
                        onPressed: _isCurrent && lines.isNotEmpty
                            ? _stamp
                            : null,
                        icon: const Icon(Icons.timer_outlined),
                        label: Text('Zeit setzen${keyHint('Eingabe')}'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _pause,
                        icon: const Icon(Icons.music_off_outlined),
                        label: Text('Pause${keyHint('P')}'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: lines.isEmpty ? null : _back,
                        icon: const Icon(Icons.undo),
                        label: Text('Zurück${keyHint('Rücktaste')}'),
                      ),
                      const Spacer(),
                    ],
                    if (narrow) const SizedBox(height: 8),
                    if (narrow)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton.icon(
                          onPressed: _addLines,
                          icon: const Icon(Icons.playlist_add),
                          label: const Text('Zeile hinzufügen'),
                        ),
                      ),
                    if (!_writable)
                      Text(
                        'Format ohne Tags – Speichern als .lrc',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: StatusLine(_status),
                  ),
              ],
            ),
          );
    final canSave = !_saving && (lines?.isNotEmpty ?? false);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: narrow
          ? Dialog.fullscreen(
              child: Scaffold(
                appBar: AppBar(
                  leading: IconButton(
                    tooltip: 'Abbrechen',
                    icon: const Icon(Icons.close),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                  ),
                  title: Text(
                    widget.track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    TextButton(
                      onPressed: canSave ? _save : null,
                      child: const Text('Speichern'),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: content,
                  ),
                ),
              ),
            )
          : AlertDialog(
              title: Text(widget.track.title),
              content: SizedBox(width: 680, height: 520, child: content),
              actions: [
                TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: const Text('Abbrechen'),
                ),
                FilledButton(
                  onPressed: canSave ? _save : null,
                  child: const Text('Speichern'),
                ),
              ],
            ),
    );
  }
}
