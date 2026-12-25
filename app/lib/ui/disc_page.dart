import 'dart:io';

import 'package:flutter/material.dart';

import '../library/track.dart';
import '../player/disc.dart';
import '../player/disc_drive.dart';
import '../player/disc_info.dart';
import '../player/disc_watcher.dart';
import 'scope.dart';
import 'track_list.dart';

/// Reiter „Audio-CD“ (nur PC, erscheint mit eingelegter CD): die Tracks der
/// CD wie ein Album – Antippen spielt die CD ab diesem Track in der
/// Warteschlange „Audio-CD“, direkt vom Laufwerk.
class DiscPage extends StatefulWidget {
  const DiscPage({super.key});

  @override
  State<DiscPage> createState() => _DiscPageState();
}

class _DiscPageState extends State<DiscPage> {
  /// Gewähltes Laufwerk, wenn mehrere eine CD haben.
  String? _device;
  bool _ejecting = false;

  Future<void> _eject(DiscToc disc) async {
    final player = context.player;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _ejecting = true);
    // Solange mpv die CD offen hat, gibt das Laufwerk sie nicht her: ihre
    // Tracks verschwinden ohnehin mit der CD aus den Warteschlangen
    await player.onDiscRemoved(disc.device);
    final ok = await ejectDisc(disc.device);
    if (!ok) {
      messenger?.showSnackBar(
        SnackBar(content: Text('${disc.device} lässt sich nicht öffnen')),
      );
    }
    await DiscWatcher.instance.poll();
    if (mounted) setState(() => _ejecting = false);
  }

  @override
  Widget build(BuildContext context) {
    final watcher = DiscWatcher.instance;
    final info = DiscInfo.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([watcher, info, context.settings]),
      builder: (context, _) {
        final discs = watcher.discs;
        if (discs.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.album_outlined, size: 56),
                const SizedBox(height: 16),
                Text(
                  watcher.spinningUp
                      ? 'CD wird eingelesen …'
                      : 'Keine Audio-CD eingelegt',
                ),
              ],
            ),
          );
        }
        final disc = discs.firstWhere(
          (d) => d.device == _device,
          orElse: () => discs.first,
        );
        final player = context.player;
        final tracks = <Track>[for (final p in disc.paths) player.trackOf(p)!];
        final theme = Theme.of(context);
        final release = info.releaseOf(disc);
        final coverPath = info.coverOf(disc);
        final placeholder = Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(Icons.album, size: 64, color: theme.colorScheme.primary),
        );
        return TrackListView(
          key: ValueKey(disc.device),
          tracks: tracks,
          showCover: false,
          showTrackNo: true,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (discs.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final d in discs)
                        ChoiceChip(
                          label: Text(d.device),
                          selected: d.device == disc.device,
                          onSelected: (_) => setState(() => _device = d.device),
                        ),
                    ],
                  ),
                ),
              GroupHeader(
                tracks: tracks,
                title: release?.title ?? discQueueName,
                subtitle: [
                  ?release?.artist,
                  ?release?.date?.split('-').first,
                  if (release == null) disc.device,
                ].join(' · '),
                cover: coverPath == null
                    ? placeholder
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.file(
                          File(coverPath),
                          width: 96,
                          height: 96,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => placeholder,
                        ),
                      ),
                actions: [
                  IconButton(
                    tooltip: 'Auswerfen',
                    onPressed: _ejecting ? null : () => _eject(disc),
                    icon: const Icon(Icons.eject),
                  ),
                ],
              ),
              if (info.enabled) _MusicBrainzBar(disc: disc),
            ],
          ),
        );
      },
    );
  }
}

/// Stand der Suche bei MusicBrainz für eine CD: Schalter „Namen von
/// MusicBrainz“ (aus, wenn die Treffer nicht passen) und, wenn es mehrere
/// Ausgaben gibt, die Auswahl.
class _MusicBrainzBar extends StatelessWidget {
  const _MusicBrainzBar({required this.disc});
  final DiscToc disc;

  @override
  Widget build(BuildContext context) {
    final info = DiscInfo.instance;
    final theme = Theme.of(context);
    final id = musicBrainzDiscId(disc);
    if (id == null) return const SizedBox.shrink();
    final on = !info.disabledFor(id);
    final lookup = info.lookupOf(disc);
    final release = info.releaseOf(disc);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final String? status = !on
        ? 'Aus für diese CD'
        : switch (lookup?.status) {
            null || DiscLookupStatus.loading => 'Suche bei MusicBrainz …',
            DiscLookupStatus.notFound => 'Bei MusicBrainz nicht gefunden',
            DiscLookupStatus.failed => 'MusicBrainz nicht erreichbar',
            DiscLookupStatus.found when release != null && !release.exact =>
              'Nur ähnliche CD gefunden – Namen prüfen',
            _ => null,
          };
    final releases = lookup?.releases ?? const <DiscRelease>[];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(value: on, onChanged: (v) => info.setEnabledFor(id, v)),
              const SizedBox(width: 4),
              const Text('Namen von MusicBrainz'),
            ],
          ),
          if (on && releases.length > 1 && release != null)
            DropdownButton<String>(
              value: release.id,
              isDense: true,
              onChanged: (v) => v == null ? null : info.choose(disc, v),
              items: [
                for (final r in releases)
                  DropdownMenuItem(
                    value: r.id,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Text(r.label, overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ],
            ),
          if (status != null) Text(status, style: small),
          if (on && lookup?.status == DiscLookupStatus.failed)
            TextButton(
              onPressed: () => info.retry(disc),
              child: const Text('Nochmal'),
            ),
        ],
      ),
    );
  }
}
