import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import '../../data/db/database.dart';
import '../../data/models/track.dart';
import '../artist_merge.dart';
import '../sync/drive_client.dart';
import 'merge.dart';

/// Lyrics of a song on this device (null: none).
typedef LyricsOf = Future<({String lrc, bool manual, int at})?> Function(Track t);

/// Song details changed by the user (v1.12.0): 編輯資訊, batch edits, 找封面,
/// 找原文歌名, and the lyrics found or picked. Each device lists the latest
/// edit of every synced song in `v2-edits-<device>.json`; the latest (time,
/// then device) wins. A song is known everywhere by its root: its first
/// title|artist, which stays the same however often it is renamed. Covers go
/// through Drive as `v2-cover-<sha256>` until every other device has them.
class EditSync {
  EditSync({required this.db, required this.drive, this.lyricsOf, this.setLyrics, this.writeTags, this.storeArt});

  final AppDatabase db;
  final DriveStore drive;
  final LyricsOf? lyricsOf;
  final Future<void> Function(Track t, String lrc, bool manual)? setLyrics;

  /// Writes the new details into the file too (Windows: Android would ask
  /// for each file other apps made, in the middle of a sync).
  final Future<void> Function(Track t, Uint8List? cover)? writeTags;
  final Future<String> Function(Uint8List bytes, String mime)? storeArt;

  /// 同步紀錄: a song's name or cover taken from another device (its name
  /// before, after, whether the cover changed, the device id).
  void Function(String before, String after, bool cover, String device)? onApplied;

  /// Lyrics the last [apply] took from another device (root → lrc).
  final adoptedLyrics = <String, String>{};

  /// A user edit on this device: its row becomes the song's latest edit.
  Future<void> recorded(Track before, Track after, String device, int now) async {
    final old = (await db.db.query('track_edits', where: 'track_id = ?', whereArgs: [after.id])).firstOrNull;
    String? cover = old?['cover'] as String?;
    if (after.art != before.art) {
      final f = after.art == null || after.art!.startsWith('http') ? null : File(after.art!);
      cover = f != null && f.existsSync() ? sha256.convert(await f.readAsBytes()).toString() : null;
    }
    await db.db.insert(
        'track_edits',
        {
          'track_id': after.id,
          'root': old?['root'] ?? songKey(before.title, before.artist),
          'root_ms': old?['root_ms'] ?? before.durationMs,
          'title': after.title,
          'artist': after.artist,
          'album': after.album,
          'cover': cover,
          'at': now,
          'device': device,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 找原文歌名 before v1.12.0 left no edit, only a line in 'sync_names': those
  /// names become edits too, older than any real one. Each is done once.
  Future<void> adoptOldRenames(String? raw, List<Track> library, String device) async {
    if (raw == null || raw.isEmpty) return;
    Map all;
    try {
      all = jsonDecode(raw) as Map;
    } catch (_) {
      return;
    }
    final edited = {for (final r in await db.db.query('track_edits', columns: ['track_id'])) r['track_id']};
    final byName = {for (final t in library) songKey(t.title, t.artist): t};
    for (final v in all.values.whereType<Map>()) {
      final from = v['from'];
      final t = byName[songKey('${v['title']}', '${v['artist']}')];
      if (from is! Map || t == null || edited.contains(t.id)) continue;
      await db.db.insert(
          'track_edits',
          {
            'track_id': t.id,
            'root': songKey('${from['title']}', '${from['artist']}'),
            'root_ms': from['ms'] ?? t.durationMs,
            'title': t.title,
            'artist': t.artist,
            'album': t.album,
            'at': 1,
            'device': device,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  /// root → the song here it stands for (edited songs by their row,
  /// unedited ones by their names).
  Future<Map<String, Track>> roots(List<Track> library) async {
    final byId = {for (final t in library) t.id: t};
    final out = <String, Track>{};
    for (final t in library) {
      out.putIfAbsent(songKey(t.title, t.artist), () => t);
    }
    for (final r in await db.db.query('track_edits')) {
      final t = byId[r['track_id']];
      if (t != null) out['${r['root']}'] = t;
    }
    return out;
  }

  /// What this device tells the others: the latest edit of each [synced]
  /// song (song keys of the synced playlists), and its lyrics.
  Future<Map<String, Object?>> export(Set<String> synced, List<Track> library, Map<String, File> coversOut) async {
    final byId = {for (final t in library) t.id: t};
    final edits = <String, Object?>{};
    for (final r in await db.db.query('track_edits')) {
      final t = byId[r['track_id']];
      if (t == null) continue;
      final root = '${r['root']}';
      if (!synced.contains(root) && !synced.contains(songKey(t.title, t.artist))) continue;
      edits[root] = {'ms': r['root_ms'], 't': r['title'], 'a': r['artist'], 'al': r['album'], 'c': r['cover'], 'at': r['at'], 'd': r['device']};
      final c = r['cover'] as String?;
      // Only a picture that is that cover (a song still waiting for it has another).
      if (c != null && t.art != null && await _sha(t.art!) == c) coversOut[c] = File(t.art!);
    }
    final lyrics = <String, Object?>{};
    if (lyricsOf != null) {
      final rootOf = {for (final r in await db.db.query('track_edits')) '${r['track_id']}': '${r['root']}'};
      for (final t in library) {
        final root = rootOf[t.id] ?? songKey(t.title, t.artist);
        if (!synced.contains(root) && !synced.contains(songKey(t.title, t.artist))) continue;
        final l = await lyricsOf!(t);
        if (l != null) lyrics[root] = {'l': l.lrc, 'm': l.manual, 'at': l.at};
      }
    }
    // Where the covers came from on iTunes (1.24.1): the other device's
    // Discord status shows the same picture.
    final known = await db.coverUrls();
    final urls = <String, String>{
      for (final e in edits.values)
        if ((e as Map)['c'] is String && known[e['c']] != null) e['c'] as String: known[e['c']]!,
    };
    return {'edits': edits, 'lyrics': lyrics, if (urls.isNotEmpty) 'urls': {for (final k in urls.keys.toList()..sort()) k: urls[k]}};
  }

  /// Applies the other devices' edits and lyrics here. Returns how many songs changed.
  Future<int> apply(List<Map> theirs, String me, Map<String, String> files) async {
    adoptedLyrics.clear();
    var changed = 0;
    // Covers' iTunes addresses (1.24.1): kept by the picture, not a change.
    final known = await db.coverUrls();
    for (final dev in theirs) {
      for (final e in ((dev['urls'] as Map?) ?? const {}).entries) {
        if (e.value is String && known['${e.key}'] != e.value) {
          await db.setCoverUrlOf('${e.key}', e.value as String);
          known['${e.key}'] = e.value as String;
        }
      }
    }
    final library = await db.tracks();
    final roots = await this.roots(library);
    final rows = await db.db.query('track_edits');
    final mine = {for (final r in rows) '${r['root']}': r};
    final mineByTrack = {for (final r in rows) '${r['track_id']}': r};
    // Latest edit of each root over all the other devices.
    final latest = <String, Map>{};
    for (final dev in theirs) {
      for (final e in ((dev['edits'] as Map?) ?? const {}).entries) {
        final m = e.value as Map;
        final cur = latest['${e.key}'];
        if (cur == null || _newer(m, cur)) latest['${e.key}'] = m;
      }
    }
    // One edit per song here: several roots can point at the same song (old
    // records named it differently), and applying each in turn made it flip
    // between names on every sync. Only the newest of them counts.
    // Every copy of the song here (the same song can be here twice), by its
    // first name, its name now or its row; failing those, a copy that already
    // carries the new name (another device's file, its tags written).
    final byKey = <String, List<Track>>{};
    for (final t in library) {
      byKey.putIfAbsent(songKey(t.title, t.artist), () => []).add(t);
    }
    final byIdAll = {for (final t in library) t.id: t};
    for (final r in rows) {
      final t = byIdAll[r['track_id']];
      if (t != null && !(byKey['${r['root']}'] ?? const []).contains(t)) byKey.putIfAbsent('${r['root']}', () => []).add(t);
    }
    final perTrack = <String, (String, Map)>{};
    for (final MapEntry(key: root, value: m) in latest.entries) {
      final ms = m['ms'] as int?;
      var targets = byKey[root] ?? const <Track>[];
      if (targets.isEmpty && roots[root] != null) targets = [roots[root]!];
      if (targets.isEmpty) targets = byKey[songKey('${m['t']}', '${m['a']}')] ?? const [];
      for (final t in targets) {
        if (t.isRemote) continue;
        if (mineByTrack[t.id]?['root'] != root && ms != null && t.durationMs != null && (t.durationMs! - ms).abs() > 3000) continue;
        final cur = perTrack[t.id];
        if (cur == null || _newer(m, cur.$2)) perTrack[t.id] = (root, m);
      }
    }
    final byId = {for (final t in library) t.id: t};
    for (final MapEntry(key: id, value: (root, m)) in perTrack.entries) {
      final t = byId[id]!;
      final ms = m['ms'] as int?;
      // Compared with this song's own latest edit, whatever root it has.
      final here = mineByTrack[id] ?? mine[root];
      final newer = here == null || _newer(m, {'at': here['at'], 'd': here['device']});
      final c = m['c'] as String?;
      // 1.20.8: the cover counts as here only when this song's picture is it.
      // Before, a change whose picture wasn't on Drive yet (the other device
      // still uploading) was noted as done and never fetched again.
      final coverDue = c != null && (newer || here['cover'] == c) && await coverOf(t) != c;
      if (!newer && !coverDue) continue;
      // Nothing would change: no write, no log line (only the song's first
      // name noted, so its playlist entries and plays find it).
      final sameNames = '${m['t'] ?? t.title}' == t.title && '${m['a'] ?? t.artist}' == t.artist && '${m['al'] ?? t.album}' == t.album;
      if (sameNames && !coverDue) {
        if (mineByTrack[id] == null) {
          await db.db.insert(
              'track_edits',
              {
                'track_id': t.id, 'root': root, 'root_ms': ms ?? t.durationMs, 'title': t.title, 'artist': t.artist, 'album': t.album,
                'cover': m['c'], 'at': m['at'], 'device': m['d'],
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
        continue;
      }
      var art = t.art;
      Uint8List? cover;
      if (coverDue && files['v2-cover-$c'] != null && storeArt != null) {
        try {
          final bytes = await drive.download(files['v2-cover-$c']!);
          if (sha256.convert(bytes).toString() == c) {
            cover = bytes;
            art = await storeArt!(bytes, 'image/jpeg');
          }
        } catch (_) {}
      }
      // Only the picture was still to come (the names are already this edit's).
      if (!newer && cover == null) continue;
      final updated = Track(
        id: t.id,
        uri: t.uri,
        title: newer ? '${m['t'] ?? t.title}' : t.title,
        artist: newer ? '${m['a'] ?? t.artist}' : t.artist,
        album: newer ? '${m['al'] ?? t.album}' : t.album,
        durationMs: t.durationMs,
        art: art,
        source: t.source,
        trackNo: t.trackNo,
        addedAt: t.addedAt,
      );
      if (writeTags != null) {
        try {
          await writeTags!(updated, cover);
        } catch (_) {}
      }
      await db.db.update('tracks', {'title': updated.title, 'artist': updated.artist, 'album': updated.album, 'art': updated.art},
          where: 'id = ?', whereArgs: [t.id]);
      if (newer) {
        await db.db.insert(
          'track_edits',
          {
            'track_id': t.id,
            'root': root,
            'root_ms': ms ?? t.durationMs,
            'title': updated.title,
            'artist': updated.artist,
            'album': updated.album,
            'cover': c ?? here?['cover'],
            'at': m['at'],
            'device': m['d'],
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      }
      if (updated.title != t.title || updated.artist != t.artist || updated.art != t.art) {
        onApplied?.call(t.title, updated.title, updated.art != t.art, '${m['d']}');
      }
      // An artist renamed to its original name there: its other songs here
      // go under that name too (1.20.12).
      if (updated.artist != t.artist) await ArtistMerge.learn(db, t.artist, updated.artist);
      changed++;
    }
    // Lyrics: picked by hand beats found; otherwise the latest; never the same twice.
    if (lyricsOf != null && setLyrics != null) {
      final best = <String, Map>{};
      for (final dev in theirs) {
        for (final e in ((dev['lyrics'] as Map?) ?? const {}).entries) {
          final m = e.value as Map;
          final cur = best['${e.key}'];
          if (cur == null || _betterLyrics(m, cur)) best['${e.key}'] = m;
        }
      }
      final now = await this.roots(await db.tracks());
      for (final MapEntry(key: root, value: m) in best.entries) {
        final t = now[root];
        if (t == null || t.isRemote) continue;
        final here = await lyricsOf!(t);
        if (here != null && (here.lrc == m['l'] || !_betterLyrics(m, {'l': here.lrc, 'm': here.manual, 'at': here.at}))) continue;
        await setLyrics!(t, '${m['l']}', m['m'] == true);
        adoptedLyrics[root] = '${m['l']}';
        changed++;
      }
    }
    return changed;
  }

  static bool _newer(Map a, Map b) {
    final at = (a['at'] as num?)?.toInt() ?? 0, bt = (b['at'] as num?)?.toInt() ?? 0;
    return at > bt || (at == bt && '${a['d']}'.compareTo('${b['d']}') > 0);
  }

  static bool _betterLyrics(Map a, Map b) {
    final am = a['m'] == true, bm = b['m'] == true;
    if (am != bm) return am;
    return ((a['at'] as num?)?.toInt() ?? 0) > ((b['at'] as num?)?.toInt() ?? 0);
  }

  /// Covers this device's edits need on Drive: uploaded once; removed once
  /// every other device ([seen]: the covers each one has applied) has it.
  Future<void> relayCovers(Map<String, File> covers, List<Set<String>> seen, List<DriveFile> files) async {
    final names = {for (final f in files) f.name: f.id};
    for (final MapEntry(key: sha, value: f) in covers.entries) {
      final name = 'v2-cover-$sha';
      final everyone = seen.isNotEmpty && seen.every((s) => s.contains(sha));
      if (everyone) {
        if (names[name] != null) await drive.delete(names[name]!);
      } else if (names[name] == null && f.existsSync()) {
        await drive.upload(name, await f.readAsBytes(), mime: 'image/jpeg');
      }
    }
  }

  /// Covers really here: the song's picture is that cover (sent to the
  /// others, so they drop theirs from Drive only once it arrived).
  Future<List<String>> coversHere() async {
    final out = <String>[];
    final rows = await db.db.rawQuery('SELECT e.cover, t.art FROM track_edits e JOIN tracks t ON t.id = e.track_id WHERE e.cover IS NOT NULL');
    for (final r in rows) {
      final art = r['art'] as String?;
      if (art != null && await _sha(art) == r['cover']) out.add('${r['cover']}');
    }
    return out;
  }

  /// SHA-256 of [t]'s picture (null: none on this device).
  Future<String?> coverOf(Track t) async => t.art == null ? null : _sha(t.art!);

  /// Pictures hashed before (path → size, modified, hash).
  final _hashes = <String, (int, DateTime, String)>{};

  Future<String?> _sha(String path) async {
    if (path.startsWith('http')) return null;
    final f = File(path);
    if (!f.existsSync()) return null;
    final st = f.statSync();
    final known = _hashes[path];
    if (known != null && known.$1 == st.size && known.$2 == st.modified) return known.$3;
    final h = sha256.convert(await f.readAsBytes()).toString();
    _hashes[path] = (st.size, st.modified, h);
    return h;
  }
}
