import 'dart:convert';

import '../../data/db/database.dart';
import '../../data/models/track.dart';
import '../sync/drive_client.dart';

/// 1.25.0: podcast subscriptions and where each episode was listened to, on
/// every device, in each one's `v2-podcasts-<device>.json`. The last change
/// wins: subscribing or unsubscribing a show, listening to an episode.
/// Downloaded files stay where they are.
class PodcastSync {
  PodcastSync(this.db, this.drive);
  final AppDatabase db;
  final DriveStore drive;
  String? _sent;

  Future<Map<String, Object?>> export(String me) async {
    final shows = await db.podcasts();
    final added = await db.podcastsAdded();
    final removed = await db.podcastsRemoved();
    final progress = <String, Object?>{};
    for (final r in await db.podcastProgressRows()) {
      progress['${r['uri']}'] = {'p': r['position_ms'] ?? 0, 'd': r['duration_ms'], 'f': r['finished'] == 1, 'at': r['updated_at'] ?? 0};
    }
    Map<String, Object?> sorted(Map<String, Object?> m) => {for (final k in m.keys.toList()..sort()) k: m[k]};
    return {
      'device': me,
      'subs': sorted({for (final p in shows) p.feedUrl: {'t': p.title, 'a': p.author, 'i': p.image, 'at': added[p.feedUrl] ?? 0}}),
      'removed': sorted({for (final e in removed.entries) e.key: e.value}),
      'progress': sorted(progress),
    };
  }

  /// The other devices' files ([theirs]) taken in. Returns how many changes.
  Future<int> apply(List<Map> theirs) async {
    var changed = 0;
    final added = await db.podcastsAdded();
    final removed = await db.podcastsRemoved();
    // Each show's last event anywhere: (at, subscribed?, the show).
    final last = <String, (int, bool, Podcast?)>{};
    void see(String feed, int at, bool on, Podcast? p) {
      final cur = last[feed];
      // The same moment: subscribed wins (nothing is lost).
      if (cur == null || at > cur.$1 || (at == cur.$1 && on && !cur.$2)) last[feed] = (at, on, p);
    }

    for (final e in added.entries) {
      see(e.key, e.value, true, null);
    }
    for (final e in removed.entries) {
      see(e.key, e.value, false, null);
    }
    final progress = <String, Map>{};
    for (final dev in theirs) {
      for (final e in ((dev['subs'] as Map?) ?? const {}).entries) {
        final m = e.value as Map;
        see('${e.key}', (m['at'] as num?)?.toInt() ?? 0, true, Podcast('${e.key}', '${m['t'] ?? ''}', '${m['a'] ?? ''}', m['i'] as String?));
      }
      for (final e in ((dev['removed'] as Map?) ?? const {}).entries) {
        see('${e.key}', (e.value as num).toInt(), false, null);
      }
      for (final e in ((dev['progress'] as Map?) ?? const {}).entries) {
        final m = e.value as Map;
        final cur = progress['${e.key}'];
        if (cur == null || ((m['at'] as num?)?.toInt() ?? 0) > ((cur['at'] as num?)?.toInt() ?? 0)) progress['${e.key}'] = m;
      }
    }
    for (final MapEntry(key: feed, value: (at, on, show)) in last.entries) {
      if (on && show != null && added[feed] != at) {
        await db.putPodcast(show, at);
        changed++;
      } else if (!on && added.containsKey(feed)) {
        await db.removePodcastAt(feed, at);
        changed++;
      } else if (!on && removed[feed] != at && !added.containsKey(feed)) {
        await db.removePodcastAt(feed, at);
      }
    }
    final mine = {for (final r in await db.podcastProgressRows()) '${r['uri']}': (r['updated_at'] as int?) ?? 0};
    for (final MapEntry(key: uri, value: m) in progress.entries) {
      final at = (m['at'] as num?)?.toInt() ?? 0;
      if (at <= (mine[uri] ?? -1)) continue;
      await db.putPodcastProgress(uri, (m['p'] as num?)?.toInt() ?? 0, (m['d'] as num?)?.toInt(), m['f'] == true, at);
      changed++;
    }
    return changed;
  }

  /// Up (when it changed) and in. Returns (sent, received).
  Future<(int, int)> run(String me, List<DriveFile> files) async {
    final name = 'v2-podcasts-$me.json';
    final theirs = <Map>[];
    for (final f in files.where((f) => f.name.startsWith('v2-podcasts-') && f.name != name)) {
      try {
        theirs.add(jsonDecode(utf8.decode(await drive.download(f.id))) as Map);
      } catch (_) {}
    }
    final got = await apply(theirs);
    final body = jsonEncode(await export(me));
    var sent = 0;
    if (body != _sent) {
      final id = files.where((f) => f.name == name).firstOrNull?.id;
      await drive.upload(name, utf8.encode(body), id: id, mime: 'application/json');
      sent = _sent == null ? 0 : 1;
      _sent = body;
    }
    return (sent, got);
  }
}
