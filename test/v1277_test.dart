// 1.27.7: the car shows only a button's icon, not its text — the podcast
// buttons now carry their seconds (10 / 15 / 30 in the arrow) and the speed
// (1.5x), one icon each, and change with the settings.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/services/audio_handler.dart';

import 'v0120_test.dart' show openDb;
import 'v1222_test.dart' show TickingPlatform;

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

const drawables = 'android/app/src/main/res/drawable';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = MethodChannel('com.ryanheise.audio_session');

  late AppDatabase db;
  late OuoAudioHandler h;

  Track episode(String name) =>
      Track.fromUrl('https://example.com/$name.mp3', title: name, artist: 'Show', album: 'Show', source: TrackSource.podcast);

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
    JustAudioPlatform.instance = TickingPlatform();
    db = await openDb();
    h = OuoAudioHandler(db)
      ..fadeMs = 0
      ..recordPlays = false;
  });
  tearDown(() async {
    await h.player.pause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null);
  });

  String? iconOf(String action) =>
      h.playbackState.value.controls.where((c) => c.customAction?.name == action).firstOrNull?.androidIcon;

  bool exists(String icon) => File('$drawables/${icon.replaceFirst('drawable/', '')}.xml').existsSync();

  test('每個秒數選項、每種倍速都有圖示，而且都留在正式版', () {
    final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    for (final p in ['ic_action_replay_', 'ic_action_forward_', 'ic_action_speed_']) {
      expect(keep, contains('@drawable/$p*'));
    }
    // A new choice in 設定 → Podcast needs its own icon.
    expect(OuoAudioHandler.seekIconSeconds, seekSecondOptions);
    for (final s in seekSecondOptions) {
      expect(exists(OuoAudioHandler.seekIcon(false, s)), isTrue, reason: '倒退 $s');
      expect(exists(OuoAudioHandler.seekIcon(true, s)), isTrue, reason: '快轉 $s');
    }
    for (final v in OuoAudioHandler.podcastSpeeds) {
      expect(exists(OuoAudioHandler.speedIcon(v)), isTrue, reason: '倍速 $v');
    }
    expect(OuoAudioHandler.speedIcon(0.75), 'drawable/ic_action_speed_0_75');
    expect(OuoAudioHandler.speedIcon(1.0), 'drawable/ic_action_speed_1_0');
    expect(OuoAudioHandler.seekIcon(true, 30), 'drawable/ic_action_forward_30');
    // The old icons without numbers are gone.
    for (final old in ['ic_action_replay', 'ic_action_forward', 'ic_action_speed']) {
      expect(File('$drawables/$old.xml').existsSync(), isFalse);
    }
  });

  test('圖示是白色向量圖，24dp', () {
    for (final f in Directory(drawables).listSync().whereType<File>().where((f) => RegExp(r'ic_action_(replay|forward|speed)_').hasMatch(f.path))) {
      final s = f.readAsStringSync();
      expect(s, contains('android:viewportWidth="24"'), reason: f.path);
      expect(s, contains('#FFFFFFFF'), reason: f.path);
    }
  });

  test('改秒數、按倍速：按鈕圖示跟著換', () async {
    await h.playTracks([episode('a')], source: 'podcast:x');
    await wait(300);
    expect(iconOf(OuoAudioHandler.rewindAction), 'drawable/ic_action_replay_15');
    expect(iconOf(OuoAudioHandler.forwardAction), 'drawable/ic_action_forward_15');
    expect(iconOf(OuoAudioHandler.speedAction), 'drawable/ic_action_speed_1_0');

    h.updatePlaybackSettings(podcastSpeed: 1.0, podcastSkipSilence: false, continueAfterQueue: false, seekSeconds: 30, fadeMs: 0, recordPlays: false);
    await wait(100);
    expect(iconOf(OuoAudioHandler.rewindAction), 'drawable/ic_action_replay_30');
    expect(iconOf(OuoAudioHandler.forwardAction), 'drawable/ic_action_forward_30');

    await h.customAction(OuoAudioHandler.speedAction);
    await wait(100);
    expect(iconOf(OuoAudioHandler.speedAction), 'drawable/ic_action_speed_1_25');
  });
}
