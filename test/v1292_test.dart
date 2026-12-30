// 1.29.2: less sent to the car while it draws the map — covers scaled down,
// only the lists that changed reload, and no playback state that says nothing new.
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/car_browser.dart';

import 'v0120_test.dart' show openDb;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');
  Track song(String n) => Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y');

  group('車上清單', () {
    late AppDatabase db;
    late CarLibrary car;
    late int one, two;
    late Map<String, int> told;
    String? playing;

    setUp(() async {
      db = await openDb();
      one = await db.createPlaylist('一');
      two = await db.createPlaylist('二');
      await db.addToPlaylist(one, [song('a'), song('b')]);
      await db.addToPlaylist(two, [song('c'), song('d')]);
      playing = song('a').uri;
      car = CarLibrary()..browser = (CarBrowser(db)..playingUri = () => playing);
      told = {};
      for (final id in ['pl:$one', 'pl:$two']) {
        car.subscribe(id).listen((_) => told[id] = (told[id] ?? 0) + 1);
        await car.children(id);
      }
    });

    test('沒有變：一個都不重新載入', () async {
      await car.refresh();
      await wait(10);
      expect(told, isEmpty);
    });

    test('換歌：只有 ▶ 移動的清單重新載入', () async {
      playing = song('b').uri;
      await car.refresh();
      await wait(10);
      expect(told, {'pl:$one': 1});
      expect([for (final m in await car.children('pl:$one')) m.title], ['隨機播放', 'a', '${CarBrowser.playingMark}b']);
    });

    test('換到另一個清單的歌：兩個都更新，而且只通知一次', () async {
      playing = song('c').uri;
      await Future.wait([car.refresh(), car.refresh()]);
      await car.refresh();
      await wait(10);
      expect(told, {'pl:$one': 1, 'pl:$two': 1});
    });

    test('清單加了歌：那個清單重新載入', () async {
      await db.addToPlaylist(two, [song('e')]);
      await car.refresh();
      await wait(10);
      expect(told, {'pl:$two': 1});
    });

    test('Podcast 節目：比對時不上網抓，聽到哪變了才更新', () async {
      var fetched = 0;
      final ep = Track.fromUrl('https://example.com/ep.mp3', title: 'ep', artist: 's', album: 's', source: TrackSource.podcast);
      final c = CarLibrary()
        ..browser = (CarBrowser(db, episodes: (_) async {
          fetched++;
          return [ep];
        })
          ..playingUri = () => playing);
      var n = 0;
      c.subscribe('podcast:f').listen((_) => n++);
      await c.children('podcast:f');
      playing = song('d').uri;
      await c.refresh();
      await wait(10);
      expect((n, fetched), (0, 1));
      await db.savePodcastProgress(ep.uri, const Duration(minutes: 2), const Duration(minutes: 9));
      await c.refresh();
      await wait(10);
      expect((n, fetched), (1, 1));
    });
  });

  group('播放狀態', () {
    PlaybackState at(int ms, {int buffered = 0, bool playing = true, List<MediaControl> controls = const [MediaControl.pause]}) => PlaybackState(
          processingState: AudioProcessingState.ready,
          playing: playing,
          controls: controls,
          androidCompactActionIndices: const [0],
          updatePosition: Duration(milliseconds: ms),
          bufferedPosition: Duration(milliseconds: buffered),
        );

    test('只有緩衝進度變：不送；拖進度、暫停、按鈕變：送', () {
      final last = at(1000);
      expect(OuoAudioHandler.worthSending(last, at(1000, buffered: 90000)), isFalse);
      expect(OuoAudioHandler.worthSending(last, at(1200)), isFalse);
      expect(OuoAudioHandler.worthSending(last, at(9000)), isTrue);
      expect(OuoAudioHandler.worthSending(last, at(1000, playing: false)), isTrue);
      expect(OuoAudioHandler.worthSending(last, at(1000, controls: const [MediaControl.pause, MediaControl.stop])), isTrue);
      final icon = MediaControl.custom(androidIcon: 'drawable/a', label: 'x', name: 'x');
      final other = MediaControl.custom(androidIcon: 'drawable/b', label: 'x', name: 'x');
      expect(OuoAudioHandler.worthSending(at(0, controls: [icon]), at(0, controls: [other])), isTrue);
    });

    test('播放中一直收到事件：狀態不重送，暫停和拖進度照樣送', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(session, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(session, null));
      JustAudioPlatform.instance = TickingPlatform();
      final h = OuoAudioHandler(await openDb())
        ..fadeMs = 0
        ..recordPlays = false
        ..unplayedFirst = false;
      await h.playTracks([song('a'), song('b')]);
      await wait(400);
      var events = 0, sent = 0;
      final subs = [h.player.playbackEventStream.skip(1).listen((_) => events++), h.playbackState.skip(1).listen((_) => sent++)];
      await wait(1200);
      expect(events, greaterThan(10));
      expect(sent, lessThanOrEqualTo(2));
      await h.seek(const Duration(seconds: 30));
      await wait(200);
      expect(h.playbackState.value.position.inSeconds, inInclusiveRange(29, 31));
      await h.pause();
      await wait(100);
      expect(h.playbackState.value.playing, isFalse);
      for (final s in subs) {
        await s.cancel();
      }
    });
  });

  test('封面縮到 600，更新排在同一條執行緒', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('artDownscaleWidth: 600'));
    expect(main, contains('artDownscaleHeight: 600'));
    const dir = 'third_party/audio_service/android/src/main/java/com/ryanheise/audioservice';
    expect(File('$dir/AudioService.java').readAsStringSync(), contains('Bitmap.createScaledBitmap('));
    expect('newSingleThreadExecutor()'.allMatches(File('$dir/AudioServicePlugin.java').readAsStringSync()), hasLength(1));
  });
}
