// 1.24.1: the Discord status shows the very iTunes picture OuOPlayer found
// (remembered by the picture, synced with the song details); the last queue
// keeps its list after a restart; a song twice in a list keeps its number;
// renaming an artist renames its songs, so merging two artists works.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/artists.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/discord_presence.dart';
import 'package:ouoplayer/services/list_queues.dart';
import 'package:ouoplayer/services/sync2/merge.dart' show songKey;
import 'package:ouoplayer/ui/widgets/artist_edit.dart' show renameArtistSongs;

import 'sync_scenarios/harness.dart';
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

const itunes = 'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/ef/pic.jpg/1200x1200bb.jpg';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Discord 的封面', () {
    test('記下的那張：同一張圖用同一個網址（Discord 用 600）', () async {
      final cloud = Cloud();
      final d = await Dev.make('電腦', cloud);
      final t = await d.song('AIZO', artist: 'King Gnu');
      final art = File('${d.dir.path}/aizo.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      await d.db.updateTrackInfo(Track(id: t.id, uri: t.uri, title: t.title, artist: t.artist, album: t.album, durationMs: t.durationMs, art: art.path, source: t.source));
      expect(await ownCoverUrl(d.db, await d.track('AIZO')), isNull, reason: 'not from iTunes yet');
      await d.db.setCoverUrl([1, 2, 3, 4], itunes);
      expect(await ownCoverUrl(d.db, await d.track('AIZO')), itunes.replaceFirst('1200x1200bb', '600x600bb'));
    });

    test('封面換掉了：記下的網址不再用', () async {
      final d = await Dev.make('電腦', Cloud());
      final t = await d.song('a');
      final art = File('${d.dir.path}/a.jpg')..writeAsBytesSync([9, 9]);
      await d.db.setCoverUrl([9, 9], itunes);
      await d.db.updateTrackInfo(Track(id: t.id, uri: t.uri, title: t.title, artist: t.artist, album: t.album, durationMs: t.durationMs, art: art.path, source: t.source));
      expect(await ownCoverUrl(d.db, await d.track('a')), isNotNull);
      art.writeAsBytesSync([7, 7, 7]);
      expect(await ownCoverUrl(d.db, await d.track('a')), isNull);
    });

    test('同一首換了封面：Discord 重新找，不用舊的', () async {
      var asked = 0;
      final covers = CoverLookup((t) async {
        asked++;
        return 'https://x/${t.art}';
      });
      Track song(String art) => Track(id: 's', uri: 's', title: 's', artist: 'x', art: art);
      expect(await covers.get(song('/one.jpg')), 'https://x//one.jpg');
      expect(covers.known(song('/one.jpg')), 'https://x//one.jpg');
      expect(covers.known(song('/two.jpg')), isNull);
      expect(await covers.get(song('/two.jpg')), 'https://x//two.jpg');
      expect(asked, 2);
    });

    test('Discord 先用記下的那張，沒有才自己找', () {
      final src = File('lib/services/discord_presence.dart').readAsStringSync();
      final own = src.indexOf('await ownCoverUrl(_ref.read(dbProvider), t)');
      expect(own, greaterThan(0));
      expect(own, lessThan(src.indexOf('CoverFinder(_ref.read(iTunesSearchProvider)')));
    });

    test('找封面和下載都記下網址', () {
      expect(File('lib/ui/pages/cover_fix_page.dart').readAsStringSync(), contains('await db.setCoverUrl(bytes, h.url);'));
      expect(File('lib/services/download_finish.dart').readAsStringSync(), contains('await db.setCoverUrl(cover, coverUrl)'));
    });

    for (final overlap in [false, true]) {
      test('手機找到的封面：網址跟著同步到電腦${overlap ? '（同時同步）' : ''}', () async {
        final cloud = Cloud()..overlapMode = overlap;
        final phone = await Dev.make('手機', cloud, id: 'phone');
        final pc = await Dev.make('電腦', cloud, id: 'pc');
        final a = await phone.song('a');
        await phone.playlist('L', [a]);
        await settle([phone, pc]);
        final picture = await phone.setCover('a', 'cat');
        await phone.db.setCoverUrl(utf8.encode(picture), itunes);
        await settle([phone, pc]);
        expect(await pc.cover('a'), 'picture cat');
        expect(await ownCoverUrl(pc.db, await pc.track('a')), itunes.replaceFirst('1200x1200bb', '600x600bb'));
        await expectStable([phone, pc]);
      });
    }
  });

  group('佇列', () {
    const session = MethodChannel('com.ryanheise.audio_session');
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
      JustAudioPlatform.instance = TickingPlatform();
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null));

    test('重開 App 後用播放列繼續播，換清單再回來還記得', () async {
      final d = await Dev.make('電腦', Cloud());
      for (final t in ['a', 'b', 'c', 'd']) {
        await d.song(t);
      }
      final a = await d.playlist('A', [for (final t in ['a', 'b', 'c', 'd']) await d.track(t)], sync: false);
      final b = await d.playlist('B', [await d.track('a'), await d.track('b')], sync: false);
      final keyA = ListQueues.keyFor(a), keyB = ListQueues.keyFor(b);
      var h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
      var q = ListQueues(d.db, h, deviceId: () async => d.id, clock: Clock.tick);
      await q.ready;
      await q.playButton(keyA, await q.tracksOf(keyA));
      await wait(150);
      await h.skipToNext();
      await wait(150);
      await h.pause();
      await h.saveSession();
      q.dispose();
      // Opened again: the last queue comes back by itself, played on.
      h = OuoAudioHandler(d.db)..fadeMs = 0..recordPlays = false;
      await wait(40);
      q = ListQueues(d.db, h, deviceId: () async => d.id, clock: Clock.tick);
      await q.ready;
      await h.restoreSession();
      expect(h.queueSource, keyA);
      unawaited(h.play());
      await wait(150);
      await h.skipToNext();
      await wait(150);
      expect(h.currentTrack?.title, 'c');
      await q.playButton(keyB, await q.tracksOf(keyB));
      await wait(150);
      await q.playButton(keyA, await q.tracksOf(keyA));
      await wait(150);
      expect(h.currentTrack?.title, 'c');
      q.dispose();
      await h.player.pause();
    });

    test('同一首在清單裡兩次：存和讀回的號碼一樣', () {
      final a = Track(id: '1', uri: '1', title: 'A', artist: 'x'), b = Track(id: '2', uri: '2', title: 'B', artist: 'x');
      final k = songKey('A', 'x');
      // Saved: the second A plays first.
      final saved = ['$k#2', songKey('B', 'x'), k];
      expect(keysLike([a, b, a], saved), saved);
      // A third copy gets a number of its own.
      expect(keysLike([a, a, a], saved), ['$k#2', k, '$k#3']);
      expect(keysLike([a, b], const []), [k, songKey('B', 'x')]);
    });
  });

  group('重新命名歌手', () {
    test('歌曲的歌手跟著改：合唱裡只改他那一段，大小寫不同的也算', () async {
      final d = await Dev.make('電腦', Cloud());
      await d.song('s1', artist: 'Rokudenashi');
      await d.song('s2', artist: 'Rokudenashi, Ado');
      await d.song('s3', artist: 'Ado feat. rokudenashi');
      await d.song('s4', artist: 'ロクデナシ');
      await d.song('s5', artist: 'Ado');
      final n = await renameArtistSongs(d.db, 'Rokudenashi', 'ロクデナシ');
      expect(n, 3);
      expect([for (final s in ['s1', 's2', 's3', 's4', 's5']) (await d.track(s)).artist],
          ['ロクデナシ', 'ロクデナシ, Ado', 'Ado feat. ロクデナシ', 'ロクデナシ', 'Ado']);
      final artists = [for (final a in await d.db.artists()) a.name];
      expect(artists.where((a) => a == 'ロクデナシ').length, 1);
      expect(artists, isNot(contains('Rokudenashi')));
    });

    for (final overlap in [false, true]) {
      test('改名同步到另一台${overlap ? '（同時同步）' : ''}', () async {
        final cloud = Cloud()..overlapMode = overlap;
        final phone = await Dev.make('手機', cloud, id: 'phone');
        final pc = await Dev.make('電腦', cloud, id: 'pc');
        final a = await phone.song('a', artist: 'Rokudenashi');
        await phone.playlist('L', [a]);
        await settle([phone, pc]);
        await renameArtistSongs(phone.db, 'Rokudenashi', 'ロクデナシ');
        await settle([phone, pc]);
        expect((await pc.track('a')).artist, 'ロクデナシ');
        await expectStable([phone, pc]);
      });
    }

    test('歌手頁的改名用這個；合併的說明不再說「音樂檔不會被修改」', () {
      final src = File('lib/ui/widgets/artist_edit.dart').readAsStringSync();
      expect(src, contains('renameArtistSongs(ref.read(dbProvider), name, shown'));
      expect(src, isNot(contains('音樂檔不會被修改')));
    });

    test('renameInCredit 保留其他名字和分隔', () {
      final dir = ArtistDirectory(const ['A & B', 'C']);
      expect(renameInCredit('A & B / C', dir, dir.keyOf('b'), 'Bee'), 'A & Bee / C');
    });
  });
}
