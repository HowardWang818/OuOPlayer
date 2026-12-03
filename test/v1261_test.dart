// 1.26.1: 音量平衡 on Android works when only the media service started the
// app (the car carrying on with a song not played to the end, headphones,
// the widget): its channel is a plugin now, not set up by MainActivity. A
// song picked up in the middle gets its gain at once instead of gliding in.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/audio_handler.dart';
import 'package:ouoplayer/services/volume_normalizer.dart';

import 'v0120_test.dart' show openDb;
import 'v1220_test.dart' show FakePlatform, until;

String read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('音量一次到位', () {
    final now = DateTime(2026, 12, 3, 8);

    test('歌剛開始：一次到位', () {
      expect(gainAtOnce(const Duration(seconds: 1), now.subtract(const Duration(seconds: 1)), now), isTrue);
    });

    test('從中間接著播（車上、重開 App）：剛載入時一次到位', () {
      expect(gainAtOnce(const Duration(minutes: 2, seconds: 10), now.subtract(const Duration(milliseconds: 400)), now), isTrue);
      expect(gainAtOnce(const Duration(minutes: 2), null, now), isTrue, reason: 'nothing loaded here yet');
    });

    test('播到一半才量好：照樣慢慢調', () {
      expect(gainAtOnce(const Duration(minutes: 1), now.subtract(const Duration(seconds: 20)), now), isFalse);
      expect(gainAtOnce(const Duration(seconds: 40), now.subtract(const Duration(seconds: 40)), now), isFalse);
    });

    test('換歌時記下這首從什麼時候開始', () async {
      const session = MethodChannel('com.ryanheise.audio_session');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, (_) async => null);
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(session, null));
      JustAudioPlatform.instance = FakePlatform();
      final h = OuoAudioHandler(await openDb())
        ..fadeMs = 0
        ..recordPlays = false;
      final songs = [
        for (final n in ['a', 'b']) Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y'),
      ];
      expect(h.trackSince, isNull);
      final before = DateTime.now();
      await h.playTracks(songs);
      await until(() => h.trackSince != null, what: 'the first song taken in');
      expect(h.trackSince!.isBefore(before), isFalse);
      final first = h.trackSince!;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await h.skipToNext();
      await until(() => h.trackSince != first, what: 'the next song taken in');
      await h.player.pause();
    });
  });

  group('背景啟動也有音量平衡', () {
    const plugin = 'third_party/ouo_normalize/android/src/main/kotlin/com/ouo/normalize/OuoNormalizePlugin.kt';

    test('通道由外掛在每個引擎上註冊，不靠 MainActivity', () {
      final kt = read(plugin);
      expect(kt, contains('class OuoNormalizePlugin : FlutterPlugin'));
      expect(kt, contains('override fun onAttachedToEngine'));
      expect(kt, contains('"ouo/normalize"'));
      expect(read('third_party/ouo_normalize/pubspec.yaml'), contains('pluginClass: OuoNormalizePlugin'));
      expect(read('pubspec.yaml'), contains('path: third_party/ouo_normalize'));
    });

    test('MainActivity 不再另外註冊（不會套兩層）', () {
      final main = read('android/app/src/main/kotlin/com/ouo/ouoplayer/MainActivity.kt');
      expect(main, isNot(contains('NormalizerPlugin')));
      expect(main, isNot(contains('MethodChannel(messenger, "ouo/normalize")')));
      expect(File('android/app/src/main/kotlin/com/ouo/ouoplayer/NormalizerPlugin.kt').existsSync(), isFalse);
      expect(File('android/app/src/main/kotlin/com/ouo/ouoplayer/LoudnessAnalyzer.kt').existsSync(), isFalse);
    });

    test('量響度的程式照舊（只換了套件名稱）', () {
      final kt = read('third_party/ouo_normalize/android/src/main/kotlin/com/ouo/normalize/LoudnessAnalyzer.kt');
      expect(kt, startsWith('package com.ouo.normalize'));
      expect(kt, contains('object LoudnessAnalyzer'));
    });
  });
}
