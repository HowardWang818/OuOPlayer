import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/platform.dart';
import '../../data/models/track.dart';
import '../../providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/looks.dart';
import '../widgets/art_image.dart';
import '../widgets/blurred_cover.dart';
import '../widgets/image_viewer.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/mv_panel.dart';
import '../widgets/output_device_chip.dart';
import '../widgets/player_controls.dart';
import '../widgets/share_card.dart';
import '../widgets/song_font.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/track_links.dart';
import '../widgets/title_bar.dart';
import '../widgets/track_tile.dart';
import '../widgets/vinyl_cover.dart';
import 'queue_page.dart';

class NowPlayingPage extends ConsumerWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    final theme = Theme.of(context);
    final bg = theme.scaffoldBackgroundColor;
    // A song without a cover gets a gradient in the app's colour.
    final noCover = track != null && (track.art == null || track.art!.isEmpty);
    final looks = Looks.of(context);
    final playing = ref.watch(playbackStateProvider).value?.playing ?? false;
    final artColor = noCover
        ? Color.alphaBlend(AppTheme.accent(context).withValues(alpha: 0.55), bg)
        : ref.watch(artColorProvider(track?.art)).value ?? theme.colorScheme.surfaceContainerHigh;
    // 外觀 → 背景: the blurred cover sits under a veil of the page colour,
    // so text is read against about this colour.
    final blurred = looks.background == PlayerBackground.blur && !noCover && track != null;
    final veil = bg.withValues(alpha: theme.brightness == Brightness.dark ? 0.6 : 0.68);
    final color = switch (looks.background) {
      PlayerBackground.solid => bg,
      PlayerBackground.blur when blurred => Color.alphaBlend(veil, artColor),
      _ => artColor,
    };
    final wide = MediaQuery.sizeOf(context).width > 900;
    // What is behind the lyrics (the gradient a third of the way down) and
    // behind the top bar (the cover's colour).
    final lyricsBg = Color.lerp(color, bg, wide ? 0.45 : 0.35)!;
    final topInk = ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : const Color(0xFF111111);
    final showLyrics = ref.watch(showLyricsProvider);
    // 1.29.0 🎵／歌詞／📺: which one the page shows.
    final showMv = hasMvs && ref.watch(showMvProvider);
    final view = showMv ? 2 : (showLyrics ? 1 : 0);
    void select(int i) {
      ref.read(showLyricsProvider.notifier).set(i == 1);
      ref.read(showMvProvider.notifier).set(i == 2);
    }
    // Windows: the queue stays on the right.
    final queueBeside = isDesktop && wide;
    final font = ref.watch(songFontProvider);
    // Windows: the window has more room than the side panel's lyrics.
    final lyricsSize = isDesktop ? 1.3 : 1.0;
    // Light theme: dark text stays readable all over the gradient.
    final box = !AppTheme.colouredControls(context)
        ? null
        : BoxDecoration(
            color: AppTheme.palette(context).bg.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(Looks.of(context).radius(12)),
            // The gradient ends in the page colour: this keeps the box's edges there.
            border: Border.all(color: Colors.black.withValues(alpha: 0.1)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 16, offset: const Offset(0, 4))],
          );

    // The queue or the lyrics beside the cover. Ends level with the play
    // button: the row below it takes 48.
    Widget sideBox(Widget child) => Container(
          margin: const EdgeInsets.only(bottom: 48),
          clipBehavior: box == null ? Clip.none : Clip.antiAlias,
          decoration: box,
          child: Material(type: MaterialType.transparency, child: child),
        );

    final cover = LayoutBuilder(builder: (context, c) {
      final vinyl = looks.cover == CoverStyle.vinyl;
      // A record has to fit both ways to stay round.
      final size = (vinyl && c.maxHeight.isFinite ? c.biggest.shortestSide : c.maxWidth).clamp(120.0, 520.0);
      return Center(
        child: Container(
          decoration: BoxDecoration(
            shape: vinyl ? BoxShape.circle : BoxShape.rectangle,
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 30, offset: const Offset(0, 12))],
          ),
          child: ZoomableArt(
            art: track?.art,
            child: vinyl ? VinylCover(art: track?.art, size: size, playing: playing) : ArtImage(track?.art, size: size, radius: 8),
          ),
        ),
      );
    });

    final info = Theme(
        data: theme,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(track?.title ?? '沒有播放中的歌曲',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: font.title(theme.textTheme.headlineSmall!.copyWith(fontWeight: FontWeight.bold))),
            const SizedBox(height: 4),
            // The artist and the album (top bar) open their pages.
            LinkText(track?.artist ?? '',
                onTap: track == null ? null : artistLink(context, track),
                style: font.artist(theme.textTheme.titleMedium!.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          ]),
        ),
        if (track != null && track.source != TrackSource.podcast)
          IconButton(
            tooltip: '分享',
            icon: Icon(Platform.isAndroid ? Icons.share_outlined : Icons.ios_share),
            onPressed: () => showShareCard(context, track),
          ),
        const FavoriteButton(),
      ]),
      const SizedBox(height: 16),
      const SeekBar(),
      const SizedBox(height: 8),
      const TransportControls(),
      if (track?.source == TrackSource.podcast) const PodcastControls(),
      const SizedBox(height: 8),
      Row(children: [
        const Expanded(child: OutputDeviceChip()),
        const SleepTimerButton(),
        if (!queueBeside)
          IconButton(
            tooltip: '佇列',
            icon: const Icon(Icons.queue_music),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QueuePage())),
          ),
      ]),
    ]));

    return _TintTitleBar(
      color: color,
      backdrop: blurred ? (art: track.art!, veil: veil) : null,
      child: Scaffold(
      body: Stack(children: [
        // Windows: the page starts below the title bar, which shows the top of
        // the same picture.
        if (blurred) Positioned.fill(child: BlurredCover(art: track.art!, veil: veil, offset: isDesktop ? TitleBar.height : 0)),
        AnimatedContainer(
        duration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(
          gradient: blurred || looks.background == PlayerBackground.solid
              ? null
              : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color, bg], stops: const [0, 0.85]),
        ),
        child: SafeArea(
          child: Column(children: [
            // The top bar sits on the cover's colour itself.
            IconTheme.merge(
              data: IconThemeData(color: topInk),
              child: DefaultTextStyle.merge(
              style: TextStyle(color: topInk),
              child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                IconButton(icon: const Icon(Icons.keyboard_arrow_down, size: 32), color: topInk, onPressed: () => Navigator.pop(context)),
                Expanded(
                  child: Column(children: [
                    Text('正在播放', style: theme.textTheme.labelSmall?.copyWith(color: topInk)),
                    LinkText(track?.album ?? '',
                        onTap: track == null ? null : artistLink(context, track, album: true),
                        style: TextStyle(fontWeight: FontWeight.bold, color: topInk)),
                  ]),
                ),
                IconButton(
                  icon: const Icon(Icons.more_vert),
                  color: topInk,
                  onPressed: track == null ? null : () => showTrackMenu(context, ref, track),
                ),
              ]),
            ))),
            _ViewSwitch(view: view, onSelect: select),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: queueBeside
                    ? Row(children: [
                        Expanded(
                          child: Column(children: [
                            Expanded(child: showMv ? MvPanel(track: track) : cover),
                            const SizedBox(height: 16),
                            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: info),
                          ]),
                        ),
                        const SizedBox(width: 32),
                        // The lyrics take the queue's place until they're closed.
                        if (showLyrics)
                          Expanded(
                            child: sideBox(Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: LyricsInk.on(box == null ? lyricsBg : AppTheme.palette(context).bg, child: LyricsView(size: lyricsSize)),
                            )),
                          )
                        else
                          SizedBox(width: 360, child: sideBox(const QueueList())),
                        const SizedBox(width: 64),
                      ])
                    : wide
                    ? Row(children: [
                        Expanded(child: showMv ? MvPanel(track: track) : cover),
                        const SizedBox(width: 48),
                        Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: info))),
                        // Desktop: lyrics in a panel on the right.
                        if (showLyrics) ...[const SizedBox(width: 48), Expanded(child: LyricsInk.on(lyricsBg, child: LyricsView(size: lyricsSize)))],
                      ])
                    : Column(children: [
                        // Phone: 🎵 the cover, 歌詞, 📺 the MV, side by side (swiped).
                        Expanded(
                          child: _ViewPager(view: view, onSwiped: select, pages: [
                            cover,
                            LyricsInk.on(lyricsBg, child: LyricsView(size: lyricsSize)),
                            if (hasMvs) MvPanel(track: track),
                          ]),
                        ),
                        const SizedBox(height: 24),
                        info,
                      ]),
              ),
            ),
          ]),
        ),
      ),
      ]),
    ));
  }
}

/// Windows: the title bar takes the top colour of the player's gradient
/// (or the top of its blurred cover) while the player is open.
class _TintTitleBar extends ConsumerStatefulWidget {
  const _TintTitleBar({required this.color, required this.backdrop, required this.child});
  final Color color;
  final ({String art, Color veil})? backdrop;
  final Widget child;

  @override
  ConsumerState<_TintTitleBar> createState() => _TintTitleBarState();
}

class _TintTitleBarState extends ConsumerState<_TintTitleBar> {
  late final TitleBarTint _tint = ref.read(titleBarTintProvider.notifier);
  late final TitleBarBackdrop _backdrop = ref.read(titleBarBackdropProvider.notifier);

  void _send(Color? c, ({String art, Color veil})? b) => WidgetsBinding.instance.addPostFrameCallback((_) {
        _tint.set(c);
        _backdrop.set(b);
      });

  @override
  void initState() {
    super.initState();
    _send(widget.color, widget.backdrop);
  }

  @override
  void didUpdateWidget(_TintTitleBar old) {
    super.didUpdateWidget(old);
    if (old.color != widget.color || old.backdrop != widget.backdrop) _send(widget.color, widget.backdrop);
  }

  @override
  void dispose() {
    _send(null, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Rewind / speed / forward row, shown only while a podcast is playing.
class PodcastControls extends ConsumerWidget {
  const PodcastControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final handler = ref.read(audioHandlerProvider);
    final next = podcastSpeeds[(podcastSpeeds.indexOf(s.podcastSpeed) + 1) % podcastSpeeds.length];
    return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      TextButton.icon(
        onPressed: () => handler.seekBy(-s.seekSeconds),
        icon: const Icon(Icons.replay),
        label: Text('${s.seekSeconds} 秒'),
      ),
      OutlinedButton(
        onPressed: () => ref.read(settingsProvider.notifier).setPodcastSpeed(next),
        child: Text('${s.podcastSpeed}x'),
      ),
      TextButton.icon(
        onPressed: () => handler.seekBy(s.seekSeconds),
        // Mirrored replay arrow, so forward and rewind look like a pair.
        icon: Transform.flip(flipX: true, child: const Icon(Icons.replay)),
        label: Text('${s.seekSeconds} 秒'),
      ),
    ]);
  }
}

/// 1.29.0: 🎵 the cover, 歌詞 the lyrics, 📺 the MV (icons, no words).
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.view, required this.onSelect});
  final int view;
  final ValueChanged<int> onSelect;

  static const _icons = [(Icons.music_note, '歌曲'), (Icons.lyrics_outlined, '歌詞'), (Icons.tv, 'MV')];

  @override
  Widget build(BuildContext context) {
    final on = AppTheme.accent(context);
    final off = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var i = 0; i < (hasMvs ? 3 : 2); i++)
        IconButton(
          tooltip: _icons[i].$2,
          isSelected: view == i,
          icon: Icon(_icons[i].$1, color: view == i ? on : off),
          onPressed: () => onSelect(i),
        ),
    ]);
  }
}

/// Phone: the three side by side; a swipe picks one, as the icons do.
class _ViewPager extends StatefulWidget {
  const _ViewPager({required this.view, required this.onSwiped, required this.pages});
  final int view;
  final ValueChanged<int> onSwiped;
  final List<Widget> pages;

  @override
  State<_ViewPager> createState() => _ViewPagerState();
}

class _ViewPagerState extends State<_ViewPager> {
  late final _ctrl = PageController(initialPage: widget.view);

  /// Turning to an icon's page: the pages passed on the way don't count.
  bool _turning = false;

  @override
  void didUpdateWidget(_ViewPager old) {
    super.didUpdateWidget(old);
    if (_ctrl.hasClients && (_ctrl.page?.round() ?? widget.view) != widget.view) {
      _turning = true;
      _ctrl.animateToPage(widget.view, duration: const Duration(milliseconds: 250), curve: Curves.easeOut).whenComplete(() => _turning = false);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView(
        controller: _ctrl,
        onPageChanged: (i) {
          if (!_turning && i != widget.view) widget.onSwiped(i);
        },
        children: widget.pages,
      );
}
