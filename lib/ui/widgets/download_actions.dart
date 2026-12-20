import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart' show rootNavigatorKey;
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/download_service.dart';
import '../../services/download_match.dart' show isPlaylistUrl;
import '../../services/download_target.dart';
import '../../services/mv/mv_service.dart' show mvSizeMb;
import '../../services/network_check.dart';
import 'art_image.dart';
import 'playlist_picker.dart';
import '../../providers/sync_provider.dart' show offerSyncIn;
import 'dialogs.dart';

const downloadTermsKey = 'download_terms_ok';
const downloadTerms = '僅限下載擁有權利或無版權限制的內容。下載內容的法律責任由使用者自行承擔。';

/// 下載須知: once, before the first download.
Future<bool> acceptDownloadTerms(BuildContext context) async {
  final db = ProviderScope.containerOf(context, listen: false).read(dbProvider);
  if ((await db.allSettings())[downloadTermsKey] == 'true') return true;
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: const Text('下載須知'),
      content: const Text(downloadTerms),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('同意')),
      ],
    ),
  );
  if (ok == true) await db.setSetting(downloadTermsKey, 'true');
  return ok == true;
}

/// The playlist downloads go into: the one picked within the last hour, or
/// asked now. Null: cancelled.
/// [ask]: always ask (「加入播放清單」 on a preview), without remembering.
/// [podcast] (1.27.2): for episodes — their own hour, and 「只下載」.
/// [offerMv] (1.29.0): the sheet has 「一起下載 MV」 too.
Future<DownloadTarget?> pickDownloadTarget(BuildContext context, {bool ask = false, bool podcast = false, bool offerMv = false}) async {
  final db = ProviderScope.containerOf(context, listen: false).read(dbProvider);
  final key = podcast ? DownloadTarget.podcastKey : DownloadTarget.key;
  final saved = DownloadTarget.decode((await db.allSettings())[key]);
  final now = DateTime.now();
  if (!ask && saved != null && saved.freshAt(now)) {
    // The playlist may have been deleted since.
    final lists = await db.playlists();
    if (saved.playlistId == null || lists.any((p) => p.id == saved.playlistId)) return saved;
  }
  final lists = await db.playlists();
  if (!context.mounted) return null;
  final c = ProviderScope.containerOf(context, listen: false);
  var mv = saved?.mv ?? false;
  final picked = await showModalBottomSheet<DownloadTarget>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: StatefulBuilder(builder: (ctx, setSheet) => ListView(shrinkWrap: true, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('下載至', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
        if (offerMv && !podcast)
          SwitchListTile(
            secondary: const Icon(Icons.tv),
            title: const Text('一起下載 MV'),
            subtitle: mv ? Text('很佔空間：一首約 ${mvSizeMb(c.read(settingsProvider).mvHeight)} MB') : null,
            value: mv,
            onChanged: (v) => setSheet(() => mv = v),
          ),
        if (!ask)
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: Text(podcast ? '只下載' : '僅加入音樂庫'),
            onTap: () => Navigator.pop(ctx, DownloadTarget(at: DateTime.now(), mv: mv)),
          ),
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('新增播放清單'),
          onTap: () async {
            final name = await promptText(ctx, title: '為播放清單命名', hint: '我的播放清單 #${lists.length + 1}');
            if (name == null || !ctx.mounted) return;
            final n = name.isEmpty ? '我的播放清單 #${lists.length + 1}' : name;
            final id = await db.createPlaylist(n);
            if (ctx.mounted) await offerSyncIn(ctx, id);
            if (ctx.mounted) Navigator.pop(ctx, DownloadTarget(playlistId: id, name: n, at: DateTime.now(), mv: mv));
          },
        ),
        for (final pl in lists)
          ListTile(
            leading: ArtImage(pl.art, size: 44, icon: Icons.queue_music),
            title: Text(pl.name),
            onTap: () => Navigator.pop(ctx, DownloadTarget(playlistId: pl.id, name: pl.name, at: DateTime.now(), mv: mv)),
          ),
      ])),
    ),
  );
  if (picked != null && !ask) await db.setSetting(key, picked.encode());
  return picked;
}

/// 1.27.2: episodes downloaded the way songs are — 下載至 asked (Podcast's
/// own hour), then a message with 「更改」. Several make one batch. Returns
/// how many started; null: not started (cancelled).
Future<int?> startEpisodeDownloads(BuildContext context, List<Track> episodes, {String? feedUrl}) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final d = c.read(podcastDownloadsProvider);
  if (d.missing(episodes).isEmpty) {
    toast(context, '都已下載');
    return 0;
  }
  if (!await okToDownload(context, warn: c.read(settingsProvider).wifiWarning) || !context.mounted) return null;
  final target = await pickDownloadTarget(context, podcast: true);
  if (target == null || !context.mounted) return null;
  final tasks = <DownloadTask>[];
  await d.downloadAll(episodes,
      feedUrl: feedUrl,
      into: [if (target.playlistId != null) target.playlistId!],
      intoName: target.name,
      batch: episodes.length > 1 ? 'b${DateTime.now().microsecondsSinceEpoch}' : null,
      tasks: tasks);
  if (!context.mounted || tasks.isEmpty) return tasks.length;
  final what = tasks.length == 1 ? '已加入下載' : '已加入下載：${tasks.length} 集';
  toast(context, target.name == null ? what : '$what，完成後加入「${target.name}」',
      action: '更改', onAction: () => changeEpisodePlaylistsLater(tasks));
  return tasks.length;
}

/// 「更改」 on an episode message: the picker, on the app's root navigator.
void changeEpisodePlaylistsLater(List<DownloadTask> tasks) {
  final ctx = rootNavigatorKey.currentContext;
  if (ctx != null && ctx.mounted) changeEpisodePlaylists(ctx, tasks);
}

/// 「更改」 for downloaded episodes (1.27.2, as songs' [changeDownloadPlaylists]):
/// the ticked playlists become theirs. Ones still downloading go there when
/// saved; saved ones are put into the newly ticked and taken out of the
/// unticked (only lists this download put them in). The first ticked is
/// where the next episodes go, for an hour.
Future<void> changeEpisodePlaylists(BuildContext context, List<DownloadTask> tasks) async {
  if (tasks.isEmpty) return;
  final db = ProviderScope.containerOf(context, listen: false).read(dbProvider);
  final first = tasks.first;
  final before = {if (first.playlistId != null) first.playlistId!, ...first.alsoInto};
  final ticks = await pickPlaylists(context, {for (final id in before) id: true});
  if (ticks == null) return;
  final lists = await db.playlists();
  final picked = [for (final p in lists) if (ticks[p.id] == true) p.id];
  String? nameOf(int? id) => lists.where((p) => p.id == id).firstOrNull?.name;
  final saved = <DownloadTask>[];
  for (final t in tasks) {
    // What this one was going into (or went into) up to now.
    final old = {if (t.playlistId != null) t.playlistId!, ...t.alsoInto};
    t.playlistId = picked.firstOrNull;
    t.playlistName = nameOf(t.playlistId);
    t.alsoInto
      ..clear()
      ..addAll(picked.skip(1));
    if (t.status == DownloadStatus.done && t.episode != null) {
      saved.add(t);
      for (final id in picked) {
        if (!old.contains(id)) await db.addToPlaylist(id, [t.episode!]);
      }
      for (final id in old) {
        if (!picked.contains(id)) await db.removeTracksFromPlaylist(id, {t.episode!.id});
      }
    }
  }
  final next = picked.firstOrNull;
  await db.setSetting(DownloadTarget.podcastKey, DownloadTarget(playlistId: next, name: nameOf(next), at: DateTime.now()).encode());
  if (!context.mounted) return;
  final done = saved.length == tasks.length;
  final names = [for (final id in picked) '「${nameOf(id)}」'];
  toast(
      context,
      names.isEmpty
          ? (done ? '已從播放清單移除' : '完成後只下載')
          : names.length <= 2
              ? '${done ? '已加入' : '完成後加入'}${names.join('、')}'
              : '${done ? '已加入' : '完成後加入'} ${names.length} 個播放清單');
}

/// Downloads one song (or a single-video link) into the chosen playlist.
/// Playlist links keep making their own playlist. [ask]: false for songs
/// that fill a missing place by themselves (缺少的歌曲).
Future<bool> startDownload(BuildContext context, String url,
    {String? title, String? artist, String? album, String? art, bool ask = true, bool like = false, bool askPlaylist = false}) async {
  final c = ProviderScope.containerOf(context, listen: false);
  if (!await acceptDownloadTerms(context) || !context.mounted) return false;
  if (!await okToDownload(context, warn: c.read(settingsProvider).wifiWarning) || !context.mounted) return false;
  DownloadTarget? target;
  if (ask && !isPlaylistUrl(url)) {
    target = await pickDownloadTarget(context, ask: askPlaylist, offerMv: true);
    if (target == null) return false;
  }
  final task = c.read(downloadServiceProvider).add(url,
      format: c.read(settingsProvider).ytFormat,
      title: title,
      artist: artist,
      album: album,
      playlistId: target?.playlistId,
      playlistName: target?.name,
      like: like,
      art: art,
      mv: target?.mv ?? false);
  if (context.mounted) {
    final msg = like ? '已加入下載，完成後加入已按讚的歌曲' : target?.name == null ? '已加入下載' : '已加入下載，完成後加入「${target!.name}」';
    if (like || isPlaylistUrl(url)) {
      toast(context, msg);
    } else {
      toast(context, msg, action: '更改', onAction: () => changeDownloadPlaylistsLater(task));
    }
  }
  return true;
}

/// 「更改」 pressed on a message: the picker, on the app's root navigator.
void changeDownloadPlaylistsLater(DownloadTask task) {
  final ctx = rootNavigatorKey.currentContext;
  if (ctx != null && ctx.mounted) changeDownloadPlaylists(ctx, task);
}

/// 「更改」 (1.20.9): which playlists a downloaded song goes into — one still
/// downloading gets them when it is done; a finished one is put into the
/// ticked ones and taken out of the others. The first one ticked is where
/// the next downloads go (for an hour, like picking it at the start).
Future<void> changeDownloadPlaylists(BuildContext context, DownloadTask task) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final db = c.read(dbProvider);
  final svc = c.read(downloadServiceProvider);
  var song = await svc.songOf(task);
  final before = song != null ? await db.playlistsWith(song.id) : {if (task.playlistId != null) task.playlistId!, ...task.alsoInto};
  if (!context.mounted) return;
  final ticks = await pickPlaylists(context, {for (final id in before) id: true});
  if (ticks == null) return;
  final lists = await db.playlists();
  final picked = [for (final p in lists) if (ticks[p.id] == true) p.id];
  String? nameOf(int? id) => lists.where((p) => p.id == id).firstOrNull?.name;
  // Finished meanwhile: the song is there now.
  final had = song != null;
  song ??= await svc.songOf(task);
  if (song != null) {
    final now = had ? before : await db.playlistsWith(song.id);
    for (final id in picked) {
      if (!now.contains(id)) await db.addToPlaylist(id, [song]);
    }
    for (final id in now) {
      if (!picked.contains(id)) await db.removeTracksFromPlaylist(id, {song.id});
    }
  } else {
    task.playlistId = picked.firstOrNull;
    task.playlistName = nameOf(task.playlistId);
    task.alsoInto
      ..clear()
      ..addAll(picked.skip(1));
  }
  final first = picked.firstOrNull;
  await db.setSetting(DownloadTarget.key, DownloadTarget(playlistId: first, name: nameOf(first), at: DateTime.now()).encode());
  if (!context.mounted) return;
  final done = song != null;
  final names = [for (final id in picked) '「${nameOf(id)}」'];
  toast(
      context,
      names.isEmpty
          ? (done ? '已從播放清單移除' : '完成後只加入音樂庫')
          : names.length <= 2
              ? '${done ? '已加入' : '完成後加入'}${names.join('、')}'
              : '${done ? '已加入' : '完成後加入'} ${names.length} 個播放清單');
}

/// 試聽 tracks (a short-lived audio address) and the song page each came
/// from, so 加入播放清單 and ♥ download the song instead of keeping the address.
final previewSources = <String, ({String url, String title})>{};

/// The song page behind a preview track, or null for other tracks.
({String url, String title})? previewSourceOf(String trackId) => previewSources[trackId];

/// ♥ or 加入播放清單 on a preview: asks first, then downloads the song
/// (liked, or into the playlist picked).
Future<void> downloadPreview(BuildContext context, ({String url, String title}) preview, {required bool like}) async {
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: Text(like ? '下載並加入已按讚的歌曲？' : '下載並加入播放清單？'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('下載')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await startDownload(context, preview.url, title: preview.title, ask: !like, like: like, askPlaylist: !like);
}
