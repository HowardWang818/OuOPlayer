import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/platform.dart';
import 'data/models/track.dart';
import 'providers/providers.dart';
import 'services/debug_log.dart';
import 'services/app_icon.dart';
import 'services/download_notifier.dart';
import 'services/download_service.dart';
import 'services/equalizer.dart';
import 'services/launcher_shortcuts.dart';
import 'services/discord_presence.dart';
import 'services/listen_link.dart';
import 'services/missing_songs.dart';
import 'services/player_widget.dart';
import 'services/usage_stats.dart';
import 'services/volume_normalizer.dart';
import 'services/ytdlp_auto_update.dart';
import 'theme/app_theme.dart';
import 'ui/shell/app_shell.dart';
import 'ui/pages/onboarding_page.dart';
import 'providers/auto_backup_provider.dart';
import 'providers/sync_provider.dart';
import 'providers/theme_provider.dart';
import 'ui/widgets/dialogs.dart';
import 'ui/widgets/download_actions.dart';
import 'ui/widgets/mv_panel.dart' show mvMissingToastProvider;
import 'ui/widgets/update_dialog.dart';
import 'ui/widgets/missing_files_dialog.dart';
import 'ui/widgets/title_bar.dart';

class OuoApp extends ConsumerWidget {
  const OuoApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final colors = ref.watch(themeChoiceProvider).theme;
    final looks = ref.watch(looksProvider);
    ref.watch(bluetoothAutomationProvider);
    ref.watch(shareIntentProvider);
    ref.watch(volumeNormalizationProvider);
    ref.watch(carMusicProvider);
    ref.watch(mvMissingToastProvider);
    ref.watch(equalizerProvider);
    ref.watch(playerWidgetProvider);
    ref.watch(lyricsInMetadataProvider);
    ref.watch(playbackSettingsProvider);
    ref.watch(downloadNotificationProvider);
    ref.watch(downloadDoneToastProvider);
    ref.watch(iconFollowThemeProvider);
    ref.watch(autoBackupProvider);
    ref.watch(syncTriggersProvider);
    ref.watch(launcherShortcutsProvider);
    ref.watch(listenLinkProvider);
    ref.watch(discordPresenceProvider);
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'OuOPlayer',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(colors.light, looks: looks),
      darkTheme: AppTheme.build(colors.dark, looks: looks),
      themeMode: mode,
      builder: isDesktop ? (_, child) => Column(children: [const TitleBar(), Expanded(child: child!)]) : null,
      home: const UpdateWatcher(child: MissingFilesWatcher(child: FirstRunGate(child: AppShell()))),
    );
  }
}

/// Checks for songs whose file is gone at start-up and whenever the app comes
/// back to the foreground (at most once a minute), if enabled.
class MissingFilesWatcher extends ConsumerStatefulWidget {
  const MissingFilesWatcher({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<MissingFilesWatcher> createState() => _MissingFilesWatcherState();
}

class _MissingFilesWatcherState extends ConsumerState<MissingFilesWatcher> {
  late final AppLifecycleListener _lifecycle;
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    final handler = ref.read(audioHandlerProvider);
    _lifecycle = AppLifecycleListener(
      onResume: _check,
      // Remember where playback is (Windows: closing the window doesn't pause).
      onHide: () => unawaited(handler.saveSession()),
      onExitRequested: () async {
        await handler.saveSession();
        return AppExitResponse.exit;
      },
    );
    _unplayable = ref.read(audioHandlerProvider).unplayable.stream.listen((title) {
      if (mounted) toast(context, '無法播放「$title」，已跳過');
    });
    _filled = MissingSongs.filled.listen((songs) {
      if (!mounted || songs.isEmpty) return;
      final f = songs.first;
      final where = f.playlists.isEmpty ? '' : '「${f.playlists.join('」「')}」裡的';
      toast(context, songs.length == 1 ? '已補上$where缺少的歌曲：${f.track.title}' : '已補上 ${songs.length} 首缺少的歌曲');
    });
    Future.delayed(const Duration(seconds: 3), _check);
    // After start-up settles, so it doesn't slow the first screens.
    Future.delayed(const Duration(seconds: 20), () {
      if (mounted) autoUpdateYtDlp(ref, (msg) => mounted ? toast(context, msg) : null);
      unawaited(UsageStats.sendIfDue(ref.read(dbProvider)));
    });
  }

  void _check() {
    if (!mounted || !ref.read(settingsProvider).autoCleanMissing) return;
    final now = DateTime.now();
    if (_last != null && now.difference(_last!) < const Duration(minutes: 1)) return;
    _last = now;
    checkMissingFiles(context, ref);
  }

  StreamSubscription<List<FilledSong>>? _filled;
  StreamSubscription<String>? _unplayable;

  @override
  void dispose() {
    _lifecycle.dispose();
    _filled?.cancel();
    _unplayable?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Root navigator, for dialogs started from outside the widget tree
/// (e.g. the download notification's "全部取消").
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Android download notification: progress out, taps in.
final downloadNotificationProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  final svc = ref.read(downloadServiceProvider);
  final notifier = DownloadNotifier(svc);
  ref.onDispose(notifier.dispose);
  const channel = MethodChannel('ouo/downloads');

  Future<void> handle(String? action) async {
    if (action == null) return;
    if (action == 'sync' || action.startsWith('transfer_')) {
      final sync = ref.read(syncProvider.notifier);
      if (action == 'transfer_pause') sync.pauseTransfers();
      if (action == 'transfer_resume') sync.resumeTransfers();
      return;
    }
    ref.read(tabProvider.notifier).set(3);
    if (action != 'cancel_downloads') return;
    final context = rootNavigatorKey.currentContext;
    final active = svc.tasks.where((t) => t.active).toList();
    if (context == null || active.isEmpty) return;
    if (await confirmDelete(context, title: '取消全部下載？', message: '進行中的 ${active.length} 個下載會停止，已下載完成的歌曲會保留。', action: '全部取消')) {
      for (final t in active) {
        await svc.cancel(t);
      }
    }
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'action') await handle(call.arguments as String?);
  });
  channel.invokeMethod<String>('initialAction').then(handle).catchError((_) {});
});

/// The message for one finished download, and whether it offers 「更改」
/// (the playlists a song goes into). 1.25.2: a podcast episode is not a song
/// in the library, so it has no playlists to change.
/// 1.27.2: one the user downloaded (下載至 asked) has 「更改」 again, for the
/// playlists it goes into; one downloaded by itself (新集數, a synced list)
/// still has none.
(String, bool) downloadDoneMessage(DownloadTask t) {
  if (t.saveTo != null && t.episode == null) return ('已下載「${t.title}」', false);
  if (t.playlist || t.isGroup) return (t.playlistName == null ? '已下載「${t.title}」' : '已下載「${t.playlistName}」', false);
  final where = t.like
      ? '，已加入已按讚的歌曲'
      : t.playlistName != null && t.playlistId != null
          ? '，已加入「${t.playlistName}」${t.alsoInto.isEmpty ? '' : '等 ${t.alsoInto.length + 1} 個播放清單'}'
          : '';
  return ('已下載「${t.title}」$where', true);
}

/// Downloads finished (1.20.9): one message at the top once nothing is
/// downloading any more. A single song says where it went, with 「更改」.
final downloadDoneToastProvider = Provider<void>((ref) {
  final svc = ref.read(downloadServiceProvider);
  // A playlist link made its playlist: sync it? (as when making one by hand)
  svc.onPlaylistCreated = (id) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) offerSyncIn(ctx, id);
  };
  final seen = <String>{for (final t in svc.tasks) if (!t.active) t.id};
  final finished = <DownloadTask>[];
  final sub = svc.changes.listen((tasks) {
    for (final t in tasks) {
      if (t.status == DownloadStatus.done && seen.add(t.id)) finished.add(t);
      if (t.status == DownloadStatus.failed || t.status == DownloadStatus.cancelled) seen.add(t.id);
    }
    if (finished.isEmpty || tasks.any((t) => t.active)) return;
    final done = [...finished];
    finished.clear();
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    // 1.27.2: one 全部下載 / 多選 run of episodes: where they went, 「更改」.
    final batch = done.first.batch;
    if (done.length > 1 && batch != null && done.every((t) => t.batch == batch && t.episode != null)) {
      final f = done.first;
      final where = f.playlistName != null && f.playlistId != null
          ? '，已加入「${f.playlistName}」${f.alsoInto.isEmpty ? '' : '等 ${f.alsoInto.length + 1} 個播放清單'}'
          : '';
      toast(ctx, '已下載 ${done.length} 集$where', action: '更改', onAction: () => changeEpisodePlaylistsLater(done));
      return;
    }
    if (done.length > 1) {
      toast(ctx, '已下載 ${done.length} 項');
      return;
    }
    final t = done.single;
    final (text, change) = downloadDoneMessage(t);
    if (change && t.episode != null) {
      toast(ctx, text, action: '更改', onAction: () => changeEpisodePlaylistsLater([t]));
    } else if (change) {
      toast(ctx, text, action: '更改', onAction: () => changeDownloadPlaylistsLater(t));
    } else {
      toast(ctx, text);
    }
  });
  ref.onDispose(sub.cancel);
});

/// App 圖示 → 跟隨主題: when OuOPlayer is left, the home screen icon is
/// switched to match the theme (light theme → light icon). Not right away, so
/// switching it never interrupts the app.
final iconFollowThemeProvider = Provider<void>((ref) {
  if (!AppIcon.supported || !ref.watch(settingsProvider.select((s) => s.iconFollowTheme))) return;
  Future<void> sync() async {
    final mode = ref.read(settingsProvider).themeMode;
    final light = switch (mode) {
      ThemeMode.light => true,
      ThemeMode.dark => false,
      ThemeMode.system => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light,
    };
    try {
      if (await AppIcon.isLight() != light) await AppIcon.setLight(light);
    } catch (_) {}
  }

  final listener = AppLifecycleListener(onHide: sync);
  ref.onDispose(listener.dispose);
});

/// Whether Android Auto is showing the phone (CarConnectionPlugin.kt).
final carConnectedProvider = StreamProvider<bool>((ref) {
  if (!Platform.isAndroid) return Stream.value(false);
  return const EventChannel('ouo/car').receiveBroadcastStream().map((v) => v == true);
});

/// 連上車子時切回音樂: Android Auto connecting while the app runs.
final carMusicProvider = Provider<void>((ref) {
  ref.listen(carConnectedProvider, (prev, next) {
    if (next.value == true && prev?.value != true) ref.read(audioHandlerProvider).carConnected();
  });
});

/// 歌詞 → 在 Android Auto / 通知列和鎖定畫面顯示歌詞: follows the synced lyrics
/// of the current song and hands the line being sung to the player (see
/// showLyricLine). The car and the notification share one media session, so
/// which switch counts depends on whether the car is connected.
final lyricsInMetadataProvider = Provider<void>((ref) {
  final handler = ref.read(audioHandlerProvider);
  if (!Platform.isAndroid) return;
  final car = ref.watch(carConnectedProvider).value ?? false;
  final on = ref.watch(settingsProvider.select((s) => car ? s.lyricsInCar : s.lyricsInMetadata));
  if (!on) {
    handler.showLyricLine(null);
    return;
  }
  final track = ref.watch(currentTrackProvider);
  if (track == null || track.source == TrackSource.podcast) return;
  final lyrics = ref.watch(lyricsProvider(LyricsKey(track))).value;
  if (lyrics == null || !lyrics.synced) {
    handler.showLyricLine(null);
    return;
  }
  final i = ref.watch(positionProvider.select((p) => lyrics.indexAt(p.value ?? Duration.zero)));
  handler.showLyricLine(i < 0 ? null : lyrics.lines[i].text);
});

/// Pushes the 播放 settings (podcast speed, skip silence, queue end, seek step) into the player.
final playbackSettingsProvider = Provider<void>((ref) {
  final s = ref.watch(settingsProvider);
  final handler = ref.read(audioHandlerProvider);
  // 1.27.4: the car's speed button changes the setting too.
  handler.onPodcastSpeed = (v) {
    if (ref.read(settingsProvider).podcastSpeed != v) ref.read(settingsProvider.notifier).setPodcastSpeed(v);
  };
  handler.updatePlaybackSettings(
        podcastSpeed: s.podcastSpeed,
        podcastSkipSilence: s.podcastSkipSilence,
        continueAfterQueue: s.continueAfterQueue,
        seekSeconds: s.seekSeconds,
        podcastSideSeek: s.podcastSideKeys == PodcastSideKeys.seek,
        fadeMs: s.fadeMs,
        recordPlays: s.recordPlays,
        unplayedFirst: s.unplayedFirst,
      );
});

/// Android "share to OuOPlayer": queue the first URL in the shared text.
final shareIntentProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  // Needed for the playback and download notifications on Android 13+.
  // 1.28.1: not while the car started the app without a screen (nothing to
  // ask on; it failed) — the next time the screen is open.
  askNotificationPermission();
  const channel = MethodChannel('ouo/share');
  Future<void> handle(String? text) async {
    final url = RegExp(r'https?://\S+').firstMatch(text ?? '')?.group(0);
    if (url == null) return;
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      ref.read(downloadServiceProvider).add(url, format: ref.read(settingsProvider).ytFormat);
    } else if (!await startDownload(context, url)) {
      return;
    }
    ref.read(tabProvider.notifier).set(3);
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'shared') handle(call.arguments as String?);
  });
  channel.invokeMethod<String>('initialText').then(handle).catchError((_) {});
});

/// ouoplayer://play links (1.21.0, Discord's 「Open OuOPlayer」 through the
/// listen page): the song plays when it is here; otherwise 線上搜尋 looks for
/// it. Android hands them over on ouo/link; Windows through the program's
/// arguments or a second start (LinkInbox).
final listenLinkProvider = Provider<void>((ref) {
  Future<void> open(String text) async {
    final link = ListenLink.parse(text);
    if (link == null) return;
    rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    final song = link.findIn(await ref.read(dbProvider).tracks());
    if (song != null) {
      await ref.read(audioHandlerProvider).playTracks([song]);
      return;
    }
    ref.read(searchStateProvider.notifier)
      ..setOnline(true)
      ..setText(link.query)
      ..setOnlineQuery(link.query);
    ref.read(tabProvider.notifier).set(1);
  }

  LinkInbox.listen((l) => unawaited(open(l)));
  if (Platform.isAndroid) {
    const channel = MethodChannel('ouo/link');
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String) LinkInbox.add(call.arguments as String);
    });
    channel.invokeMethod<String>('initial').then((l) {
      if (l != null) LinkInbox.add(l);
    }).catchError((_) {});
  }
});

/// Long-press shortcuts on the home-screen icon (ShortcutsPlugin.kt).
final launcherShortcutsProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  const channel = MethodChannel('ouo/shortcuts');
  Future<void> handle(String? action) async {
    final handler = ref.read(audioHandlerProvider);
    switch (action) {
      case 'shuffle':
        final all = await ref.read(dbProvider).tracks();
        if (all.isNotEmpty) await handler.playTracks(all, shuffle: true);
      case 'resume':
        // The last queue may still be loading right after start-up.
        for (var i = 0; i < 10 && handler.queue.value.isEmpty; i++) {
          await Future.delayed(const Duration(milliseconds: 300));
        }
        await handler.play();
      case 'search':
        ref.read(tabProvider.notifier).set(1);
    }
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'open') await handle(call.arguments as String?);
  });
  channel.invokeMethod<String>('initial').then(handle).catchError((_) {});
  ref.watch(launcherShortcutIconsProvider);
});

/// The shortcuts' icons: white on the colour theme's main colour (dark or
/// light as the app shows), redrawn when the theme changes.
final launcherShortcutIconsProvider = FutureProvider<void>((ref) async {
  if (!Platform.isAndroid) return;
  final colors = ref.watch(themeChoiceProvider).theme;
  final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
  final dark = mode == ThemeMode.dark ||
      (mode == ThemeMode.system && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);
  final main = (dark ? colors.dark : colors.light).main;
  final icons = <String, Uint8List>{
    for (final e in launcherShortcutIcons.entries) e.key: await drawShortcutIcon(e.value, main, Colors.white),
  };
  await const MethodChannel('ouo/shortcuts').invokeMethod('icons', icons).catchError((_) => null);
});

/// Bluetooth audio connected → resume (if enabled). Disconnects are handled by
/// the audio session's "becoming noisy" event inside the audio handler.
final bluetoothAutomationProvider = Provider<void>((ref) {
  final bt = ref.watch(bluetoothProvider);
  if (!bt.supported) return;
  final sub = bt.audioConnected.listen((_) async {
    if (!ref.read(settingsProvider).btAutoPlay) return;
    // Give Android a moment to route audio to the headset.
    await Future.delayed(const Duration(milliseconds: 1500));
    await ref.read(audioHandlerProvider).play();
  });
  ref.onDispose(sub.cancel);
});

/// Asks for the notification permission once the app has a screen: started
/// by the car or a media button, it waits until the app is opened.
void askNotificationPermission() {
  Future<void> ask() async {
    try {
      await Permission.notification.request();
    } catch (e, st) {
      DebugLog.error(e, st);
    }
  }

  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    unawaited(ask());
    return;
  }
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(onStateChange: (state) {
    if (state != AppLifecycleState.resumed) return;
    listener.dispose();
    unawaited(ask());
  });
}
