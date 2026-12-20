import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../providers/sync_provider.dart' show offerSync;
import '../../theme/app_theme.dart';
import '../widgets/art_image.dart';
import '../widgets/artist_avatar.dart';
import '../widgets/dialogs.dart';
import '../widgets/import_playlist.dart';
import '../widgets/sort_button.dart';
import '../../services/song_matcher.dart' show foldText;
import '../../services/track_sort.dart';
import '../widgets/track_selection.dart';
import '../widgets/track_tile.dart';
import 'collection_page.dart';
import 'missing_songs_page.dart';
import 'folder_browser_page.dart';
import 'folder_page.dart';
import 'podcasts_page.dart';
import '../../theme/looks.dart';

enum _Filter { playlists, albums, artists, songs, podcasts }

const _labels = {
  _Filter.playlists: '播放清單',
  _Filter.albums: '專輯',
  _Filter.artists: '演出者',
  _Filter.songs: '歌曲',
  _Filter.podcasts: 'Podcast',
};

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  _Filter _filter = _Filter.playlists;

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  Future<void> _newPlaylist() async {
    final db = ref.read(dbProvider);
    final count = (ref.read(playlistsProvider).value ?? const []).length;
    final name = await promptText(context, title: '為播放清單命名', hint: '我的播放清單 #${count + 1}');
    if (name == null) return;
    final n = name.isEmpty ? '我的播放清單 #${count + 1}' : name;
    final id = await db.createPlaylist(n);
    if (mounted) await offerSync(context, ref, id);
    if (mounted) _push(CollectionPage.playlist(id, n));
  }

  Widget _sortRow(String text, Widget button) => Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(children: [
          Expanded(child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          button,
        ]),
      );

  /// 專輯 / 演出者 search text (null: closed), per tab (1.20.11).
  final _search = <_Filter, String?>{};
  final _boxes = {_Filter.albums: TextEditingController(), _Filter.artists: TextEditingController()};

  @override
  void dispose() {
    for (final c in _boxes.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Whether every word typed is in [text].
  bool _found(_Filter tab, String text) {
    final words = foldText(_search[tab] ?? '').split(' ').where((w) => w.isNotEmpty);
    final hay = foldText(text);
    return words.every(hay.contains);
  }

  /// The count row of 專輯 / 演出者 with a search button; while searching,
  /// the box of a playlist's search in its place.
  Widget _searchRow(_Filter tab, String text, String found, Widget sort) {
    final q = _search[tab];
    final toggle = IconButton(
      tooltip: '搜尋',
      icon: Icon(q == null ? Icons.search : Icons.search_off),
      onPressed: () => setState(() {
        _boxes[tab]!.clear();
        _search[tab] = q == null ? '' : null;
      }),
    );
    if (q == null) return _sortRow(text, Row(mainAxisSize: MainAxisSize.min, children: [toggle, sort]));
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _boxes[tab],
            autofocus: true,
            decoration: InputDecoration(
              hintText: '在${_labels[tab]}裡搜尋',
              isDense: true,
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHigh,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(Looks.of(context).radius(24)), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              suffixText: q.isEmpty ? null : found,
            ),
            onChanged: (v) => setState(() => _search[tab] = v),
          ),
        ),
        toggle,
        sort,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget body;
    switch (_filter) {
      case _Filter.playlists:
        final lists = ref.watch(topLevelPlaylistsProvider).value ?? const [];
        final playlistFolders = ref.watch(playlistFoldersProvider).value ?? const [];
        final favCount = ref.watch(favoriteIdsProvider).value?.length ?? 0;
        final favEpisodes = ref.watch(favoriteEpisodeCountProvider).value ?? 0;
        final hiddenSmart = ref.watch(settingsProvider.select((s) => s.hiddenSmartLists));
        final folders = ref.watch(libraryFoldersProvider).value ?? const [];
        Widget shortcut(IconData icon, String label, VoidCallback onTap) => Material(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(Looks.of(context).radius(8)),
              child: InkWell(
                borderRadius: BorderRadius.circular(Looks.of(context).radius(8)),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    Icon(icon, size: 20, color: AppTheme.accent(context)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ]),
                ),
              ),
            );
        // 本地音樂 / music folders and 瀏覽資料夾: small buttons, not playlist-sized rows.
        final shortcuts = [
          for (final f in folders)
            shortcut(f.path == null ? Icons.phone_android : Icons.folder, '${f.name} · ${f.count} 首', () => _push(CollectionPage.folder(f.path, f.name))),
          shortcut(Icons.folder_open, '瀏覽資料夾', () => _push(const FolderBrowserPage())),
        ];
        body = ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: LayoutBuilder(builder: (context, c) {
              final w = (c.maxWidth - 8) / 2;
              return Wrap(spacing: 8, runSpacing: 8, children: [for (final b in shortcuts) SizedBox(width: w, child: b)]);
            }),
          ),
          ListTile(
            leading: Container(
              width: listArtSize(context),
              height: listArtSize(context),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Looks.of(context).radius(4)),
                gradient: AppTheme.likedGradient(context),
              ),
              child: const Icon(Icons.favorite, color: Colors.white),
            ),
            title: const Text('已按讚的歌曲'),
            subtitle: Text('播放清單 • ${countText(favCount - favEpisodes, favEpisodes)}', style: TextStyle(color: muted)),
            onTap: () => _push(CollectionPage.favorites()),
          ),
          for (final s in SmartList.values.where((s) => !hiddenSmart.contains(s.name)))
            ListTile(
              onLongPress: () => showModalBottomSheet(
                context: context,
                useRootNavigator: true,
                showDragHandle: true,
                builder: (ctx) => SafeArea(
                  child: ListTile(
                    leading: const Icon(Icons.visibility_off_outlined),
                    title: Text('隱藏「${s.label}」'),
                    subtitle: const Text('可以在 設定 → 播放清單 重新顯示'),
                    onTap: () {
                      Navigator.pop(ctx);
                      ref.read(settingsProvider.notifier).setSmartListShown(s.name, false);
                      toast(context, '已隱藏「${s.label}」，可以在設定裡重新顯示');
                    },
                  ),
                ),
              ),
              leading: Container(
                width: listArtSize(context),
                height: listArtSize(context),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(Looks.of(context).radius(4)), color: Theme.of(context).colorScheme.surfaceContainerHigh),
                child: Icon(switch (s) {
                  SmartList.mostPlayed => Icons.local_fire_department_outlined,
                  SmartList.recentlyAdded => Icons.new_releases_outlined,
                  SmartList.notPlayedLately => Icons.history_toggle_off,
                  SmartList.neverPlayed => Icons.fiber_new_outlined,
                }, color: AppTheme.accent(context)),
              ),
              title: Text(s.label),
              subtitle: Text('智慧播放清單 • ${s.description}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted)),
              onTap: () => _push(CollectionPage.smart(s)),
            ),
          for (final f in playlistFolders)
            ListTile(
              leading: PlaylistFolderArt(folder: f, size: listArtSize(context)),
              title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('資料夾 • ${f.count} 個播放清單', style: TextStyle(color: muted)),
              onTap: () => _push(FolderPage(folderId: f.id, name: f.name)),
            ),
          for (final pl in lists)
            ListTile(
              leading: ArtImage(pl.art, size: listArtSize(context), icon: Icons.queue_music),
              title: Text(pl.name),
              subtitle: Text('播放清單 • ${pl.countLabel}', style: TextStyle(color: muted)),
              onTap: () => _push(CollectionPage.playlist(pl.id, pl.name)),
            ),
        ]);
      case _Filter.albums:
        final sort = GroupSort.decode(ref.watch(sortProvider('albums')));
        final albums = sort
            .apply(ref.watch(albumsProvider).value ?? const <Album>[], name: (a) => a.name, count: (a) => a.count, added: (a) => a.added)
            .where((a) => _found(_Filter.albums, '${a.name} ${a.artist}'))
            .toList();
        body = ListView.builder(
          itemCount: albums.length + 1,
          itemBuilder: (_, i) => i == 0
              ? _searchRow(_Filter.albums, '${albums.length} 張專輯', '${albums.length} 張',
                  GroupSortButton(sort: sort, onChanged: (v) => ref.read(sortProvider('albums').notifier).set(v.encode())))
              : ListTile(
                  leading: ArtImage(albums[i - 1].art, size: listArtSize(context)),
                  title: Text(albums[i - 1].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('專輯 • ${albums[i - 1].artist}', maxLines: 1, style: TextStyle(color: muted)),
                  onTap: () => _push(CollectionPage.album(albums[i - 1].name)),
                ),
        );
      case _Filter.artists:
        final sort = GroupSort.decode(ref.watch(sortProvider('artists')));
        final artists = sort
            .apply(ref.watch(artistsProvider).value ?? const <Artist>[], name: (a) => a.name, count: (a) => a.count, added: (a) => a.added)
            .where((a) => _found(_Filter.artists, a.name))
            .toList();
        body = ListView.builder(
          itemCount: artists.length + 1,
          itemBuilder: (_, i) => i == 0
              ? _searchRow(_Filter.artists, '${artists.length} 位演出者', '${artists.length} 位',
                  GroupSortButton(sort: sort, onChanged: (v) => ref.read(sortProvider('artists').notifier).set(v.encode())))
              : ListTile(
                  leading: ArtistAvatar(artists[i - 1], size: listArtSize(context)),
                  title: Text(artists[i - 1].name),
                  subtitle: Text('演出者 • ${artists[i - 1].count} 首', style: TextStyle(color: muted)),
                  onTap: () => _push(CollectionPage.artist(artists[i - 1].name)),
                ),
        );
      case _Filter.songs:
        final sort = TrackSort.decode(ref.watch(sortProvider('songs')), fallback: const TrackSort(TrackSortKey.title));
        final all = ref.watch(tracksProvider).value ?? const <Track>[];
        final tracks = [for (final i in sort.order(all, withMv: ref.watch(mvKeysProvider))) all[i]];
        final handler = ref.read(audioHandlerProvider);
        body = TrackSelectionScope(
          tracks: tracks,
          child: ListView.builder(
          itemCount: tracks.length + 1,
          itemBuilder: (_, i) => i == 0
              ? ListTile(
                  leading: Icon(Icons.shuffle, color: AppTheme.accent(context)),
                  title: Text('隨機播放全部（${tracks.length} 首）'),
                  onTap: tracks.isEmpty ? null : () => handler.playTracks(tracks, shuffle: true),
                  trailing: TrackSortButton(
                    sort: sort,
                    allowCustom: false,
                    onChanged: (v) => ref.read(sortProvider('songs').notifier).set(v.encode()),
                  ),
                )
              : TrackTile(track: tracks[i - 1], selectIndex: i - 1, onTap: () => handler.playTracks(tracks, index: i - 1)),
          ),
        );
      case _Filter.podcasts:
        body = const PodcastList();
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('你的音樂庫'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.add),
            tooltip: '建立',
            onSelected: (v) => switch (v) {
              'folder' => createPlaylistFolder(context, ref),
              'import' => importPlaylists(context, ref),
              'missing' => _push(const MissingSongsPage()),
              _ => _newPlaylist(),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'playlist', child: ListTile(leading: Icon(Icons.queue_music), title: Text('建立播放清單'))),
              PopupMenuItem(value: 'folder', child: ListTile(leading: Icon(Icons.create_new_folder_outlined), title: Text('建立資料夾'))),
              PopupMenuItem(value: 'import', child: ListTile(leading: Icon(Icons.file_open_outlined), title: Text('匯入播放清單'))),
              PopupMenuItem(value: 'missing', child: ListTile(leading: Icon(Icons.music_off_outlined), title: Text('缺少的歌曲'))),
            ],
          ),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final f in _Filter.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(_labels[f]!),
                    selected: _filter == f,
                    showCheckmark: false,
                    labelStyle: TextStyle(color: _filter == f ? Colors.black : null),
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: body),
      ]),
    );
  }
}

/// Square folder / phone icon used for music-folder entries in the library.
Widget folderIcon(BuildContext context, LibraryFolder f, double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Looks.of(context).radius(4)), color: AppTheme.accent(context).withValues(alpha: 0.18)),
      child: Icon(f.path == null ? Icons.phone_android : Icons.folder, color: AppTheme.accent(context), size: size * 0.45),
    );
