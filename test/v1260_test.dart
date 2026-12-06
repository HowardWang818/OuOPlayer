// 1.26.0: podcast episodes in batches: 全部下載 (all of them or the ones not
// heard, with how many, asked first), long-press / right-click to select,
// then download (asked first, with how many), delete the downloads (asked
// first), mark heard / not heard, add to the queue. 標記為未聽 now reaches
// the other device too. The finished-download message of an episode has no
// 「更改」 (see v1252_test).
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

import 'v1250_test.dart' show Host, rss, until;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// A handler that only notes what was added to the queue.
class _QueueHandler implements OuoAudioHandler {
  final added = <Track>[];
  @override
  Future<void> enqueue(List<Track> list) async => added.addAll(list);
  @override
  Future<void> playTracks(List<Track> tracks, {int index = 0, bool shuffle = false, bool inOrder = false, bool goesOn = false, String? source, bool play = true, bool unheardFirst = false}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const feedUrl = 'http://h/feed';
final items = [
  ('第 1 集', 'http://h/1.mp3', 'Mon, 01 Dec 2026 08:00:00 GMT'),
  ('第 2 集', 'http://h/2.mp3', 'Mon, 24 Nov 2026 08:00:00 GMT'),
  ('第 3 集', 'http://h/3.mp3', 'Mon, 17 Nov 2026 08:00:00 GMT'),
  ('第 4 集', 'http://h/4.mp3', 'Mon, 10 Nov 2026 08:00:00 GMT'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('一次多集', () {
    late AppDatabase db;
    late DownloadService service;
    late PodcastDownloads d;
    late Directory dir;
    late Host host;
    const paths = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      db = await openDb();
      dir = await Directory.systemTemp.createTemp('ouo_batch');
      HttpOverrides.global = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      service = DownloadService(LibraryScanner(db), db)..outDir = dir.path;
      host = Host();
      await host.start();
      d = PodcastDownloads(db, service, dir: () async => '${dir.path}${Platform.pathSeparator}podcasts', fetch: (_) async => throw 'none');
      await d.ready;
    });
    tearDown(() async {
      await host.server.close(force: true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    });

    List<Track> episodes() => [
          for (final n in [1, 2, 3, 4]) Track.fromUrl(host.url('/$n.mp3'), title: '第 $n 集', source: TrackSource.podcast),
        ];

    test('挑出還沒下載的：全部、只要未聽的；已下載和下載中的不算', () async {
      final e = episodes();
      await d.download(e[0]);
      await until(() => d.stateOf(e[0].uri) == EpisodeDownload.done, seconds: 10);
      host.slow = true;
      await d.download(e[1]);
      expect([for (final t in d.missing(e)) t.title], ['第 3 集', '第 4 集']);
      expect([for (final t in d.missing(e, unheardOnly: true, finished: {e[2].uri})) t.title], ['第 4 集']);
    });

    test('全部下載：每一集都下載，已經有的不重複', () async {
      final e = episodes();
      await d.download(e[0]);
      expect(await d.downloadAll(e, feedUrl: feedUrl), 3);
      expect(service.allTasks.where((t) => t.saveTo != null).length, 4);
      await until(() => e.every((t) => d.stateOf(t.uri) == EpisodeDownload.done), seconds: 15);
      expect(await db.tracks(), isEmpty, reason: 'never songs in the library');
      expect(await d.downloadAll(e), 0);
    });

    test('一次刪除多集的下載：檔案刪掉，沒下載的略過', () async {
      final e = episodes();
      await d.downloadAll(e.take(2).toList());
      await until(() => d.stateOf(e[1].uri) == EpisodeDownload.done && d.stateOf(e[0].uri) == EpisodeDownload.done, seconds: 10);
      final files = [d.fileFor(e[0].uri)!, d.fileFor(e[1].uri)!];
      expect(await d.deleteAll([for (final t in e) t.uri]), 2);
      for (final f in files) {
        expect(File(f).existsSync(), isFalse);
      }
      expect(e.every((t) => d.stateOf(t.uri) == EpisodeDownload.none), isTrue);
    });

    test('一次標記多集：已聽、未聽', () async {
      final e = episodes();
      await db.savePodcastProgress(e[3].uri, const Duration(minutes: 3), null);
      await db.markPodcastHeard(e.take(3));
      var p = await db.podcastProgress();
      expect([for (final t in e) p[t.uri]?.finished], [true, true, true, false]);
      await db.markPodcastUnheard([e[0].uri, e[3].uri]);
      p = await db.podcastProgress();
      expect([for (final t in e) p[t.uri]?.finished], [false, true, true, false]);
      expect(untouched(p[e[0].uri]), isTrue);
      expect(untouched(p[e[3].uri]), isTrue, reason: 'from the start again');
      expect(untouched(p[e[1].uri]), isFalse);
    });
  });

  group('同步', () {
    for (final overlap in [false, true]) {
      test('${overlap ? '同時同步' : '依序'}：標記為未聽也送到另一台，不會被已聽完蓋回去', () async {
        final cloud = Cloud()..overlapMode = overlap;
        final phone = await Dev.make('手機', cloud, id: 'phone');
        final pc = await Dev.make('電腦', cloud, id: 'pc');
        final e = Track.fromUrl('http://h/1.mp3', title: 'Ep', source: TrackSource.podcast);
        await phone.db.markPodcastHeard([e]);
        await settle([phone, pc]);
        expect((await pc.db.podcastProgress())[e.uri]?.finished, isTrue);
        await wait(5);
        await pc.db.markPodcastUnheard([e.uri]);
        await settle([phone, pc]);
        for (final dev in [phone, pc]) {
          final p = (await dev.db.podcastProgress())[e.uri];
          expect(p?.finished, isFalse, reason: dev.name);
          expect(untouched(p), isTrue, reason: dev.name);
        }
        await expectStable([phone, pc]);
      });
    }
  });

  group('單集頁', () {
    late AppDatabase db;
    late DownloadService service;
    late PodcastDownloads d;
    late PodcastFeed feed;
    late _QueueHandler handler;
    late AppSettings settings;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));

    Future<void> settleUi(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => wait(30));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> open(WidgetTester t) async {
      t.view
        ..physicalSize = const Size(900, 1400)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => Directory.systemTemp.path);
      await t.runAsync(() async {
        db = await openDb();
        settings = await AppSettings.load(db);
        // Nothing really downloads here: the tasks stay waiting.
        service = DownloadService(LibraryScanner(db), db)..maxParallel = 0;
        d = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none');
        await d.ready;
        feed = PodcastService.parse(rss(items), feedUrl);
        // 第 2 集 heard, 第 3 集 here.
        await db.savePodcastProgress('http://h/2.mp3', Duration.zero, null, finished: true);
        final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}ouo_batch_${DateTime.now().microsecondsSinceEpoch}.mp3')..writeAsBytesSync([1]);
        await db.savePodcastDownload('http://h/3.mp3', f.path, feedUrl: feedUrl, title: '第 3 集');
        await d.reload();
      });
      handler = _QueueHandler();
      await t.pumpWidget(ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          initialSettingsProvider.overrideWithValue(settings),
          podcastDownloadsProvider.overrideWithValue(d),
          downloadServiceProvider.overrideWithValue(service),
          audioHandlerProvider.overrideWithValue(handler),
          podcastFeedProvider.overrideWith((ref, url) async => feed),
        ],
        child: const MaterialApp(home: PodcastEpisodesPage(podcast: Podcast(feedUrl, 'Show', 'Host', null))),
      ));
      await settleUi(t);
    }

    // Newest first in the download list: sorted here.
    List<String> queued() => [for (final x in service.allTasks) if (x.saveTo != null && x.active) x.title]..sort();

    testWidgets('全部下載：問全部或未聽的、寫出集數，按了才下載', (t) async {
      await open(t);
      await t.tap(find.text('全部下載'));
      await settleUi(t);
      expect(find.text('全部（3 集）'), findsOneWidget, reason: '第 3 集 is here already');
      expect(find.text('未聽的（2 集）'), findsOneWidget);
      // Starts on the ones not heard.
      expect(find.text('下載 2 集'), findsOneWidget);
      await t.tap(find.text('全部（3 集）'));
      await t.pump();
      expect(find.text('下載 3 集'), findsOneWidget);
      await t.tap(find.text('取消'));
      await settleUi(t);
      expect(queued(), isEmpty, reason: 'nothing before the button');
      await t.tap(find.text('全部下載'));
      await settleUi(t);
      await t.tap(find.text('下載 2 集'));
      await settleUi(t);
      // 1.27.2: then 下載至, as for songs.
      expect(find.text('下載至'), findsOneWidget);
      await t.tap(find.text('只下載'));
      await settleUi(t);
      expect(queued(), ['第 1 集', '第 4 集']);
      expect(find.text('已加入下載：2 集'), findsOneWidget);
      expect(find.text('更改'), findsOneWidget);
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('長按選取：上方換成已選幾集；點一下加選；返回鍵先取消選取', (t) async {
      await open(t);
      await t.longPress(find.text('第 1 集'));
      await t.pump();
      expect(find.text('已選 1 集'), findsOneWidget);
      await t.tap(find.text('第 2 集'));
      await t.pump();
      expect(find.text('已選 2 集'), findsOneWidget);
      await t.tap(find.text('第 2 集'));
      await t.pump();
      expect(find.text('已選 1 集'), findsOneWidget);
      await t.tap(find.byTooltip('全選'));
      await t.pump();
      expect(find.text('已選 4 集'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.text('已選 4 集'), findsNothing);
      expect(find.text('Show'), findsWidgets, reason: 'still on the page');
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('右鍵也能選取（電腦）', (t) async {
      await open(t);
      await t.tap(find.text('第 4 集'), buttons: kSecondaryButton);
      await t.pump();
      expect(find.text('已選 1 集'), findsOneWidget);
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('選取後下載：每次都先問下載幾集', (t) async {
      await open(t);
      await t.longPress(find.text('第 1 集'));
      await t.pump();
      await t.tap(find.text('第 3 集'));
      await t.pump();
      await t.tap(find.byTooltip('下載'));
      await settleUi(t);
      expect(find.text('下載 1 集？'), findsOneWidget, reason: '第 3 集 is here already');
      await t.tap(find.text('取消'));
      await settleUi(t);
      expect(queued(), isEmpty);
      await t.tap(find.byTooltip('下載'));
      await settleUi(t);
      await t.tap(find.widgetWithText(FilledButton, '下載'));
      await settleUi(t);
      await t.tap(find.text('只下載'));
      await settleUi(t);
      expect(queued(), ['第 1 集']);
      expect(find.text('已選 2 集'), findsNothing, reason: 'done selecting');
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('選取後刪除下載：先確認', (t) async {
      await open(t);
      await t.longPress(find.text('第 3 集'));
      await t.pump();
      await t.tap(find.text('第 4 集'));
      await t.pump();
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('刪除下載'));
      await settleUi(t);
      expect(find.text('刪除 1 集的下載？'), findsOneWidget);
      await t.tap(find.text('取消'));
      await settleUi(t);
      expect(d.stateOf('http://h/3.mp3'), EpisodeDownload.done);
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('刪除下載'));
      await settleUi(t);
      await t.tap(find.widgetWithText(FilledButton, '刪除'));
      await settleUi(t);
      expect(d.stateOf('http://h/3.mp3'), EpisodeDownload.none);
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('選取後標記已聽、未聽、加入佇列（照清單順序）', (t) async {
      await open(t);
      await t.longPress(find.text('第 4 集'));
      await t.pump();
      await t.tap(find.text('第 1 集'));
      await t.pump();
      await t.tap(find.byTooltip('加入佇列'));
      await settleUi(t);
      expect([for (final x in handler.added) x.title], ['第 1 集', '第 4 集']);

      await t.longPress(find.text('第 1 集'));
      await t.pump();
      await t.tap(find.text('第 2 集'));
      await t.pump();
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('標記為已聽'));
      await settleUi(t);
      var p = (await t.runAsync(db.podcastProgress))!;
      expect([p['http://h/1.mp3']?.finished, p['http://h/2.mp3']?.finished], [true, true]);

      await t.longPress(find.text('第 2 集'));
      await t.pump();
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('標記為未聽'));
      await settleUi(t);
      p = (await t.runAsync(db.podcastProgress))!;
      expect(p['http://h/2.mp3']?.finished, isFalse);
      expect(find.text('剩 10 分鐘'), findsNothing, reason: 'marked 未聽 is not 聽到一半');
      // The messages on top go by themselves.
      await t.pump(const Duration(seconds: 10));
    });
  });
}
