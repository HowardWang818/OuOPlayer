// 1.27.9: after navigation speaks, playing goes on — the player's own
// interruption handling paused first, so ours read 'not playing' and never
// marked it to go on. And in the car, a list with missing songs plays the
// song that was tapped.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/data/db/database.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/services/car_browser.dart';

import 'v0120_test.dart' show openDb;

class _Car extends CarBrowser {
  _Car(super.db, this.list);
  final List<Track> list;
  @override
  Future<List<Track>> tracksOf(String listId) async => list;
}

void main() {
  Track song(String n) => Track.fromUrl('https://example.com/$n.mp3', title: n, artist: 'x', album: 'y');
  Track gone(String n) => Track(id: 'missing:$n', uri: '', title: n, source: TrackSource.missing);

  group('導航講完接著播', () {
    test('播放元件不自己處理打斷，全部交給 onInterruption', () {
      final src = File('lib/services/audio_handler.dart').readAsStringSync();
      final player = src.substring(src.indexOf('late final player = AudioPlayer('));
      expect(player.substring(0, player.indexOf(');')), contains('handleInterruptions: false'));
      // Headphones out still pause: ours listens for it.
      expect(src, contains('becomingNoisyEventStream.listen'));
      expect(src, contains('interruptionEventStream.listen(onInterruption)'));
    });
  });

  group('車上清單有找不到的歌', () {
    late AppDatabase db;
    setUp(() async => db = await openDb());

    test('點找不到的歌後面那首，播的就是那首', () async {
      final car = _Car(db, [song('a'), gone('m'), song('b'), gone('n'), song('c')]);
      final rows = [for (final r in await car.children('pl:1')) if (!r.id.endsWith('#shuffle')) r];
      expect([for (final r in rows) r.title], ['a', 'b', 'c']);
      for (final r in rows) {
        final (list, i) = (await car.resolve(r.id))!;
        expect(list[i].title, r.title, reason: r.id);
        expect(list.any((t) => t.source == TrackSource.missing), isFalse);
      }
    });

    test('超出範圍的編號不播', () async {
      final car = _Car(db, [song('a'), gone('m')]);
      expect(await car.resolve('pl:1#1'), isNull);
    });
  });
}
