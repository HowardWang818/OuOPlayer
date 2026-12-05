import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/network_check.dart';
import '../../services/podcast_downloads.dart';
import '../../services/podcast_service.dart';
import '../../theme/app_theme.dart';
import '../widgets/art_image.dart';
import '../widgets/image_viewer.dart';
import '../widgets/dialogs.dart';
import 'podcast_search_page.dart';

import '../../theme/looks.dart';
import '../widgets/empty_state.dart';

Future<void> subscribePodcast(BuildContext context, WidgetRef ref) async {
  final url = await promptText(context, title: '訂閱 Podcast', hint: '貼上 RSS 網址', ok: '訂閱');
  if (url == null || url.isEmpty) return;
  try {
    final feed = await ref.read(podcastServiceProvider).fetch(url);
    await ref.read(dbProvider).savePodcast(feed.podcast);
    if (context.mounted) toast(context, '已訂閱「${feed.podcast.title}」');
  } catch (e) {
    if (context.mounted) toast(context, '無法讀取 RSS：$e');
  }
}

class PodcastsPage extends ConsumerWidget {
  const PodcastsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Podcast'), actions: [
          IconButton(icon: const Icon(Icons.add), tooltip: '訂閱', onPressed: () => subscribePodcast(context, ref)),
        ]),
        body: const PodcastList(),
      );
}

/// Episodes not listened to that came out after the show was subscribed.
/// Not listened to: no progress, or marked 未聽 (kept at the start, 1.26.0).
bool untouched(({Duration position, Duration? duration, bool finished})? p) => p == null || (!p.finished && p.position == Duration.zero);

int newEpisodes(PodcastFeed feed, Map<String, ({Duration position, Duration? duration, bool finished})> progress, int subscribedAt) => feed.episodes
    .where((e) => untouched(progress[e.uri]) && (feed.published[e.uri]?.millisecondsSinceEpoch ?? 0) > subscribedAt)
    .length;

final _podcastsAddedProvider = FutureProvider<Map<String, int>>((ref) {
  ref.watch(dbRevisionProvider);
  return ref.watch(dbProvider).podcastsAdded();
});

class PodcastList extends ConsumerStatefulWidget {
  const PodcastList({super.key});

  @override
  ConsumerState<PodcastList> createState() => _PodcastListState();
}

class _PodcastListState extends ConsumerState<PodcastList> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerOldDownloads());
  }

  /// 1.25.0: episodes downloaded before, now songs in the library.
  Future<void> _offerOldDownloads() async {
    final d = ref.read(podcastDownloadsProvider);
    final List<(Track, Track, String)> found;
    try {
      found = await d.oldDownloads();
    } catch (_) {
      return;
    }
    if (found.isEmpty || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (c) => AlertDialog(
        title: const Text('改成單集的下載？'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('音樂庫裡有 ${found.length} 首是之前下載的 Podcast 單集。改成單集的下載後會移出音樂庫，在節目裡播放（檔案不會刪除）：'),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView(shrinkWrap: true, children: [for (final f in found) Text('• ${f.$1.title}（${f.$2.artist}）')]),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('改成單集')),
        ],
      ),
    );
    if (ok == null) return;
    if (ok) {
      await d.takeBack(found);
      if (mounted) toast(context, '已改成 ${found.length} 集的下載');
    } else {
      await d.decline(found);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(podcastsProvider).value ?? const [];
    final progress = ref.watch(podcastProgressProvider).value ?? const {};
    final added = ref.watch(_podcastsAddedProvider).value ?? const {};
    final accent = AppTheme.accent(context);
    return ListView(children: [
      ListTile(
        leading: Container(
          width: listArtSize(context),
          height: listArtSize(context),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Looks.of(context).radius(4)), color: Theme.of(context).colorScheme.surfaceContainerHigh),
          child: const Icon(Icons.add),
        ),
        title: const Text('以 RSS 網址訂閱 Podcast'),
        onTap: () => subscribePodcast(context, ref),
      ),
      ListTile(
        leading: Container(
          width: listArtSize(context),
          height: listArtSize(context),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Looks.of(context).radius(4)), color: Theme.of(context).colorScheme.surfaceContainerHigh),
          child: const Icon(Icons.search),
        ),
        title: const Text('搜尋 Podcast'),
        subtitle: const Text('依節目名稱或主持人找'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PodcastSearchPage())),
      ),
      for (final p in list)
        ListTile(
          leading: ArtImage(p.image, size: listArtSize(context), icon: Icons.podcasts),
          title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('Podcast • ${p.author}', maxLines: 1),
          trailing: () {
            final feed = ref.watch(podcastFeedProvider(p.feedUrl)).value;
            final n = feed == null ? 0 : newEpisodes(feed, progress, added[p.feedUrl] ?? 0);
            return n == 0
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(10)),
                    child: Text('$n 集新的', style: TextStyle(color: Theme.of(context).colorScheme.onPrimary, fontSize: 12)),
                  );
          }(),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PodcastEpisodesPage(podcast: p))),
        ),
    ]);
  }
}

/// 1.27.0: the playlists holding [uris] (episodes added from their page).
Future<Map<int, String>> playlistsHolding(WidgetRef ref, Set<String> uris) async {
  final db = ref.read(dbProvider);
  final members = await db.playlistMembers(uris);
  if (members.isEmpty) return const {};
  final names = {for (final p in await db.playlists()) p.id: p.name};
  return {for (final id in members.keys) id: names[id] ?? ''};
}

/// Deleting downloads: the message, telling the playlists they leave too.
String deleteDownloadMessage(Map<int, String> lists) =>
    lists.isEmpty ? '之後播放會用網路串流。' : '之後播放會用網路串流，並一起從${lists.values.map((n) => '「$n」').join('')}移除。';

/// The downloads of [uris] go, and they leave the playlists that held them.
Future<int> deleteDownloads(WidgetRef ref, Set<String> uris, Map<int, String> lists) async {
  final n = await ref.read(podcastDownloadsProvider).deleteAll(uris);
  for (final id in lists.keys) {
    await ref.read(dbProvider).removeTracksFromPlaylist(id, uris);
  }
  return n;
}

/// 加入播放清單 for episodes: only downloaded ones (a playlist plays them
/// offline).
Future<void> addEpisodesToPlaylist(BuildContext context, WidgetRef ref, List<Track> episodes) async {
  final d = ref.read(podcastDownloadsProvider);
  final here = [for (final e in episodes) if (d.stateOf(e.uri) == EpisodeDownload.done) e];
  if (here.isEmpty) {
    toast(context, episodes.length == 1 ? '下載後才能加入播放清單' : '選取的單集都還沒下載');
    return;
  }
  final left = episodes.length - here.length;
  await showAddToPlaylist(context, ref, here, note: left == 0 ? null : '$left 集還沒下載');
}

/// The episode list's filter.
enum EpisodeFilter {
  all('全部'),
  unheard('未聽'),
  downloaded('已下載');

  const EpisodeFilter(this.label);
  final String label;
}

class PodcastEpisodesPage extends ConsumerStatefulWidget {
  const PodcastEpisodesPage({super.key, required this.podcast});
  final Podcast podcast;

  @override
  ConsumerState<PodcastEpisodesPage> createState() => _PodcastEpisodesPageState();
}

class _PodcastEpisodesPageState extends ConsumerState<PodcastEpisodesPage> {
  var _filter = EpisodeFilter.all;

  /// 1.26.0 多選: the selected episodes' addresses (long-press or right-click).
  final _selected = <String>{};

  Podcast get podcast => widget.podcast;

  void _toggle(Track e) => setState(() => _selected.contains(e.uri) ? _selected.remove(e.uri) : _selected.add(e.uri));

  /// 全部下載: all of them or the ones not heard, each with how many; the
  /// button says how many it downloads.
  Future<void> _downloadAll(List<Track> episodes, Set<String> finished) async {
    final d = ref.read(podcastDownloadsProvider);
    final all = d.missing(episodes);
    final unheard = d.missing(episodes, unheardOnly: true, finished: finished);
    if (all.isEmpty) {
      toast(context, '全部都已下載');
      return;
    }
    var onlyUnheard = unheard.isNotEmpty && unheard.length < all.length;
    final picked = await showDialog<List<Track>>(
      context: context,
      useRootNavigator: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final list = onlyUnheard ? unheard : all;
        Widget option(bool value, String label, int n) => ListTile(
              leading: Icon(onlyUnheard == value ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: onlyUnheard == value ? AppTheme.accent(c) : null),
              title: Text('$label（$n 集）'),
              enabled: n > 0,
              onTap: () => set(() => onlyUnheard = value),
            );
        return AlertDialog(
          title: const Text('全部下載'),
          contentPadding: const EdgeInsets.only(top: 12, bottom: 8),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            option(false, '全部', all.length),
            option(true, '未聽的', unheard.length),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: list.isEmpty ? null : () => Navigator.pop(c, list), child: Text('下載 ${list.length} 集')),
          ],
        );
      }),
    );
    if (picked == null || !mounted) return;
    await _startDownloads(picked);
  }

  Future<void> _startDownloads(List<Track> episodes) async {
    if (!await okToDownload(context, warn: ref.read(settingsProvider).wifiWarning) || !mounted) return;
    final n = await ref.read(podcastDownloadsProvider).downloadAll(episodes, feedUrl: podcast.feedUrl);
    if (mounted) toast(context, n == 0 ? '都已下載' : '已加入下載：$n 集');
  }

  /// What the bar on top does with the selected episodes.
  Future<void> _act(String action, List<Track> selected) async {
    final d = ref.read(podcastDownloadsProvider);
    final db = ref.read(dbProvider);
    switch (action) {
      case 'download':
        final list = d.missing(selected);
        if (list.isEmpty) {
          toast(context, '都已下載');
          return;
        }
        final ok = await showDialog<bool>(
          context: context,
          useRootNavigator: true,
          builder: (c) => AlertDialog(
            title: Text('下載 ${list.length} 集？'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('下載')),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        await _startDownloads(list);
      case 'delete':
        final here = [for (final e in selected) if (d.stateOf(e.uri) == EpisodeDownload.done) e.uri];
        if (here.isEmpty) {
          toast(context, '選取的單集沒有下載');
          return;
        }
        final lists = await playlistsHolding(ref, here.toSet());
        if (!mounted) return;
        if (!await confirmDelete(context, title: '刪除 ${here.length} 集的下載？', message: deleteDownloadMessage(lists), action: '刪除') || !mounted) return;
        final n = await deleteDownloads(ref, here.toSet(), lists);
        if (mounted) toast(context, '已刪除 $n 集的下載');
      case 'heard':
        await db.markPodcastHeard(selected);
        if (mounted) toast(context, '已標記 ${selected.length} 集為已聽');
      case 'unheard':
        await db.markPodcastUnheard([for (final e in selected) e.uri]);
        if (mounted) toast(context, '已標記 ${selected.length} 集為未聽');
      case 'queue':
        await ref.read(audioHandlerProvider).enqueue(selected);
        if (mounted) toast(context, '已加入佇列：${selected.length} 集');
      case 'playlist':
        await addEpisodesToPlaylist(context, ref, selected);
    }
    if (mounted) setState(_selected.clear);
  }

  PreferredSizeWidget _selectionBar(List<Track> episodes, List<Track> shown) {
    final selected = [for (final e in episodes) if (_selected.contains(e.uri)) e];
    return AppBar(
      leading: IconButton(tooltip: '取消選取', icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
      title: Text('已選 ${selected.length} 集'),
      actions: [
        IconButton(
          tooltip: '全選',
          icon: const Icon(Icons.select_all),
          onPressed: () => setState(() => _selected.addAll([for (final e in shown) e.uri])),
        ),
        IconButton(tooltip: '下載', icon: const Icon(Icons.download_for_offline_outlined), onPressed: () => _act('download', selected)),
        IconButton(tooltip: '加入佇列', icon: const Icon(Icons.queue_music), onPressed: () => _act('queue', selected)),
        PopupMenuButton<String>(
          tooltip: '更多',
          onSelected: (v) => _act(v, selected),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'playlist', child: Text('加入播放清單')),
            PopupMenuItem(value: 'delete', child: Text('刪除下載')),
            PopupMenuItem(value: 'heard', child: Text('標記為已聽')),
            PopupMenuItem(value: 'unheard', child: Text('標記為未聽')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(podcastFeedProvider(podcast.feedUrl));
    final handler = ref.read(audioHandlerProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final progress = ref.watch(podcastProgressProvider).value ?? const {};
    // The download buttons follow the downloads and the files here.
    ref.watch(downloadsProvider);
    ref.watch(podcastFilesProvider);
    final downloads = ref.read(podcastDownloadsProvider);
    String? state(Track e) {
      final s = progress[e.uri];
      if (s == null || untouched(s)) return null;
      if (s.finished) return '已聽完';
      final total = s.duration ?? e.duration;
      if (total == null) return '聽到 ${formatDuration(s.position)}';
      final left = total - s.position;
      return '剩 ${(left.inSeconds / 60).ceil()} 分鐘';
    }

    double? heard(Track e) {
      final s = progress[e.uri];
      final total = s?.duration ?? e.duration;
      if (s == null || untouched(s) || s.finished || total == null || total.inMilliseconds == 0) return null;
      return (s.position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    }

    final subscribed = (ref.watch(podcastsProvider).value ?? const <Podcast>[]).any((p) => p.feedUrl == podcast.feedUrl);
    bool keep(Track e) => switch (_filter) {
          EpisodeFilter.all => true,
          EpisodeFilter.unheard => !(progress[e.uri]?.finished ?? false),
          EpisodeFilter.downloaded => downloads.stateOf(e.uri) == EpisodeDownload.done,
        };
    final episodes = feed.value?.episodes ?? const <Track>[];
    final finished = {for (final e in progress.entries) if (e.value.finished) e.key};
    final selecting = _selected.isNotEmpty;
    return PopScope(
      // Back leaves selecting first.
      canPop: !selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && selecting) setState(_selected.clear);
      },
      child: Scaffold(
      appBar: selecting
          ? _selectionBar(episodes, episodes.where(keep).toList())
          : AppBar(title: Text(podcast.title), actions: [
        // Opened from the search: listen first, subscribe if you like it.
        if (!subscribed)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('訂閱'),
              onPressed: () async {
                final f = feed.value;
                await ref.read(dbProvider).savePodcast(f?.podcast ?? podcast);
                if (context.mounted) toast(context, '已訂閱「${f?.podcast.title ?? podcast.title}」');
              },
            ),
          ),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'unsub') {
              if (!await confirmDelete(context, title: '取消訂閱「${podcast.title}」？', action: '取消訂閱')) return;
              await ref.read(dbProvider).deletePodcast(podcast.feedUrl);
              if (context.mounted) Navigator.pop(context);
            } else {
              ref.invalidate(podcastFeedProvider(podcast.feedUrl));
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'refresh', child: Text('重新整理')),
            if (subscribed) const PopupMenuItem(value: 'unsub', child: Text('取消訂閱')),
          ],
        ),
      ]),
      body: feed.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => EmptyState.error(e, onRetry: () => ref.invalidate(podcastFeedProvider(podcast.feedUrl))),
        data: (f) {
          final shown = [for (var i = 0; i < f.episodes.length; i++) if (keep(f.episodes[i])) i];
          return ListView(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                ZoomableArt(art: f.podcast.image, child: ArtImage(f.podcast.image, size: 120, radius: 8, icon: Icons.podcasts)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.podcast.title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                    Text(f.podcast.author, style: TextStyle(color: muted)),
                    const SizedBox(height: 8),
                    Text('${f.episodes.length} 集', style: TextStyle(color: muted)),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Expanded(
                  child: Wrap(spacing: 8, children: [
                    for (final filter in EpisodeFilter.values)
                      ChoiceChip(label: Text(filter.label), selected: _filter == filter, onSelected: (_) => setState(() => _filter = filter)),
                  ]),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.download_for_offline_outlined),
                  label: const Text('全部下載'),
                  onPressed: f.episodes.isEmpty ? null : () => _downloadAll(f.episodes, finished),
                ),
              ]),
            ),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('沒有${_filter.label}的單集', style: TextStyle(color: muted)))),
            for (final i in shown)
              EpisodeTile(
                episode: f.episodes[i],
                feedUrl: podcast.feedUrl,
                notes: f.notes[f.episodes[i].uri],
                subtitle: [
                  state(f.episodes[i]),
                  f.descriptions[f.episodes[i].uri],
                  if (f.episodes[i].duration != null) formatDuration(f.episodes[i].duration),
                ].whereType<String>().join(' • '),
                heard: heard(f.episodes[i]),
                finished: progress[f.episodes[i].uri]?.finished ?? false,
                onPlay: () => handler.playTracks(f.episodes, index: i),
                selecting: selecting,
                selected: _selected.contains(f.episodes[i].uri),
                onSelect: () => _toggle(f.episodes[i]),
              ),
          ]);
        },
      ),
      ),
    );
  }
}

/// One episode: its progress, its download button (what it is doing shows
/// at once: waiting, how far, done) and its ⋮ menu.
class EpisodeTile extends ConsumerWidget {
  const EpisodeTile(
      {super.key,
      required this.episode,
      required this.feedUrl,
      required this.subtitle,
      required this.onPlay,
      this.notes,
      this.heard,
      this.finished = false,
      this.selecting = false,
      this.selected = false,
      this.onSelect});
  final Track episode;
  final String feedUrl;
  final String subtitle;
  final String? notes;
  final double? heard;
  final bool finished;
  final VoidCallback onPlay;

  /// 1.26.0 多選: while some are selected a tap selects; long-press or
  /// right-click starts it.
  final bool selecting;
  final bool selected;
  final VoidCallback? onSelect;

  Future<void> _download(BuildContext context, WidgetRef ref) async {
    if (!await okToDownload(context, warn: ref.read(settingsProvider).wifiWarning) || !context.mounted) return;
    await ref.read(podcastDownloadsProvider).download(episode, feedUrl: feedUrl);
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final lists = await playlistsHolding(ref, {episode.uri});
    if (!context.mounted) return;
    if (!await confirmDelete(context, title: '刪除「${episode.title}」的下載？', message: deleteDownloadMessage(lists), action: '刪除')) return;
    await deleteDownloads(ref, {episode.uri}, lists);
    if (context.mounted) toast(context, '已刪除下載');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.read(podcastDownloadsProvider);
    final state = d.stateOf(episode.uri);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final accent = AppTheme.accent(context);
    final db = ref.read(dbProvider);
    final progress = d.progressOf(episode.uri);
    final Widget button = switch (state) {
      EpisodeDownload.none => IconButton(
          tooltip: '下載',
          icon: const Icon(Icons.download_for_offline_outlined),
          onPressed: () => _download(context, ref),
        ),
      EpisodeDownload.queued => IconButton(
          tooltip: '等待下載（點一下取消）',
          icon: Icon(Icons.schedule, color: accent),
          onPressed: () => d.cancel(episode.uri),
        ),
      EpisodeDownload.running => IconButton(
          tooltip: '下載中（點一下取消）',
          onPressed: () => d.cancel(episode.uri),
          icon: SizedBox(
            width: 24,
            height: 24,
            child: Stack(alignment: Alignment.center, children: [
              CircularProgressIndicator(value: progress > 0 ? progress : null, strokeWidth: 2.5, color: accent),
              Icon(Icons.stop_rounded, size: 14, color: accent),
            ]),
          ),
        ),
      EpisodeDownload.done => IconButton(
          tooltip: '已下載（點一下刪除）',
          icon: Icon(Icons.download_done, color: accent),
          onPressed: () => _delete(context, ref),
        ),
    };
    // Right-click selects too (Windows), as with songs.
    return GestureDetector(
      onSecondaryTap: onSelect,
      child: ListTile(
      title: Text(episode.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(subtitle, style: TextStyle(color: muted)),
        if (heard != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: heard, minHeight: 3, color: accent, backgroundColor: accent.withValues(alpha: 0.2)),
            ),
          ),
      ]),
      onTap: selecting ? onSelect : onPlay,
      onLongPress: onSelect,
      selected: selected,
      trailing: selecting
          ? Checkbox(value: selected, onChanged: (_) => onSelect?.call())
          : Row(mainAxisSize: MainAxisSize.min, children: [
        button,
        PopupMenuButton<String>(
          tooltip: '更多',
          onSelected: (v) async {
            switch (v) {
              case 'queue':
                await ref.read(audioHandlerProvider).enqueue([episode]);
                if (context.mounted) toast(context, '已加入佇列');
              case 'playlist':
                if (context.mounted) await addEpisodesToPlaylist(context, ref, [episode]);
              case 'download':
                await _download(context, ref);
              case 'cancel':
                await d.cancel(episode.uri);
              case 'delete':
                if (context.mounted) await _delete(context, ref);
              case 'heard':
                await db.savePodcastProgress(episode.uri, Duration.zero, episode.duration, finished: true);
              case 'unheard':
                await db.markPodcastUnheard([episode.uri]);
              case 'notes':
                if (!context.mounted) return;
                await showDialog<void>(
                  context: context,
                  useRootNavigator: true,
                  builder: (c) => AlertDialog(
                    title: Text(episode.title),
                    content: SizedBox(width: 480, child: SingleChildScrollView(child: SelectableText(notes ?? ''))),
                    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉'))],
                  ),
                );
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'queue', child: Text('加入佇列')),
            if (state == EpisodeDownload.done) const PopupMenuItem(value: 'playlist', child: Text('加入播放清單')),
            switch (state) {
              EpisodeDownload.none => const PopupMenuItem(value: 'download', child: Text('下載')),
              EpisodeDownload.done => const PopupMenuItem(value: 'delete', child: Text('刪除下載')),
              _ => const PopupMenuItem(value: 'cancel', child: Text('取消下載')),
            },
            finished ? const PopupMenuItem(value: 'unheard', child: Text('標記為未聽')) : const PopupMenuItem(value: 'heard', child: Text('標記為已聽')),
            if (notes != null && notes!.isNotEmpty) const PopupMenuItem(value: 'notes', child: Text('單集介紹')),
          ],
        ),
      ]),
      ),
    );
  }
}
