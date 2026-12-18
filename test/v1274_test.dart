// 1.27.4: an episode's place is kept when the player jumps to another track
// (it used to be saved as 0:00); the ≡ handle only drags; the car and the
// notification get back / forward / speed for episodes; 連上車子時切回音樂 is
// one drop-down (不開啟 by default, the old switches not read).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';

import 'v0120_test.dart' show openDb;
import 'v1220_test.dart' show until;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

String read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');

  late AppDatabase db;
  late OuoAudioHandler h;

  Track episode(String name) =>
      Track.fromUrl('https://example.com/$name.mp3', title: name, artist: 'Show', album: 'Show', source: TrackSource.podcast);

  Future<Duration?> placeOf(Track t) async => (await db.podcastProgress())[t.uri]?.position;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
    db = await openDb();
    h = OuoAudioHandler(db)
      ..fadeMs = 0
      ..unplayedFirst = false
      ..recordPlays = false;
  });
  tearDown(() async {
    await h.player.pause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
  });

  /// a playing at 1:00 in a list of a, b.
  Future<(Track, Track)> atAMinute() async {
    final a = episode('a'), b = episode('b');
    await h.playTracks([a, b], inOrder: true, source: 'playlist:1');
    await wait(300);
    await h.player.seek(const Duration(seconds: 60));
    await wait(300);
    return (a, b);
  }

  group('換集時進度留著', () {
    test('清單裡點別集（跳到那一首）', () async {
      final (a, b) = await atAMinute();
      await h.skipToQueueItem(1);
      await until(() => h.currentTrack?.uri == b.uri, what: 'b');
      await wait(400);
      expect(await placeOf(a), greaterThanOrEqualTo(const Duration(seconds: 60)));
    });

    test('下一首（通知列、耳機、車上）', () async {
      final (a, b) = await atAMinute();
      await h.skipToNext();
      await until(() => h.currentTrack?.uri == b.uri, what: 'b');
      await wait(400);
      expect(await placeOf(a), greaterThanOrEqualTo(const Duration(seconds: 60)));
    });

    test('換過去的那集照樣記進度', () async {
      final (_, b) = await atAMinute();
      await h.skipToNext();
      await until(() => h.currentTrack?.uri == b.uri, what: 'b');
      await wait(300);
      await h.player.seek(const Duration(seconds: 40));
      await wait(300);
      await h.pause();
      await wait(200);
      expect(await placeOf(b), greaterThanOrEqualTo(const Duration(seconds: 40)));
    });

    test('上一首也先存', () {
      final s = read('lib/services/audio_handler.dart');
      expect(s, contains('await _holdPodcast(player.previousIndex);\n      await player.seekToPrevious();'.replaceAll('\n', s.contains('\r\n') ? '\r\n' : '\n')));
    });
  });

  test('≡ 把手點了沒反應（不是點那一列）', () {
    final s = read('lib/ui/widgets/track_tile.dart');
    expect(s, contains('Widget get _handle => dragOnly(dragHandle!);'));
    expect(s, contains('Widget dragOnly(Widget handle) => GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: handle);'));
    expect(s, isNot(contains('dragHandle!,')));
  });

  group('車機和通知列的 Podcast 按鈕', () {
    List<String> names() => [for (final c in h.playbackState.value.controls) c.customAction?.name ?? c.action.name];

    test('播單集：上一首、播放、下一首之後是倒退、快轉、倍速、♥、隨機', () async {
      // 1.27.8: this is the 上一集／下一集 choice (v1278_test has the default).
      h.podcastSideSeek = false;
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      expect(names().sublist(3), [
        OuoAudioHandler.rewindAction,
        OuoAudioHandler.forwardAction,
        OuoAudioHandler.speedAction,
        OuoAudioHandler.favoriteAction,
        OuoAudioHandler.shuffleAction,
      ]);
      final labels = [for (final c in h.playbackState.value.controls) c.label];
      expect(labels, containsAll(['倒退 15 秒', '快轉 15 秒', '倍速 1.0x']));
    });

    test('播歌：照舊', () async {
      await h.playTracks([Track.fromUrl('https://example.com/song.mp3', title: 's', artist: 'x', album: 'y')]);
      await wait(300);
      expect(names(), isNot(contains(OuoAudioHandler.speedAction)));
      expect(names(), isNot(contains(OuoAudioHandler.rewindAction)));
    });

    test('倍速：換下一種速度、存進設定、播放器跟著變', () async {
      double? told;
      h.onPodcastSpeed = (v) => told = v;
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      await h.customAction(OuoAudioHandler.speedAction);
      await wait(100);
      expect(h.podcastSpeed, 1.25);
      expect(told, 1.25);
      expect((await db.allSettings())['podcast_speed'], '1.25');
      expect(h.player.speed, 1.25);
      expect([for (final c in h.playbackState.value.controls) c.label], contains('倍速 1.25x'));
    });

    test('倒退、快轉', () async {
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      await h.player.seek(const Duration(seconds: 60));
      await wait(100);
      await h.customAction(OuoAudioHandler.forwardAction);
      await wait(100);
      expect(h.player.position, greaterThanOrEqualTo(const Duration(seconds: 75)));
      await h.customAction(OuoAudioHandler.rewindAction);
      await h.customAction(OuoAudioHandler.rewindAction);
      await wait(100);
      expect(h.player.position, lessThan(const Duration(seconds: 61)));
    });

    test('圖示列在 keep.xml', () {
      final keep = read('android/app/src/main/res/raw/keep.xml');
      // 1.27.7: one icon per seconds / speed, kept by a wildcard (v1277_test).
      for (final i in ['ic_action_replay_', 'ic_action_forward_', 'ic_action_speed_']) {
        expect(keep, contains('@drawable/$i*'));
      }
    });
  });

  group('連上車子時切回音樂', () {
    test('預設不開啟：連上車子不切換；舊的開關不讀', () async {
      await db.setSetting('car_music', 'true');
      await db.setSetting('car_music_from', 'library');
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      expect(await h.carConnected(), isFalse);
      expect(h.currentTrack?.uri, episode('a').uri);
      // 1.28.2: kept as the stored string (a list's key can be picked too).
      expect(read('lib/providers/providers.dart'), contains("carMusic: m[OuoAudioHandler.carMusicKey] ?? 'off',"));
      expect(read('lib/providers/providers.dart'), contains("this.carMusic = 'off',"));
    });

    test('選了音樂庫或播放清單才切換', () async {
      await db.setSetting(OuoAudioHandler.carMusicKey, 'list');
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      // Nothing to go back to here, but it is no longer turned away as off.
      final src = read('lib/services/audio_handler.dart');
      // 1.28.2: a list's own queue can be picked too.
      expect(src, contains("if (mode != 'library' && mode != 'list' && !listMode) return false;"));
      expect(src, contains("if (mode == 'library' || listMode) {"));
    });

    test('一行下拉選單（1.28.2 改名：不選擇／音樂庫／上次的佇列）', () {
      expect(CarMusic.values.map((c) => c.label), ['不選擇', '音樂庫', '上次的佇列']);
      final s = read('lib/ui/pages/settings/devices_settings.dart');
      expect(s, contains('DropdownButton<String>('));
      expect(s, isNot(contains('切回時播放')));
    });
  });
}
