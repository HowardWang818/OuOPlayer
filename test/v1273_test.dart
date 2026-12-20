// 1.27.3: episodes in playlists as songs are — their own entries in the ⋮
// menu and 多選 (下載／刪除下載, 已聽／未聽, 單集介紹, 前往節目), counted
// apart (「3 首歌曲 • 2 集 Podcast」), the show's name opens the show, and
// the show notes take the lyrics' place.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/download_service.dart';
import 'package:ouoplayer/services/library_scanner.dart';
import 'package:ouoplayer/services/podcast_downloads.dart';
import 'package:ouoplayer/services/podcast_service.dart';

import 'v0120_test.dart' show openDb;
import 'v1270_test.dart' show episode, fileFor;

String read(String path) => File(path).readAsStringSync();

Track song(int n) => Track(id: '/m/$n.mp3', uri: '/m/$n.mp3', title: '歌 $n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DownloadService service;
  late PodcastDownloads d;
  var fetched = 0;
  Object? offline;

  setUp(() async {
    db = await openDb();
    service = DownloadService(LibraryScanner(db), db)..maxParallel = 0;
    fetched = 0;
    offline = null;
    d = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (url) async {
      fetched++;
      if (offline != null) throw offline!;
      return PodcastFeed(const Podcast('http://h/feed', 'Show', 'Host', null), [episode(1), episode(2)], const {},
          notes: {'http://h/1.mp3': '第一集的介紹', 'http://h/2.mp3': '第二集的介紹'});
    });
    await d.ready;
  });

  group('數量', () {
    test('分開寫，只有一種時只寫那一種', () {
      expect(countText(3, 2), '3 首歌曲 • 2 集 Podcast');
      expect(countText(3, 0), '3 首歌曲');
      expect(countText(0, 2), '2 集 Podcast');
      expect(countText(0, 0), '0 首歌曲');
      expect(countOf([song(1), episode(1), song(2)]), '2 首歌曲 • 1 集 Podcast');
    });

    test('清單和已按讚的分開算單集', () async {
      final id = await db.createPlaylist('通勤');
      await db.addToPlaylist(id, [song(1), song(2), episode(1)]);
      final pl = (await db.playlists()).single;
      expect(pl.count, 3);
      expect(pl.episodes, 1);
      expect(pl.countLabel, '2 首歌曲 • 1 集 Podcast');
      await db.setFavorite(episode(1), true);
      await db.setFavorite(song(1), true);
      expect(await db.favoriteEpisodeCount(), 1);
    });

    test('清單頁、音樂庫、多選、移除提示都用新的寫法', () {
      expect(read('lib/ui/pages/collection_page.dart'), contains('countText(songs, episodes)'));
      expect(read('lib/ui/pages/library_page.dart'), contains('pl.countLabel'));
      expect(read('lib/ui/pages/library_page.dart'), contains('countText(favCount - favEpisodes, favEpisodes)'));
      expect(read('lib/ui/widgets/track_selection.dart'), contains("'已選 \${countOf(picked)}'"));
      expect(read('lib/ui/widgets/song_actions.dart'), contains("'已移除 \${countOf(tracks)}'"));
      expect(read('lib/ui/widgets/playlist_picker.dart'), contains('pl.countLabel'));
    });
  });

  group('單集介紹', () {
    test('下載好就存起來，之後沒網路也讀得到', () async {
      final t = (await d.download(episode(1), feedUrl: 'http://h/feed'))!;
      await t.onSaved!(await fileFor(1));
      await pumpEventQueue();
      expect((await db.episodeNotes('http://h/1.mp3'))?.notes, '第一集的介紹');
      offline = 'no network';
      expect(await d.notesOf(episode(1)), '第一集的介紹');
    });

    test('沒存過的：從訂閱的同名節目讀一次並存起來；同一個節目只讀一次', () async {
      await db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', null));
      expect(await d.notesOf(episode(1)), '第一集的介紹');
      expect(await d.notesOf(episode(2)), '第二集的介紹');
      expect(fetched, 1);
      expect((await db.episodeNotes('http://h/2.mp3'))?.feedUrl, 'http://h/feed');
    });

    test('沒網路又沒存過：沒有介紹（顯示「沒有單集介紹」）', () async {
      await db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', null));
      offline = 'no network';
      await expectLater(d.notesOf(episode(1)), throwsA('no network'));
      expect(read('lib/ui/widgets/track_links.dart'), contains("'沒有單集介紹'"));
    });

    test('找不到節目：沒有介紹，前往節目提示找不到', () async {
      expect(await d.feedUrlOf(episode(1)), isNull);
      expect(await d.notesOf(episode(1)), isNull);
      expect(read('lib/ui/widgets/track_links.dart'), contains("'找不到這個節目'"));
    });

    test('播 Podcast 時歌詞的位置放介紹，不去找歌詞', () {
      final s = read('lib/ui/widgets/lyrics_view.dart');
      final early = s.indexOf('if (track.isEpisode) return _EpisodeNotes(');
      expect(early, greaterThan(0));
      expect(early, lessThan(s.indexOf('ref.watch(lyricsProvider(LyricsKey(track)))')));
    });
  });

  group('前往節目', () {
    test('下載過的單集記得是哪個節目', () async {
      final t = (await d.download(episode(1), feedUrl: 'http://h/other'))!;
      await t.onSaved!(await fileFor(1));
      expect(await d.feedUrlOf(episode(1)), 'http://h/other');
    });

    test('播放頁、播放列、電腦面板的節目名稱點了到節目', () {
      expect(read('lib/ui/widgets/track_links.dart'), contains('if (t.isEpisode) return () => openShow(context, null, t);'));
      expect(read('lib/ui/pages/now_playing_page.dart'), contains('artistLink(context, track)'));
      expect(read('lib/ui/widgets/mini_player.dart'), contains('artistLink(context, track)'));
      expect(read('lib/ui/widgets/now_playing_panel.dart'), contains('track.isEpisode ? artistLink(context, track)'));
    });
  });

  group('功能表', () {
    final s = read('lib/ui/widgets/song_actions.dart');

    test('單集有 Podcast 頁的功能，多選可以批量刪除下載', () {
      for (final label in ["'單集介紹'", "'前往節目'", "e('標記為已聽')", "e('標記為未聽')", "'刪除下載（\$downloaded 集）'", "'下載（\$notHere 集）'"]) {
        expect(s, contains(label));
      }
      expect(s, contains("case 'ep_delete':"));
      expect(s, contains('confirmDelete(context, title: title, message: deleteDownloadMessage(lists)'));
    });

    test('從此播放清單移除照舊（單集也可以批量移除）', () {
      expect(s, contains("if (removeLabel != null) SongAction('remove', removeLabel),"));
    });

    test('沒下載好的單集不能加入播放清單', () {
      expect(s, contains("if (episodes.length < tracks.length || downloaded > 0) const SongAction('playlist', '加入播放清單'),"));
      expect(s, contains("note: left.isEmpty ? null : '\${left.length} 集還沒下載'"));
    });
  });

  test('資料庫升級加上單集介紹的表', () async {
    expect(AppDatabase.schemaVersion, greaterThanOrEqualTo(20));
    await db.saveEpisodeNotes('u', 'n', feedUrl: 'f');
    expect(await db.episodeNotes('u'), (notes: 'n', feedUrl: 'f'));
  });
}
