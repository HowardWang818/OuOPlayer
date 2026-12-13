// 1.27.5: playing when navigation speaks (or a call comes) goes on once it
// is over — our own pause used to clear the player's 'was interrupted' mark.
// In the car's lists the row playing gets ▶, and episodes carry their
// listening state.
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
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

  late AppDatabase db;
  late OuoAudioHandler h;

  Track song(String n) => Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y');
  Track episode(String n) =>
      Track.fromUrl('https://example.com/ep_$n.mp3', title: n, artist: 'Show', album: 'Show', source: TrackSource.podcast, durationMs: 200000);

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
    db = await openDb();
    h = OuoAudioHandler(db)
      ..fadeMs = 0
      ..recordPlays = false;
  });
  tearDown(() async {
    await h.player.pause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
  });

  final beginPause = AudioInterruptionEvent(true, AudioInterruptionType.pause);
  final endPause = AudioInterruptionEvent(false, AudioInterruptionType.pause);

  group('被打斷後接著播', () {
    test('導航講話（暫時）：先停，講完接著播', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      expect(h.player.playing, isTrue);
      await h.onInterruption(beginPause);
      expect(h.player.playing, isFalse);
      await h.onInterruption(endPause);
      await wait(100);
      expect(h.player.playing, isTrue);
    });

    test('本來就暫停：講完不會自己播', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await h.pause();
      await h.onInterruption(beginPause);
      await h.onInterruption(endPause);
      await wait(100);
      expect(h.player.playing, isFalse);
    });

    test('打斷期間自己按了：照使用者的意思', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await h.onInterruption(beginPause);
      await h.pause();
      await h.onInterruption(endPause);
      await wait(100);
      expect(h.player.playing, isFalse);
    });

    test('被其他 App 長期搶走：不接回來', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await h.onInterruption(AudioInterruptionEvent(true, AudioInterruptionType.unknown));
      expect(h.player.playing, isFalse);
      await h.onInterruption(endPause);
      await wait(100);
      expect(h.player.playing, isFalse);
    });

    test('降低音量（duck）：照常播', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await h.onInterruption(AudioInterruptionEvent(true, AudioInterruptionType.duck));
      expect(h.player.playing, isTrue);
    });
  });

  group('車機清單', () {
    late int pl;
    late CarBrowser car;
    String? playing;

    setUp(() async {
      pl = await db.createPlaylist('通勤');
      await db.addToPlaylist(pl, [song('a'), episode('1'), episode('2'), episode('3'), song('b')]);
      playing = null;
      car = CarBrowser(db)..playingUri = () => playing;
    });

    // 1.27.8 puts 隨機播放 first (v1278_test); these are about the songs.
    Future<List<MediaItem>> songsOf(String id) async => [for (final i in await car.children(id)) if (!i.id.endsWith('#shuffle')) i];

    test('正在播放的那一列標題前加 ▶，換歌後跟著移', () async {
      playing = episode('1').uri;
      var titles = [for (final i in await songsOf('pl:$pl')) i.title];
      expect(titles, ['a', '▶ 1', '2', '3', 'b']);
      playing = song('b').uri;
      titles = [for (final i in await songsOf('pl:$pl')) i.title];
      expect(titles, ['a', '1', '2', '3', '▶ b']);
    });

    test('沒在播：都不標', () async {
      expect([for (final i in await songsOf('pl:$pl')) i.title], ['a', '1', '2', '3', 'b']);
    });

    test('單集帶收聽狀態：沒聽過／聽到一半（幾成）／聽完；歌曲不帶', () async {
      await db.savePodcastProgress(episode('2').uri, const Duration(seconds: 50), const Duration(seconds: 200));
      await db.savePodcastProgress(episode('3').uri, Duration.zero, const Duration(seconds: 200), finished: true);
      final items = await songsOf('pl:$pl');
      expect(items[0].extras, isNull);
      expect(items[1].extras, {CarBrowser.playbackStatus: CarBrowser.notPlayed});
      expect(items[2].extras, {CarBrowser.playbackStatus: CarBrowser.partlyPlayed, CarBrowser.completion: 0.25});
      expect(items[3].extras, {CarBrowser.playbackStatus: CarBrowser.fullyPlayed, CarBrowser.completion: 1.0});
      expect(items[4].extras, isNull);
    });

    test('播放器把正在播的告訴車機', () async {
      final b = CarBrowser(db);
      h.carBrowser = b;
      await h.playTracks([song('a')]);
      await wait(200);
      expect(b.playingUri?.call(), song('a').uri);
    });
  });
}
