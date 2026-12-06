// 1.27.1: 連上車子時切回音樂 → 切回時播放: 音樂庫 (default; the whole
// library shuffled, unplayed songs first) or 播放清單 (the last music queue,
// as before). The last queue could be a few songs, played round and round.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/services/audio_handler.dart';

import 'sync_scenarios/harness.dart';
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null));

  const titles = ['a', 'b', 'c', 'd', 'e', 'f'];

  /// A library of six songs, a b c heard; the last music queue is only 'a'.
  Future<Dev> setUpLibrary() async {
    final d = await Dev.make('手機', Cloud());
    for (final t in titles) {
      await d.song(t);
    }
    for (final t in ['a', 'b', 'c']) {
      final id = await d.db.startListening(await d.track(t), DateTime.now());
      await d.db.addListened(id, 120000);
    }
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
    await h.playTracks([await d.track('a')]);
    await wait(100);
    await h.pause();
    await h.saveSession();
    await h.player.stop();
    return d;
  }

  test('預設：音樂庫——整個音樂庫隨機，沒播過的先，不自己開始播', () async {
    final d = await setUpLibrary();
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
    await wait(40);
    expect(await h.carConnected(), isTrue);
    final q = h.queueTracks.map((t) => t.title).toList();
    expect(q.toSet(), titles.toSet());
    expect(q.take(3).toSet(), {'d', 'e', 'f'});
    expect(h.player.playing, isFalse);
    expect(h.shuffled, isTrue);
    await h.player.stop();
  });

  test('「沒播過的歌優先」關著：切回時還是沒播過的先', () async {
    final d = await setUpLibrary();
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false..unplayedFirst = false;
    await wait(40);
    expect(await h.carConnected(), isTrue);
    expect(h.queueTracks.take(3).map((t) => t.title).toSet(), {'d', 'e', 'f'});
    await h.player.stop();
  });

  test('播放清單：接著上次的佇列', () async {
    final d = await setUpLibrary();
    await d.db.setSetting('car_music_from', 'list');
    final h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
    await wait(40);
    expect(await h.carConnected(), isTrue);
    expect(h.queueTracks.map((t) => t.title), ['a']);
    expect(h.player.playing, isFalse);
    await h.player.stop();
  });

  test('音樂庫空的：退回上次的佇列；設定存成 car_music_from', () {
    final src = File('lib/services/audio_handler.dart').readAsStringSync();
    final lib = src.indexOf("if (settings['car_music_from'] != 'list') {");
    expect(lib, greaterThan(0));
    expect(src.indexOf('if (all.isNotEmpty) {', lib), greaterThan(lib));
    expect(src.indexOf("return _restore('last_music_session', autoPlay: playing);", lib), greaterThan(lib));
    final p = File('lib/providers/providers.dart').readAsStringSync();
    expect(p, contains("carMusicLibrary: m['car_music_from'] != 'list',"));
    expect(p, contains('this.carMusicLibrary = true,'));
    expect(File('lib/ui/pages/settings/devices_settings.dart').readAsStringSync(), contains("title: const Text('切回時播放'),"));
  });
}
