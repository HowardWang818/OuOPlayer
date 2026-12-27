import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/platform.dart';
import '../../data/db/database.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../services/artist_images.dart';
import '../../services/artists.dart';
import '../widgets/art_image.dart';
import '../widgets/mv_panel.dart' show downloadMvsFor;
import '../widgets/artist_edit.dart';
import '../widgets/dialogs.dart';
import '../widgets/export_sheet.dart';
import '../widgets/image_viewer.dart';
import '../widgets/sort_button.dart';
import '../../services/network_check.dart';
import '../../services/song_matcher.dart';
import '../../services/track_sort.dart';
import '../widgets/track_selection.dart';
import '../widgets/track_tile.dart';
import '../../providers/sync_provider.dart';
import '../../services/list_queues.dart';
import 'cover_fix_page.dart';
import 'folder_page.dart';
import 'lyrics_batch_page.dart';
import 'native_name_page.dart';
import 'pick_songs_page.dart';
import '../../config/device_words.dart';
import '../../theme/looks.dart';
import '../widgets/empty_state.dart';
import '../widgets/download_actions.dart';
import '../widgets/missing_download.dart';

enum CollectionKind { album, artist, playlist, favorites, allSongs, folder, smart }

/// The search text of a list page (null: search closed), per page.
class ListSearchNotifier extends Notifier<String?> {
  ListSearchNotifier(this.page);
  final String page;
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final listSearchProvider = NotifierProvider.autoDispose.family<ListSearchNotifier, String?, String>(ListSearchNotifier.new);

/// Whether a list page's header has scrolled up to its top bar, per page.
class ListHeaderNotifier extends Notifier<bool> {
  ListHeaderNotifier(this.page);
  final String page;
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final listHeaderProvider = NotifierProvider.autoDispose.family<ListHeaderNotifier, bool, String>(ListHeaderNotifier.new);

const _headerHeight = 300.0;

/// The header has faded out at this scroll offset: its cover colour fades
/// over the last [kToolbarHeight] of its way, so the top bar takes over
/// about half way through that.
bool headerCollapsed(double offset) => offset >= _headerHeight - kToolbarHeight * 1.5;

/// Album / artist / playlist / liked-songs page with a Spotify-like header.
class CollectionPage extends ConsumerWidget {
  const CollectionPage._(this.kind, {this.name = '', this.playlistId, this.folder, this.smart});

  factory CollectionPage.album(String album) => CollectionPage._(CollectionKind.album, name: album);
  factory CollectionPage.artist(String artist) => CollectionPage._(CollectionKind.artist, name: artist);
  factory CollectionPage.playlist(int id, String name) => CollectionPage._(CollectionKind.playlist, name: name, playlistId: id);
  factory CollectionPage.favorites() => const CollectionPage._(CollectionKind.favorites, name: '已按讚的歌曲');
  factory CollectionPage.allSongs() => const CollectionPage._(CollectionKind.allSongs, name: '所有歌曲');

  /// A music folder; [folder] null means all local music (Android's 「本地音樂」).
  factory CollectionPage.folder(String? folder, String name) => CollectionPage._(CollectionKind.folder, name: name, folder: folder);

  /// Read-only playlist built from play counts.
  factory CollectionPage.smart(SmartList list) => CollectionPage._(CollectionKind.smart, name: list.label, smart: list);

  final CollectionKind kind;
  final SmartList? smart;
  final String name;
  final int? playlistId;
  final String? folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = switch (kind) {
      CollectionKind.album => ref.watch(albumTracksProvider(name)),
      CollectionKind.artist => ref.watch(artistTracksProvider(name)),
      CollectionKind.playlist => ref.watch(playlistTracksProvider(playlistId!)),
      CollectionKind.favorites => ref.watch(favoritesProvider),
      CollectionKind.allSongs => ref.watch(tracksProvider),
      CollectionKind.folder => ref.watch(folderTracksProvider(folder)),
      CollectionKind.smart => ref.watch(smartTracksProvider(smart!)),
    };
    final infoAsync = playlistId == null ? null : ref.watch(playlistInfoProvider(playlistId!));
    final info = infoAsync?.value;
    // A playlist waits for its sort, so it doesn't show in one order and jump.
    final waitingSort = infoAsync != null && infoAsync.isLoading && !infoAsync.hasValue;
    final source = waitingSort ? const <Track>[] : tracksAsync.value ?? const <Track>[];
    // Shown order; [order] maps each row back to its place in [source] so
    // removing from a playlist hits the right song.
    final sortScope = kind == CollectionKind.smart ? 'smart_${smart!.name}' : kind.name;
    // Each playlist has its own; the other kinds share one per kind.
    final sort = TrackSort.decode(kind == CollectionKind.playlist ? info?.sort : ref.watch(sortProvider(sortScope)));
    final order = sort.order(source, withMv: ref.watch(mvKeysProvider));
    final tracks = [for (final i in order) source[i]];
    // Identifies this list for the shuffle button and the search box.
    final pageKey = '${kind.name}:${playlistId ?? folder ?? smart?.name ?? name}';
    // 1.24.0: a playlist and the liked songs keep their own queue.
    final listKey = switch (kind) {
      CollectionKind.playlist => ListQueues.keyFor(playlistId),
      CollectionKind.favorites => ListQueues.favorites,
      _ => null,
    };
    final queues = listKey == null ? null : ref.read(listQueuesProvider);
    final search = ref.watch(listSearchProvider(pageKey));
    final words = foldText(search ?? '').split(' ').where((w) => w.isNotEmpty).toList();
    // Rows shown (indexes into [tracks]); playing a found song still plays the whole list from it.
    final reorderable = kind == CollectionKind.playlist && sort.key == TrackSortKey.custom && words.isEmpty;
    final rows = [
      for (var i = 0; i < tracks.length; i++)
        if (words.isEmpty || words.every(foldText('${tracks[i].title} ${tracks[i].artist} ${tracks[i].album}').contains)) i,
    ];
    final synced = playlistId != null && syncAvailable && (ref.watch(playlistSyncedProvider(playlistId!)).value ?? false);
    // A custom playlist cover wins over the first song's cover.
    // An artist page shows the artist's photo when one was found.
    final photo = kind == CollectionKind.artist ? ref.watch(artistImageProvider(name)).value : null;
    final art = info?.cover ?? photo ?? tracks.where((t) => t.art != null).firstOrNull?.art;
    final color = ref.watch(artColorProvider(art)).value ?? AppTheme.accent(context).withValues(alpha: 0.5);
    final theme = Theme.of(context);
    final handler = ref.read(audioHandlerProvider);
    final db = ref.read(dbProvider);
    void playRow(int i) => queues == null ? handler.playTracks(tracks, index: i, source: pageKey) : queues.playFrom(listKey!, tracks, tracks[i]);
    // Light theme: the header's gradient can be any colour, so its buttons and
    // text take white or near-black by what is behind them (the text sits
    // low in the gradient, the buttons at the top).
    final light = theme.brightness == Brightness.light;
    final solid = Color.alphaBlend(color, theme.scaffoldBackgroundColor);
    final topInk = light ? AppTheme.inkOn(Color.lerp(solid, theme.scaffoldBackgroundColor, 0.15)!) : null;
    final textInk = light ? AppTheme.textOn(Color.lerp(solid, theme.scaffoldBackgroundColor, 0.8)!) : null;
    // Scrolled up, the top bar is the page's own colour.
    final collapsed = ref.watch(listHeaderProvider(pageKey));
    final barInk = collapsed ? theme.colorScheme.onSurface : topInk;

    final label = switch (kind) {
      CollectionKind.album => '專輯',
      CollectionKind.artist => '演出者',
      CollectionKind.playlist => '播放清單',
      CollectionKind.folder => folder == null ? '本機' : '資料夾',
      CollectionKind.smart => '智慧播放清單 • ${smart!.description}',
      _ => '播放清單',
    };
    final totalMs = tracks.fold<int>(0, (s, t) => s + (t.durationMs ?? 0));
    final subtitle = [
      if (kind == CollectionKind.album && tracks.isNotEmpty) tracks.first.artist,
      () {
        final missing = tracks.where((t) => t.source == TrackSource.missing).length;
        // 1.27.3: episodes counted apart (「3 首歌曲 • 2 集 Podcast」).
        final episodes = tracks.where((t) => t.isEpisode).length;
        final songs = tracks.length - missing - episodes;
        final count = countText(songs, episodes);
        if (missing == 0) return count;
        return episodes == 0 ? '$count（缺 $missing 首）' : '$songs 首歌曲（缺 $missing 首） • $episodes 集 Podcast';
      }(),
      if (totalMs > 0) '約 ${(totalMs / 60000).round()} 分鐘',
    ].join(' • ');

    Future<void> Function(List<int>)? removeMany = switch (kind) {
      CollectionKind.playlist => (idx) => db.removeFromPlaylistAt(playlistId!, [for (final i in idx) order[i]]),
      CollectionKind.favorites => (idx) async {
          for (final i in idx) {
            await db.setFavorite(tracks[i], false);
          }
        },
      _ => null,
    };
    return Scaffold(
      body: TrackSelectionScope(
        tracks: tracks,
        onRemove: removeMany,
        removeLabel: kind == CollectionKind.favorites ? '從已按讚的歌曲移除' : '從此播放清單移除',
        onFilter: () => ref.read(listSearchProvider(pageKey).notifier).set(search == null ? '' : null),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0) ref.read(listHeaderProvider(pageKey).notifier).set(headerCollapsed(n.metrics.pixels));
            return false;
          },
          child: CustomScrollView(slivers: [
        Theme(
          data: !light
              ? theme
              : theme.copyWith(
                  iconButtonTheme: IconButtonThemeData(
                    style: (theme.iconButtonTheme.style ?? const ButtonStyle()).copyWith(foregroundColor: WidgetStatePropertyAll(barInk)),
                  ),
                ),
          child: SliverAppBar(
          foregroundColor: barInk,
          iconTheme: light ? IconThemeData(color: barInk) : null,
          actionsIconTheme: light ? IconThemeData(color: barInk) : null,
          pinned: true,
          expandedHeight: _headerHeight,
          backgroundColor: theme.scaffoldBackgroundColor,
          shape: collapsed ? Border(bottom: BorderSide(color: theme.dividerColor)) : null,
          // The status bar's icons sit on the cover's colour until then.
          systemOverlayStyle: !collapsed && topInk == Colors.white ? SystemUiOverlayStyle.light : null,
          // While searching, the box sits in the top bar, left of the search button.
          title: search == null
              ? (collapsed ? Text(info?.name ?? name, maxLines: 1, overflow: TextOverflow.ellipsis) : null)
              : TextField(
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: '在這份清單裡搜尋',
                    isDense: true,
                    filled: true,
                    fillColor: theme.colorScheme.surface.withValues(alpha: 0.85),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(Looks.of(context).radius(24)), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    suffixText: search.isEmpty ? null : '${rows.length} 首',
                  ),
                  onChanged: (v) => ref.read(listSearchProvider(pageKey).notifier).set(v),
                ),
          actions: [
            IconButton(
              tooltip: '搜尋這份清單',
              icon: Icon(search == null ? Icons.search : Icons.search_off),
              onPressed: () => ref.read(listSearchProvider(pageKey).notifier).set(search == null ? '' : null),
            ),
            if (kind == CollectionKind.artist && name != '未知演出者')
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'rename' => renameArtist(context, ref, name),
                  'restore' => restoreArtistName(context, ref, name),
                  'photo' => pickArtistPhoto(context, ref, name),
                  'deezer' => pickDeezerPhoto(context, ref, name),
                  _ => removeArtistPhoto(context, ref, name),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('重新命名歌手')),
                  if (ArtistRenames.originals(name).isNotEmpty) const PopupMenuItem(value: 'restore', child: Text('還原原本的名字')),
                  PopupMenuItem(value: 'photo', child: Text('從$thisDevice選圖片')),
                  const PopupMenuItem(value: 'deezer', child: Text('從 Deezer 結果挑選')),
                  if (ArtistImages.hasCustom(name)) const PopupMenuItem(value: 'removePhoto', child: Text('移除自訂圖片')),
                ],
              ),
            if (kind == CollectionKind.favorites)
              IconButton(
                icon: const Icon(Icons.ios_share),
                tooltip: '複製／匯出歌單',
                onPressed: () => showExportSheet(context, name, tracks),
              ),
            if (kind == CollectionKind.folder)
              PopupMenuButton<String>(
                onSelected: (v) async {
                  switch (v) {
                    case 'queue':
                      await handler.enqueue(tracks);
                      if (context.mounted) toast(context, '已加入佇列');
                    case 'export':
                      await showExportSheet(context, name, tracks);
                    case 'lyrics':
                      await findLyrics(context, ref, tracks, title: name);
                    case 'covers':
                      await findCovers(context, ref, tracks);
                    case 'native':
                      await findNativeNames(context, ref, tracks);
                    case 'mv':
                      await downloadMvsFor(context, ref, tracks, listName: name);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'queue', child: Text('加入佇列')),
                  const PopupMenuItem(value: 'export', child: Text('複製／匯出歌單')),
                  const PopupMenuItem(value: 'lyrics', child: Text('找歌詞')),
                  const PopupMenuItem(value: 'covers', child: Text('找封面')),
                  const PopupMenuItem(value: 'native', child: Text('找原文歌名')),
                  if (hasMvs) const PopupMenuItem(value: 'mv', child: Text('下載全部 MV')),
                ],
              ),
            if (kind == CollectionKind.playlist)
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'rename') {
                    final n = await promptText(context, title: '重新命名', initial: name);
                    if (n != null && n.isNotEmpty) await db.renamePlaylist(playlistId!, n);
                  } else if (v == 'delete') {
                    final title = info?.name ?? name;
                    if (!await confirmDelete(context,
                        title: '刪除播放清單「$title」？', message: '歌曲本身不會被刪除，只會刪除這個播放清單。', action: '刪除')) {
                      return;
                    }
                    await db.deletePlaylist(playlistId!);
                    if (context.mounted) Navigator.pop(context);
                  } else if (info != null && v == 'cover') {
                    await pickPlaylistCover(context, ref, info);
                  } else if (info != null && v == 'resetCover') {
                    if (!await confirmDelete(context, title: '移除播放清單圖片？', message: '會改回使用第一首歌的封面。')) return;
                    await resetPlaylistCover(ref, info);
                  } else if (info != null && v == 'folder') {
                    await movePlaylistToFolder(context, ref, info);
                  } else if (v == 'queue') {
                    await handler.enqueue(tracks);
                    if (context.mounted) toast(context, '已加入佇列');
                  } else if (v == 'sync') {
                    final engine = ref.read(syncEngineProvider);
                    if (synced) {
                      await engine.disable(playlistId!);
                      if (context.mounted) toast(context, '已停止同步，兩台的清單都會保留');
                    } else {
                      await engine.enable(playlistId!);
                      if (context.mounted) toast(context, '已開始同步這個播放清單');
                    }
                    await ref.read(syncProvider.notifier).run();
                  } else if (v == 'resend') {
                    await resendSongs(context, ref, [for (final t in source) if (t.source == TrackSource.missing) t]);
                  } else if (v == 'export') {
                    await showExportSheet(context, info?.name ?? name, tracks);
                  } else if (v == 'lyrics') {
                    await findLyrics(context, ref, tracks, title: info?.name ?? name);
                  } else if (v == 'covers') {
                    await findCovers(context, ref, tracks);
                  } else if (v == 'native') {
                    await findNativeNames(context, ref, tracks);
                  } else if (v == 'mv') {
                    await downloadMvsFor(context, ref, tracks, listName: info?.name ?? name);
                  } else if (v == 'dedupe') {
                    final extra = tracks.length - withoutDuplicates(tracks).length;
                    if (extra == 0) {
                      toast(context, '沒有重複的歌曲');
                      return;
                    }
                    if (!await confirmDelete(context,
                        title: '移除 $extra 首重複的歌曲？',
                        message: '每首歌只保留第一次出現的位置，順序不變。檔案不會被刪除。')) {
                      return;
                    }
                    final n = await db.removePlaylistDuplicates(playlistId!);
                    if (context.mounted) toast(context, '已移除 $n 首重複的歌曲');
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('重新命名')),
                  const PopupMenuItem(value: 'queue', child: Text('加入佇列')),
                  if (syncAvailable && ref.read(syncProvider).signedIn)
                    PopupMenuItem(value: 'sync', child: Text(synced ? '停止同步' : '同步這個清單')),
                  if (synced && ref.read(syncProvider).signedIn && source.any((t) => t.source == TrackSource.missing))
                    const PopupMenuItem(value: 'resend', child: Text('重新傳送缺少的歌曲')),
                  const PopupMenuItem(value: 'cover', child: Text('更換播放清單圖片')),
                  if (info?.cover != null) const PopupMenuItem(value: 'resetCover', child: Text('移除播放清單圖片')),
                  const PopupMenuItem(value: 'folder', child: Text('移到資料夾')),
                  const PopupMenuItem(value: 'export', child: Text('複製／匯出歌單')),
                  const PopupMenuItem(value: 'lyrics', child: Text('找歌詞')),
                  const PopupMenuItem(value: 'covers', child: Text('找封面')),
                  const PopupMenuItem(value: 'native', child: Text('找原文歌名')),
                  if (hasMvs) const PopupMenuItem(value: 'mv', child: Text('下載全部 MV')),
                  const PopupMenuItem(value: 'dedupe', child: Text('移除重複的歌曲')),
                  const PopupMenuItem(value: 'delete', child: Text('刪除播放清單')),
                ],
              ),
          ],
          flexibleSpace: FlexibleSpaceBar(
            background: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color, theme.scaffoldBackgroundColor]),
              ),
              padding: const EdgeInsets.fromLTRB(20, 72, 20, 16),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                kind == CollectionKind.favorites
                    ? Container(
                        width: 160,
                        height: 160,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Looks.of(context).radius(4)),
                          gradient: AppTheme.likedGradient(context, begin: Alignment.topLeft, end: Alignment.bottomRight),
                        ),
                        child: const Icon(Icons.favorite, size: 64, color: Colors.white),
                      )
                    : ZoomableArt(
                        art: art,
                        child: ArtImage(art, size: 160, circle: kind == CollectionKind.artist, icon: switch (kind) {
                          CollectionKind.artist => Icons.person,
                          CollectionKind.folder => Icons.folder,
                          _ => Icons.album,
                        }),
                      ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: theme.textTheme.labelMedium?.copyWith(color: textInk)),
                    Text(info?.name ?? name, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900, color: textInk)),
                    const SizedBox(height: 8),
                    Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: textInk)),
                  ]),
                ),
              ]),
            ),
          ),
        )),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
              // A list with its own queue: lit until tapped again (off leaves
              // the queue as it is; on shuffles it anew and plays at once).
              // Others: lit while this list plays shuffled.
              if (queues != null)
                StreamBuilder<String>(
                  stream: queues.changes.where((k) => k == listKey),
                  builder: (context, _) {
                    final lit = queues.shuffledOf(listKey!);
                    return IconButton(
                      tooltip: lit ? '關閉隨機播放' : '隨機播放',
                      icon: Icon(Icons.shuffle, color: lit ? AppTheme.accent(context) : null),
                      onPressed: tracks.isEmpty ? null : () => queues.toggleShuffle(listKey, tracks),
                    );
                  },
                )
              else
              StreamBuilder<bool>(
                stream: handler.shuffleStream,
                builder: (context, snap) {
                  final lit = (snap.data ?? false) && handler.queueSource == pageKey;
                  return IconButton(
                    tooltip: lit ? '關閉隨機播放' : '隨機播放',
                    icon: Icon(Icons.shuffle, color: lit ? AppTheme.accent(context) : null),
                    onPressed: tracks.isEmpty
                        ? null
                        : () => lit
                            ? handler.setShuffleMode(AudioServiceShuffleMode.none)
                            : handler.playTracks(tracks, shuffle: true, source: pageKey),
                  );
                },
              ),
              if (kind == CollectionKind.playlist)
                IconButton(
                  tooltip: '從本地音樂加入',
                  icon: const Icon(Icons.library_add_outlined),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PickSongsPage(playlistId: playlistId!, playlistName: info?.name ?? name))),
                ),
              if (hasDownloads && kind == CollectionKind.playlist)
                IconButton(
                  tooltip: '下載到這個播放清單',
                  // In the theme colour while the list has missing songs.
                  icon: Icon(Icons.download_for_offline_outlined,
                      color: source.any((t) => t.source == TrackSource.missing) ? AppTheme.accent(context) : null),
                  onPressed: () => _downloadToPlaylist(context, ref),
                ),
              TrackSortButton(
                sort: sort,
                customLabel: switch (kind) {
                  CollectionKind.playlist => '自訂順序',
                  CollectionKind.favorites => '按讚順序',
                  CollectionKind.album => '曲目順序',
                  CollectionKind.smart => switch (smart!) {
                      SmartList.mostPlayed => '播放次數',
                      SmartList.notPlayedLately => '最久沒聽的在前',
                      _ => '最近加入的在前',
                    },
                  _ => '預設順序',
                },
                onChanged: (v) => kind == CollectionKind.playlist
                    ? db.setPlaylistSort(playlistId!, v.encode())
                    : ref.read(sortProvider(sortScope).notifier).set(v.encode()),
              ),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              StreamBuilder<bool>(
                stream: handler.playbackState.map((s) => s.playing).distinct(),
                builder: (context, snap) {
                  // This list's own queue playing: pause; else play it (where it was).
                  final mine = queues != null && (snap.data ?? false) && handler.queueSource == listKey;
                  return IconButton.filled(
                    iconSize: 32,
                    tooltip: mine ? '暫停' : '播放',
                    style: IconButton.styleFrom(backgroundColor: AppTheme.accent(context), foregroundColor: Theme.of(context).colorScheme.onPrimary, fixedSize: const Size(56, 56)),
                    icon: Icon(mine ? Icons.pause : Icons.play_arrow),
                    onPressed: tracks.isEmpty
                        ? null
                        : queues != null
                            ? () => queues.playButton(listKey!, tracks)
                            // In the list's order, unless this list's shuffle is lit.
                            : () {
                                final lit = handler.shuffled && handler.queueSource == pageKey;
                                handler.playTracks(tracks, shuffle: lit, inOrder: !lit, source: pageKey);
                              },
                  );
                },
              ),
            ]),
          ),
        ),
        if ((waitingSort || tracksAsync.isLoading) && tracks.isEmpty)
          const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
        else if (tracks.isEmpty)
          const SliverFillRemaining(hasScrollBody: false, child: EmptyState(icon: Icons.queue_music_rounded, title: '尚無歌曲'))
        else
        if (reorderable)
          // A playlist in its own order, either way round: drag the ≡ handle
          // to move a song ([order] gives both rows' places in the playlist).
          SliverReorderableList(
            itemCount: tracks.length,
            onReorderItem: (from, to) => db.reorderPlaylist(playlistId!, order[from], order[to]),
            proxyDecorator: (child, _, __) => Material(elevation: 6, color: theme.colorScheme.surfaceContainerHigh, child: child),
            itemBuilder: (context, i) => TrackTile(
              key: ValueKey('${tracks[i].id}#$i'),
              track: tracks[i],
              index: i,
              selectIndex: i,
              onTap: () => playRow(i),
              onRemove: () => db.removeFromPlaylist(playlistId!, order[i]),
              // ≡ (three lines) at the far right, after the ⋮ menu.
              dragHandle: ReorderableDragStartListener(
                index: i,
                child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.menu)),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, j) {
              final i = rows[j];
              return TrackTile(
              track: tracks[i],
              index: i,
              selectIndex: i,
              showArt: kind != CollectionKind.album,
              onTap: () => playRow(i),
              onRemove: kind == CollectionKind.playlist
                  ? () => db.removeFromPlaylist(playlistId!, order[i])
                  : kind == CollectionKind.favorites
                      ? () => db.setFavorite(tracks[i], false)
                      : null,
              removeLabel: kind == CollectionKind.favorites ? '從已按讚的歌曲移除' : '從此播放清單移除',
            );
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ]),
        ),
      ),
    );
  }
}

extension on CollectionPage {
  /// Paste a song or playlist URL; finished songs go straight into this playlist.
  /// 下載到這個播放清單: its missing songs, or a pasted address.
  Future<void> _downloadToPlaylist(BuildContext context, WidgetRef ref) async {
    final missing = [for (final t in await ref.read(dbProvider).playlistTracks(playlistId!)) if (t.source == TrackSource.missing) t];
    if (!context.mounted) return;
    if (missing.isNotEmpty) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text('下載缺少的 ${missing.length} 首'),
              onTap: () => Navigator.pop(ctx, 'missing'),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('貼上網址'),
              onTap: () => Navigator.pop(ctx, 'url'),
            ),
          ]),
        ),
      );
      if (choice == null || !context.mounted) return;
      if (choice == 'missing') {
        await downloadMissingSongs(context, missing);
        return;
      }
    }
    final ctrl = TextEditingController();
    var wholePlaylist = true;
    final url = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('下載到「$name」'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(hintText: '貼上歌曲或播放清單網址'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: wholePlaylist,
              onChanged: (v) => setState(() => wholePlaylist = v ?? true),
              title: const Text('網址是播放清單時，下載全部'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('下載')),
          ],
        ),
      ),
    );
    if (url == null || url.isEmpty) return;
    if (!url.startsWith('http')) {
      if (context.mounted) toast(context, '請輸入有效的網址');
      return;
    }
    if (!context.mounted || !await acceptDownloadTerms(context)) return;
    if (!context.mounted || !await okToDownload(context, warn: ref.read(settingsProvider).wifiWarning)) return;
    ref.read(downloadServiceProvider).add(
          url,
          format: ref.read(settingsProvider).ytFormat,
          playlist: wholePlaylist,
          playlistId: playlistId,
          playlistName: name,
        );
    if (context.mounted) toast(context, '已加入下載，完成後加入「$name」');
  }
}

