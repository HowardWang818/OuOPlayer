import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart';
import 'package:window_manager/window_manager.dart';

import '../../data/models/mv.dart';
import '../../providers/providers.dart';

/// 1.29.0 MV: the video's picture, silent, kept with the song: the song's
/// player leads (car, notification, headphones all stay on it) and the
/// picture follows, jumping back in step when it drifts.
class MvView extends ConsumerStatefulWidget {
  const MvView({super.key, required this.mv, this.onTap, this.fit = BoxFit.contain});
  final MvEntry mv;
  final VoidCallback? onTap;
  final BoxFit fit;

  @override
  ConsumerState<MvView> createState() => _MvViewState();
}

/// The video player of each platform: Android's ExoPlayer (video_player),
/// Windows' mpv (media_kit, which the app already plays songs with there).
abstract class _Picture {
  static _Picture create() => Platform.isAndroid ? _ExoPicture() : _MpvPicture();
  Future<void> open(String path);
  Duration get position;
  Duration get duration;
  bool get playing;
  double get aspect;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Widget view(BoxFit fit);
  Future<void> dispose();
}

class _ExoPicture implements _Picture {
  VideoPlayerController? _c;
  @override
  Future<void> open(String path) async {
    final c = _c = VideoPlayerController.file(File(path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    await c.initialize();
    await c.setVolume(0);
  }

  @override
  Duration get position => _c?.value.position ?? Duration.zero;
  @override
  Duration get duration => _c?.value.duration ?? Duration.zero;
  @override
  bool get playing => _c?.value.isPlaying ?? false;
  @override
  double get aspect => (_c?.value.aspectRatio ?? 0) > 0 ? _c!.value.aspectRatio : 16 / 9;
  @override
  Future<void> play() async => _c?.play();
  @override
  Future<void> pause() async => _c?.pause();
  @override
  Future<void> seek(Duration to) async => _c?.seekTo(to);
  @override
  Widget view(BoxFit fit) => _c == null ? const SizedBox.shrink() : VideoPlayer(_c!);
  @override
  Future<void> dispose() async => _c?.dispose();
}

class _MpvPicture implements _Picture {
  final _p = mk.Player();
  late final _c = mkv.VideoController(_p);
  @override
  Future<void> open(String path) async {
    await _p.setVolume(0);
    await _p.open(mk.Media(path), play: false);
    // The size arrives once the file is read.
    for (var i = 0; i < 40 && (_p.state.width ?? 0) == 0; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  @override
  Duration get position => _p.state.position;
  @override
  Duration get duration => _p.state.duration;
  @override
  bool get playing => _p.state.playing;
  @override
  double get aspect {
    final w = _p.state.width ?? 0, h = _p.state.height ?? 0;
    return w > 0 && h > 0 ? w / h : 16 / 9;
  }

  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> seek(Duration to) => _p.seek(to);
  @override
  Widget view(BoxFit fit) => mkv.Video(controller: _c, controls: mkv.NoVideoControls, fit: fit, fill: Colors.transparent);
  @override
  Future<void> dispose() => _p.dispose();
}

class _MvViewState extends ConsumerState<MvView> with WidgetsBindingObserver {
  _Picture? _pic;
  String? _path;
  bool _ready = false;
  bool _failed = false;
  Timer? _tick;
  bool _visible = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didUpdateWidget(MvView old) {
    super.didUpdateWidget(old);
    if (widget.mv.path != _path) _open();
  }

  Future<void> _open() async {
    final path = widget.mv.path;
    _tick?.cancel();
    final old = _pic;
    _pic = null;
    _ready = false;
    _failed = false;
    _path = path;
    if (mounted) setState(() {});
    await old?.dispose();
    if (path == null) return;
    final pic = _Picture.create();
    try {
      await pic.open(path);
    } catch (_) {
      await pic.dispose();
      if (mounted && _path == path) setState(() => _failed = true);
      return;
    }
    if (!mounted || _path != path) {
      await pic.dispose();
      return;
    }
    setState(() {
      _pic = pic;
      _ready = true;
    });
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _follow());
    _follow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _follow();
  }

  /// Keeps the picture with the song: where the song is plus the MV's intro.
  Future<void> _follow() async {
    final pic = _pic;
    if (pic == null || !_ready || _busy || !mounted) return;
    _busy = true;
    try {
      final player = ref.read(audioHandlerProvider).player;
      // Off screen (another page over the player, the app hidden): still.
      final shown = _visible && (ModalRoute.of(context)?.isCurrent ?? true);
      final target = player.position + Duration(milliseconds: widget.mv.offsetMs);
      final end = pic.duration;
      final inside = target >= Duration.zero && (end == Duration.zero || target < end);
      final wantPlay = shown && player.playing && inside;
      final at = target < Duration.zero ? Duration.zero : (end > Duration.zero && target > end ? end : target);
      final drift = (pic.position - at).inMilliseconds.abs();
      if (wantPlay) {
        if (drift > 300) await pic.seek(at);
        if (!pic.playing) await pic.play();
      } else {
        if (pic.playing) await pic.pause();
        if (shown && drift > 120) await pic.seek(at);
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _pic?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Center(child: Icon(Icons.tv_off_outlined, size: 48));
    }
    final pic = _pic;
    if (!_ready || pic == null) return const Center(child: CircularProgressIndicator());
    return GestureDetector(
      onTap: widget.onTap,
      child: Center(
        child: AspectRatio(
          aspectRatio: pic.aspect,
          child: ClipRRect(borderRadius: BorderRadius.circular(8), child: ColoredBox(color: Colors.black, child: pic.view(widget.fit))),
        ),
      ),
    );
  }
}

/// MV full screen: the phone turned sideways, the window full screen.
Future<void> openMvFullScreen(BuildContext context, MvEntry mv) async {
  if (Platform.isAndroid) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  } else if (Platform.isWindows) {
    await windowManager.setFullScreen(true);
  }
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: true,
    pageBuilder: (ctx, _, __) => _FullScreenMv(mv: mv),
  ));
  if (Platform.isAndroid) {
    await SystemChrome.setPreferredOrientations([]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  } else if (Platform.isWindows) {
    await windowManager.setFullScreen(false);
  }
}

class _FullScreenMv extends ConsumerWidget {
  const _FullScreenMv({required this.mv});
  final MvEntry mv;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The song's MV as it is now (lined up again meanwhile).
    final now = ref.watch(mvEntriesProvider).value?[mv.key] ?? mv;
    return Scaffold(
      backgroundColor: Colors.black,
      body: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context)},
        child: Focus(
          autofocus: true,
          child: Stack(children: [
            Positioned.fill(child: MvView(mv: now, onTap: () => Navigator.pop(context))),
            Positioned(
              top: 8,
              left: 8,
              child: SafeArea(
                child: IconButton(
                  icon: const Icon(Icons.fullscreen_exit, color: Colors.white70),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
