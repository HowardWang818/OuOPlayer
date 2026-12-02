// 1.25.0: podcasts as handy as songs: an episode's download button shows
// what it is doing, a downloaded episode is its offline copy (played from
// the file, never a song in the library), new episodes and what is left to
// hear show, episodes have a menu, new ones download by themselves and the
// ones heard go a day later; subscriptions and progress sync.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show UriAudioSource;
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/download_service.dart';
import 'package:ouoplayer/services/library_scanner.dart';
import 'package:ouoplayer/services/podcast_downloads.dart';
import 'package:ouoplayer/services/podcast_service.dart';
import 'package:ouoplayer/ui/pages/podcasts_page.dart';

import 'sync_scenarios/harness.dart';
import 'v0120_test.dart' show openDb;
import 'v1220_test.dart' show FakePlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

String rss(List<(String, String, String)> items) => '''<?xml version="1.0"?>
<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:content="http://purl.org/rss/1.0/modules/content/">
<channel><title>Show</title><itunes:author>Host</itunes:author>
${[for (final (title, url, date) in items) '<item><title>$title</title><pubDate>$date</pubDate><enclosure url="$url" type="audio/mpeg"/><itunes:duration>10:00</itunes:duration><description><![CDATA[<p>About <b>$title</b> &amp; more</p><p>Line two</p>]]></description></item>'].join('\n')}
</channel></rss>''';

/// A podcast host on this machine: episodes of [size] bytes, sent slowly
/// when [slow] (so a download can be seen running and cancelled).
class Host {
  late HttpServer server;
  int size = 200000;
  bool slow = false;
  String feed = '';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/feed') {
        req.response.headers.contentType = ContentType('application', 'rss+xml');
        req.response.write(feed);
        await req.response.close();
        return;
      }
      req.response.headers
        ..contentType = ContentType('audio', 'mpeg')
        ..contentLength = size;
      for (var sent = 0; sent < size; sent += 20000) {
        req.response.add(List.filled(20000, 7));
        if (slow) await wait(150);
      }
      await req.response.close();
    });
  }

  String url(String path) => 'http://127.0.0.1:${server.port}$path';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('節目', () {
    test('發布時間：各種寫法', () {
      expect(parseRssDate('Wed, 02 Dec 2026 10:00:00 GMT'), DateTime.utc(2026, 12, 2, 10));
      expect(parseRssDate('Wed, 2 Dec 2026 18:00:00 +0800'), DateTime.utc(2026, 12, 2, 10));
      expect(parseRssDate('Tue, 01 Dec 2026 22:30 -0500'), DateTime.utc(2026, 12, 2, 3, 30));
      expect(parseRssDate('not a date'), isNull);
    });

    test('單集介紹：純文字、段落保留', () {
      expect(plainNotes('<p>About <b>x</b> &amp; more</p><p>Line two</p>'), 'About x & more\nLine two');
    });

    test('讀出單集、發布時間、介紹', () {
      final f = PodcastService.parse(rss([('One', 'http://h/1.mp3', 'Wed, 02 Dec 2026 10:00:00 GMT')]), 'http://h/feed');
      final e = f.episodes.single;
      expect((e.title, e.source, e.duration), ('One', TrackSource.podcast, const Duration(minutes: 10)));
      expect(f.published[e.uri], DateTime.utc(2026, 12, 2, 10));
      expect(f.notes[e.uri], 'About One & more\nLine two');
    });

    test('新集數：訂閱之後出的、還沒聽過的', () {
      final f = PodcastService.parse(
          rss([
            ('Old', 'http://h/0.mp3', 'Mon, 30 Nov 2026 10:00:00 GMT'),
            ('New', 'http://h/1.mp3', 'Wed, 02 Dec 2026 10:00:00 GMT'),
            ('Heard', 'http://h/2.mp3', 'Wed, 02 Dec 2026 11:00:00 GMT'),
          ]),
          'http://h/feed');
      final subscribed = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch;
      expect(newEpisodes(f, {'http://h/2.mp3': (position: Duration.zero, duration: null, finished: true)}, subscribed), 1);
    });
  });

  group('下載', () {
    late AppDatabase db;
    late DownloadService service;
    late PodcastDownloads d;
    late Directory dir;
    late Host host;

    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));

    setUp(() async {
      db = await openDb();
      dir = await Directory.systemTemp.createTemp('ouo_podcasts');
      // The test binding turns every request away: this host is real.
      HttpOverrides.global = null;
      // The download service works in the app's temporary folder.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      service = DownloadService(LibraryScanner(db), db)..outDir = dir.path;
      host = Host();
      await host.start();
      d = PodcastDownloads(db, service, dir: () async => '${dir.path}${Platform.pathSeparator}podcasts', fetch: (url) async => PodcastService.parse(host.feed, url));
      await d.ready;
    });
    tearDown(() async => host.server.close(force: true));

    Track episode(String path, {String title = 'Ep'}) => Track.fromUrl(host.url(path), title: title, artist: 'Show', album: 'Show', source: TrackSource.podcast);

    test('按下去馬上看得到：等待／下載中→已下載；存在 App 的資料夾，不進音樂庫', () async {
      host.slow = true;
      final e = episode('/1.mp3');
      expect(d.stateOf(e.uri), EpisodeDownload.none);
      await d.download(e, feedUrl: 'f');
      expect(d.stateOf(e.uri), isNot(EpisodeDownload.none), reason: 'shows at once');
      await until(() => d.stateOf(e.uri) == EpisodeDownload.running);
      await until(() => d.progressOf(e.uri) > 0);
      await until(() => d.stateOf(e.uri) == EpisodeDownload.done, seconds: 10);
      final file = d.fileFor(e.uri)!;
      expect(file, startsWith('${dir.path}${Platform.pathSeparator}podcasts'));
      expect(File(file).lengthSync(), host.size);
      expect(await db.tracks(), isEmpty, reason: 'never a song in the library');
      expect((await db.podcastDownloads())[e.uri], file);
    });

    test('重複按：只下載一次', () async {
      host.slow = true;
      final e = episode('/1.mp3');
      await d.download(e);
      await d.download(e);
      await d.download(e);
      expect(service.allTasks.where((t) => t.url == e.uri).length, 1);
    });

    test('下載中按取消：不留下檔案', () async {
      host.slow = true;
      final e = episode('/1.mp3');
      await d.download(e);
      await until(() => d.stateOf(e.uri) == EpisodeDownload.running);
      await d.cancel(e.uri);
      await wait(300);
      expect(d.stateOf(e.uri), EpisodeDownload.none);
      expect(d.fileFor(e.uri), isNull);
    });

    test('刪除下載：檔案刪掉、單集還在', () async {
      final e = episode('/1.mp3');
      await d.download(e);
      await until(() => d.stateOf(e.uri) == EpisodeDownload.done, seconds: 10);
      final file = d.fileFor(e.uri)!;
      await d.delete(e.uri);
      expect(File(file).existsSync(), isFalse);
      expect(d.stateOf(e.uri), EpisodeDownload.none);
    });

    test('播放時用下載的檔案', () async {
      final platform = FakePlatform();
      JustAudioPlatform.instance = platform;
      const session = MethodChannel('com.ryanheise.audio_session');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
      final e = episode('/1.mp3');
      await d.download(e);
      await until(() => d.stateOf(e.uri) == EpisodeDownload.done, seconds: 10);
      final h = OuoAudioHandler(db)..fadeMs = 0;
      h.podcastFile = d.fileFor;
      await h.playTracks([e]);
      await wait(100);
      expect(h.currentTrack?.uri, e.uri, reason: 'still the episode (its progress)');
      final loaded = platform.last!;
      expect(loaded.index, 0);
      expect(h.player.sequence.first, isA<UriAudioSource>());
      expect((h.player.sequence.first as UriAudioSource).uri.toFilePath(), d.fileFor(e.uri));
      await h.player.pause();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
    });

    test('聽完 24 小時後自動刪除；剛聽完、關掉設定都不刪', () async {
      final a = episode('/a.mp3'), b = episode('/b.mp3');
      for (final e in [a, b]) {
        await d.download(e);
      }
      await until(() => d.stateOf(a.uri) == EpisodeDownload.done && d.stateOf(b.uri) == EpisodeDownload.done, seconds: 10);
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.putPodcastProgress(a.uri, 0, 600000, true, now - const Duration(hours: 25).inMilliseconds);
      await db.putPodcastProgress(b.uri, 0, 600000, true, now - const Duration(hours: 2).inMilliseconds);
      await db.setSetting(PodcastDownloads.autoDeleteKey, 'false');
      expect(await d.cleanUp(), 0);
      await db.setSetting(PodcastDownloads.autoDeleteKey, 'true');
      expect(await d.cleanUp(), 1);
      expect((d.stateOf(a.uri), d.stateOf(b.uri)), (EpisodeDownload.none, EpisodeDownload.done));
    });

    test('自動下載：第一次只記住，之後有新集數才下載（最多 3 集）；關掉或不能下載時不下載', () async {
      await db.savePodcast(Podcast(host.url('/feed'), 'Show', 'Host', null));
      host.feed = rss([('Old', host.url('/old.mp3'), 'Mon, 30 Nov 2026 10:00:00 GMT')]);
      expect(await d.downloadNew(), 0, reason: 'off');
      await db.setSetting(PodcastDownloads.autoDownloadKey, 'true');
      expect(await d.downloadNew(), 0, reason: 'the first look only notes it');
      host.feed = rss([
        ('Old', host.url('/old.mp3'), 'Mon, 30 Nov 2026 10:00:00 GMT'),
        for (var i = 1; i <= 5; i++) ('New $i', host.url('/new$i.mp3'), 'Wed, 0$i Dec 2026 10:00:00 GMT'),
      ]);
      expect(await d.downloadNew(), 3);
      expect({for (final t in service.allTasks) t.url}, {host.url('/new5.mp3'), host.url('/new4.mp3'), host.url('/new3.mp3')});
      final wifi = PodcastDownloads(db, service, dir: () async => dir.path, fetch: (url) async => PodcastService.parse(host.feed, url), mayDownload: () async => false);
      expect(await wifi.downloadNew(), 0);
    });

    test('以前下載成歌的單集：認回後移出音樂庫、檔案搬過去不刪；不要就不再問', () async {
      await db.savePodcast(Podcast(host.url('/feed'), 'Show', 'Host', null));
      host.feed = rss([('Talk 12', host.url('/12.mp3'), 'Mon, 30 Nov 2026 10:00:00 GMT'), ('Talk 13', host.url('/13.mp3'), 'Mon, 30 Nov 2026 11:00:00 GMT')]);
      Future<Track> song(String name) async {
        final f = File('${dir.path}${Platform.pathSeparator}$name.mp3')..writeAsBytesSync([1, 2, 3]);
        final t = Track(id: f.path, uri: f.path, title: name, artist: 'Show', source: TrackSource.download, addedAt: 1);
        await db.upsertTracks([t]);
        return t;
      }

      final s12 = await song('Talk 12');
      await song('Talk 13');
      await song('A real song');
      var found = await d.oldDownloads();
      expect([for (final f in found) f.$1.title]..sort(), ['Talk 12', 'Talk 13']);
      await d.takeBack([found.firstWhere((f) => f.$1.title == 'Talk 12')]);
      expect(File(s12.uri).existsSync(), isFalse);
      expect(File(d.fileFor(host.url('/12.mp3'))!).readAsBytesSync(), [1, 2, 3]);
      expect([for (final t in await db.tracks()) t.title]..sort(), ['A real song', 'Talk 13']);
      found = await d.oldDownloads();
      await d.decline(found);
      expect(await d.oldDownloads(), isEmpty);
    });
  });

  group('下載鍵', () {
    testWidgets('四種樣子：沒下載、等待、下載中、已下載', (t) async {
      late AppDatabase db;
      late PodcastDownloads d;
      late DownloadService service;
      await t.runAsync(() async {
        db = await openDb();
        service = DownloadService(LibraryScanner(db), db)..maxParallel = 0;
        d = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none');
        await d.ready;
      });
      final e = Track.fromUrl('http://h/1.mp3', title: 'Ep', source: TrackSource.podcast);
      Future<void> show() async {
        await t.pumpWidget(ProviderScope(
          key: UniqueKey(),
          overrides: [podcastDownloadsProvider.overrideWithValue(d), dbProvider.overrideWithValue(db)],
          child: MaterialApp(home: Scaffold(body: EpisodeTile(episode: e, feedUrl: 'f', subtitle: '', onPlay: () {}))),
        ));
        await t.pump();
      }

      await show();
      expect(find.byIcon(Icons.download_for_offline_outlined), findsOneWidget);
      final task = DownloadTask(id: '1', url: e.uri, kind: DownloadKind.direct)..saveTo = 'x';
      service.tasks.add(task);
      await show();
      expect(find.byIcon(Icons.schedule), findsOneWidget);
      task
        ..status = DownloadStatus.running
        ..progress = 0.4;
      await show();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(t.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value, 0.4);
      task.status = DownloadStatus.done;
      final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}ouo_ep_${DateTime.now().microsecondsSinceEpoch}.mp3')..writeAsBytesSync([1]);
      d.files[e.uri] = f.path;
      await show();
      expect(find.byIcon(Icons.download_done), findsOneWidget);
    });
  });

  group('同步', () {
    for (final overlap in [false, true]) {
      group(overlap ? '同時同步' : '依序', () {
        late Cloud cloud;
        late Dev phone, pc;
        setUp(() async {
          cloud = Cloud()..overlapMode = overlap;
          phone = await Dev.make('手機', cloud, id: 'phone');
          pc = await Dev.make('電腦', cloud, id: 'pc');
        });

        test('一台訂閱：另一台也有；取消訂閱：另一台也取消', () async {
          await phone.db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', 'http://h/i.jpg'));
          await settle([phone, pc]);
          expect([for (final p in await pc.db.podcasts()) p.title], ['Show']);
          await expectStable([phone, pc]);
          await pc.db.deletePodcast('http://h/feed');
          await settle([phone, pc]);
          expect(await phone.db.podcasts(), isEmpty);
          await expectStable([phone, pc]);
        });

        test('取消後又在另一台重新訂閱：以最後的為準', () async {
          await phone.db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', null));
          await settle([phone, pc]);
          await phone.db.deletePodcast('http://h/feed');
          await wait(5);
          await pc.db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', null));
          await settle([phone, pc]);
          expect((await phone.db.podcasts()).length, 1);
          expect((await pc.db.podcasts()).length, 1);
          await expectStable([phone, pc]);
        });

        test('收聽進度：最後聽的那台為準', () async {
          await phone.db.putPodcastProgress('http://h/1.mp3', 300000, 600000, false, 1000);
          await pc.db.putPodcastProgress('http://h/1.mp3', 120000, 600000, false, 2000);
          await phone.db.putPodcastProgress('http://h/2.mp3', 0, 600000, true, 3000);
          await settle([phone, pc]);
          for (final d in [phone, pc]) {
            final p = await d.db.podcastProgress();
            expect(p['http://h/1.mp3']!.position, const Duration(minutes: 2), reason: d.name);
            expect(p['http://h/2.mp3']!.finished, isTrue, reason: d.name);
          }
          await expectStable([phone, pc]);
        });

        test('關掉 Podcast 同步：不送', () async {
          await phone.set('sync_podcasts', 'false');
          await phone.db.savePodcast(const Podcast('http://h/feed', 'Show', 'Host', null));
          await settle([phone, pc]);
          expect(await pc.db.podcasts(), isEmpty);
          expect(cloud.count('v2-podcasts-phone'), 0);
        });
      });
    }

    test('下載的檔案不傳', () async {
      final cloud = Cloud();
      final phone = await Dev.make('手機', cloud, id: 'phone');
      await phone.db.savePodcastDownload('http://h/1.mp3', '/x/1.mp3');
      await phone.sync();
      final body = utf8.decode(cloud.files.values.firstWhere((f) => f.$1 == 'v2-podcasts-phone.json').$2);
      expect(body, isNot(contains('/x/1.mp3')));
    });
  });
}

Future<void> until(bool Function() ok, {int seconds = 3}) async {
  for (var i = 0; i < seconds * 50; i++) {
    if (ok()) return;
    await wait(20);
  }
  expect(ok(), isTrue, reason: 'timed out');
}
