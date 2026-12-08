import 'dart:io';

import 'package:flutter/material.dart';

import '../library/track.dart';
import '../library/track_sort.dart';
import '../core/music_fs.dart';
import 'folder_picker.dart';
import 'pane.dart';
import 'global_shortcuts.dart';
import 'menu_sheet.dart';
import 'scope.dart';
import 'status_line.dart';
import 'track_actions.dart';
import 'track_list.dart';

/// Ordner: die Musikordner zum Durchblättern, plus Suche.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends State<LibraryPage> {
  final _search = TextEditingController();
  final searchFocus = FocusNode();
  final _folderKey = GlobalKey<FolderViewState>();
  String _query = '';

  /// Offener Ordner der Ordneransicht – dort wird gesucht.
  String _folder = '';

  /// Suche über alles statt nur im offenen Ordner.
  bool _everywhere = false;

  String get _scope => _everywhere ? '' : _folder;
  String get _folderName => _folder.split('/').last;

  @override
  void dispose() {
    _search.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  void focusSearch() => searchFocus.requestFocus();

  /// Zum Musikordner (Suche schließen).
  void goRoot() {
    if (_query.isNotEmpty) {
      _search.clear();
      setState(() {
        _query = '';
        _everywhere = false;
      });
    }
    _folderKey.currentState?.goRoot();
  }

  /// Zurücktaste: erst die Suche schließen, dann Ordner für Ordner nach
  /// oben. false, wenn nichts mehr zurückzugehen ist.
  bool handleBack() {
    if (_query.isNotEmpty) {
      _search.clear();
      setState(() {
        _query = '';
        _everywhere = false;
      });
      return true;
    }
    return _folderKey.currentState?.goUp() ?? false;
  }

  Future<void> _scan() async {
    if (context.settings.musicDir.isEmpty) return _pickFolder();
    await context.library.refresh();
  }

  Future<void> _pickFolder() async {
    final s = context.settings;
    final old = s.musicDir;
    final path = await pickMusicFolder(
      initial: old,
      confirm: 'Musikordner wählen',
    );
    if (path == null || path == old) return;
    await s.setMusicDir(path);
    if (!s.extraMusicDirs.contains(old)) await MusicFs.release(old);
  }

  @override
  Widget build(BuildContext context) {
    final lib = context.library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        return Column(
          children: [
            Padding(
              // Linux: etwas mehr Luft um das Suchfeld
              padding: Platform.isLinux
                  ? const EdgeInsets.fromLTRB(16, 18, 8, 10)
                  : const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: SearchBar(
                      padding: Platform.isLinux
                          ? const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(horizontal: 12),
                            )
                          : null,
                      controller: _search,
                      focusNode: searchFocus,
                      hintText: _folder.isEmpty
                          ? 'Suche${keyHintFor('search')}'
                          : 'In „$_folderName“ suchen${keyHintFor('search')}',
                      leading: const Icon(Icons.search),
                      trailing: [
                        if (_query.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              setState(() {
                                _query = '';
                                _everywhere = false;
                              });
                            },
                          ),
                      ],
                      onChanged: (v) => setState(() => _query = v.trim()),
                      elevation: const WidgetStatePropertyAll(0),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Musikordner wählen',
                    onPressed: lib.scanning ? null : _pickFolder,
                    icon: const Icon(Icons.folder_open),
                  ),
                  IconButton(
                    tooltip: 'Einlesen',
                    onPressed: lib.scanning ? null : _scan,
                    icon: lib.scanning
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            if (lib.scanning) _ScanStatus(progress: lib.scanProgress),
            if (lib.status != null && !lib.scanning)
              Padding(
                padding: Platform.isLinux
                    ? const EdgeInsets.fromLTRB(20, 0, 20, 6)
                    : const EdgeInsets.symmetric(horizontal: 20),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusLine(lib.status, dense: true),
                ),
              ),
            if (lib.hashProgress case (final done, final total)
                when !lib.scanning)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                child: Tooltip(
                  message: 'Prüfsummen für den Sync',
                  child: Row(
                    children: [
                      SizedBox(
                        width: 80,
                        child: LinearProgressIndicator(
                          value: total == 0 ? null : done / total,
                          minHeight: 2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Prüfsummen für den Sync: $done / $total',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            if (_query.isNotEmpty && _folder.isNotEmpty)
              _ScopeRow(
                folder: _folderName,
                everywhere: _everywhere,
                onToggle: () => setState(() => _everywhere = !_everywhere),
              ),
            Expanded(
              // Die Ordneransicht bleibt beim Suchen erhalten (verdeckt),
              // damit man danach im selben Ordner weitermacht.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(
                    offstage: _query.isNotEmpty,
                    child: TickerMode(
                      enabled: _query.isEmpty,
                      child: !lib.loaded
                          ? const Center(child: CircularProgressIndicator())
                          : lib.tracks.isEmpty
                          ? _EmptyLibrary(onScan: _scan, onPick: _pickFolder)
                          : FolderView(
                              key: _folderKey,
                              onFolder: (f) {
                                if (mounted && f != _folder) {
                                  setState(() => _folder = f);
                                }
                              },
                            ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    Positioned.fill(
                      child: _SearchResults(
                        query: _query,
                        under: _scope,
                        onOpenFolder: (f) {
                          _search.clear();
                          setState(() {
                            _query = '';
                            _everywhere = false;
                          });
                          _folderKey.currentState?.open(f);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onScan, required this.onPick});
  final VoidCallback onScan;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.library_music,
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          if (context.settings.musicDir.isNotEmpty)
            Text(folderLabel(context.settings.musicDir)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: onPick,
                icon: const Icon(Icons.folder_open),
                label: const Text('Ordner wählen'),
              ),
              if (context.settings.musicDir.isNotEmpty)
                FilledButton.icon(
                  onPressed: onScan,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Einlesen'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// „In „Bands“ · Überall suchen“ – Umfang der Suche umschalten.
class _ScopeRow extends StatelessWidget {
  const _ScopeRow({
    required this.folder,
    required this.everywhere,
    required this.onToggle,
  });
  final String folder;
  final bool everywhere;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 4),
      child: Row(
        children: [
          Icon(
            everywhere ? Icons.public : Icons.folder_open,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            everywhere ? 'Überall' : 'In „$folder“',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: onToggle,
            child: Text(everywhere ? 'Nur in „$folder“' : 'Überall suchen'),
          ),
        ],
      ),
    );
  }
}

class _SearchResults extends StatelessWidget {
  const _SearchResults({
    required this.query,
    required this.onOpenFolder,
    this.under = '',
  });
  final String query;
  final ValueChanged<String> onOpenFolder;

  /// Nur unterhalb dieses Ordners suchen (leer = überall).
  final String under;

  @override
  Widget build(BuildContext context) {
    final lib = context.library;
    final tracks = lib.search(query, under: under);
    final folders = lib.searchFolders(query, under: under).take(20).toList();
    if (tracks.isEmpty && folders.isEmpty) {
      return const Center(child: Text('Keine Treffer'));
    }
    return TrackListView(
      tracks: tracks,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (folders.isNotEmpty) ...[
            _SectionTitle('Ordner (${folders.length})', Icons.folder_outlined),
            for (final f in folders)
              GestureDetector(
                onSecondaryTapUp: (d) => showFolderMenu(context, f),
                child: ListTile(
                  leading: const Icon(Icons.folder),
                  title: Text(f.split('/').last),
                  subtitle: Text(f),
                  onTap: () => onOpenFolder(f),
                ),
              ),
          ],
          if (tracks.isNotEmpty)
            _SectionTitle(
              'Titel (${tracks.length})',
              Icons.music_note_outlined,
            ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, this.icon);
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 6),
        Text(text, style: Theme.of(context).textTheme.titleSmall),
      ],
    ),
  );
}

// ─── Ordner ──────────────────────────────────────────────────────────────

class FolderView extends StatefulWidget {
  const FolderView({super.key, this.onFolder});

  /// Meldet den offenen Ordner (für die Suche darin).
  final ValueChanged<String>? onFolder;

  @override
  State<FolderView> createState() => FolderViewState();
}

class FolderViewState extends State<FolderView>
    with AutomaticKeepAliveClientMixin {
  String _folder = '';
  String? _reported;

  // ─── Auswahl wie bei Yazi ──────────────────────────────────────────────
  // Mit der Tastatur ist immer eine Zeile gewählt: beim Betreten eines
  // Ordners die erste (bzw. die dort zuletzt gewählte), beim Zurückgehen
  // der Ordner, aus dem man kam. Mausbedienung bleibt davon unberührt.

  /// Fokusknoten je Zeile: `up`, `d:Ordner`, `t:Pfad`.
  final _nodes = <String, FocusNode>{};

  /// Zuletzt gewählte Zeile je Ordner.
  final _cursor = <String, String>{};

  FocusNode _node(String key) => _nodes.putIfAbsent(key, () {
    final n = FocusNode(debugLabel: key);
    n.addListener(() {
      if (n.hasPrimaryFocus) _cursor[_folder] = key;
    });
    return n;
  });

  /// Wurde gerade mit der Tastatur in dieser Liste gewählt?
  bool get _hasCursor => _nodes.values.any((n) => n.hasPrimaryFocus);

  /// Ordner wechseln; mit Tastatur-Auswahl danach [select] bzw. die zuletzt
  /// gewählte bzw. erste Zeile wählen.
  void _go(String to, {String? select}) {
    final keyboard = _hasCursor;
    setState(() => _folder = to);
    if (!keyboard) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _select(select ?? _cursor[to]),
    );
  }

  void _select(String? key) {
    var n = key == null ? null : _nodes[key];
    if (n == null || n.context == null) {
      final lib = context.library;
      final subs = lib.subfolders(_folder);
      final tracks = lib.tracksIn(_folder);
      final first = subs.isNotEmpty
          ? 'd:${_join(subs.first.$1)}'
          : tracks.isNotEmpty
          ? 't:${tracks.first.path}'
          : 'up';
      n = _nodes[first];
    }
    if (n == null || n.context == null) return;
    n.requestFocus();
    Scrollable.ensureVisible(
      n.context!,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Gerade offener Ordner (relativ, leer = Musikordner).
  String get folder => _folder;

  /// Öffnet einen Ordner (z. B. aus der Suche).
  void open(String folder) => _go(folder);

  /// Zum Musikordner (g h).
  void goRoot() => _go('');

  /// Zurücktaste bzw. h: einen Ordner nach oben, dort ist der Ordner
  /// gewählt, aus dem man kommt; false im Musikordner selbst.
  bool goUp() {
    if (_folder.isEmpty) return false;
    final i = _folder.lastIndexOf('/');
    _go(i < 0 ? '' : _folder.substring(0, i), select: 'd:$_folder');
    return true;
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    // Eigene Abhängigkeit von der Bibliothek: const-Widgets werden sonst nicht neu gebaut
    super.build(context);
    return ListenableBuilder(
      listenable: context.library,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    if (_reported != _folder) {
      _reported = _folder;
      final f = _folder;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onFolder?.call(f),
      );
    }
    final lib = context.library;
    final subs = lib.subfolders(_folder);
    final tracks = lib.tracksIn(_folder);
    final parts = _folder.isEmpty ? <String>[] : _folder.split('/');
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Brotkrumen
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: Platform.isLinux
              ? const EdgeInsets.fromLTRB(8, 4, 8, 8)
              : const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: () => _go(''),
                icon: const Icon(Icons.home, size: 18),
                label: const Text('Musik'),
              ),
              for (var i = 0; i < parts.length; i++) ...[
                const Icon(Icons.chevron_right, size: 18),
                TextButton(
                  onPressed: () => _go(parts.sublist(0, i + 1).join('/')),
                  child: Text(parts[i]),
                ),
              ],
            ],
          ),
        ),
        // Sortierung (gilt für alle Ordner und fürs Abspielen eines Ordners)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton.icon(
              onPressed: () async {
                final settings = context.settings;
                final cur = lib.folderSort;
                final s = await showActionSheet<TrackSort>(
                  context,
                  title: 'Sortieren',
                  subtitle: 'Ordner und Titel',
                  icon: Icons.sort,
                  items: [
                    for (final s in TrackSort.values)
                      MenuItem(s, s.icon, s.label, selected: s == cur),
                  ],
                );
                if (s != null) await settings.setFolderSort(s.id);
              },
              icon: const Icon(Icons.sort, size: 18),
              label: Text(lib.folderSort.label),
            ),
          ),
        ),
        if (_folder.isNotEmpty)
          ListTile(
            focusNode: _node('up'),
            leading: const Icon(Icons.arrow_upward),
            title: const Text('..'),
            onTap: goUp,
          ),
        for (final (name, count, book) in [
          for (final (n, c) in subs) (n, c, lib.bookIn(_join(n))),
        ])
          GestureDetector(
            onSecondaryTapUp: (d) => showFolderMenu(context, _join(name)),
            child: RowActions(
              onMenu: () => showFolderMenu(context, _join(name)),
              child: ListTile(
                focusNode: _node('d:${_join(name)}'),
                leading: Icon(book == null ? Icons.folder : Icons.menu_book),
                title: Text(name),
                subtitle: Text(
                  book == null
                      ? '$count Titel'
                      : 'Hörbuch · ${book.files.length} '
                            '${book.multiFile ? 'Kapitel' : 'Datei'} · '
                            '${formatDuration(book.total)}',
                ),
                onTap: () => _go(_join(name)),
                trailing: Builder(
                  builder: (c) => IconButton(
                    icon: const Icon(Icons.more_vert),
                    onPressed: () => showFolderMenu(c, _join(name)),
                  ),
                ),
              ),
            ),
          ),
        if (subs.isNotEmpty && tracks.isNotEmpty) const Divider(),
      ],
    );
    return TrackListView(
      // je Ordner eine eigene Liste: beginnt oben
      key: ValueKey(_folder),
      tracks: tracks,
      header: header,
      tapOpensMenu: true,
      focusNodeFor: _node,
    );
  }

  String _join(String name) => _folder.isEmpty ? name : '$_folder/$name';
}

class _ScanStatus extends StatelessWidget {
  const _ScanStatus({required this.progress});
  final (int, int, int) progress;

  @override
  Widget build(BuildContext context) {
    final (found, total, done) = progress;
    final theme = Theme.of(context);
    final text = total == 0 ? 'Suche … $found' : 'Lese ein … $done / $total';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: total == 0 ? null : done / total,
            minHeight: 3,
          ),
        ],
      ),
    );
  }
}
