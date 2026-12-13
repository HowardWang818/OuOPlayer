// 1.27.8: Podcast 左右鍵 — while an episode plays, back / forward sit either
// side of play (倒退／快轉, the default) so the car's small media card shows
// them; 上一集／下一集 keeps 1.27.7's buttons. And the car's song lists start
// with 隨機播放.
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/car_browser.dart';

import 'v0120_test.dart' show openDb;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');

  late AppDatabase db;
  late OuoAudioHandler h;

  Track song(String n) => Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y');
  Track episode(String n) =>
      Track.fromUrl('https://example.com/ep_$n.mp3', title: n, artist: 'Show', album: 'Show', source: TrackSource.podcast);

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
    db = await openDb();
    h = OuoAudioHandler(db)
      ..fadeMs = 0
      ..recordPlays = false
      ..unplayedFirst = false;
  });
  tearDown(() async {
    await h.player.pause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
  });

  List<String> names() => [for (final c in h.playbackState.value.controls) c.customAction?.name ?? c.action.name];
  List<String> compact() {
    final s = h.playbackState.value;
    return [for (final i in s.androidCompactActionIndices!) s.controls[i].customAction?.name ?? s.controls[i].action.name];
  }

  void sideKeys(bool seek) => h.updatePlaybackSettings(
      podcastSpeed: 1.0, podcastSkipSilence: false, continueAfterQueue: false, seekSeconds: 15, podcastSideSeek: seek, fadeMs: 0, recordPlays: false);

  group('Podcast 左右鍵', () {
    test('預設倒退／快轉：播放鍵左右是 -15／+15，沒有上一集／下一集按鈕', () async {
      await h.playTracks([episode('a'), episode('b')], source: 'podcast:x');
      await wait(300);
      expect(compact(), [OuoAudioHandler.rewindAction, 'pause', OuoAudioHandler.forwardAction]);
      expect(names(), [
        OuoAudioHandler.rewindAction,
        'pause',
        OuoAudioHandler.forwardAction,
        OuoAudioHandler.speedAction,
        OuoAudioHandler.favoriteAction,
        OuoAudioHandler.shuffleAction,
      ]);
      // No skip actions: the car gives those places to back / forward.
      final actions = h.playbackState.value.controls.map((c) => c.action).toSet();
      expect(actions, isNot(contains(MediaAction.skipToNext)));
      expect(actions, isNot(contains(MediaAction.skipToPrevious)));
    });

    test('上一集／下一集：和 1.27.7 一樣', () async {
      sideKeys(false);
      await h.playTracks([episode('a'), episode('b')], source: 'podcast:x');
      await wait(300);
      expect(compact(), ['skipToPrevious', 'pause', 'skipToNext']);
      expect(names().sublist(3), [
        OuoAudioHandler.rewindAction,
        OuoAudioHandler.forwardAction,
        OuoAudioHandler.speedAction,
        OuoAudioHandler.favoriteAction,
        OuoAudioHandler.shuffleAction,
      ]);
    });

    test('改設定：正在播的按鈕馬上跟著換', () async {
      await h.playTracks([episode('a')], source: 'podcast:x');
      await wait(300);
      sideKeys(false);
      await wait(100);
      expect(compact().first, 'skipToPrevious');
      sideKeys(true);
      await wait(100);
      expect(compact().first, OuoAudioHandler.rewindAction);
    });

    test('播歌：照舊是上一首／下一首', () async {
      await h.playTracks([song('a'), song('b')]);
      await wait(300);
      expect(compact(), ['skipToPrevious', 'pause', 'skipToNext']);
      expect(names(), isNot(contains(OuoAudioHandler.rewindAction)));
    });

    test('方向盤、耳機的下一首鍵：兩種設定都是換下一集', () async {
      for (final seek in [true, false]) {
        sideKeys(seek);
        await h.playTracks([episode('a'), episode('b')], inOrder: true, source: 'podcast:x');
        await wait(300);
        await h.click(MediaButton.next);
        await wait(300);
        expect(h.currentTrack?.title, 'b', reason: 'seek=$seek');
      }
    });

    test('設定存起來、讀回來，預設倒退／快轉', () {
      final s = File('lib/providers/providers.dart').readAsStringSync();
      expect(s, contains('firstOrNull ?? PodcastSideKeys.seek'));
      expect(s, contains('this.podcastSideKeys = PodcastSideKeys.seek'));
      expect(s, contains('_db.setSetting(OuoAudioHandler.sideKeysKey, v.name)'));
      expect(File('lib/app.dart').readAsStringSync(), contains('podcastSideSeek: s.podcastSideKeys == PodcastSideKeys.seek'));
      expect(File('lib/ui/pages/settings/devices_settings.dart').readAsStringSync(), contains("Text('Podcast 左右鍵')"));
      expect(PodcastSideKeys.values.map((k) => k.label), ['倒退／快轉', '上一集／下一集']);
    });
  });

  group('車上清單的隨機播放', () {
    late int pl;
    late CarBrowser car;

    setUp(() async {
      pl = await db.createPlaylist('通勤');
      await db.addToPlaylist(pl, [song('a'), song('b'), song('c'), song('d')]);
      car = CarBrowser(db, episodes: (_) async => [episode('1'), episode('2')]);
      h.carBrowser = car;
    });

    test('歌曲清單最上面是隨機播放，其他照舊', () async {
      final items = await car.children('pl:$pl');
      expect(items.first.title, '隨機播放');
      expect(items.first.id, 'pl:$pl#${CarBrowser.shuffleRow}');
      expect(items.first.playable, isTrue);
      expect([for (final i in items.skip(1)) i.title], ['a', 'b', 'c', 'd']);
      expect(items[1].id, 'pl:$pl#0');
    });

    test('Podcast 節目、搜尋結果、只有一首：不加', () async {
      expect((await car.children('podcast:feed')).map((i) => i.title), ['1', '2']);
      expect((await car.children('search:a')).map((i) => i.title), isNot(contains('隨機播放')));
      final one = await db.createPlaylist('一首');
      await db.addToPlaylist(one, [song('a')]);
      expect((await car.children('pl:$one')).map((i) => i.title), ['a']);
    });

    test('點隨機播放：整份打亂播，隨機鍵亮', () async {
      await h.playFromMediaId('pl:$pl#${CarBrowser.shuffleRow}');
      await wait(300);
      expect(h.playbackState.value.shuffleMode, AudioServiceShuffleMode.all);
      expect(h.queue.value.map((m) => m.title).toSet(), {'a', 'b', 'c', 'd'});
      expect(h.player.playing, isTrue);
    });

    test('點某一首：照舊從那首照順序播', () async {
      await h.playFromMediaId('pl:$pl#2');
      await wait(300);
      expect(h.currentTrack?.title, 'c');
      expect(h.playbackState.value.shuffleMode, AudioServiceShuffleMode.none);
    });

    test('▶ 不標在隨機播放這一列', () async {
      await h.playFromMediaId('pl:$pl#0');
      await wait(300);
      final titles = [for (final i in await car.children('pl:$pl')) i.title];
      expect(titles, ['隨機播放', '▶ a', 'b', 'c', 'd']);
    });
  });
}
