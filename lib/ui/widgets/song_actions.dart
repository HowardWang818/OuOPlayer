import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/platform.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../pages/cover_fix_page.dart';
import '../pages/lyrics_batch_page.dart';
import '../pages/native_name_page.dart';
import '../pages/podcasts_page.dart' show addEpisodesToPlaylist, deleteDownloads, deleteDownloadMessage, playlistsHolding;
import '../../services/podcast_downloads.dart';
import 'track_links.dart' show openShow, showEpisodeNotes;
import 'batch_edit_dialog.dart';
import 'dialogs.dart';
import 'track_links.dart' show showInFolder;
import 'download_actions.dart';
import 'edit_track_dialog.dart';
import 'export_sheet.dart';
import 'folder_actions.dart';
import 'manage_media_tile.dart' show offerAllFilesAccess;
import 'mv_panel.dart' show downloadMvsFor, pickMv, removeMv;
import '../../services/mv/mv_service.dart' show mvKeyOf;
import 'track_tile.dart' show deleteTrackFiles, removalLines;

/// One entry of the song menu.
class SongAction {
  const SongAction(this.id, this.label, {this.danger = false});
  final String id;
  final String label;
  final bool danger;
}

bool _isLocal(Track t) => t.source == TrackSource.local || t.source == TrackSource.download;

/// The song menu, the same for one song (⋮, the player) and for selected
/// songs: what applies to [tracks]. [removeLabel]: 從此播放清單移除 and the
/// like, when the list can take songs out.
List<SongAction> songActions(WidgetRef ref, List<Track> tracks, {String? removeLabel}) {
  final local = tracks.where(_isLocal).length;
  final many = tracks.length > 1;
  String n(String s) => many ? '$s（$local 首）' : s;
  final favs = ref.read(favoriteIdsProvider).value ?? const <String>{};
  final allLiked = tracks.isNotEmpty && tracks.every((t) => favs.contains(t.id));
  // 1.27.3: episodes get the podcast page's entries too.
  final episodes = tracks.where((t) => t.isEpisode).toList();
  final d = ref.read(podcastDownloadsProvider);
  final states = [for (final e in episodes) d.stateOf(e.uri)];
  final downloaded = states.where((s) => s == EpisodeDownload.done).length;
  final notHere = states.where((s) => s == EpisodeDownload.none).length;
  final onTheirWay = episodes.length - downloaded - notHere;
  String e(String s) => many ? '$s（${episodes.length} 集）' : s;
  final progress = ref.read(podcastProgressProvider).value ?? const {};
  final finished = episodes.where((t) => progress[t.uri]?.finished ?? false).length;
  // 1.29.0 MV: songs here without one, and (one song) one to delete.
  final mvKeys = ref.read(mvKeysProvider);
  final songs = tracks.where(_isLocal).toList();
  final noMv = songs.where((t) => !mvKeys.contains(mvKeyOf(t))).length;
  return [
    const SongAction('queue', '加入佇列'),
    // A playlist plays its episodes offline: only downloaded ones go in.
    if (episodes.length < tracks.length || downloaded > 0) const SongAction('playlist', '加入播放清單'),
    SongAction('like', allLiked ? '從已按讚的歌曲移除' : '加到已按讚的歌曲'),
    if (removeLabel != null) SongAction('remove', removeLabel),
    const SongAction('export', '複製／匯出資訊'),
    if (episodes.isNotEmpty) ...[
      if (notHere > 0) SongAction('ep_download', many ? '下載（$notHere 集）' : '下載'),
      if (onTheirWay > 0) SongAction('ep_cancel', many ? '取消下載（$onTheirWay 集）' : '取消下載'),
      if (finished < episodes.length) SongAction('ep_heard', e('標記為已聽')),
      if (finished > 0) SongAction('ep_unheard', e('標記為未聽')),
      if (!many) ...[
        const SongAction('ep_notes', '單集介紹'),
        const SongAction('ep_show', '前往節目'),
      ],
      if (downloaded > 0) SongAction('ep_delete', many ? '刪除下載（$downloaded 集）' : '刪除下載', danger: true),
    ],
    if (!many && local == 1) const SongAction('folder', '打開資料夾'),
    if (local > 0) ...[
      SongAction('edit', n('編輯資訊')),
      SongAction('covers', n('找正式封面')),
      SongAction('move', n('移到資料夾…')),
      SongAction('lyrics', n('找歌詞')),
      SongAction('native', n('找原文歌名')),
      if (hasMvs && noMv > 0) SongAction('mv_download', many ? '下載 MV（$noMv 首）' : '下載 MV'),
      if (hasMvs && !many && noMv == 0) const SongAction('mv_delete', '刪除 MV', danger: true),
      SongAction('hide', n('從音樂庫隱藏')),
      SongAction('delete', n(ref.read(settingsProvider).deletePermanently ? '永久刪除檔案' : '刪除檔案'), danger: true),
    ],
  ];
}

/// Does [id] for [tracks]. [onRemove]: takes them out of the list shown.
/// True when the action went through (a selection then clears).
Future<bool> runSongAction(BuildContext context, WidgetRef ref, String id, List<Track> tracks,
    {Future<void> Function()? onRemove, String? removeLabel}) async {
  final handler = ref.read(audioHandlerProvider);
  final db = ref.read(dbProvider);
  final local = tracks.where(_isLocal).toList();
  final episodes = tracks.where((t) => t.isEpisode).toList();
  final d = ref.read(podcastDownloadsProvider);
  final count = tracks.length == 1 ? '' : ' ${countOf(tracks)}';
  // 試聽 songs are a short-lived address: ♥ and 加入播放清單 download them.
  final preview = tracks.length == 1 ? previewSourceOf(tracks.single.id) : null;
  // Changing files: once, offer 所有檔案存取權 so Android stops asking.
  if (Platform.isAndroid && const {'edit', 'covers', 'move', 'native', 'delete'}.contains(id)) await offerAllFilesAccess(context, ref);
  if (!context.mounted) return false;
  switch (id) {
    case 'queue':
      await handler.enqueue(tracks);
      if (context.mounted) toast(context, '已加入佇列');
    case 'playlist':
      if (preview != null) {
        await downloadPreview(context, preview, like: false);
      } else if (episodes.length == tracks.length) {
        await addEpisodesToPlaylist(context, ref, episodes);
      } else {
        // Songs, and of the episodes the downloaded ones.
        final left = [for (final t in episodes) if (d.stateOf(t.uri) != EpisodeDownload.done) t];
        final skip = {for (final t in left) t.id};
        await showAddToPlaylist(context, ref, [for (final t in tracks) if (!skip.contains(t.id)) t],
            note: left.isEmpty ? null : '${left.length} 集還沒下載');
      }
    case 'like':
      if (preview != null) {
        await downloadPreview(context, preview, like: true);
        return true;
      }
      final favs = ref.read(favoriteIdsProvider).value ?? const <String>{};
      final unlike = tracks.every((t) => favs.contains(t.id));
      for (final t in tracks) {
        await db.setFavorite(t, !unlike);
      }
      if (context.mounted && tracks.length > 1) toast(context, unlike ? '已從已按讚的歌曲移除' : '已加到已按讚的歌曲');
    case 'remove':
      if (onRemove == null) return false;
      if (!await confirmDelete(context, title: '${removeLabel ?? '從此播放清單移除'}$count？', message: tracks.length == 1 ? tracks.single.title : null)) return false;
      await onRemove();
      if (context.mounted && tracks.length > 1) toast(context, '已移除 ${countOf(tracks)}');
    case 'folder':
      await showInFolder(context, local.single.uri);
    case 'export':
      await showExportSheet(context, tracks.length == 1 ? tracks.single.title : '已選的 ${tracks.length} 首', tracks);
    case 'edit':
      // One song: the full editor (cover included); several: the batch one.
      local.length == 1 ? await showEditTrack(context, ref, local.single) : await showBatchEdit(context, ref, local);
    case 'covers':
      await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => CoverFixPage(tracks: local)));
    case 'move':
      return moveTracksDialog(context, ref, local);
    case 'lyrics':
      await findLyrics(context, ref, [...local], title: tracks.length == 1 ? tracks.single.title : '已選的 ${local.length} 首');
    case 'native':
      await findNativeNames(context, ref, [...local]);
    case 'hide':
      final where = await removalLines(ref, local);
      if (!context.mounted) return false;
      if (!await confirmDelete(context,
          title: '從音樂庫隱藏${local.length == 1 ? '' : ' ${local.length} 首'}？',
          message: '檔案不會刪除，重新掃描後會再出現。將從以下地方移除：\n${where.map((l) => '• $l').join('\n')}',
          action: '隱藏')) {
        return false;
      }
      await handler.removeTracks({for (final t in local) t.id});
      await db.deleteTracks(local.map((t) => t.id));
      if (context.mounted) toast(context, '已隱藏${local.length == 1 ? '' : ' ${local.length} 首'}');
    case 'delete':
      return deleteTrackFiles(context, ref, local);
    case 'mv_download':
      // One song: picked from YT Music's videos; several: each one's own MV.
      if (local.length == 1) {
        await pickMv(context, ref, local.single);
      } else {
        await downloadMvsFor(context, ref, local);
      }
    case 'mv_delete':
      if (local.length == 1) await removeMv(context, ref, local.single);
    case 'ep_download':
      final feedUrl = episodes.length == 1 ? await d.feedUrlOf(episodes.single) : null;
      if (!context.mounted) return false;
      await startEpisodeDownloads(context, d.missing(episodes), feedUrl: feedUrl);
    case 'ep_cancel':
      for (final t in episodes) {
        await d.cancel(t.uri);
      }
    case 'ep_heard':
      await db.markPodcastHeard(episodes);
      if (context.mounted && episodes.length > 1) toast(context, '已標記 ${episodes.length} 集為已聽');
    case 'ep_unheard':
      await db.markPodcastUnheard([for (final t in episodes) t.uri]);
      if (context.mounted && episodes.length > 1) toast(context, '已標記 ${episodes.length} 集為未聽');
    case 'ep_notes':
      await showEpisodeNotes(context, ref, episodes.single);
    case 'ep_show':
      await openShow(context, ref, episodes.single);
    case 'ep_delete':
      final here = {for (final t in episodes) if (d.stateOf(t.uri) == EpisodeDownload.done) t.uri};
      if (here.isEmpty) return false;
      final lists = await playlistsHolding(ref, here);
      if (!context.mounted) return false;
      final title = here.length == 1 && episodes.length == 1 ? '刪除「${episodes.single.title}」的下載？' : '刪除 ${here.length} 集的下載？';
      if (!await confirmDelete(context, title: title, message: deleteDownloadMessage(lists), action: '刪除')) return false;
      final n = await deleteDownloads(ref, here, lists);
      if (context.mounted) toast(context, here.length == 1 ? '已刪除下載' : '已刪除 $n 集的下載');
  }
  return true;
}

/// The menu for one song as a sheet of rows (⋮ and the player).
/// [extra]: more entries after the song's own (the downloads page's).
Future<void> showSongMenu(BuildContext context, WidgetRef ref, Track track,
    {Future<void> Function()? onRemove, String? removeLabel, List<({String label, Future<void> Function() run})> extra = const []}) async {
  final actions = songActions(ref, [track], removeLabel: onRemove == null ? null : (removeLabel ?? '從此播放清單移除'));
  final picked = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Divider(),
          for (final a in actions)
            ListTile(
              title: Text(a.label, style: a.danger ? const TextStyle(color: Colors.redAccent) : null),
              onTap: () => Navigator.pop(ctx, a.id),
            ),
          for (var i = 0; i < extra.length; i++)
            ListTile(title: Text(extra[i].label), onTap: () => Navigator.pop(ctx, 'extra:$i')),
        ]),
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  if (picked.startsWith('extra:')) return extra[int.parse(picked.substring(6))].run();
  await runSongAction(context, ref, picked, [track], onRemove: onRemove, removeLabel: removeLabel);
}
