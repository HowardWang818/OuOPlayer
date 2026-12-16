// 1.28.0 開發人員選項: the 播放紀錄 says who played and paused (the car /
// notification / keys through SessionCommands, an interruption, the app);
// the car's requests and errors are kept too.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/car_browser.dart';
import 'package:ouoplayer/services/debug_log.dart';
import 'package:ouoplayer/services/session_commands.dart';

import 'v0120_test.dart' show openDb;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');

  late AppDatabase db;
  late OuoAudioHandler h;
  late SessionCommands s;

  Track song(String n) => Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y');
  List<String> play() => [for (final l in DebugLog.play.lines) l.substring(l.indexOf('  ') + 2)];

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
    db = await openDb();
    h = OuoAudioHandler(db)
      ..fadeMs = 0
      ..recordPlays = false;
    s = SessionCommands(h);
    await DebugLog.clearAll();
  });
  tearDown(() async {
    await h.player.pause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
  });

  group('播放紀錄：誰按的', () {
    test('車子／通知列的暫停和 App 裡的暫停分得出來', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await s.pause();
      expect(play(), contains('暫停 ← 車子／通知列／耳機'));
      unawaited(s.play());
      await wait(100);
      expect(play(), contains('播放 ← 車子／通知列／耳機'));
      await h.pause();
      expect(play().last, isNot(contains('車子')));
      expect(play(), contains('暫停 ← App'));
    });

    test('系統打斷寫出種類，暫停記成系統打斷', () async {
      await h.playTracks([song('a')]);
      await wait(200);
      await h.onInterruption(AudioInterruptionEvent(true, AudioInterruptionType.duck));
      expect(play().last, '系統打斷開始（壓低音量），播放中');
      await h.onInterruption(AudioInterruptionEvent(true, AudioInterruptionType.pause));
      expect(play(), containsAllInOrder(['系統打斷開始（暫時），播放中', '暫停 ← 系統打斷']));
      await h.onInterruption(AudioInterruptionEvent(false, AudioInterruptionType.pause));
      await wait(100);
      expect(play(), containsAllInOrder(['系統打斷結束（暫時）', '打斷結束 → 接著播']));
      await h.onInterruption(AudioInterruptionEvent(true, AudioInterruptionType.unknown));
      expect(play(), contains('系統打斷開始（長期），播放中'));
    });

    test('按鍵和換歌也記下來，播放器自己的狀態也有', () async {
      await h.playTracks([song('a'), song('b')]);
      await wait(200);
      await s.skipToNext();
      await s.click(MediaButton.media);
      await wait(100);
      final lines = play();
      expect(lines, contains('車子／通知列／耳機：下一首'));
      expect(lines, contains('車子／通知列／耳機：按鍵 media'));
      expect(lines, contains('暫停 ← 車子／通知列／耳機'));
      expect(lines.any((l) => l.startsWith('播放器：')), isTrue);
      // The cause is used up: the app's own pause afterwards is the app's.
      unawaited(h.play());
      await wait(100);
      await h.pause();
      expect(play(), contains('播放 ← App'));
      expect(play().where((l) => l.startsWith('暫停 ← ')).last, startsWith('暫停 ← App'));
    });
  });

  group('車機紀錄', () {
    test('打開清單、點歌、搜尋', () async {
      h.carBrowser = CarBrowser(db);
      await s.getChildren(AudioService.browsableRootId);
      await s.search('周杰倫');
      await s.playFromMediaId('pl:99#0');
      final car = [for (final l in DebugLog.car.lines) l.substring(l.indexOf('  ') + 2)];
      expect(car, ['打開 ${AudioService.browsableRootId}', '搜尋「周杰倫」', '點 pl:99#0']);
    });
  });

  group('紀錄本身', () {
    test('每種最多 200 筆，留最新的', () {
      for (var i = 0; i < 250; i++) {
        DebugLog.errors.add('e$i');
      }
      expect(DebugLog.errors.lines.length, DebugLog.max);
      expect(DebugLog.errors.lines.first, endsWith('e50'));
      expect(DebugLog.errors.lines.last, endsWith('e249'));
    });

    test('播放和車機紀錄照時間排在一起', () async {
      await DebugLog.clearAll();
      DebugLog.play.add('p1', at: DateTime(2026, 12, 16, 20, 0, 1));
      DebugLog.car.add('c1', at: DateTime(2026, 12, 16, 20, 0, 0, 500));
      DebugLog.play.add('p2', at: DateTime(2026, 12, 16, 20, 0, 2));
      final m = DebugLog.merged([DebugLog.play, DebugLog.car]);
      expect([for (final l in m) l.split('  ').last], ['c1', 'p1', 'p2']);
      expect(m.first, startsWith('[車機] 12/16 20:00:00.500'));
    });

    test('錯誤記下在哪裡發生', () {
      DebugLog.error(StateError('壞了'), StackTrace.current);
      expect(DebugLog.errors.lines.last, contains('壞了'));
      expect(DebugLog.errors.lines.last, contains('@'));
    });

    test('多行的文字變成一行', () {
      DebugLog.errors.add('a\nb');
      expect(DebugLog.errors.lines.last, endsWith('a ⏎ b'));
    });
  });

  group('開發人員選項', () {
    test('預設關著，記得打開過', () async {
      expect((await AppSettings.load(db)).devOptions, isFalse);
      await db.setSetting(SettingsNotifier.devOptionsKey, 'true');
      expect((await AppSettings.load(db)).devOptions, isTrue);
    });

    test('App 接上：媒體服務經過 SessionCommands，錯誤進錯誤紀錄，手機讀得到型號和聲音輸出', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('SessionCommands('));
      expect(main, contains('DebugLog.init()'));
      expect(main, contains('FlutterError.onError'));
      final kt = File('android/app/src/main/kotlin/com/ouo/ouoplayer/MainActivity.kt').readAsStringSync();
      expect(kt, contains('DevicePlugin('));
      expect(kt, contains('"text"'));
      final about = File('lib/ui/pages/settings/about_settings.dart').readAsStringSync();
      expect(about, contains('devTaps = 7'));
    });
  });
}
