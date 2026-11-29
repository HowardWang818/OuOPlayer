import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/tag_backlog.dart';
import '../../services/tag_editor.dart';
import '../../services/artist_images.dart';
import '../../services/artist_merge.dart';
import '../../services/artists.dart';
import '../pages/collection_page.dart';
import 'art_image.dart';
import 'dialogs.dart';
import '../../theme/looks.dart';

/// 歌手頁 ⋮ →「重新命名歌手」: the artist's songs get the new name (1.24.1;
/// before, only the name shown changed, so the songs and the artist list
/// kept the old one and merging did nothing). Written into the files that
/// take it, synced like 編輯資訊. Naming it like another artist merges the
/// two (after a warning).
Future<void> renameArtist(BuildContext context, WidgetRef ref, String name) async {
  final to = (await promptText(context, title: '重新命名歌手', initial: name))?.trim();
  if (to == null || to.isEmpty || to == name || !context.mounted) return;
  final dir = ArtistDirectory(const []);
  final artists = await ref.read(artistsProvider.future);
  final other = artists.where((a) => dir.keyOf(a.name) == dir.keyOf(to) && dir.keyOf(a.name) != dir.keyOf(name)).firstOrNull;
  if (other != null && context.mounted) {
    final mine = artists.where((a) => dir.keyOf(a.name) == dir.keyOf(name)).firstOrNull?.count ?? 0;
    if (!await confirmDelete(context,
        title: '和「${other.name}」合併？',
        message: '已經有叫「${other.name}」的歌手（${other.count} 首）。改名後兩位會合併成一位，共 ${other.count + mine} 首，'
            '這些歌的歌手都會改成「${other.name}」。',
        action: '合併')) {
      return;
    }
  }
  final shown = other?.name ?? to;
  final changed = await renameArtistSongs(ref.read(dbProvider), name, shown, onUpdated: ref.read(audioHandlerProvider).updateTrackInfo);
  // The songs carry the name now: no name shown in their place any more.
  await ref.read(settingsProvider.notifier).setArtistRenames(ArtistRenames.restored(ArtistRenames.all, name));
  await ArtistImages.moveCustom(name, shown);
  ref.invalidate(artistImageProvider);
  if (!context.mounted) return;
  toast(context, other == null ? '已改名為「$shown」（$changed 首）' : '已和「$shown」合併（$changed 首）');
  Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => CollectionPage.artist(shown)));
}

/// The songs credited to the artist shown as [from] (however its name is
/// written in them) credited to [to] instead, in OuOPlayer and in the files
/// that take it (others wait in [TagBacklog]). Returns how many changed.
Future<int> renameArtistSongs(AppDatabase db, String from, String to, {void Function(Track)? onUpdated}) async {
  final all = await db.tracks();
  final dir = ArtistDirectory(all.map((t) => t.artist));
  final key = dir.keyOf(from);
  var changed = 0;
  for (final t in all) {
    if (!dir.keysOf(t.artist).contains(key)) continue;
    final artist = renameInCredit(t.artist, dir, key, to);
    if (artist == t.artist) continue;
    final updated = Track(
        id: t.id, uri: t.uri, title: t.title, artist: artist, album: t.album, durationMs: t.durationMs, art: t.art,
        source: t.source, trackNo: t.trackNo, addedAt: t.addedAt);
    if ((t.source == TrackSource.local || t.source == TrackSource.download) && canWriteTags(t.uri) && File(t.uri).existsSync()) {
      try {
        if (!await writeTagsQuietly(t.uri, TagEdit(title: t.title, artist: artist, album: t.album))) await TagBacklog.add(db, [t.id]);
      } catch (_) {
        await TagBacklog.add(db, [t.id]);
      }
    }
    await db.updateTrackInfo(updated);
    onUpdated?.call(updated);
    changed++;
  }
  return changed;
}

/// Back to the name(s) in the song files.
Future<void> restoreArtistName(BuildContext context, WidgetRef ref, String name) async {
  final originals = ArtistRenames.originals(name);
  if (originals.isEmpty) return;
  if (!await confirmDelete(context,
      title: '還原原本的名字？',
      message: '會移除你設定的名字「$name」，改回「${originals.join('」「')}」。',
      action: '還原')) {
    return;
  }
  await ref.read(settingsProvider.notifier).setArtistRenames(ArtistRenames.restored(ArtistRenames.all, name));
  // Not merged by itself again (1.20.12).
  await ArtistMerge.keepApart(ref.read(dbProvider), originals);
  await ArtistImages.moveCustom(name, originals.first);
  ref.invalidate(artistImageProvider);
  if (!context.mounted) return;
  final back = ArtistDirectory(const []).canonical(originals.first);
  toast(context, '已還原為「$back」');
  Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => CollectionPage.artist(back)));
}

/// An image from the phone as the artist's picture.
Future<void> pickArtistPhoto(BuildContext context, WidgetRef ref, String name) async {
  final picked = await FilePicker.pickFiles(type: FileType.image, dialogTitle: '選擇歌手圖片');
  final src = picked.firstOrNull?.path;
  if (src == null) return;
  await ArtistImages.setCustomFile(name, src);
  ref.invalidate(artistImageProvider);
  if (context.mounted) toast(context, '已更換歌手圖片');
}

/// Back to the automatic (Deezer) photo, after a warning.
Future<void> removeArtistPhoto(BuildContext context, WidgetRef ref, String name) async {
  if (!await confirmDelete(context, title: '移除自訂圖片？', message: '會改回自動找到的歌手照片。')) return;
  await ArtistImages.removeCustom(name);
  ref.invalidate(artistImageProvider);
  if (context.mounted) toast(context, '已移除自訂圖片');
}

/// Pick one of Deezer's artists' photos (when the automatic one is wrong).
Future<void> pickDeezerPhoto(BuildContext context, WidgetRef ref, String name) async {
  final images = ref.read(artistImagesProvider);
  final url = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: FutureBuilder<List<(String, String)>>(
          future: images.candidates(name),
          builder: (ctx, snap) {
            final muted = Theme.of(ctx).colorScheme.onSurfaceVariant;
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) return Center(child: Text('無法連線到 Deezer', style: TextStyle(color: muted)));
            final list = snap.data ?? const [];
            if (list.isEmpty) return Center(child: Text('Deezer 找不到「$name」', style: TextStyle(color: muted)));
            return Column(children: [
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('從 Deezer 挑選「$name」的照片', style: Theme.of(ctx).textTheme.titleMedium)),
              Expanded(
                child: GridView.extent(
                  maxCrossAxisExtent: 130,
                  padding: const EdgeInsets.all(12),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.78,
                  children: [
                    for (final (n, pic) in list)
                      InkWell(
                        borderRadius: BorderRadius.circular(Looks.of(context).radius(8)),
                        onTap: () => Navigator.pop(ctx, pic),
                        child: Column(children: [
                          LayoutBuilder(builder: (_, c) => ArtImage(pic, size: c.maxWidth, circle: true, icon: Icons.person)),
                          const SizedBox(height: 6),
                          Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                        ]),
                      ),
                  ],
                ),
              ),
            ]);
          },
        ),
      ),
    ),
  );
  if (url == null) return;
  try {
    await images.setCustomUrl(name, url);
    ref.invalidate(artistImageProvider);
    if (context.mounted) toast(context, '已更換歌手圖片');
  } catch (_) {
    if (context.mounted) toast(context, '下載圖片失敗，請稍後再試');
  }
}
