import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart' show rootNavigatorKey;
import '../../data/models/mv.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/mv/mv_service.dart';
import '../../services/network_check.dart';
import 'art_image.dart';
import 'dialogs.dart';
import 'download_actions.dart' show acceptDownloadTerms;
import 'mv_view.dart';

/// 1.29.0 the now-playing page's 📺 page: the song's MV, or 「下載 MV」.
class MvPanel extends ConsumerWidget {
  const MvPanel({super.key, required this.track});
  final Track? track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (t == null || t.isEpisode || t.source == TrackSource.preview) {
      return Center(child: Icon(Icons.tv_off_outlined, size: 56, color: muted));
    }
    final svc = ref.watch(mvServiceProvider);
    return ValueListenableBuilder<int>(
      valueListenable: svc.changes,
      builder: (context, _, __) {
        final mv = ref.watch(mvEntriesProvider).value?[mvKeyOf(t)];
        final job = svc.jobFor(t);
        if (job != null) return _Progress(job: job);
        if (mv != null && mv.downloaded) {
          return Column(children: [
            Expanded(child: MvView(mv: mv, onTap: () => openMvFullScreen(context, mv))),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(tooltip: 'MV 對齊', icon: const Icon(Icons.tune), onPressed: () => showMvAlign(context, ref, t)),
              IconButton(tooltip: '換一支', icon: const Icon(Icons.swap_horiz), onPressed: () => pickMv(context, ref, t)),
              IconButton(tooltip: '刪除 MV', icon: const Icon(Icons.delete_outline), onPressed: () => removeMv(context, ref, t)),
              IconButton(tooltip: '全螢幕', icon: const Icon(Icons.fullscreen), onPressed: () => openMvFullScreen(context, mv)),
            ]),
          ]);
        }
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.tv, size: 56, color: muted),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('下載 MV'),
              // Known from another device: the same video, no search.
              onPressed: () => mv?.videoId != null ? downloadKnownMv(context, ref, t, mv!) : pickMv(context, ref, t),
            ),
          ]),
        );
      },
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.job});
  final MvJob job;

  @override
  Widget build(BuildContext context) => Center(
        child: SizedBox(
          width: 220,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.tv, size: 48),
            const SizedBox(height: 16),
            LinearProgressIndicator(value: job.progress > 0 ? job.progress : null),
            const SizedBox(height: 8),
            Text(job.status, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      );
}

/// 很佔空間: asked before any MV download.
Future<bool> confirmMvDownload(BuildContext context, WidgetRef ref, {int count = 1}) async {
  final h = ref.read(settingsProvider).mvHeight;
  final mb = mvSizeMb(h) * count;
  final size = mb >= 1000 ? '${(mb / 1000).toStringAsFixed(1)} GB' : '$mb MB';
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: Text(count == 1 ? '下載 MV？' : '下載 $count 首的 MV？'),
      content: Text('MV 很佔空間：${h}p 約 $size'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('下載')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  if (!await acceptDownloadTerms(context) || !context.mounted) return false;
  return okToDownload(context, warn: ref.read(settingsProvider).wifiWarning);
}

/// 「下載 MV」／「換一支」: YouTube's videos for the song, its own official
/// MV first; the one picked is downloaded.
Future<void> pickMv(BuildContext context, WidgetRef ref, Track t) async {
  final svc = ref.read(mvServiceProvider);
  final picked = await showModalBottomSheet<MvCandidate>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (ctx, scroll) => FutureBuilder<List<MvCandidate>>(
        future: svc.candidates(t),
        builder: (ctx, snap) {
          if (snap.hasError) return const Center(child: Text('找不到，請檢查網路'));
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) return const Center(child: Text('找不到 MV'));
          return ListView(controller: scroll, children: [
            for (final v in list)
              ListTile(
                leading: ArtImage(v.thumb, size: 64, radius: 4),
                title: Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text([v.channel, if (v.durationMs != null) _time(v.durationMs!)].join(' • '), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: v.official ? const Icon(Icons.verified_outlined, size: 18) : null,
                onTap: () => Navigator.pop(ctx, v),
              ),
          ]);
        },
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  if (!await confirmMvDownload(context, ref) || !context.mounted) return;
  svc.enqueue(t, picked.videoId, title: picked.title);
}

/// The MV another device picked: the same video, after the warning.
Future<void> downloadKnownMv(BuildContext context, WidgetRef ref, Track t, MvEntry mv) async {
  if (!await confirmMvDownload(context, ref) || !context.mounted) return;
  ref.read(mvServiceProvider).enqueue(t, mv.videoId, title: mv.title);
}

String _time(int ms) {
  final s = ms ~/ 1000;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// 刪除 MV (asked first).
Future<void> removeMv(BuildContext context, WidgetRef ref, Track t) async {
  if (!await confirmDelete(context, title: '刪除 MV？', message: '${t.title} • ${t.artist}', action: '刪除')) return;
  await ref.read(mvServiceProvider).remove(t);
  if (context.mounted) toast(context, '已刪除 MV');
}

/// MV 對齊 by hand: ±0.5 s and ±5 s.
Future<void> showMvAlign(BuildContext context, WidgetRef ref, Track t) async {
  // 1.29.1 「自動對齊」 listening again (MVs from 1.29.0).
  var listening = false;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) => Consumer(builder: (ctx, ref, _) {
      final mv = ref.watch(mvEntriesProvider).value?[mvKeyOf(t)];
      if (mv == null) return const SizedBox(height: 120);
      Future<void> by(int ms) => ref.read(mvServiceProvider).setOffset(t, mv.offsetMs + ms);
      final s = mv.offsetMs / 1000;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('MV 對齊', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Text('${s >= 0 ? '+' : ''}${s.toStringAsFixed(1)} 秒', style: Theme.of(ctx).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              OutlinedButton(onPressed: () => by(-5000), child: const Text('-5')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: () => by(-500), child: const Text('-0.5')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: () => by(500), child: const Text('+0.5')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: () => by(5000), child: const Text('+5')),
            ]),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (listening)
                const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              else
                TextButton(
                  // Already where listening put it: nothing to go back to.
                  onPressed: mv.autoMs != null && mv.autoMs == mv.offsetMs
                      ? null
                      : () async {
                          setSheet(() => listening = true);
                          final ok = await ref.read(mvServiceProvider).autoAlign(t);
                          if (!ctx.mounted) return;
                          setSheet(() => listening = false);
                          if (!ok) toast(ctx, '自動對齊失敗');
                        },
                  child: const Text('自動對齊'),
                ),
              const SizedBox(width: 8),
              TextButton(onPressed: mv.offsetMs == 0 ? null : () => ref.read(mvServiceProvider).setOffset(t, 0), child: const Text('歸零')),
            ]),
          ]),
        ),
      );
    })),
  );
}

/// 下載 MV for several songs (多選, a playlist): each one's own official MV;
/// the songs none was found for are listed at the end.
Future<void> downloadMvsFor(BuildContext context, WidgetRef ref, List<Track> tracks, {String? listName}) async {
  final songs = [for (final t in tracks) if (!t.isEpisode && t.source != TrackSource.missing && t.source != TrackSource.preview) t];
  final have = ref.read(mvEntriesProvider).value ?? const {};
  final todo = [for (final t in songs) if (!(have[mvKeyOf(t)]?.downloaded ?? false)) t];
  if (todo.isEmpty) {
    toast(context, '都已經有 MV');
    return;
  }
  if (!await confirmMvDownload(context, ref, count: todo.length) || !context.mounted) return;
  toast(context, '開始下載 ${todo.length} 首的 MV');
  // The rest goes on after the page (or the selection) is gone.
  unawaited(_downloadBest(ref.read(mvServiceProvider), todo, listName));
}

Future<void> _downloadBest(MvService svc, List<Track> todo, String? listName) async {
  final none = await svc.downloadBest(todo);
  final ctx = rootNavigatorKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  if (none.isEmpty) {
    toast(ctx, 'MV 下載完成');
  } else {
    await showMvMissing(ctx, none, listName: listName);
  }
}

/// The songs no MV was found for (歌名／歌手, and the list they're in).
Future<void> showMvMissing(BuildContext context, List<Track> none, {String? listName}) => showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text('${none.length} 首沒有找到 MV'),
        content: SizedBox(
          width: 360,
          child: ListView(shrinkWrap: true, children: [
            if (listName != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('「$listName」')),
            for (final t in none) Text('${t.title} • ${t.artist}'),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
      ),
    );

/// 一起下載 MV: the downloaded songs no MV was found for, told once the
/// downloads have been quiet for a few seconds (「查看」 lists them).
final mvMissingToastProvider = Provider<void>((ref) {
  Timer? wait;
  ref.onDispose(() => wait?.cancel());
  ref.listen<List<Track>>(mvMissingProvider, (_, list) {
    wait?.cancel();
    if (list.isEmpty) return;
    wait = Timer(const Duration(seconds: 4), () {
      final none = ref.read(mvMissingProvider);
      ref.read(mvMissingProvider.notifier).clear();
      final ctx = rootNavigatorKey.currentContext;
      if (none.isEmpty || ctx == null || !ctx.mounted) return;
      toast(ctx, '${none.length} 首沒有找到 MV', action: '查看', onAction: () {
        final c = rootNavigatorKey.currentContext;
        if (c != null && c.mounted) showMvMissing(c, none);
      });
    });
  });
});
