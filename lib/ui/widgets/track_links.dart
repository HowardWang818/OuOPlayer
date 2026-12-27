import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/platform.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/artists.dart';
import '../pages/collection_page.dart';
import '../pages/podcasts_page.dart' show PodcastEpisodesPage;
import 'dialogs.dart';

/// The artist a song is listed under (the first one credited), as in the library.
String primaryArtist(Track t) => ArtistDirectory(const []).primary(t.artist) ?? t.artist;

void openArtist(BuildContext context, Track t) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CollectionPage.artist(primaryArtist(t))));

void openAlbum(BuildContext context, Track t) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CollectionPage.album(t.album)));

/// Whether a song has an artist / album page to go to.
bool hasPages(Track t) => t.source != TrackSource.url && t.source != TrackSource.podcast && t.source != TrackSource.missing;

/// 1.27.3: what a click on the artist (or album) does: a song's page, an
/// episode's show (both show its name), nothing for streams.
VoidCallback? artistLink(BuildContext context, Track t, {bool album = false}) {
  if (t.isEpisode) return () => openShow(context, null, t);
  if (!hasPages(t)) return null;
  return album ? () => openAlbum(context, t) : () => openArtist(context, t);
}

/// 1.27.3: the page of the show [episode] is from (subscribed or not).
Future<void> openShow(BuildContext context, WidgetRef? ref, Track episode) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final d = container.read(podcastDownloadsProvider);
  final navigator = Navigator.of(context);
  final url = await d.feedUrlOf(episode);
  if (!context.mounted) return;
  if (url == null) {
    toast(context, '找不到這個節目');
    return;
  }
  final shows = await container.read(dbProvider).podcasts();
  final show = shows.where((p) => p.feedUrl == url).firstOrNull ?? Podcast(url, episode.artist, '', episode.art);
  await navigator.push(MaterialPageRoute(builder: (_) => PodcastEpisodesPage(podcast: show)));
}

/// 1.27.3: an episode's show notes (kept, or read from its show).
Future<String?> episodeNotes(BuildContext context, Track episode) async {
  try {
    return await ProviderScope.containerOf(context, listen: false).read(podcastDownloadsProvider).notesOf(episode);
  } catch (_) {
    return null;
  }
}

/// 單集介紹 for an episode, as on its show's page.
Future<void> showEpisodeNotes(BuildContext context, WidgetRef? ref, Track episode) {
  final notes = episodeNotes(context, episode);
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: Text(episode.title),
      content: SizedBox(
        width: 480,
        child: FutureBuilder<String?>(
          future: notes,
          builder: (c, s) => s.connectionState != ConnectionState.done
              ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
              : SingleChildScrollView(child: SelectableText(s.data ?? '沒有單集介紹')),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉'))],
    ),
  );
}

/// Whether [showInFolder] can show this song (a file on this device).
bool isLocalFile(Track t) => !t.isRemote && t.uri.isNotEmpty && t.source != TrackSource.missing && t.source != TrackSource.podcast;

/// 打開資料夾 (the one way, 1.20.10: songs of the library and downloads).
/// A computer: File Explorer or the Finder with the file selected. Android: the system Files
/// app at its folder; where that isn't possible, the folder's path to copy.
Future<void> showInFolder(BuildContext context, String path) async {
  if (!File(path).existsSync() && !Directory(path).existsSync()) {
    toast(context, '找不到這個檔案');
    return;
  }
  if (isDesktop) {
    await revealFile(path);
    return;
  }
  final dir = Directory(path).existsSync() ? path : File(path).parent.path;
  var opened = false;
  try {
    opened = await const MethodChannel('ouo/folder').invokeMethod<bool>('open', {'path': dir}) ?? false;
  } catch (_) {}
  if (opened || !context.mounted) return;
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: const Text('檔案位置'),
      content: SelectableText(dir),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('關閉')),
        FilledButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: dir));
            Navigator.pop(ctx);
            toast(context, '已複製位置');
          },
          child: const Text('複製'),
        ),
      ],
    ),
  );
}

/// Text that opens [onTap]'s page when clicked (with a pointer cursor on desktop).
class LinkText extends StatelessWidget {
  const LinkText(this.text, {super.key, required this.onTap, this.style, this.maxLines = 1});
  final String text;
  final VoidCallback? onTap;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final label = Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style);
    if (onTap == null) return label;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: label),
    );
  }
}
