// 1.27.2: episodes downloaded the way songs are — 下載至 asked (Podcast's own
// hour, 「只下載」 first), the messages on top have 「更改」, and the episode
// goes into the playlists once it is downloaded. 全部下載 / 多選 too, as
// one batch with one message.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/app.dart' show downloadDoneMessage;
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/providers/providers.dart' show dbProvider;
import 'package:ouoplayer/ui/widgets/download_actions.dart' show changeEpisodePlaylists;
import 'package:ouoplayer/services/download_service.dart';
import 'package:ouoplayer/services/download_target.dart';
import 'package:ouoplayer/services/library_scanner.dart';
import 'package:ouoplayer/services/podcast_downloads.dart';

import 'v0120_test.dart' show openDb;
import 'v1270_test.dart' show episode, fileFor;

String read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DownloadService service;
  late PodcastDownloads d;

  // Made in each test (the widget test makes it outside the fake clock).
  Future<void> make() async {
    db = await openDb();
    service = DownloadService(LibraryScanner(db), db)..maxParallel = 0;
    d = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none');
    await d.ready;
  }

  /// The download finishing (the service saves the file, then it is done).
  Future<void> finish(DownloadTask t, int n) async {
    await t.onSaved!(await fileFor(n));
    t.status = DownloadStatus.done;
  }

  Future<List<String>> inList(int id) async => [for (final t in await db.playlistTracks(id)) t.title];

  test('選了清單：下載好才加入，提示有「更改」', () async {
    await make();
    final id = await db.createPlaylist('通勤');
    final t = (await d.download(episode(1), into: [id], intoName: '通勤'))!;
    expect(await inList(id), isEmpty, reason: 'not downloaded yet');
    await finish(t, 1);
    expect(await inList(id), ['第 1 集']);
    expect(downloadDoneMessage(t), ('已下載「第 1 集」，已加入「通勤」', true));
  });

  test('只下載：不加入清單，提示還是有「更改」', () async {
    await make();
    final id = await db.createPlaylist('通勤');
    final t = (await d.download(episode(1), into: const []))!;
    await finish(t, 1);
    expect(await inList(id), isEmpty);
    expect(await db.podcastsInPlaylists(), isEmpty);
    expect(downloadDoneMessage(t), ('已下載「第 1 集」', true));
  });

  test('下載中按「更改」：用新選的清單', () async {
    await make();
    final a = await db.createPlaylist('通勤'), b = await db.createPlaylist('晚上'), c = await db.createPlaylist('週末');
    final t = (await d.download(episode(1), into: [a], intoName: '通勤'))!;
    t
      ..playlistId = b
      ..playlistName = '晚上'
      ..alsoInto.add(c);
    await finish(t, 1);
    expect(await inList(a), isEmpty);
    expect(await inList(b), ['第 1 集']);
    expect(await inList(c), ['第 1 集']);
    expect(downloadDoneMessage(t).$1, '已下載「第 1 集」，已加入「晚上」等 2 個播放清單');
  });

  test('全部下載／多選：同一批，全部加入；失敗的不加入', () async {
    await make();
    final id = await db.createPlaylist('通勤');
    final tasks = <DownloadTask>[];
    final n = await d.downloadAll([episode(1), episode(2), episode(3)], into: [id], intoName: '通勤', batch: 'b1', tasks: tasks);
    expect(n, 3);
    expect(tasks.map((t) => t.batch).toSet(), {'b1'});
    await finish(tasks[0], 1);
    await finish(tasks[1], 2);
    tasks[2].status = DownloadStatus.failed;
    expect(await inList(id), ['第 1 集', '第 2 集']);
  });

  test('自動下載（新集數、同步的清單）：不加入清單，提示沒有「更改」', () async {
    await make();
    final t = (await d.download(episode(1)))!;
    expect(t.episode, isNull);
    await finish(t, 1);
    expect(await db.podcastsInPlaylists(), isEmpty);
    expect(downloadDoneMessage(t), ('已下載「第 1 集」', false));
  });

  test('已經下載或在下載中：不再開始', () async {
    await make();
    await d.download(episode(1), into: const []);
    expect(await d.download(episode(1), into: const []), isNull);
  });

  testWidgets('下載好後按「更改」：加入新勾的、移出取消勾的（只動這次加的），下次下載用新的', (tester) async {
    late int a, b, other;
    late List<DownloadTask> tasks;
    await tester.runAsync(() async {
      await make();
      a = await db.createPlaylist('通勤');
      b = await db.createPlaylist('晚上');
      other = await db.createPlaylist('收藏');
      await db.addToPlaylist(other, [episode(1)]);
      tasks = [];
      await d.downloadAll([episode(1), episode(2)], into: [a], intoName: '通勤', batch: 'b', tasks: tasks);
      await finish(tasks[0], 1);
    });
    final home = GlobalKey();
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(home: Scaffold(key: home)),
    ));
    final ctx = home.currentContext!;
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    var finished = false;
    unawaited(changeEpisodePlaylists(ctx, tasks).then((_) => finished = true));
    await settle();
    await tester.tap(find.text('通勤'));
    await tester.tap(find.text('晚上'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    for (var i = 0; i < 20 && !finished; i++) {
      await settle();
    }
    expect(finished, isTrue);
    // Checked in the test's own zone too: the database's lock was taken
    // there, so a check from outside would wait on it for ever.
    Future<void> inZone(Future<void> Function() body) async {
      var ok = false;
      Object? error;
      unawaited(body().then((_) => ok = true, onError: (Object e) => error = e));
      for (var i = 0; i < 20 && !ok && error == null; i++) {
        await settle();
      }
      if (error != null) throw error!;
      expect(ok, isTrue);
    }

    await inZone(() async {
      expect(await inList(a), isEmpty, reason: 'unticked');
      expect(await inList(b), ['第 1 集'], reason: 'the downloaded one went in');
      expect(await inList(other), ['第 1 集'], reason: 'a list it was in before stays');
      expect(tasks[1].playlistId, b, reason: 'the one still downloading goes there when done');
      await finish(tasks[1], 2);
      expect(await inList(b), ['第 1 集', '第 2 集']);
      final saved = DownloadTarget.decode((await db.allSettings())[DownloadTarget.podcastKey]);
      expect(saved?.playlistId, b);
      expect((await db.allSettings())[DownloadTarget.key], isNull, reason: "songs' own hour untouched");
    });
    await tester.pump(const Duration(seconds: 10));
  });

  test('Podcast 和歌曲的「下載至」各記各的', () {
    expect(DownloadTarget.podcastKey, isNot(DownloadTarget.key));
    final src = read('lib/ui/widgets/download_actions.dart');
    expect(src, contains('final key = podcast ? DownloadTarget.podcastKey : DownloadTarget.key;'));
    expect(src, contains("title: Text(podcast ? '只下載' : '僅加入音樂庫'),"));
    expect(src, contains('await db.setSetting(DownloadTarget.podcastKey,'));
  });

  test('單集、全部下載、多選下載都先問「下載至」', () {
    final src = read('lib/ui/pages/podcasts_page.dart');
    expect(src, contains('startEpisodeDownloads(context, [episode], feedUrl: feedUrl)'));
    expect(src, contains('startEpisodeDownloads(context, episodes, feedUrl: podcast.feedUrl)'));
    expect('_startDownloads('.allMatches(src).length, greaterThanOrEqualTo(3));
    final app = read('lib/app.dart');
    expect(app, contains("toast(ctx, '已下載 \${done.length} 集\$where', action: '更改'"));
  });
}
