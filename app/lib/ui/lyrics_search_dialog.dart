import 'package:flutter/material.dart';

import '../library/lyrics_online.dart';
import '../library/track.dart';
import '../log.dart';
import 'status_line.dart';

/// Gewählter Liedtext aus dem Netz; [synced] = mit Zeitstempeln übernehmen.
class LyricsPick {
  const LyricsPick(this.hit, {required this.synced});
  final OnlineLyrics hit;
  final bool synced;

  /// Text zum Übernehmen (LRC oder reiner Text, instrumental: nur Pause).
  String get text => hit.instrumental && !hit.hasText
      ? '[00:00.00]'
      : (synced ? hit.synced! : hit.plain ?? hit.synced!);
}

/// Sucht sofort nach Titel und Interpret des Stücks; beides lässt sich
/// ändern und neu suchen.
Future<LyricsPick?> showLyricsSearch(
  BuildContext context,
  Track track, {
  LyricsSearch? search,
}) => showDialog<LyricsPick>(
  context: context,
  builder: (_) => _LyricsSearchDialog(track: track, search: search),
);

class _LyricsSearchDialog extends StatefulWidget {
  const _LyricsSearchDialog({required this.track, this.search});
  final Track track;
  final LyricsSearch? search;

  @override
  State<_LyricsSearchDialog> createState() => _LyricsSearchDialogState();
}

class _LyricsSearchDialogState extends State<_LyricsSearchDialog> {
  late final _title = TextEditingController(text: widget.track.title);
  late final _artist = TextEditingController(
    text: widget.track.artists.isEmpty ? '' : widget.track.artists.first,
  );
  late final _search = widget.search ?? LyricsSearch();
  List<OnlineLyrics>? _hits;
  OpStatus? _status;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    final run = ++_run;
    final t = widget.track;
    final title = _title.text.trim();
    final artist = _artist.text.trim();
    // Album und Länge nur, solange nach dem Stück selbst gesucht wird
    final same =
        title == t.title && (t.artists.isEmpty || artist == t.artists.first);
    setState(() {
      _hits = null;
      _status = const OpStatus.busy('Suche bei LRCLIB …');
    });
    try {
      final hits = await _search.find(
        title: title,
        artist: artist,
        album: same ? t.album : null,
        duration: same ? t.duration : null,
      );
      if (!mounted || run != _run) return;
      logInfo('Liedtext-Suche „$artist – $title“: ${hits.length} Treffer');
      setState(() {
        _hits = hits;
        _status = hits.isEmpty ? const OpStatus.error('Nichts gefunden') : null;
      });
    } catch (e, st) {
      logError('Liedtext-Suche fehlgeschlagen: $artist – $title', e, st);
      if (!mounted || run != _run) return;
      setState(() {
        _hits = const [];
        _status = OpStatus.error(shortError(e, 'Suche fehlgeschlagen'));
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  String _len(Duration d) =>
      '${d.inMinutes}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  Widget _tile(ThemeData theme, OnlineLyrics h) {
    final want = widget.track.duration;
    final off = h.duration != null && want > Duration.zero
        ? (h.duration! - want).inSeconds
        : null;
    final kind = h.instrumental && !h.hasText
        ? 'Instrumental'
        : h.synced != null
        ? 'Synchron'
        : 'Nur Text';
    final info = [
      kind,
      ?h.album,
      if (h.duration != null)
        _len(h.duration!) +
            (off == null || off.abs() <= 2
                ? ''
                : ' (${off > 0 ? '+' : '−'}${off.abs()} s)'),
    ].join(' · ');
    final preview = (h.plain ?? '')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(2)
        .join(' / ');
    return ListTile(
      title: Text(
        '${h.title} – ${h.artist}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        preview.isEmpty ? info : '$info\n$preview',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: preview.isNotEmpty,
      leading: Icon(
        h.synced != null
            ? Icons.lyrics
            : h.hasText
            ? Icons.notes
            : Icons.music_note,
        color: h.synced != null ? theme.colorScheme.primary : null,
      ),
      // Synchroner Text lässt sich auch ohne Zeiten übernehmen (z. B. wenn
      // die Länge nicht passt und die Zeiten daneben liegen)
      trailing: h.synced != null && h.plain != null
          ? IconButton(
              tooltip: 'Nur Text übernehmen (ohne Zeiten)',
              icon: const Icon(Icons.notes),
              onPressed: () =>
                  Navigator.pop(context, LyricsPick(h, synced: false)),
            )
          : null,
      onTap: () =>
          Navigator.pop(context, LyricsPick(h, synced: h.synced != null)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hits = _hits;
    return AlertDialog(
      title: const Text('Liedtext im Internet suchen'),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 560,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Titel'),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _find(),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _artist,
                    decoration: const InputDecoration(labelText: 'Interpret'),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _find(),
                  ),
                ),
                IconButton(
                  tooltip: 'Suchen',
                  onPressed: _find,
                  icon: const Icon(Icons.search),
                ),
              ],
            ),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: StatusLine(_status),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: hits == null
                  ? const SizedBox.shrink()
                  : ListView(children: [for (final h in hits) _tile(theme, h)]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'Quelle: lrclib.net · gesendet werden nur Titel, Interpret, '
                'Album und Länge',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
      ],
    );
  }
}
