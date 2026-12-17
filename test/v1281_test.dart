// 1.28.1: after navigation speaks the car sends a media PLAY key — taken as
// play/pause it paused the music (the 開發人員選項 log of a real car). And
// 裝置資訊 / 聲音狀態 were empty: two handlers on "ouo/device".
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const java = 'third_party/audio_service/android/src/main/java/com/ryanheise/audioservice/AudioService.java';

  test('App 用的是改過的 audio_service', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('path: third_party/audio_service\n'.replaceAll('\n', '')));
    final lock = File('pubspec.lock').readAsStringSync();
    final at = lock.indexOf('\n  audio_service:');
    expect(lock.substring(at, at + 200), contains('third_party/audio_service'));
  });

  test('PLAY 鍵是播放、PAUSE 鍵是暫停，不再當成播放／暫停切換', () {
    final s = File(java).readAsStringSync();
    final body = s.substring(s.indexOf('public boolean onMediaButtonEvent'), s.indexOf('private MediaButton eventToButton'));
    String after(String key) => body.substring(body.indexOf('case KeyEvent.$key:') + 'case KeyEvent.$key:'.length).trimLeft();
    expect(after('KEYCODE_MEDIA_PLAY'), startsWith('onPlay();'));
    expect(after('KEYCODE_MEDIA_PAUSE'), startsWith('onPause();'));
    // Play/pause and the headset button still toggle; next / previous too.
    final click = body.substring(body.indexOf('case KeyEvent.KEYCODE_MEDIA_NEXT:'), body.indexOf('listener.onClick'));
    for (final k in ['KEYCODE_MEDIA_NEXT', 'KEYCODE_MEDIA_PREVIOUS', 'KEYCODE_MEDIA_PLAY_PAUSE', 'KEYCODE_HEADSETHOOK']) {
      expect(click, contains(k));
    }
    expect(click, isNot(contains('KEYCODE_MEDIA_PLAY:')));
  });

  test('ouo/device 只有一個，回報問題和開發人員選項要的都有，而且都是文字', () {
    final dir = Directory('android/app/src/main/kotlin/com/ouo/ouoplayer');
    final owners = [
      for (final f in dir.listSync().whereType<File>())
        if (f.readAsStringSync().contains('MethodChannel(messenger, "ouo/device")')) f.uri.pathSegments.last
    ];
    expect(owners, ['DevicePlugin.kt']);
    final kt = File('${dir.path}/DevicePlugin.kt').readAsStringSync();
    for (final k in ['"model"', '"os"', '"android"', '"sdk" to "']) {
      expect(kt, contains(k));
    }
    expect(kt, contains('"output"'));
  });

  test('沒有畫面時不問通知權限，等打開畫面', () {
    final app = File('lib/app.dart').readAsStringSync();
    final provider = app.substring(app.indexOf('final shareIntentProvider'));
    expect(provider.substring(0, provider.indexOf('const channel')), isNot(contains('Permission.notification.request()')));
    final ask = app.substring(app.indexOf('void askNotificationPermission()'));
    expect(ask, contains('AppLifecycleState.resumed'));
    expect(ask, contains('DebugLog.error'));
  });
}
