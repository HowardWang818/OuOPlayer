// 1.27.0: downloaded podcast episodes go into playlists (played offline); an
// episode in a playlist isn't removed by 聽完自動刪除, deleting its download
// says which playlists it leaves; a synced playlist brings the episode to the
// other device, which downloads it instead of looking for a missing song.
// Shuffle off: the song goes on and after it the list in its order (the
// songs before it not played yet come last); a song tapped with shuffle off
// plays the list in order from there. Bluetooth and Android Auto events come
// from plugins too (the app started with no screen).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/download_service.dart';
import 'package:ouoplayer/services/library_scanner.dart';
import 'package:ouoplayer/services/list_queues.dart';
import 'package:ouoplayer/services/podcast_downloads.dart';
import 'package:ouoplayer/services/podcast_service.dart';
import 'package:ouoplayer/ui/pages/podcasts_page.dart';

import 'sync_scenarios/harness.dart';
import 'v0120_test.dart' show openDb;
import 'v1240_test.dart' show Players, Side, titles;
import 'v1250_test.dart' show rss;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
String read(String path) => File(path).readAsStringSync();

Track episode(int n) =>
    Track.fromUrl('http://h/$n.mp3', title: '第 $n 集', artist: 'Show', album: 'Show', art: 'http://h/i.jpg', source: TrackSource.podcast);

/// A file standing for a downloaded episode.
Future<String> fileFor(int n) async {
  final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}ouo_ep_${n}_${DateTime.now().microsecondsSinceEpoch}.mp3');
  await f.writeAsBytes([1, 2, 3]);
  return f.path;
}

class _Idle implements OuoAudioHandler {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('單集在播放清單裡', () {
    late AppDatabase db;
    late DownloadService service;
    late PodcastDownloads d;
    var now = DateTime(2026, 12, 5, 8);

    setUp(() async {
      db = await openDb();
      service = DownloadService(LibraryScanner(db), db)..maxParallel = 0;
      d = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none', clock: () => now);
      await d.ready;
    });

    test('加入清單：清單裡有，不會跑進音樂庫', () async {
      final song = Track(id: '/m/a.mp3', uri: '/m/a.mp3', title: 'a', artist: 'x', source: TrackSource.local);
      final id = await db.createPlaylist('通勤');
      await db.addToPlaylist(id, [song, episode(1)]);
      expect([for (final t in await db.playlistTracks(id)) t.title], ['a', '第 1 集']);
      expect((await db.playlistTracks(id)).last.source, TrackSource.podcast);
      expect([for (final t in await db.tracks()) t.title], ['a'], reason: 'the library has no episodes');
      expect(await db.podcastsInPlaylists(), {'http://h/1.mp3'});
    });

    test('聽完自動刪除：在清單裡的留著，不在清單裡的照樣刪', () async {
      for (final n in [1, 2]) {
        final path = await fileFor(n);
        await db.savePodcastDownload('http://h/$n.mp3', path);
        await db.putPodcastProgress('http://h/$n.mp3', 0, null, true, now.subtract(const Duration(days: 2)).millisecondsSinceEpoch);
      }
      await d.reload();
      await db.addToPlaylist(await db.createPlaylist('通勤'), [episode(1)]);
      expect(await d.cleanUp(), 1);
      expect(d.stateOf('http://h/1.mp3'), EpisodeDownload.done, reason: 'in a playlist');
      expect(d.stateOf('http://h/2.mp3'), EpisodeDownload.none);
    });

    test('清單裡還沒下載的單集：可以下載時就下載（手機只在 Wi-Fi）', () async {
      await db.addToPlaylist(await db.createPlaylist('通勤'), [episode(1), episode(2)]);
      final path = await fileFor(2);
      await db.savePodcastDownload('http://h/2.mp3', path);
      await d.reload();
      final noWifi = PodcastDownloads(db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none', mayDownload: () async => false);
      expect(await noWifi.downloadListed(), 0);
      expect(service.allTasks, isEmpty);
      expect(await d.downloadListed(), 1);
      expect([for (final t in service.allTasks) if (t.saveTo != null) t.url], ['http://h/1.mp3']);
      expect(await d.downloadListed(), 0, reason: 'on its way already');
    });

    test('刪除下載的提示寫出會一起移除的清單', () {
      expect(deleteDownloadMessage(const {}), '之後播放會用網路串流。');
      expect(deleteDownloadMessage(const {1: '通勤', 2: '晚上'}), '之後播放會用網路串流，並一起從「通勤」「晚上」移除。');
    });
  });

  group('單集頁', () {
    late AppDatabase db;
    late PodcastDownloads d;
    late AppSettings settings;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));

    Future<void> settleUi(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => wait(30));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    /// The show with 4 episodes; 第 3 集 downloaded and in 通勤.
    Future<void> open(WidgetTester t) async {
      t.view
        ..physicalSize = const Size(900, 1400)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => Directory.systemTemp.path);
      late PodcastFeed feed;
      await t.runAsync(() async {
        db = await openDb();
        settings = await AppSettings.load(db);
        d = PodcastDownloads(db, DownloadService(LibraryScanner(db), db)..maxParallel = 0,
            dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none');
        feed = PodcastService.parse(
            rss([
              for (final n in [1, 2, 3, 4]) ('第 $n 集', 'http://h/$n.mp3', 'Mon, 0$n Nov 2026 08:00:00 GMT'),
            ]),
            'http://h/feed');
        await db.savePodcastDownload('http://h/3.mp3', await fileFor(3), feedUrl: 'http://h/feed');
        await d.reload();
        await db.addToPlaylist(await db.createPlaylist('通勤'), [feed.episodes[2]]);
      });
      await t.pumpWidget(ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          initialSettingsProvider.overrideWithValue(settings),
          podcastDownloadsProvider.overrideWithValue(d),
          audioHandlerProvider.overrideWithValue(_Idle()),
          podcastFeedProvider.overrideWith((ref, url) async => feed),
        ],
        child: const MaterialApp(home: PodcastEpisodesPage(podcast: Podcast('http://h/feed', 'Show', 'Host', null))),
      ));
      await settleUi(t);
    }

    testWidgets('單集選單：下載好的才有「加入播放清單」', (t) async {
      await open(t);
      final menus = find.byTooltip('更多');
      // The rows are 第 1 集 … 第 4 集; 第 3 集 is downloaded.
      await t.tap(menus.at(2));
      await settleUi(t);
      expect(find.text('加入播放清單'), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await settleUi(t);
      await t.tap(menus.at(0));
      await settleUi(t);
      expect(find.text('加入播放清單'), findsNothing);
      await t.tapAt(const Offset(5, 5));
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('多選加入播放清單：都沒下載時說明', (t) async {
      await open(t);
      await t.longPress(find.text('第 1 集'));
      await t.pump();
      await t.tap(find.text('第 2 集'));
      await t.pump();
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('加入播放清單'));
      await settleUi(t);
      expect(find.text('選取的單集都還沒下載'), findsOneWidget);
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('刪除下載：寫出會從哪些清單移除，刪了就從清單拿掉', (t) async {
      await open(t);
      await t.longPress(find.text('第 3 集'));
      await t.pump();
      await t.tap(find.byTooltip('更多').first);
      await settleUi(t);
      await t.tap(find.text('刪除下載'));
      await settleUi(t);
      expect(find.text('之後播放會用網路串流，並一起從「通勤」移除。'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, '刪除'));
      await settleUi(t);
      final left = (await t.runAsync(() async => db.playlistTracks(await db.playlists().then((l) => l.first.id))))!;
      expect(left, isEmpty);
      expect(d.stateOf('http://h/3.mp3'), EpisodeDownload.none);
      await t.pump(const Duration(seconds: 10));
    });
  });

  group('同步的清單裡有單集', () {
    for (final overlap in [false, true]) {
      test('${overlap ? '同時同步' : '依序'}：另一台拿到的是單集（不是缺少的歌），而且會下載', () async {
        final cloud = Cloud()..overlapMode = overlap;
        final phone = await Dev.make('手機', cloud, id: 'phone');
        final pc = await Dev.make('電腦', cloud, id: 'pc');
        final song = await phone.song('a');
        await phone.playlist('通勤', [song, episode(1)]);
        await settle([phone, pc]);
        expect(await pc.titles('通勤'), ['a', '第 1 集'], reason: 'no ~: not a missing song');
        final got = (await pc.db.playlistTracks(await pc.listId('通勤'))).last;
        expect((got.source, got.uri, got.art), (TrackSource.podcast, 'http://h/1.mp3', 'http://h/i.jpg'));
        expect([for (final t in await pc.db.tracks()) t.title], isNot(contains('第 1 集')));
        await expectStable([phone, pc]);

        final service = DownloadService(LibraryScanner(pc.db), pc.db)..maxParallel = 0;
        final d = PodcastDownloads(pc.db, service, dir: () async => Directory.systemTemp.path, fetch: (_) async => throw 'none');
        expect(await d.downloadListed(), 1);
        expect([for (final t in service.allTasks) t.url], ['http://h/1.mp3']);
      });
    }

    test('另一台移除這集：這台的清單也拿掉', () async {
      final cloud = Cloud();
      final phone = await Dev.make('手機', cloud, id: 'phone');
      final pc = await Dev.make('電腦', cloud, id: 'pc');
      await phone.playlist('通勤', [await phone.song('a'), episode(1)]);
      await settle([phone, pc]);
      await wait(5);
      await pc.db.removeTracksFromPlaylist(await pc.listId('通勤'), {'http://h/1.mp3'});
      await settle([phone, pc]);
      expect(await phone.titles('通勤'), ['a']);
      await expectStable([phone, pc]);
    });
  });

  group('清單照順序', () {
    test('按掉隨機：播過的和這首留著，後面照清單順序，前面沒播的接在最後', () {
      final list = ['a', 'b', 'c', 'd', 'e', 'f'];
      // Shuffled e, a, c, f, b, d; at c (a and e played).
      expect(inOrderFrom(['e', 'a', 'c', 'f', 'b', 'd'], 2, list), ['e', 'a', 'c', 'd', 'f', 'b']);
      expect(inOrderFrom(['d', 'b', 'a', 'f', 'c', 'e'], 0, list), ['d', 'e', 'f', 'a', 'b', 'c']);
      expect(inOrderFrom(['f', 'a', 'b'], 0, ['a', 'b', 'f']), ['f', 'a', 'b']);
    });

    group('播放', () {
      const session = MethodChannel('com.ryanheise.audio_session');
      final sides = <Side>[];
      setUp(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
        JustAudioPlatform.instance = Players();
        sides.clear();
      });
      tearDown(() async {
        for (final s in sides) {
          s.dispose();
        }
        await wait(80);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
      });

      Future<Side> one() async {
        final side = await Side.make('手機', Cloud());
        sides.add(side);
        await side.d.playlist('通勤', [for (final t in titles) await side.d.track(t)]);
        side.key = ListQueues.keyFor(await side.d.listId('通勤'));
        return side;
      }

      test('按掉隨機：這首不中斷，後面照清單順序', () async {
        final s = await one();
        await s.shuffle();
        await s.next();
        final at = s.title!;
        final second = s.h.player.currentIndex;
        await s.shuffle();
        expect(s.q.shuffledOf(s.key), isFalse);
        expect((s.title, s.h.player.currentIndex, s.playing), (at, second, true), reason: 'it plays on');
        final i = s.order.indexOf(at);
        final after = s.order.skip(i + 1).toList();
        final want = [...titles.skip(titles.indexOf(at) + 1), ...titles.take(titles.indexOf(at))].where((t) => !s.order.take(i).contains(t)).toList();
        expect(after, want);
        expect(s.q[s.key]!.order.length, titles.length, reason: 'the stored queue holds every song');
      });

      test('隨機關著時點某一首：從那首照清單順序', () async {
        final s = await one();
        await s.shuffle();
        await s.shuffle();
        await s.tap('c');
        expect(s.title, 'c');
        expect(s.order, titles);
        expect(s.h.player.currentIndex, 2);
      });

      test('隨機開著時點某一首：照原本的佇列順序', () async {
        final s = await one();
        await s.shuffle();
        final order = s.order;
        await s.tap('c');
        expect(s.title, 'c');
        expect(s.order, order);
      });
    });
  });

  group('背景啟動也收得到藍牙和連上車子', () {
    test('通道由外掛註冊，不靠 MainActivity', () {
      final bt = read('third_party/ouo_bluetooth/android/src/main/kotlin/com/ouo/bluetooth/OuoBluetoothPlugin.kt');
      expect(bt, contains('class OuoBluetoothPlugin : FlutterPlugin'));
      expect(bt, contains('"ouo/bluetooth/events"'));
      final car = read('third_party/ouo_car/android/src/main/kotlin/com/ouo/car/OuoCarPlugin.kt');
      expect(car, contains('class OuoCarPlugin : FlutterPlugin'));
      expect(car, contains('"ouo/car"'));
      final pubspec = read('pubspec.yaml');
      expect(pubspec, contains('path: third_party/ouo_bluetooth'));
      expect(pubspec, contains('path: third_party/ouo_car'));
      final main = read('android/app/src/main/kotlin/com/ouo/ouoplayer/MainActivity.kt');
      expect(main, isNot(contains('BluetoothPlugin(')));
      expect(main, isNot(contains('CarConnectionPlugin(')));
      expect(read('third_party/ouo_car/android/build.gradle.kts'), contains('androidx.car.app:app'));
    });
  });
}
