// 1.27.6: every ≡ handle only drags. 1.27.4 fixed the playlists' rows, but
// the queue page and the desktop panel's queue have their own ≡, and a tap
// there still jumped to that song.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/data/models/track.dart';
import 'package:ouoplayer/providers/providers.dart';
import 'package:ouoplayer/ui/widgets/track_tile.dart';

String read(String path) => File(path).readAsStringSync();

void main() {
  testWidgets('播放佇列的寫法：點 ≡ 不跳，點那一列會跳；長按整列拖曳照舊', (t) async {
    final jumped = <int>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReorderableListView.builder(
          itemCount: 3,
          buildDefaultDragHandles: false,
          onReorderItem: (a, b) {},
          itemBuilder: (c, i) => ReorderableDelayedDragStartListener(
            key: ValueKey(i),
            index: i,
            child: ListTile(
              title: Text('歌 $i'),
              trailing: dragOnly(ReorderableDragStartListener(
                index: i,
                child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.menu)),
              )),
              onTap: () => jumped.add(i),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.byIcon(Icons.menu).at(1));
    await t.pumpAndSettle();
    expect(jumped, isEmpty);
    await t.tap(find.text('歌 1'));
    await t.pumpAndSettle();
    expect(jumped, [1]);
  });

  testWidgets('播放清單的 ≡（1.27.4）照樣不播', (t) async {
    var taps = 0;
    final track = Track.fromUrl('https://e/a.mp3', title: 'a');
    await t.pumpWidget(ProviderScope(
      overrides: [currentTrackProvider.overrideWithValue(null)],
      child: MaterialApp(
        home: Scaffold(
          body: CustomScrollView(slivers: [
            SliverReorderableList(
              itemCount: 2,
              onReorderItem: (a, b) {},
              itemBuilder: (c, i) => TrackTile(
                key: ValueKey(i),
                track: track,
                index: i,
                onTap: () => taps++,
                dragHandle: ReorderableDragStartListener(index: i, child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.menu))),
              ),
            ),
          ]),
        ),
      ),
    ));
    await t.tap(find.byIcon(Icons.menu).first);
    await t.pumpAndSettle();
    expect(taps, 0);
    await t.tap(find.text('a').first);
    await t.pumpAndSettle();
    expect(taps, 1);
  });

  test('每個 ≡ 都經過 dragOnly', () {
    for (final f in ['lib/ui/pages/queue_page.dart', 'lib/ui/widgets/now_playing_panel.dart', 'lib/ui/pages/collection_page.dart', 'lib/ui/widgets/track_tile.dart']) {
      final s = read(f);
      final handles = RegExp(r'ReorderableDragStartListener\(').allMatches(s).length;
      final wrapped = RegExp(r'dragOnly\(ReorderableDragStartListener\(').allMatches(s).length;
      // The playlist page hands its ≡ to TrackTile, which wraps it (_handle).
      if (f.endsWith('collection_page.dart')) {
        expect(s, contains('dragHandle: ReorderableDragStartListener('));
        expect(read('lib/ui/widgets/track_tile.dart'), contains('Widget get _handle => dragOnly(dragHandle!);'));
      } else {
        expect(wrapped, handles, reason: f);
      }
    }
  });
}
