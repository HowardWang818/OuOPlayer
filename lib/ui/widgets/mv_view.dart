import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart';
import 'package:window_manager/window_manager.dart';

import '../../config/platform.dart';
import '../../data/models/mv.dart';
import '../../providers/providers.dart';
import '../../services/debug_log.dart';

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
  static _Picture create({bool gpu = true}) => Platform.isAndroid ? _ExoPicture() : _MpvPicture(gpu: gpu);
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
  /// [gpu]: decode and draw on the graphics card; false: on the CPU (when
  /// the graphics card shows nothing).
  _MpvPicture({this.gpu = true}) {
    // The picture's controller first: the player starts with video off and
    // the controller turns it on (1.29.0 made it after the file was open:
    // the window stayed black).
    _c = mkv.VideoController(_p, configuration: mkv.VideoControllerConfiguration(enableHardwareAcceleration: gpu));
    _subs = [
      _p.stream.error.listen((e) => DebugLog.play.add('MV 畫面錯誤：$e')),
      _p.stream.log.listen((l) {
        if (l.level == 'error' || l.level == 'fatal') DebugLog.play.add('MV 畫面（mpv ${l.prefix}）：${l.text.trim()}');
      }),
    ];
  }

  final bool gpu;
  final _p = mk.Player(configuration: const mk.PlayerConfiguration(logLevel: mk.MPVLogLevel.error));
  late final mkv.VideoController _c;
  late final List<StreamSubscription> _subs;

  @override
  Future<void> open(String path) async {
    await _p.setVolume(0);
    await _p.open(mk.Media(path), play: false);
    // The size arrives once the file is read.
    for (var i = 0; i < 40 && (_p.state.width ?? 0) == 0; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// The first frame drawn, or false after [wait].
  Future<bool> drawn(Duration wait) async {
    try {
      await _c.waitUntilFirstFrameRendered.timeout(wait);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// What 開發人員選項 → 播放紀錄 gets about the picture.
  Future<String> describe() async {
    final native = _p.platform;
    var hw = '?';
    if (native is mk.NativePlayer) {
      try {
        hw = await native.getProperty('hwdec-current');
      } catch (_) {}
    }
    return '${_p.state.width}×${_p.state.height}，${gpu ? '顯示卡' : '軟體'}繪製，解碼 ${hw.isEmpty ? 'no' : hw}';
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
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _p.dispose();
  }
}

class _MvViewState extends ConsumerState<MvView> with WidgetsBindingObserver {
  _Picture? _pic;
  String? _path;
  bool _ready = false;
  bool _failed = false;

  /// The first frame is on screen (until then a spinner over the black).
  bool _drawn = false;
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

  /// The graphics card showed nothing once: the rest of this run draws on the CPU.
  static bool _cpuOnly = false;

  Future<void> _open({bool? gpu}) async {
    gpu ??= !_cpuOnly;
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
    final pic = _Picture.create(gpu: gpu);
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
      _drawn = pic is! _MpvPicture;
    });
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _follow());
    _follow();
    if (pic is _MpvPicture) unawaited(_checkDrawn(pic, path));
  }

  /// Windows: the picture really drawn? If not in a few seconds, once more
  /// drawn by the CPU (some graphics cards show nothing). Both go to
  /// 開發人員選項 → 播放紀錄.
  Future<void> _checkDrawn(_MpvPicture pic, String path) async {
    final ok = await pic.drawn(const Duration(seconds: 4));
    if (!mounted || _pic != pic) return;
    final what = await pic.describe();
    if (ok) {
      setState(() => _drawn = true);
      DebugLog.play.add('MV 畫面：已顯示（$what）');
      return;
    }
    if (pic.gpu) {
      DebugLog.play.add('MV 畫面：4 秒沒有畫面（$what），改用軟體繪製');
      _cpuOnly = true;
      if (_path == path) await _open(gpu: false);
    } else {
      DebugLog.play.add('MV 畫面：軟體繪製也沒有畫面（$what）');
    }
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
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ColoredBox(
              color: Colors.black,
              child: Stack(fit: StackFit.expand, children: [
                pic.view(widget.fit),
                if (!_drawn) const Center(child: CircularProgressIndicator(color: Colors.white70)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// MV full screen: the phone turned sideways, the window full screen.
Future<void> openMvFullScreen(BuildContext context, MvEntry mv) async {
  // 1.29.1: how it was before, to go back to on the way out.
  final wasPortrait = MediaQuery.orientationOf(context) == Orientation.portrait;
  var wasMaximized = false;
  if (Platform.isAndroid) {
    _holdGen++;
    unawaited(_device.invokeMethod('cancelHeld').catchError((_) => null));
    await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  } else if (isDesktop) {
    wasMaximized = await windowManager.isMaximized();
    await windowManager.setFullScreen(true);
  }
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: true,
    pageBuilder: (ctx, _, __) => _FullScreenMv(mv: mv),
  ));
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await _backTo(wasPortrait);
  } else if (isDesktop) {
    await windowManager.setFullScreen(false);
    if (wasMaximized && !await windowManager.isMaximized()) await windowManager.maximize();
  }
}

const _device = MethodChannel('ouo/device');

/// Each full screen; an older wait for the phone to turn back gives way.
int _holdGen = 0;

/// Leaving full screen on the phone: the screen stays as it was before
/// ([portrait] or sideways) until the phone is really held that way again,
/// then turns with the phone as usual (as YouTube does).
Future<void> _backTo(bool portrait) async {
  final gen = ++_holdGen;
  await SystemChrome.setPreferredOrientations(portrait
      ? const [DeviceOrientation.portraitUp]
      : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  bool? held;
  try {
    held = await _device.invokeMethod<bool>('waitHeld', {'portrait': portrait});
  } catch (_) {
    held = true;
  }
  if (held == true && gen == _holdGen) await SystemChrome.setPreferredOrientations(const []);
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
