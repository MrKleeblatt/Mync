import 'dart:io';

import 'package:flutter/material.dart';

import '../library/track.dart';
import '../player/disc.dart';
import 'cover_art.dart';
import 'lrc_editor.dart';
import 'menu_sheet.dart';
import 'rename_dialog.dart';
import 'scope.dart';
import 'tag_editor.dart';

/// Aktionen für einen oder mehrere Titel (Kontextmenü, Gruppen-Menü).
enum TrackAction {
  play('Abspielen', Icons.play_arrow),
  shuffle('Zufällig', Icons.shuffle),
  playNext('Als Nächstes', Icons.playlist_play),
  append('Anhängen', Icons.playlist_add),
  newQueue('Neue Warteschlange', Icons.add_to_queue),
  editTags('Tags', Icons.edit),
  syncLyrics('Lyrics', Icons.lyrics_outlined),
  rename('Umbenennen', Icons.drive_file_rename_outline),
  details('Details', Icons.info_outline),
  markAudiobook('Als Hörbuch behandeln', Icons.menu_book),
  unmarkAudiobook('Kein Hörbuch', Icons.library_music_outlined);

  const TrackAction(this.label, this.icon);
  final String label;
  final IconData icon;
}

const singleTrackActions = [
  TrackAction.playNext,
  TrackAction.append,
  TrackAction.newQueue,
  TrackAction.editTags,
  TrackAction.syncLyrics,
  TrackAction.rename,
  TrackAction.details,
];

const groupActions = [
  TrackAction.play,
  TrackAction.shuffle,
  TrackAction.playNext,
  TrackAction.append,
  TrackAction.newQueue,
  TrackAction.editTags,
  TrackAction.rename,
];

/// Menü eines Ordners [folder] (relativ): Gruppen-Aktionen und das
/// Markieren als Hörbuch.
Future<void> showFolderMenu(BuildContext context, String folder) {
  final lib = context.library;
  return showTrackMenu(
    context,
    lib.tracksBelow(folder),
    actions: [
      // Hörbuch: Zufall ergibt keinen Sinn
      for (final a in groupActions)
        if (a != TrackAction.shuffle || lib.bookIn(folder) == null) a,
      lib.isMarkedAudiobook(folder)
          ? TrackAction.unmarkAudiobook
          : TrackAction.markAudiobook,
    ],
    title: folder.isEmpty ? 'Musik' : folder.split('/').last,
    folder: folder,
  );
}

/// Menü beim Antippen eines Titels (Ordneransicht): zuerst Abspielen.
/// Was mit Tracks einer Audio-CD geht.
const discTrackActions = [
  TrackAction.play,
  TrackAction.shuffle,
  TrackAction.playNext,
  TrackAction.append,
  TrackAction.newQueue,
];

const tapTrackActions = [TrackAction.play, ...singleTrackActions];

/// Menü für einen oder mehrere Titel (einheitliches Menü, siehe
/// menu_sheet.dart): Kopf mit Cover, Titel und Künstler bzw. [title]
/// (z. B. Ordnername) und Anzahl.
Future<void> showTrackMenu(
  BuildContext context,
  List<Track> tracks, {
  List<TrackAction> actions = singleTrackActions,
  Future<void> Function()? onPlay,
  String? title,
  String? folder,
}) async {
  if (tracks.isEmpty) return;
  // Tracks einer Audio-CD sind keine Dateien: nur Warteschlangen-Aktionen
  if (tracks.any((t) => isDiscPath(t.path))) {
    actions = [
      for (final a in actions)
        if (discTrackActions.contains(a)) a,
    ];
  }
  final one = tracks.length == 1 && title == null;
  final chosen = await showActionSheet<TrackAction>(
    context,
    title: one ? tracks.first.title : (title ?? '${tracks.length} Titel'),
    subtitle: one
        ? tracks.first.artist
        : title == null
        ? null
        : '${tracks.length} Titel',
    leading: one
        ? CoverArt(track: tracks.first, size: Platform.isLinux ? 34 : 48)
        : Icon(Icons.folder_outlined, size: Platform.isLinux ? 20 : 28),
    items: [for (final a in actions) MenuItem(a, a.icon, a.label)],
  );
  if (chosen == TrackAction.play && onPlay != null) {
    await onPlay();
  } else if (chosen != null && context.mounted) {
    await runTrackAction(context, chosen, tracks, folder: folder);
  }
}

Future<void> runTrackAction(
  BuildContext context,
  TrackAction action,
  List<Track> tracks, {
  String? folder,
}) async {
  if (tracks.isEmpty) return;
  final player = context.player;
  final paths = tracks.map((t) => t.path).toList();
  final messenger = ScaffoldMessenger.maybeOf(context);
  void toast(String s) => messenger?.showSnackBar(
    SnackBar(content: Text(s), duration: const Duration(seconds: 2)),
  );
  final what = tracks.length == 1
      ? '„${tracks.first.title}“'
      : '${tracks.length} Titel';

  switch (action) {
    case TrackAction.play:
      // ein ganzes Hörbuch: in Hörreihenfolge, an der gemerkten Stelle
      final book = context.library.bookOf(paths.first);
      if (book != null &&
          {...book.paths}.containsAll(paths) &&
          paths.length == book.files.length) {
        await player.playTracks(book.paths, name: book.title);
      } else {
        await player.playTracks(paths);
      }
    case TrackAction.shuffle:
      await player.playTracks(paths..shuffle());
    case TrackAction.playNext:
      await player.playNext(paths);
      toast('Als Nächstes: $what');
    case TrackAction.append:
      await player.append(paths);
      toast('Angehängt: $what');
    case TrackAction.newQueue:
      await player.newQueue(paths: paths);
      toast('Neue Warteschlange: ${player.queue.name}');
    case TrackAction.editTags:
      if (context.mounted) await showTagEditor(context, tracks);
    case TrackAction.syncLyrics:
      if (context.mounted) await showLrcEditor(context, tracks.first);
    case TrackAction.rename:
      if (context.mounted) await showRenameDialog(context, tracks);
    case TrackAction.details:
      if (context.mounted) await showTrackDetails(context, tracks.first);
    case TrackAction.markAudiobook || TrackAction.unmarkAudiobook:
      if (folder == null) return;
      final on = action == TrackAction.markAudiobook;
      await context.settings.setAudiobookFolder(folder, on);
      toast(on ? 'Hörbuch: $folder' : 'Kein Hörbuch mehr: $folder');
  }
}

/// Einfacher Texteingabe-Dialog.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String label = '',
  String initial = '',
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) =>
            Navigator.pop(ctx, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            ctx,
            ctrl.text.trim().isEmpty ? null : ctrl.text.trim(),
          ),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<void> showTrackDetails(BuildContext context, Track t) {
  final (plays, last) = context.player.playsFor(t);
  final rows = <(String, String)>[
    ('Titel', t.title),
    ('Künstler', t.artist),
    ('Album', t.albumOrUnknown),
    ('Album-Künstler', t.albumArtist),
    if (t.genres.isNotEmpty) ('Genre', t.genres.join(', ')),
    if (t.composers.isNotEmpty) ('Komponist', t.composers.join(', ')),
    if (t.date != null) ('Jahr', t.date!),
    if (t.trackNo != null) ('Titelnummer', '${t.trackNo}'),
    ('Dauer', formatDuration(t.duration)),
    ('Datei', t.path),
    ('Format', t.extension.toUpperCase()),
    ('Hinzugefügt', _date(t.added)),
    ('Gespielt', '$plays×'),
    if (last != null) ('Zuletzt gehört', _date(last)),
  ];
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Details'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Table(
            columnWidths: const {0: IntrinsicColumnWidth()},
            children: [
              for (final r in rows)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 16, bottom: 6),
                      child: Text(
                        r.$1,
                        style: Theme.of(ctx).textTheme.labelMedium,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SelectableText(r.$2),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Schließen'),
        ),
      ],
    ),
  );
}

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
