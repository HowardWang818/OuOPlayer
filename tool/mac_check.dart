// Not part of the app: run by .github/workflows/mac.yml on the build machine.
// Plays every kind of file with the Mac's own libmpv, then once more through
// the app's equalizer / normalization filters, and prints what happened.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:ouoplayer/providers/providers.dart' show NormalizeLevel;
import 'package:ouoplayer/services/equalizer.dart';
import 'package:ouoplayer/services/volume_normalizer.dart';

Future<bool> plays(String path) async {
  final p = AudioPlayer();
  try {
    final length = await p.setFilePath(path).timeout(const Duration(seconds: 10));
    p.play();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final at = p.position;
    final ended = p.processingState == ProcessingState.completed;
    stdout.writeln('CHECK ${path.split('/').last}: length=$length position=$at ended=$ended');
    return length != null && (ended || at >= const Duration(milliseconds: 250));
  } catch (e) {
    stdout.writeln('CHECK ${path.split('/').last}: $e');
    return false;
  } finally {
    await p.dispose();
  }
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  JustAudioMediaKit.ensureInitialized(windows: true, linux: true, macOS: true);
  final files = Directory(Platform.environment['OUO_CHECK_DIR']!).listSync().whereType<File>().map((f) => f.path).where((f) => f.contains('/tone.')).toList()..sort();
  var ok = files.isNotEmpty;
  for (final f in files) {
    ok = await plays(f) && ok;
  }
  stdout.writeln('CHECK plain ${ok ? 'OK' : 'FAILED'}');
  JustAudioMediaKit.audioFilter =
      windowsFilterChain(windowsFilterValues(normalize: true, level: NormalizeLevel.normal, eq: List.filled(eqFrequencies.length, 3)));
  var filtered = files.isNotEmpty;
  for (final f in files) {
    filtered = await plays(f) && filtered;
  }
  stdout.writeln('CHECK filters ${filtered ? 'OK' : 'FAILED'}');
  exit(ok ? 0 : 1);
}
