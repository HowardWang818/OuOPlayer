// 1.29.1: the MV shows on Windows (its picture's controller made before the
// file opens; drawn by the CPU when the graphics card shows nothing, both
// told in 播放紀錄); leaving full screen goes back to the layout before
// (phone held that way again before it turns freely; a maximized window
// maximized again); MV 對齊 can go back to where listening put it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/mv.dart';
import 'package:ouoplayer/services/mv/mv_service.dart';

import 'sync_scenarios/harness.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  group('電腦版 MV 黑畫面', () {
    final s = read('lib/ui/widgets/mv_view.dart');

    test('先做畫面的控制器才開檔案', () {
      final make = s.indexOf('_c = mkv.VideoController(_p, configuration:');
      final open = s.indexOf('await _p.open(mk.Media(path), play: false);');
      expect(make, greaterThan(0));
      expect(open, greaterThan(make));
      expect(s, isNot(contains('late final _c = mkv.VideoController(_p);')));
    });

    test('沒畫出來時改用軟體繪製，寫進播放紀錄', () {
      expect(s, contains("DebugLog.play.add('MV 畫面：已顯示（\$what）');"));
      expect(s, contains("DebugLog.play.add('MV 畫面：4 秒沒有畫面（\$what），改用軟體繪製');"));
      expect(s, contains('if (_path == path) await _open(gpu: false);'));
      expect(s, contains("_p.stream.error.listen((e) => DebugLog.play.add('MV 畫面錯誤：\$e')),"));
    });

    test('畫面出來前轉圈圈', () {
      expect(s, contains('if (!_drawn) const Center(child: CircularProgressIndicator(color: Colors.white70)),'));
    });
  });

  group('退出全螢幕回到原本的排版', () {
    final s = read('lib/ui/widgets/mv_view.dart');
    final k = read('android/app/src/main/kotlin/com/ouo/ouoplayer/DevicePlugin.kt');

    test('手機：先固定回原本的方向，拿回那個方向才照常轉', () {
      expect(s, contains('final wasPortrait = MediaQuery.orientationOf(context) == Orientation.portrait;'));
      expect(s, contains('await _backTo(wasPortrait);'));
      expect(s, contains("held = await _device.invokeMethod<bool>('waitHeld', {'portrait': portrait});"));
      expect(s, contains('if (held == true && gen == _holdGen) await SystemChrome.setPreferredOrientations(const []);'));
      expect(k, contains('"waitHeld" -> waitHeld(call.argument<Boolean>("portrait") ?: true, result)'));
      expect(k, contains('val upright = angle <= 25 || angle >= 335'));
    });

    test('電腦：原本放到最大的視窗退出後還是最大', () {
      expect(s, contains('wasMaximized = await windowManager.isMaximized();'));
      expect(s, contains('if (wasMaximized && !await windowManager.isMaximized()) await windowManager.maximize();'));
    });
  });

  group('回到自動對齊', () {
    test('資料庫 22 版加上自動對齊的秒數', () async {
      expect(AppDatabase.schemaVersion, 22);
      final d = await Dev.make('手機', Cloud());
      await d.db.putMv(const MvEntry(key: 'k', videoId: 'v', offsetMs: 1500, autoMs: 950, at: 1));
      expect((await d.db.mvOf('k'))?.autoMs, 950);
    });

    test('手動調過後按「自動對齊」回到聽聲音算出的秒數', () async {
      final d = await Dev.make('手機', Cloud());
      final t = await d.song('言って。', artist: 'ヨルシカ');
      final svc = MvService(d.db, null, dirOf: () async => '${d.dir.path}/mv');
      await d.db.putMv(MvEntry(key: mvKeyOf(t), videoId: 'F64', offsetMs: 950, autoMs: 950, at: 1, aligned: true));
      await svc.setOffset(t, 2450);
      expect((await svc.of(t))?.offsetMs, 2450);
      expect(await svc.autoAlign(t), isTrue);
      expect((await svc.of(t))?.offsetMs, 950);
      // 1.29.0 MVs kept no value: listened to again (no yt-dlp here: fails).
      await d.db.putMv(MvEntry(key: mvKeyOf(t), videoId: 'F64', offsetMs: 300, at: 2));
      expect(await svc.autoAlign(t), isFalse);
      expect((await svc.of(t))?.offsetMs, 300);
    });

    test('「自動對齊」和「歸零」兩個都在', () {
      final s = read('lib/ui/widgets/mv_panel.dart');
      expect(s, contains("child: const Text('自動對齊'),"));
      expect(s, contains("child: const Text('歸零')"));
      expect(s, contains("if (!ok) toast(ctx, '自動對齊失敗');"));
    });

    test('下載同一支已知的 MV：留著手動調的秒數，不重新聽', () {
      final s = read('lib/services/mv/mv_service.dart');
      expect(s, contains('final known = !job.sameAsSong && before != null && before.videoId == id && before.autoMs != null;'));
    });

    test('同步把自動對齊的秒數帶過去', () async {
      final cloud = Cloud();
      final a = await Dev.make('手機', cloud);
      final b = await Dev.make('電腦', cloud);
      final t = await a.song('言って。', artist: 'ヨルシカ');
      final key = mvKeyOf(t);
      await a.db.putMv(MvEntry(key: key, videoId: 'F64', offsetMs: 2450, autoMs: 950, at: Clock.tick(), aligned: true));
      await settle([a, b]);
      final got = await b.db.mvOf(key);
      expect(got?.offsetMs, 2450);
      expect(got?.autoMs, 950);
      await expectStable([a, b]);
    });
  });
}
