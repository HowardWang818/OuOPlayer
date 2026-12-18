// 1.28.2: 連上車子時切回音樂 — 不選擇／音樂庫／上次的佇列／已按讚的歌曲／each
// playlist. A list plays its own queue at its song and second; a list gone
// (or with nothing to play) plays the library instead.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/list_queues.dart';

import 'sync_scenarios/harness.dart';
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
String read(String p) => File(p).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null));

  const titles = ['a', 'b', 'c', 'd', 'e', 'f'];

  Future<Dev> library() async {
    final d = await Dev.make('手機', Cloud());
    for (final t in titles) {
      await d.song(t);
    }
    return d;
  }

  /// Plays [key]'s list from [song], then pauses there: its queue is kept.
  Future<void> leaveAt(Dev d, String key, List<String> list, String song) async {
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
    final q = ListQueues(d.db, h, deviceId: () async => d.id);
    await q.ready;
    final shown = [for (final t in list) await d.track(t)];
    await q.playFrom(key, shown, shown[list.indexOf(song)]);
    await wait(150);
    await h.pause();
    await wait(150);
    expect(q[key]?.current, isNotNull);
    q.dispose();
    await h.player.stop();
  }

  /// A fresh start (the app opened by the car), as the app wires it.
  Future<(OuoAudioHandler, ListQueues)> start(Dev d) async {
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
    final q = ListQueues(d.db, h, deviceId: () async => d.id);
    await q.ready;
    return (h, q);
  }

  test('播放清單：接著它自己的佇列，從上次那首開始，不自己開始播', () async {
    final d = await library();
    final id = await d.playlist('開車', [for (final t in ['b', 'c', 'd']) await d.track(t)]);
    final key = 'playlist:$id';
    await leaveAt(d, key, ['b', 'c', 'd'], 'c');
    await d.set(OuoAudioHandler.carMusicKey, key);
    final (h, q) = await start(d);
    expect(await h.carConnected(), isTrue);
    expect(h.queueSource, key);
    expect(h.queueTracks.map((t) => t.title), ['b', 'c', 'd']);
    expect(h.currentTrack?.title, 'c');
    expect(h.player.playing, isFalse);
    q.dispose();
    await h.player.stop();
  });

  test('已按讚的歌曲：接著它自己的佇列', () async {
    final d = await library();
    await d.like('e');
    await d.like('f');
    await d.set(OuoAudioHandler.carMusicKey, carMusicFavorites);
    final (h, q) = await start(d);
    expect(await h.carConnected(), isTrue);
    expect(h.queueSource, ListQueues.favorites);
    expect(h.queueTracks.map((t) => t.title).toSet(), {'e', 'f'});
    q.dispose();
    await h.player.stop();
  });

  test('清單被刪掉：改播音樂庫', () async {
    final d = await library();
    final id = await d.playlist('開車', [await d.track('a')]);
    await d.db.deletePlaylist(id);
    await d.set(OuoAudioHandler.carMusicKey, 'playlist:$id');
    final (h, q) = await start(d);
    expect(await h.carConnected(), isTrue);
    expect(h.queueSource, isNot('playlist:$id'));
    expect(h.queueTracks.map((t) => t.title).toSet(), titles.toSet());
    expect(h.shuffled, isTrue);
    q.dispose();
    await h.player.stop();
  });

  test('已按讚的歌曲是空的：改播音樂庫', () async {
    final d = await library();
    await d.set(OuoAudioHandler.carMusicKey, carMusicFavorites);
    final (h, q) = await start(d);
    expect(await h.carConnected(), isTrue);
    expect(h.queueTracks.map((t) => t.title).toSet(), titles.toSet());
    q.dispose();
    await h.player.stop();
  });

  test('選項名字：不選擇／音樂庫／上次的佇列；舊的設定值照樣讀', () {
    expect(CarMusic.values.map((c) => c.label), ['不選擇', '音樂庫', '上次的佇列']);
    // Stored names unchanged: 'list' picked before still means 上次的佇列.
    expect(CarMusic.values.map((c) => c.name), ['off', 'library', 'list']);
    expect(isCarMusicList('favorites'), isTrue);
    expect(isCarMusicList('playlist:3'), isTrue);
    expect(isCarMusicList('list'), isFalse);
    expect(read('lib/providers/providers.dart'), contains("carMusic: m[OuoAudioHandler.carMusicKey] ?? 'off',"));
  });

  test('選單：已按讚的歌曲和每個播放清單，長名字截斷，刪掉的顯示音樂庫', () {
    final s = read('lib/ui/pages/settings/devices_settings.dart');
    expect(s, contains("(carMusicFavorites, '已按讚的歌曲'),"));
    expect(s, contains("for (final p in lists ?? const <Playlist>[]) ('playlist:\${p.id}', p.name),"));
    expect(s, contains('overflow: TextOverflow.ellipsis'));
    expect(s, contains('shown = lists == null ? null : CarMusic.library.name;'));
    expect(read('lib/services/list_queues.dart'), contains('..carList = carPlay;'));
  });
}
