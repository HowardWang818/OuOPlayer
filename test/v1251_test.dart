// 1.25.1: a queue of episodes stops at its end (no second round, which made
// a finished episode show 剩 N 分鐘 again); an episode already finished stays
// finished until more than a minute of it is played again. The list page has
// no 加入播放清單 button on top; the podcast switches sit in 設定 → Podcast and
// the new 一般 category comes first.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/audio_handler.dart';

import 'v0120_test.dart' show openDb;
import 'v1220_test.dart' show FakePlatform, until;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

String read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');

  group('Podcast 播完', () {
    late AppDatabase db;
    late OuoAudioHandler h;
    late FakePlatform platform;

    Track episode(String name) =>
        Track.fromUrl('https://example.com/$name.mp3', title: name, artist: 'Show', album: 'Show', source: TrackSource.podcast);

    Future<({bool finished, Duration position})?> progressOf(Track t) async {
      final p = (await db.podcastProgress())[t.uri];
      return p == null ? null : (finished: p.finished, position: p.position);
    }

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
      platform = TickingPlatform();
      JustAudioPlatform.instance = platform;
      db = await openDb();
      h = OuoAudioHandler(db)
        ..fadeMs = 0
        ..unplayedFirst = false
        ..recordPlays = false
        ..continueAfterQueue = true;
    });
    tearDown(() async {
      await h.player.pause();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
    });

    test('單集的佇列播完就停，不再一輪；聽完的還是已聽完', () async {
      final a = episode('a'), b = episode('b');
      await h.playTracks([a, b], inOrder: true, source: 'podcast:x');
      await wait(100);
      await h.skipToNext();
      await until(() => h.currentTrack?.uri == b.uri, what: 'the second episode');
      await h.player.seek(const Duration(seconds: 195));
      await wait(150);
      platform.last!.complete();
      await wait(600);
      expect(h.player.playing, isFalse, reason: 'stops at the end');
      expect(h.player.currentIndex, 0);
      expect((await progressOf(b))?.finished, isTrue);
      // Nothing comes back to overwrite it.
      await wait(11000);
      expect((await progressOf(b))?.finished, isTrue);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('歌曲的佇列照樣再一輪', () async {
      final song = Track.fromUrl('https://example.com/song.mp3', title: 's', artist: 'x', album: 'y');
      await h.playTracks([song], source: 'album:y');
      await wait(100);
      platform.last!.complete();
      await until(() => h.player.playing && h.player.position < const Duration(seconds: 2), what: 'the round again');
    });

    test('已聽完的單集：重播一分鐘內停下，仍是已聽完', () async {
      final a = episode('a');
      await db.savePodcastProgress(a.uri, Duration.zero, const Duration(seconds: 200), finished: true);
      await h.playTracks([a], source: 'podcast:x');
      await wait(400);
      await h.player.seek(const Duration(seconds: 40));
      await wait(150);
      await h.pause();
      await wait(200);
      expect((await progressOf(a))?.finished, isTrue);
    });

    test('已聽完的單集：重播超過一分鐘，變回聽到一半', () async {
      final a = episode('a');
      await db.savePodcastProgress(a.uri, Duration.zero, const Duration(seconds: 200), finished: true);
      await h.playTracks([a], source: 'podcast:x');
      await wait(400);
      await h.player.seek(const Duration(seconds: 90));
      await wait(150);
      await h.pause();
      await wait(200);
      final p = await progressOf(a);
      expect(p?.finished, isFalse);
      expect(p!.position, greaterThanOrEqualTo(const Duration(seconds: 90)));
    });

    test('沒聽完的單集：照樣記住聽到哪裡', () async {
      final a = episode('a');
      await h.playTracks([a], source: 'podcast:x');
      await wait(300);
      await h.player.seek(const Duration(seconds: 30));
      await wait(150);
      await h.pause();
      await wait(200);
      final p = await progressOf(a);
      expect(p?.finished, isFalse);
      expect(p!.position, greaterThanOrEqualTo(const Duration(seconds: 30)));
    });
  });

  group('畫面', () {
    test('清單頁上方沒有「加入播放清單」；歌曲選單和多選還有', () {
      final page = read('lib/ui/pages/collection_page.dart');
      expect(page, isNot(contains("tooltip: '加入播放清單'")));
      expect(page, isNot(contains('Icons.playlist_add)')));
      expect(read('lib/ui/widgets/song_actions.dart'), contains("SongAction('playlist', '加入播放清單')"));
    });

    test('Podcast 的兩個開關在 設定 → Podcast，不在播放', () {
      final podcast = read('lib/ui/pages/settings/podcast_settings.dart');
      final playback = read('lib/ui/pages/settings/playback_settings.dart');
      for (final key in ['PodcastDownloads.autoDownloadKey', 'PodcastDownloads.autoDeleteKey']) {
        expect(podcast, contains(key));
        expect(playback, isNot(contains(key)));
      }
    });

    test('一般：系統匣、開機啟動、Discord、省電、永久刪除；原本的地方拿掉', () {
      final general = read('lib/ui/pages/settings/general_settings.dart');
      for (final s in ["'close_to_tray'", "'start_with_windows'", 'discordPresenceOnProvider', 'const PowerTile()', 'setDeletePermanently']) {
        expect(general, contains(s));
      }
      final playback = read('lib/ui/pages/settings/playback_settings.dart');
      expect(playback, isNot(contains('close_to_tray')));
      expect(playback, isNot(contains('Discord')));
      expect(read('lib/ui/pages/settings/sync_settings.dart'), isNot(contains('PowerTile')));
      expect(read('lib/ui/pages/settings/library_settings.dart'), isNot(contains('setDeletePermanently')));
    });

    test('一般排在設定最上方，手機和電腦都有', () {
      final page = read('lib/ui/pages/settings_page.dart');
      final general = page.indexOf("title: '一般'");
      expect(general, greaterThan(0));
      expect(general, lessThan(page.indexOf("title: '音樂庫'")));
      final line = page.substring(page.lastIndexOf('(', general), general);
      expect(line, isNot(contains('if (')), reason: 'not only on one platform');
    });
  });
}
