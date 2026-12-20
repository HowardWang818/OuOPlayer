// 1.29.0 MV: songs' MVs (downloaded picture only, kept by the song's names),
// lined up with the song by listening, shown in the player's 📺 page,
// marked with a small TV in lists, sorted by 「有MV」, synced (which video and
// the offset, never the file).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/mv.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/download_target.dart';
import 'package:ouoplayer/services/mv/mv_align.dart';
import 'package:ouoplayer/services/mv/mv_service.dart';
import 'package:ouoplayer/services/track_sort.dart';

import 'sync_scenarios/harness.dart';

String read(String p) => File(p).readAsStringSync();

/// A song-like sound: beats and notes at uneven times, [seconds] long.
Int16List song(int seconds, {int seed = 1}) {
  final r = Random(seed);
  final out = Int16List(seconds * alignRate);
  var t = 0;
  while (t < out.length) {
    final len = 400 + r.nextInt(1600);
    final amp = 3000 + r.nextInt(20000);
    final f = 200 + r.nextInt(800);
    for (var i = 0; i < len && t + i < out.length; i++) {
      out[t + i] = (amp * exp(-i / 300) * sin(2 * pi * f * i / alignRate)).round();
    }
    t += len + r.nextInt(3000);
  }
  return out;
}

Int16List withIntro(Int16List s, int ms, {int seed = 9}) {
  final intro = song(1 + ms ~/ 1000, seed: seed).sublist(0, ms * alignRate ~/ 1000);
  return Int16List(intro.length + s.length)
    ..setAll(0, intro)
    ..setAll(intro.length, s);
}

void main() {
  group('對齊', () {
    test('同一段聲音：0 秒，很確定', () {
      final s = song(60);
      final r = alignOffset(envelopeOf(s), envelopeOf(s));
      expect(r.offsetMs, 0);
      expect(r.sure, isTrue);
    });

    test('MV 多了 12.34 秒片頭：對到 12.34 秒（10 毫秒內）', () {
      final s = song(90);
      final r = alignOffset(envelopeOf(s), envelopeOf(withIntro(s, 12340)));
      expect((r.offsetMs - 12340).abs(), lessThanOrEqualTo(10));
      expect(r.sure, isTrue);
    });

    test('MV 小聲又少了開頭 3 秒：負的偏移', () {
      final s = song(90);
      final quiet = Int16List.fromList([for (final x in s.sublist(3 * alignRate)) x ~/ 4]);
      final r = alignOffset(envelopeOf(s), envelopeOf(quiet));
      expect((r.offsetMs + 3000).abs(), lessThanOrEqualTo(10));
      expect(r.sure, isTrue);
    });

    test('不同的歌：不確定（從 0 開始，手動調）', () {
      final r = alignOffset(envelopeOf(song(60, seed: 1)), envelopeOf(song(60, seed: 2)));
      expect(r.sure, isFalse);
    });
  });

  group('找 MV', () {
    test('網址裡的影片', () {
      expect(videoIdOf('https://www.youtube.com/watch?v=F64yFFnZfkI&list=x'), 'F64yFFnZfkI');
      expect(videoIdOf('https://youtu.be/F64yFFnZfkI'), 'F64yFFnZfkI');
      expect(videoIdOf('https://music.youtube.com/watch?v=WHdL2vstvL8'), 'WHdL2vstvL8');
      expect(urlIsTheVideo('https://www.youtube.com/watch?v=F64yFFnZfkI'), isTrue);
      expect(urlIsTheVideo('https://youtu.be/F64yFFnZfkI'), isTrue);
      // YT Music's song track: its picture is only the cover.
      expect(urlIsTheVideo('https://music.youtube.com/watch?v=WHdL2vstvL8'), isFalse);
      expect(urlIsTheVideo('https://soundcloud.com/a/b'), isFalse);
    });

    test('YouTube 影片搜尋：歌手官方頻道（♪ 認證）認得出來', () {
      Map item(String id, String title, String channel, String? badge, String length) => {
            'videoRenderer': {
              'videoId': id,
              'title': {
                'runs': [
                  {'text': title}
                ]
              },
              'ownerText': {
                'runs': [
                  {'text': channel}
                ]
              },
              if (badge != null)
                'ownerBadges': [
                  {
                    'metadataBadgeRenderer': {'style': badge}
                  }
                ],
              'lengthText': {'simpleText': length},
              'thumbnail': {
                'thumbnails': [
                  {'url': 'https://i.ytimg.com/vi/$id/hq720.jpg'}
                ]
              },
            }
          };
      final found = MvSearch.parse({
        'contents': [
          item('VenL9-S0B-E', '男性キーでヨルシカさんの「言って。」歌いました', 'おみ', null, '4:10'),
          item('6Ba8yghj_NY', 'ヨルシカ - LIVE「負け犬にアンコールはいらない / 言って。」', 'ヨルシカ / n-buna Official', 'BADGE_STYLE_TYPE_VERIFIED_ARTIST', '8:15'),
          item('F64yFFnZfkI', 'ヨルシカ - 言って。(Music Video)', 'ヨルシカ / n-buna Official', 'BADGE_STYLE_TYPE_VERIFIED_ARTIST', '4:04'),
        ]
      });
      expect(found.map((v) => v.videoId), ['VenL9-S0B-E', '6Ba8yghj_NY', 'F64yFFnZfkI']);
      expect(found[2].official, isTrue);
      expect(found[2].durationMs, 244000);
      expect(found[0].official, isFalse);
      // Picking by hand: the song's own MV first; the live take isn't it.
      expect(mvsFirst('言って。', 'ヨルシカ', found).first.videoId, 'F64yFFnZfkI');
      expect(isOwnMv('言って。', 'ヨルシカ', found[1]), isFalse);
    });

    test('唱片公司的認證頻道：標題寫 Official MV 和歌手才算', () {
      const label = MvCandidate(videoId: 'g', title: "BTS (방탄소년단) 'Dynamite' Official MV", channel: 'HYBE LABELS', verified: true, durationMs: 224000);
      const show = MvCandidate(videoId: 'h', title: "BTS (방탄소년단) 'Dynamite' @ America's Got Talent 2020", channel: 'BANGTANTV', official: true, durationMs: 202000);
      const tour = MvCandidate(videoId: 'i', title: "'Dynamite' by V | BTS WORLD TOUR", channel: 'BANGTANTV', official: true, durationMs: 210000);
      expect(isOwnMv('Dynamite', 'BTS', label), isTrue);
      expect(isOwnMv('Dynamite', 'BTS', show), isFalse);
      expect(isOwnMv('Dynamite', 'BTS', tour), isFalse);
      expect(mvsFirst('Dynamite', 'BTS', [show, tour, label]).first.videoId, 'g');
    });

    test('自己的官方 MV 才算（批量只下載這種）', () {
      const omv = MvCandidate(videoId: 'a', title: '言って。', channel: 'ヨルシカ', official: true);
      const titled = MvCandidate(videoId: 'b', title: 'ヨルシカ - 言って。(Music Video)', channel: 'ヨルシカ', official: true);
      const ugc = MvCandidate(videoId: 'c', title: '言って。', channel: 'おみ');
      const live = MvCandidate(videoId: 'd', title: '言って。 (Live)', channel: 'ヨルシカ', official: true);
      const other = MvCandidate(videoId: 'e', title: 'ただ君に晴れ', channel: 'ヨルシカ', official: true);
      const short = MvCandidate(videoId: 'f', title: '言って。', channel: 'ヨルシカ', official: true, durationMs: 30000);
      expect(isOwnMv('言って。', 'ヨルシカ', short), isFalse);
      expect(isOwnMv('言って。', 'ヨルシカ', omv), isTrue);
      expect(isOwnMv('言って。', 'ヨルシカ', titled), isTrue);
      expect(isOwnMv('言って。', 'ヨルシカ', ugc), isFalse);
      expect(isOwnMv('言って。', 'ヨルシカ', live), isFalse);
      expect(isOwnMv('言って。', 'ヨルシカ', other), isFalse);
    });

    test('沒有 MV 的歌在下載時會列出來（歌名／歌手）', () {
      final panel = read('lib/ui/widgets/mv_panel.dart');
      expect(panel, contains("for (final t in none) Text('\${t.title} • \${t.artist}'),"));
      expect(panel, contains("'\${none.length} 首沒有找到 MV'"));
    });
  });

  group('資料和同步', () {
    test('資料庫 21 版加上 MV 的表', () => expect(AppDatabase.schemaVersion, greaterThanOrEqualTo(21)));

    test('存進資料庫、刪除留下記號', () async {
      final d = await Dev.make('手機', Cloud());
      final t = await d.song('言って。', artist: 'ヨルシカ');
      final svc = MvService(d.db, null, dirOf: () async => '${d.dir.path}/mv');
      final file = File('${d.dir.path}/mv/F64.mp4')..createSync(recursive: true);
      await d.db.putMv(MvEntry(key: mvKeyOf(t), videoId: 'F64', offsetMs: 950, path: file.path, at: 1, aligned: true));
      expect((await svc.of(t))?.offsetMs, 950);
      expect((await svc.of(t))?.downloaded, isTrue);
      await svc.setOffset(t, 1450);
      expect((await svc.of(t))?.offsetMs, 1450);
      await svc.remove(t);
      expect(await svc.of(t), isNull);
      expect(file.existsSync(), isFalse);
      expect((await d.db.mvOf(mvKeyOf(t)))?.removed, isTrue);
    });

    test('刪歌時 MV 檔案一起刪（是哪一支 MV 留著）', () async {
      final d = await Dev.make('手機', Cloud());
      final t = await d.song('言って。', artist: 'ヨルシカ');
      final svc = MvService(d.db, null, dirOf: () async => '${d.dir.path}/mv');
      final file = File('${d.dir.path}/mv/F64.mp4')..createSync(recursive: true);
      await d.db.putMv(MvEntry(key: mvKeyOf(t), videoId: 'F64', path: file.path, at: 1));
      await svc.forgetFile(t);
      expect(file.existsSync(), isFalse);
      expect((await svc.of(t))?.videoId, 'F64');
      expect((await svc.of(t))?.downloaded, isFalse);
      expect(read('lib/ui/widgets/track_tile.dart'), contains('await ref.read(mvServiceProvider).forgetFile(t);'));
    });

    test('同步：另一台知道是哪一支和對齊秒數，不傳影片；下載過的留著自己的', () async {
      final cloud = Cloud();
      final a = await Dev.make('手機', cloud);
      final b = await Dev.make('電腦', cloud);
      final ta = await a.song('言って。', artist: 'ヨルシカ');
      final key = mvKeyOf(ta);
      final file = File('${a.dir.path}/mv/F64.mp4')..createSync(recursive: true);
      await a.db.putMv(MvEntry(key: key, videoId: 'F64', offsetMs: 950, path: file.path, title: '言って。', at: Clock.tick(), aligned: true));
      await settle([a, b]);
      var got = await b.db.mvOf(key);
      expect(got?.videoId, 'F64');
      expect(got?.offsetMs, 950);
      expect(got?.path, isNull);
      expect(cloud.files.values.where((f) => f.$1.endsWith('.mp4')), isEmpty);
      expect(cloud.files.values.where((f) => f.$1.startsWith('v2-mv-')), isNotEmpty);
      await expectStable([a, b]);

      // The PC downloads it; the phone then picks another one: the PC keeps its own.
      final pcFile = File('${b.dir.path}/mv/F64.mp4')..createSync(recursive: true);
      await b.db.putMv(got!.copyWith(path: pcFile.path));
      await a.db.putMv(MvEntry(key: key, videoId: 'X99', path: file.path, at: Clock.tick()));
      await settle([a, b]);
      got = await b.db.mvOf(key);
      expect(got?.videoId, 'F64');
      expect(got?.downloaded, isTrue);
      await expectStable([a, b]);

      // Lined up again on the PC: the phone (whose own file is there) keeps its own too.
      expect((await a.db.mvOf(key))?.videoId, 'X99');
    });

    test('同步：刪除 MV 傳到還沒下載的那台', () async {
      final cloud = Cloud();
      final a = await Dev.make('手機', cloud);
      final b = await Dev.make('電腦', cloud);
      final t = await a.song('言って。', artist: 'ヨルシカ');
      final key = mvKeyOf(t);
      await a.db.putMv(MvEntry(key: key, videoId: 'F64', at: Clock.tick()));
      await settle([a, b]);
      expect((await b.db.mvOf(key))?.videoId, 'F64');
      await a.db.putMv(MvEntry(key: key, at: Clock.tick()));
      await settle([a, b]);
      expect((await b.db.mvOf(key))?.removed, isTrue);
      await expectStable([a, b]);
    });

    test('舊版不讀新的同步檔', () {
      expect(read('lib/services/sync2/mv_sync.dart'), contains("static const prefix = 'v2-mv-';"));
      expect(read('lib/services/sync2/engine.dart'), contains('podcasts|mv)-'));
    });
  });

  group('畫面', () {
    test('排序「有MV」：有 MV 的在前，其他照原本順序', () {
      Track t(String title) => Track(id: title, uri: title, title: title, artist: 'A');
      final list = [t('a'), t('b'), t('c'), t('d')];
      final keys = {mvKeyOf(list[1]), mvKeyOf(list[3])};
      const sort = TrackSort(TrackSortKey.mv);
      expect([for (final i in sort.order(list, withMv: keys)) list[i].title], ['b', 'd', 'a', 'c']);
      expect([for (final i in const TrackSort(TrackSortKey.mv, descending: true).order(list, withMv: keys)) list[i].title], ['a', 'c', 'b', 'd']);
      expect(TrackSortKey.mv.label, '有MV');
    });

    test('播放畫面：音符／歌詞／小電視三個圖示，手機可以左右滑', () {
      final s = read('lib/ui/pages/now_playing_page.dart');
      expect(s, contains("static const _icons = [(Icons.music_note, '歌曲'), (Icons.lyrics_outlined, '歌詞'), (Icons.tv, 'MV')];"));
      expect(s, contains('_ViewPager(view: view, onSwiped: select'));
      // The old lyrics button under the controls is gone.
      expect(s, isNot(contains("tooltip: '歌詞',\n          isSelected: showLyrics")));
    });

    test('清單：有 MV 的歌名旁一個小電視', () {
      final s = read('lib/ui/widgets/track_tile.dart');
      expect(s, contains('if (hasMv) WidgetSpan('));
      expect(s, contains('Icons.tv, size: 15'));
    });

    test('一起下載 MV：下載頁和「下載至」都有，記在下載目標裡', () {
      final t = DownloadTarget(at: DateTime(2026), mv: true);
      expect(DownloadTarget.decode(t.encode())?.mv, isTrue);
      expect(DownloadTarget.decode(DownloadTarget(at: DateTime(2026)).encode())?.mv, isFalse);
      expect(read('lib/ui/pages/downloads_page.dart'), contains("'一起下載 MV'"));
      expect(read('lib/ui/widgets/download_actions.dart'), contains("title: const Text('一起下載 MV'),"));
      expect(read('lib/services/download_service.dart'), contains('if (track != null && t.wantsMv && onMv != null)'));
    });

    test('批量：多選和播放清單都能下載 MV，先警告很佔空間', () {
      expect(read('lib/ui/widgets/song_actions.dart'), contains("SongAction('mv_download', many ? '下載 MV（\$noMv 首）' : '下載 MV')"));
      expect(read('lib/ui/pages/collection_page.dart'), contains("Text('下載全部 MV')"));
      expect(read('lib/ui/widgets/mv_panel.dart'), contains("content: Text('MV 很佔空間：\${h}p 約 \$size'),"));
      expect(mvSizeMb(720), 40);
    });

    test('設定：MV 畫質 480／720／1080，預設 720；儲存空間可刪除全部 MV', () {
      expect(mvHeights, [480, 720, 1080]);
      expect(read('lib/providers/providers.dart'), contains("mvHeight: int.tryParse(m[mvHeightKey] ?? '') ?? 720,"));
      expect(read('lib/ui/pages/storage_page.dart'), contains("title: '刪除全部 MV？'"));
    });
  });
}
