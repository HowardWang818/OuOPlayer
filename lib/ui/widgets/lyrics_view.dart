import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../services/lyrics/lrc.dart';
import '../../services/lyrics/lyrics_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/looks.dart';
import 'dialogs.dart';
import 'track_links.dart' show episodeNotes;

/// Text colours for lyrics on whatever is behind them (the player's cover
/// gradient can be dark in the light theme and light in the dark one).
class LyricsInk extends InheritedWidget {
  const LyricsInk({super.key, required this.strong, required this.soft, required super.child});

  /// White on a dark background, near-black on a light one.
  factory LyricsInk.on(Color background, {Key? key, required Widget child}) {
    final dark = ThemeData.estimateBrightnessForColor(background) == Brightness.dark;
    return LyricsInk(
      key: key,
      strong: dark ? Colors.white : const Color(0xFF111111),
      soft: dark ? Colors.white.withValues(alpha: 0.55) : Colors.black.withValues(alpha: 0.5),
      child: child,
    );
  }

  /// The line being sung, plain lyrics.
  final Color strong;

  /// The other lines and the small print.
  final Color soft;

  static LyricsInk? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LyricsInk>();

  @override
  bool updateShouldNotify(LyricsInk old) => old.strong != strong || old.soft != soft;
}

/// Lyrics of the current song: synced ones follow playback (current line
/// lit, tap a line to jump there), plain ones just scroll.
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, this.tools = true, this.size = 1});

  /// The line under the lyrics: where they came from, search again.
  final bool tools;

  /// On top of 歌詞字體大小: the full player has more room than a side panel.
  final double size;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

/// 顯示歌詞時螢幕保持常亮: on while this view is shown.
class _LyricsViewState extends ConsumerState<LyricsView> {
  bool _awake = false;

  void _keepAwake(bool on) {
    if (on == _awake) return;
    _awake = on;
    keepScreenOn(on);
  }

  @override
  void dispose() {
    if (_awake) keepScreenOn(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _keepAwake(ref.watch(settingsProvider.select((s) => s.lyricsKeepAwake)));
    return _LyricsBody(tools: widget.tools, size: widget.size);
  }
}

class _LyricsBody extends ConsumerWidget {
  const _LyricsBody({required this.tools, required this.size});
  final bool tools;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    if (track == null) return const SizedBox.shrink();
    // 1.27.3: an episode has no lyrics; its show notes go here.
    if (track.isEpisode) return _EpisodeNotes(key: ValueKey(track.uri), track: track, size: size);
    final muted = LyricsInk.maybeOf(context)?.soft ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final lyrics = ref.watch(lyricsProvider(LyricsKey(track)));
    // 重新查詢 keeps the old lyrics while it asks again; show it working instead.
    return lyrics.when(
      skipLoadingOnRefresh: false,
      skipLoadingOnReload: false,
      loading: () => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text('查詢歌詞中…', style: TextStyle(color: muted)),
        ]),
      ),
      error: (e, _) => _Empty(
          track: track,
          retry: true,
          message: e is DioException && LyricsService.isTemporary(e)
              ? 'LRCLIB 暫時忙碌或連線逾時，請稍後再試'
              : e is DioException
                  ? '查詢歌詞失敗${e.response?.statusCode != null ? '（HTTP ${e.response!.statusCode}）' : '，請檢查網路'}'
                  : '查詢歌詞失敗：$e'),
      data: (l) => l == null || l.isEmpty
          ? _Empty(
              track: track,
              retry: true,
              message: ref.watch(settingsProvider.select((s) => s.lyricsOnline)) ? '找不到歌詞' : '找不到歌詞（自動上網找歌詞已關閉）')
          : Column(children: [
              Expanded(child: l.synced ? _SyncedLyrics(lyrics: l, size: size) : _PlainLyrics(lyrics: l, size: size)),
              if (tools)
                Row(children: [
                  Expanded(child: Text('來源：${l.source}${l.synced ? '' : '（未同步）'}', style: TextStyle(fontSize: 12, color: muted))),
                  if (l.source == 'LRCLIB')
                    TextButton(onPressed: () => refreshLyrics(ref, track), child: const Text('重新查詢')),
                  TextButton(onPressed: () => showLyricsSearch(context, ref, track), child: const Text('不對？手動搜尋')),
                ]),
            ]),
    );
  }
}

/// 1.27.3: the episode's show notes where the lyrics go (kept ones offline).
class _EpisodeNotes extends StatefulWidget {
  const _EpisodeNotes({super.key, required this.track, required this.size});
  final Track track;
  final double size;

  @override
  State<_EpisodeNotes> createState() => _EpisodeNotesState();
}

class _EpisodeNotesState extends State<_EpisodeNotes> {
  late final Future<String?> _notes = episodeNotes(context, widget.track);

  @override
  Widget build(BuildContext context) {
    final ink = LyricsInk.maybeOf(context);
    final muted = ink?.soft ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return FutureBuilder<String?>(
      future: _notes,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        final notes = s.data;
        if (notes == null || notes.isEmpty) return Center(child: Text('沒有單集介紹', style: TextStyle(color: muted)));
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
          child: SelectableText(notes, style: TextStyle(fontSize: 15 * widget.size, height: 1.6, color: ink?.strong)),
        );
      },
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty({required this.track, required this.message, this.retry = false});
  final Track track;
  final String message;
  final bool retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lyrics_outlined, size: 48, color: LyricsInk.maybeOf(context)?.strong),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center, style: TextStyle(color: LyricsInk.maybeOf(context)?.strong)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            if (retry)
              OutlinedButton.icon(
                onPressed: () => refreshLyrics(ref, track),
                icon: const Icon(Icons.refresh),
                label: const Text('重新查詢'),
              ),
            OutlinedButton.icon(
              onPressed: () => showLyricsSearch(context, ref, track),
              icon: const Icon(Icons.search),
              label: const Text('手動搜尋'),
            ),
          ]),
        ]),
      );
}

class _PlainLyrics extends StatelessWidget {
  const _PlainLyrics({required this.lyrics, required this.size});
  final Lyrics lyrics;
  final double size;

  @override
  Widget build(BuildContext context) => Consumer(builder: (context, ref, _) {
        final scale = ref.watch(settingsProvider.select((s) => s.lyricsScale)) * size;
        final centred = Looks.of(context).lyricsAlign == LyricsAlign.center;
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            for (final l in lyrics.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(l.text,
                    textAlign: centred ? TextAlign.center : TextAlign.start,
                    style: TextStyle(fontSize: 18 * scale, height: 1.4, color: LyricsInk.maybeOf(context)?.strong)),
              ),
          ],
        );
      });
}

class _SyncedLyrics extends ConsumerStatefulWidget {
  const _SyncedLyrics({required this.lyrics, required this.size});
  final Lyrics lyrics;
  final double size;

  @override
  ConsumerState<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<_SyncedLyrics> {
  final _keys = <int, GlobalKey>{};
  int _shown = -2;

  GlobalKey _key(int i) => _keys.putIfAbsent(i, GlobalKey.new);

  void _follow(int i) {
    if (i == _shown) return;
    _shown = i;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _key(i < 0 ? 0 : i).currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pos = ref.watch(positionProvider).value ?? Duration.zero;
    final scale = ref.watch(settingsProvider.select((s) => s.lyricsScale)) * widget.size;
    final current = widget.lyrics.indexAt(pos);
    _follow(current);
    final ink = LyricsInk.maybeOf(context);
    final muted = ink?.soft ?? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45);
    // The line being sung: brightest (or darkest) and a little bigger, not the
    // accent colour, which disappears on blue covers.
    final lit = ink?.strong ?? AppTheme.accent(context);
    final player = ref.read(audioHandlerProvider);
    // 外觀 → 歌詞對齊.
    final centred = Looks.of(context).lyricsAlign == LyricsAlign.center;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 120),
      child: Column(crossAxisAlignment: centred ? CrossAxisAlignment.stretch : CrossAxisAlignment.start, children: [
        for (var i = 0; i < widget.lyrics.lines.length; i++)
          InkWell(
            key: _key(i),
            borderRadius: BorderRadius.circular(Looks.of(context).radius(6)),
            onTap: () => player.seek(widget.lyrics.lines[i].time!),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: TextStyle(
                  fontSize: (i == current ? 24 : 22) * scale,
                  height: 1.3,
                  fontWeight: i == current ? FontWeight.w800 : FontWeight.bold,
                  color: i == current ? lit : muted,
                ),
                child: Text(widget.lyrics.lines[i].text.isEmpty ? '♪' : widget.lyrics.lines[i].text,
                    textAlign: centred ? TextAlign.center : TextAlign.start),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Keeps the screen from turning off (Android; nothing elsewhere).
void keepScreenOn(bool on) {
  if (!Platform.isAndroid) return;
  const MethodChannel('ouo/screen').invokeMethod('keepOn', on).catchError((_) => null);
}

/// Forgets the saved LRCLIB result (or "not found") and asks again.
Future<void> refreshLyrics(WidgetRef ref, Track track) async {
  await ref.read(lyricsServiceProvider).forget(track);
  ref.invalidate(lyricsProvider(LyricsKey(track)));
}

/// Search LRCLIB with an editable title/artist and pick the right lyrics.
/// True if lyrics were picked.
Future<bool> showLyricsSearch(BuildContext context, WidgetRef ref, Track track) async {
  final title = TextEditingController(text: track.title.replaceAll('（試聽）', '').trim());
  final artist = TextEditingController(text: track.artist == '未知演出者' ? '' : track.artist);
  final service = ref.read(lyricsServiceProvider);
  final picked = await showDialog<LrclibResult>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) {
      List<LrclibResult>? results;
      String? error;
      var busy = false;
      return StatefulBuilder(builder: (ctx, setState) {
        Future<void> run() async {
          setState(() {
            busy = true;
            error = null;
          });
          try {
            results = await service.search(title.text.trim(), artist.text.trim());
          } catch (e) {
            error = e is DioException && LyricsService.isTemporary(e)
                ? 'LRCLIB 暫時忙碌或連線逾時，請稍後再按「搜尋」'
                : e is DioException
                    ? '無法連線到 LRCLIB，請檢查網路'
                    : '$e';
          }
          if (ctx.mounted) setState(() => busy = false);
        }

        return AlertDialog(
          title: const Text('搜尋歌詞'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, decoration: const InputDecoration(labelText: '歌名')),
              TextField(controller: artist, decoration: const InputDecoration(labelText: '歌手（可空白）'), onSubmitted: (_) => run()),
              const SizedBox(height: 12),
              if (busy)
                const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())
              else if (error != null)
                Text(error!)
              else if (results != null && results!.isEmpty)
                const Text('沒有找到，試試只填歌名，或換成原文歌名')
              else if (results != null)
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final r in results!)
                      ListTile(
                        title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [r.artist, if (r.album.isNotEmpty) r.album, if (r.durationSec != null) '${r.durationSec! ~/ 60}:${(r.durationSec! % 60).toString().padLeft(2, '0')}', (r.synced ?? '').isNotEmpty ? '同步' : '純文字', r.scriptLabel]
                              .join(' • '),
                          maxLines: 2,
                        ),
                        onTap: () => Navigator.pop(ctx, r),
                      ),
                  ]),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: busy ? null : run, child: const Text('搜尋')),
          ],
        );
      });
    },
  );
  if (picked == null) return false;
  await service.choose(track, picked);
  ref.invalidate(lyricsProvider(LyricsKey(track)));
  if (context.mounted) toast(context, '已套用歌詞');
  return true;
}
