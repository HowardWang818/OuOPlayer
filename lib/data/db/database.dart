import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;

import '../../config/demo.dart';
import '../../services/artists.dart';
import '../../services/loudness.dart' show SongLoudness;
import '../models/mv.dart';
import '../models/track.dart';

/// Thin sqflite wrapper. Every write emits on [changes] so providers can refresh.
class AppDatabase {
  /// User changes to the library and sync's own writes take turns: a user
  /// action (its rows and what it reports to sync) never interleaves with sync
  /// merging or applying, so neither swallows the other. Re-entrant inside.
  Future<void> _turns = Future.value();
  static const _inTurn = #ouoDbTurn;

  Future<T> exclusive<T>(Future<T> Function() fn) {
    if (Zone.current[_inTurn] == true) return fn();
    final before = _turns;
    final done = Completer<void>();
    _turns = done.future;
    return before.then((_) => runZoned(fn, zoneValues: {_inTurn: true})).whenComplete(done.complete);
  }

  AppDatabase._(this.db);

  /// Wraps an already open database (tests).
  AppDatabase.wrap(this.db);

  final Database db;
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  void _notify() => _changes.add(null);

  /// Playlist sync: told about the user's own playlist changes (never the
  /// ones sync itself makes, which go through [setPlaylistRows]).
  SyncHooks? syncHooks;

  /// For changes made straight on [db] (e.g. restoring a backup).
  void notifyChanged() => _notify();

  static Future<AppDatabase> open() async {
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationSupportDirectory();
    // The demo copy on Windows shares the app's folder, not its library.
    final path = p.join(dir.path, isDemo ? 'ouoplayer_demo.db' : 'ouoplayer.db');
    final db = await openDatabase(path, version: schemaVersion, onUpgrade: migrate, onCreate: (db, _) async {
      await db.execute('''CREATE TABLE tracks(
        id TEXT PRIMARY KEY, uri TEXT NOT NULL, title TEXT NOT NULL, artist TEXT, album TEXT,
        duration_ms INTEGER, art TEXT, source TEXT, track_no INTEGER, added_at INTEGER)''');
      await db.execute('CREATE INDEX idx_tracks_album ON tracks(album)');
      await db.execute('CREATE INDEX idx_tracks_artist ON tracks(artist)');
      await db.execute('CREATE TABLE playlists(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at INTEGER)');
      await db.execute('CREATE TABLE playlist_tracks(playlist_id INTEGER, track_id TEXT, position INTEGER)');
      await db.execute('CREATE TABLE favorites(track_id TEXT PRIMARY KEY, added_at INTEGER)');
      await db.execute('CREATE TABLE history(track_id TEXT, played_at INTEGER)');
      await db.execute('CREATE TABLE podcasts(feed_url TEXT PRIMARY KEY, title TEXT, author TEXT, image TEXT, added_at INTEGER)');
      await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
      await migrate(db, 1, schemaVersion);
    });
    // Previews from v0.3.0 were recorded as history; they don't belong there.
    await db.execute("DELETE FROM history WHERE track_id LIKE 'https://audio-ssl.itunes.apple.com/%'");
    // Keep play history bounded (v0.2.0 pre-release builds could flood it).
    await db.execute('DELETE FROM history WHERE rowid NOT IN (SELECT rowid FROM history ORDER BY played_at DESC LIMIT 1000)');
    return AppDatabase._(db);
  }

  static const schemaVersion = 22;

  /// Schema changes since version 1; existing data is kept.
  static Future<void> migrate(Database db, int from, int to) async {
    if (from < 2 && to >= 2) {
      // v0.5.0: custom playlist covers and playlist folders.
      await db.execute('ALTER TABLE playlists ADD COLUMN cover TEXT');
      await db.execute('ALTER TABLE playlists ADD COLUMN folder_id INTEGER');
      await db.execute('CREATE TABLE playlist_folders(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at INTEGER)');
    }
    if (from < 3 && to >= 3) {
      // v0.6.0: which source (e.g. a YouTube video) became which file, so
      // playlist downloads can skip songs that are already there.
      await db.execute('CREATE TABLE download_history(source TEXT PRIMARY KEY, path TEXT NOT NULL, created_at INTEGER)');
    }
    if (from < 4 && to >= 4) {
      // v0.9.0: play counts for the smart playlists (history keeps only the
      // last 1000 plays), seeded from that history; podcast resume points.
      await db.execute('CREATE TABLE plays(track_id TEXT PRIMARY KEY, count INTEGER NOT NULL, last_played INTEGER)');
      await db.execute('INSERT INTO plays SELECT track_id, COUNT(*), MAX(played_at) FROM history GROUP BY track_id');
      await db.execute(
          'CREATE TABLE podcast_progress(uri TEXT PRIMARY KEY, position_ms INTEGER, duration_ms INTEGER, finished INTEGER, updated_at INTEGER)');
    }
    if (from < 5 && to >= 5) {
      // v0.11.0: indexes for big libraries (sorting, smart playlists,
      // playlists and likes lookups).
      for (final sql in [
        'CREATE INDEX IF NOT EXISTS idx_tracks_source ON tracks(source)',
        'CREATE INDEX IF NOT EXISTS idx_tracks_added ON tracks(added_at)',
        'CREATE INDEX IF NOT EXISTS idx_playlist_tracks_list ON playlist_tracks(playlist_id, position)',
        'CREATE INDEX IF NOT EXISTS idx_playlist_tracks_track ON playlist_tracks(track_id)',
        'CREATE INDEX IF NOT EXISTS idx_history_track ON history(track_id)',
        'CREATE INDEX IF NOT EXISTS idx_history_played ON history(played_at)',
        'CREATE INDEX IF NOT EXISTS idx_plays_count ON plays(count)',
      ]) {
        await db.execute(sql);
      }
    }
    if (from < 6 && to >= 6) {
      // v0.12.0: every play with how long it was really listened to, for the
      // statistics. The old history (last 1000 plays) comes along with the
      // song's length as an estimate.
      await db.execute('CREATE TABLE listening_log(id INTEGER PRIMARY KEY AUTOINCREMENT, track_id TEXT NOT NULL, '
          'played_at INTEGER NOT NULL, listened_ms INTEGER NOT NULL DEFAULT 0, source TEXT, estimated INTEGER NOT NULL DEFAULT 0)');
      await db.execute('CREATE INDEX idx_listening_played ON listening_log(played_at)');
      await db.execute('INSERT INTO listening_log(track_id, played_at, listened_ms, source, estimated) '
          'SELECT h.track_id, h.played_at, COALESCE(t.duration_ms, 0), t.source, 1 FROM history h LEFT JOIN tracks t ON t.id = h.track_id '
          'WHERE h.track_id IS NOT NULL');
    }
    if (from < 7 && to >= 7) {
      // v1.3.0: songs 找歌詞 / 找封面 / 找日文歌名 found nothing for, skipped
      // the next time a whole list is looked up.
      await db.execute('CREATE TABLE lookup_misses(kind TEXT NOT NULL, track_id TEXT NOT NULL, at INTEGER, PRIMARY KEY(kind, track_id))');
    }
    if (from < 8 && to >= 8) {
      // v1.5.0: each song's measured loudness (LUFS) and peak, for one fixed
      // 音量平衡 gain per song.
      await db.execute('CREATE TABLE track_loudness(track_id TEXT PRIMARY KEY, lufs REAL NOT NULL, peak REAL NOT NULL, at INTEGER)');
    }
    if (from < 9 && to >= 9) {
      // v1.6.0: playlists and their folders get an id that is the same on
      // every device, for Google Drive sync.
      await db.execute('ALTER TABLE playlists ADD COLUMN uid TEXT');
      await db.execute('ALTER TABLE playlist_folders ADD COLUMN uid TEXT');
    }
    if (from < 10 && to >= 10) {
      // v1.7.0: plays brought in from another device (Google Drive sync) say
      // which one; this device's own plays have none.
      await db.execute('ALTER TABLE listening_log ADD COLUMN origin TEXT');
    }
    if (from < 11 && to >= 11) {
      // v1.11.0 playlist sync: which playlists are synced, an id per playlist
      // entry (the same on every device), and each synced list's state.
      await db.execute('ALTER TABLE playlists ADD COLUMN synced INTEGER NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE playlist_tracks ADD COLUMN item_id TEXT');
      await db.execute('CREATE TABLE sync_lists(sid TEXT PRIMARY KEY, state TEXT NOT NULL)');
    }
    if (from < 12 && to >= 12) {
      // v1.12.0 sync of song details and plays: the latest edit of each song
      // (root: the song's first title|artist, the same on every device), a
      // play's id on the device it came from, and songs only played there.
      await db.execute('CREATE TABLE track_edits(track_id TEXT PRIMARY KEY, root TEXT NOT NULL, root_ms INTEGER, '
          'title TEXT, artist TEXT, album TEXT, cover TEXT, at INTEGER NOT NULL, device TEXT NOT NULL)');
      await db.execute('ALTER TABLE listening_log ADD COLUMN remote_id TEXT');
      await db.execute('CREATE UNIQUE INDEX idx_listening_remote ON listening_log(remote_id)');
      await db.execute('CREATE TABLE remote_songs(id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT, album TEXT, duration_ms INTEGER)');
    }
    if (from < 13 && to >= 13) {
      // v1.14.6: restored backups sent the same plays again under new ids.
      await dropRepeatedPlays(db);
    }
    if (from < 14 && to >= 14) {
      // v1.20.9: songs passed on the way while deleting several were logged.
      await dropSkippedThrough(db);
    }
    if (from < 15 && to >= 15) {
      // v1.22.0: each playlist keeps its own sort (all in their own order at first).
      await db.execute('ALTER TABLE playlists ADD COLUMN sort TEXT');
    }
    if (from < 16 && to >= 16) {
      // v1.23.0: how long the other devices heard of a play ({device: ms});
      // this device's share is listened_ms less those. Null: a play from
      // before, whose time can't be split (the longer one counts).
      await db.execute('ALTER TABLE listening_log ADD COLUMN parts TEXT');
    }
    if (from < 17 && to >= 17) {
      // v1.24.0: each playlist's (and the liked songs') own queue (ListQueue).
      await db.execute('CREATE TABLE list_queues(key TEXT PRIMARY KEY, state TEXT NOT NULL)');
    }
    if (from < 18 && to >= 18) {
      // v1.24.1: where an iTunes cover came from (by the picture's SHA-256),
      // so the Discord status shows that very picture.
      await db.execute('CREATE TABLE cover_urls(sha TEXT PRIMARY KEY, url TEXT NOT NULL)');
    }
    if (from < 19 && to >= 19) {
      // v1.25.0: podcast episodes kept on the device (played from the file),
      // and unsubscribing remembered (sync takes it to the other devices).
      await db.execute('CREATE TABLE podcast_downloads(uri TEXT PRIMARY KEY, path TEXT NOT NULL, feed_url TEXT, title TEXT, at INTEGER)');
      await db.execute('CREATE TABLE podcast_removed(feed_url TEXT PRIMARY KEY, at INTEGER NOT NULL)');
    }
    if (from < 20 && to >= 20) {
      // v1.27.3: an episode's show notes and show, kept when it's downloaded
      // or first read (shown where the lyrics go, offline too).
      await db.execute('CREATE TABLE episode_notes(uri TEXT PRIMARY KEY, notes TEXT NOT NULL, feed_url TEXT)');
    }
    if (from < 21 && to >= 21) {
      // v1.29.0: each song's MV, by the song's names (video_id null: removed).
      await db.execute('CREATE TABLE mvs(key TEXT PRIMARY KEY, video_id TEXT, offset_ms INTEGER NOT NULL DEFAULT 0, '
          'path TEXT, title TEXT, at INTEGER NOT NULL, aligned INTEGER NOT NULL DEFAULT 0, height INTEGER)');
    }
    if (from < 22 && to >= 22) {
      // v1.29.1: where listening lined the MV up (「自動對齊」).
      await db.execute('ALTER TABLE mvs ADD COLUMN auto_ms INTEGER');
    }
  }

  // ---------- covers' iTunes addresses (1.24.1) ----------

  /// [bytes] (a cover just stored) came from [url] on iTunes.
  Future<void> setCoverUrl(List<int> bytes, String url) => setCoverUrlOf(sha256Of(bytes), url);

  Future<void> setCoverUrlOf(String sha, String url) =>
      db.insert('cover_urls', {'sha': sha, 'url': url}, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The iTunes address of the picture with this SHA-256, if it came from there.
  Future<String?> coverUrlOf(String sha) async =>
      (await db.query('cover_urls', columns: ['url'], where: 'sha = ?', whereArgs: [sha], limit: 1)).firstOrNull?['url'] as String?;

  /// Every known one (sync sends those of the synced songs' covers).
  Future<Map<String, String>> coverUrls() async => {for (final r in await db.query('cover_urls')) '${r['sha']}': '${r['url']}'};

  static String sha256Of(List<int> bytes) => crypto.sha256.convert(bytes).toString();

  static Map<String, int> partsFrom(Object? json) {
    try {
      return {for (final e in (jsonDecode('$json') as Map).entries) '${e.key}': (e.value as num).toInt()};
    } catch (_) {
      return {};
    }
  }

  static int partsTotal(Map<String, int> parts) => parts.values.fold(0, (a, b) => a + b);

  /// Every device's share of a play from its row (null: can't be split).
  /// [me] is this device; the row of another device's play has none of it.
  static Map<String, int>? sharesOf(Map<String, Object?> row, String? me) {
    if (row['parts'] == null) return null;
    final parts = partsFrom(row['parts']);
    final here = (row['listened_ms'] as int) - partsTotal(parts);
    if (row['origin'] == null && me != null && me.isNotEmpty && here > 0) parts[me] = here;
    return parts;
  }

  /// [sharesOf] the play that began at [began].
  Future<Map<String, int>?> playParts(int began, String me) async {
    final rows = await db.query('listening_log', columns: ['listened_ms', 'origin', 'parts'], where: 'played_at = ?', whereArgs: [began], limit: 1);
    return rows.isEmpty ? null : sharesOf(rows.first, me);
  }

  /// Plays of 0 s that came in a run, at least three each within a second
  /// of the one before: songs the player passed on the way while several
  /// songs of the queue were deleted (before 1.20.9), not listened to.
  /// [rows]: (id, began, heard ms). Returns the ids of such plays.
  static Set<T> skippedThrough<T>(Iterable<(T, int, int)> rows) {
    final silent = [for (final r in rows) if (r.$3 == 0) r]..sort((a, b) => a.$2.compareTo(b.$2));
    final out = <T>{};
    var run = <(T, int, int)>[];
    void close() {
      if (run.length >= 3) out.addAll(run.map((r) => r.$1));
      run = [];
    }
    for (final r in silent) {
      if (run.isNotEmpty && r.$2 - run.last.$2 > 1000) close();
      run.add(r);
    }
    close();
    return out;
  }

  /// Removes the plays [skippedThrough] finds, with the play counts and
  /// recently played entries they added.
  static Future<int> dropSkippedThrough(DatabaseExecutor db) async {
    final rows = await db.query('listening_log', columns: ['id', 'track_id', 'played_at', 'listened_ms'], where: 'listened_ms = 0');
    final ids = skippedThrough([for (final r in rows) (r['id'] as int, r['played_at'] as int, 0)]);
    if (ids.isEmpty) return 0;
    final less = <String, int>{};
    for (final r in rows.where((r) => ids.contains(r['id']))) {
      final t = r['track_id'] as String;
      less.update(t, (n) => n + 1, ifAbsent: () => 1);
      // Recently played got its own time a moment later.
      final at = r['played_at'] as int;
      await db.rawDelete('DELETE FROM history WHERE rowid IN (SELECT rowid FROM history WHERE track_id = ? AND played_at BETWEEN ? AND ? LIMIT 1)',
          [t, at - 1000, at + 1000]);
    }
    final list = ids.toList();
    for (var i = 0; i < list.length; i += 500) {
      final part = list.sublist(i, min(i + 500, list.length));
      await db.delete('listening_log', where: 'id IN (${List.filled(part.length, '?').join(',')})', whereArgs: part);
    }
    for (final e in less.entries) {
      await db.rawUpdate('UPDATE plays SET count = MAX(count - ?, 0) WHERE track_id = ?', [e.value, e.key]);
    }
    await db.delete('plays', where: 'count <= 0');
    return ids.length;
  }

  /// One play, one entry: entries that began at the same moment are the same
  /// play (sent again after a reinstall or a restored backup). This device's
  /// own entry stays, else the first; each one dropped takes its play count
  /// along, and recently played loses the repeats too.
  static Future<int> dropRepeatedPlays(DatabaseExecutor db) async {
    final rows = await db.rawQuery('SELECT id, track_id, played_at FROM listening_log ORDER BY played_at, origin IS NOT NULL, id');
    final seen = <Object?>{};
    final dropped = <int>[];
    final less = <String, int>{};
    for (final r in rows) {
      if (seen.add(r['played_at'])) continue;
      dropped.add(r['id'] as int);
      less.update(r['track_id'] as String, (n) => n + 1, ifAbsent: () => 1);
    }
    for (var i = 0; i < dropped.length; i += 500) {
      final ids = dropped.sublist(i, min(i + 500, dropped.length));
      await db.delete('listening_log', where: 'id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids);
    }
    for (final e in less.entries) {
      await db.rawUpdate('UPDATE plays SET count = MAX(count - ?, 0) WHERE track_id = ?', [e.value, e.key]);
    }
    await db.delete('plays', where: 'count <= 0');
    await db.execute('DELETE FROM history WHERE rowid NOT IN (SELECT MIN(rowid) FROM history GROUP BY played_at)');
    return dropped.length;
  }

  // ---------- loudness ----------
  Future<SongLoudness?> loudness(String trackId) async {
    final rows = await db.query('track_loudness', where: 'track_id = ?', whereArgs: [trackId], limit: 1);
    if (rows.isEmpty) return null;
    return SongLoudness((rows.first['lufs'] as num).toDouble(), (rows.first['peak'] as num).toDouble());
  }

  Future<Set<String>> loudnessIds() async =>
      {for (final r in await db.query('track_loudness', columns: ['track_id'])) r['track_id'] as String};

  Future<void> setLoudness(String trackId, double lufs, double peak) => db.insert(
      'track_loudness', {'track_id': trackId, 'lufs': lufs, 'peak': peak, 'at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.replace);

  // ---------- lookup misses ----------
  Future<Set<String>> lookupMisses(String kind) async {
    final rows = await db.query('lookup_misses', columns: ['track_id'], where: 'kind = ?', whereArgs: [kind]);
    return {for (final r in rows) r['track_id'] as String};
  }

  /// Remembers (or forgets) that [kind] found nothing for the song.
  Future<void> setLookupMiss(String kind, String trackId, bool missed) => missed
      ? db.insert('lookup_misses', {'kind': kind, 'track_id': trackId, 'at': DateTime.now().millisecondsSinceEpoch},
          conflictAlgorithm: ConflictAlgorithm.replace)
      : db.delete('lookup_misses', where: 'kind = ? AND track_id = ?', whereArgs: [kind, trackId]);

  // ---------- settings ----------
  Future<Map<String, String>> allSettings() async {
    final rows = await db.query('settings');
    return {for (final r in rows) r['key'] as String: (r['value'] as String?) ?? ''};
  }

  Future<void> setSetting(String key, String value) =>
      db.insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  // ---------- tracks ----------
  Future<void> upsertTracks(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    final batch = db.batch();
    for (final t in tracks) {
      batch.insert('tracks', t.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    _notify();
  }

  Future<Set<String>> trackIds() async {
    final rows = await db.query('tracks', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<List<Track>> tracks({String orderBy = 'title COLLATE NOCASE'}) async {
    final rows = await db.query('tracks', where: "source NOT IN ('url', 'podcast', 'preview', 'missing')", orderBy: orderBy);
    return rows.map(Track.fromMap).toList();
  }

  /// Random library songs (not streams/podcasts), skipping [exclude].
  Future<List<Track>> randomTracks(int count, {Set<String> exclude = const {}}) async {
    final rows = await db.query('tracks',
        where: "source NOT IN ('url', 'podcast', 'preview', 'missing')", orderBy: 'RANDOM()', limit: count + exclude.length);
    return rows.map(Track.fromMap).where((t) => !exclude.contains(t.id) && t.fileExists).take(count).toList();
  }

  Future<Track?> track(String id) async {
    final rows = await db.query('tracks', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Track.fromMap(rows.first);
  }

  Future<List<Track>> tracksByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final rows = await db.query('tracks', where: 'id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids);
    final byId = {for (final r in rows) r['id'] as String: Track.fromMap(r)};
    return [for (final id in ids) if (byId[id] != null) byId[id]!];
  }

  /// Saves edited details (編輯資訊) of a song already in the library.
  Future<void> updateTrackInfo(Track t) => exclusive(() async {
    final before = await track(t.id);
    await db.update('tracks', {'title': t.title, 'artist': t.artist, 'album': t.album, 'art': t.art}, where: 'id = ?', whereArgs: [t.id]);
    if (before != null && (before.title != t.title || before.artist != t.artist || before.album != t.album || before.art != t.art)) {
      await syncHooks?.trackEdited(before, t);
    }
    _notify();
  });

  /// Songs whose files moved (old path → new path): the song keeps its
  /// playlists, like, play counts, listening log and download record.
  Future<void> moveTrackPaths(Map<String, String> moved) async {
    if (moved.isEmpty) return;
    await db.transaction((txn) async {
      for (final e in moved.entries) {
        if (e.key == e.value) continue;
        await txn.update('tracks', {'id': e.value, 'uri': e.value}, where: 'id = ?', whereArgs: [e.key]);
        for (final table in ['playlist_tracks', 'history', 'listening_log', 'track_edits']) {
          await txn.update(table, {'track_id': e.value}, where: 'track_id = ?', whereArgs: [e.key]);
        }
        for (final table in ['favorites', 'plays']) {
          await txn.update(table, {'track_id': e.value}, where: 'track_id = ?', whereArgs: [e.key], conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await txn.update('download_history', {'path': e.value}, where: 'path = ?', whereArgs: [e.key]);
        await txn.update('track_loudness', {'track_id': e.value}, where: 'track_id = ?', whereArgs: [e.key], conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    _notify();
  }

  /// Songs whose files were moved and then added again as new songs (old id
  /// → new id, 1.20.15): the new entry goes, and the old one moves to its
  /// path, keeping its playlists, like, play counts, edits and download
  /// record (play counts of both add up).
  Future<void> mergeMovedTracks(Map<String, String> moved) async {
    if (moved.isEmpty) return;
    await db.transaction((txn) async {
      for (final e in moved.entries) {
        final (from, to) = (e.key, e.value);
        if (from == to) continue;
        // Already merged (or gone): nothing to move, and the new song stays.
        if ((await txn.query('tracks', columns: ['id'], where: 'id = ?', whereArgs: [from])).isEmpty) continue;
        await txn.delete('tracks', where: 'id = ?', whereArgs: [to]);
        // Edits: the old song's (its first name) win.
        if ((await txn.query('track_edits', where: 'track_id = ?', whereArgs: [from])).isNotEmpty) {
          await txn.delete('track_edits', where: 'track_id = ?', whereArgs: [to]);
        }
        final a = (await txn.query('plays', where: 'track_id = ?', whereArgs: [from])).firstOrNull;
        final b = (await txn.query('plays', where: 'track_id = ?', whereArgs: [to])).firstOrNull;
        if (a != null && b != null) {
          int n(Object? v) => (v as int?) ?? 0;
          await txn.update('plays', {'count': n(a['count']) + n(b['count']), 'last_played': max(n(a['last_played']), n(b['last_played']))},
              where: 'track_id = ?', whereArgs: [to]);
          await txn.delete('plays', where: 'track_id = ?', whereArgs: [from]);
        }
        await txn.update('tracks', {'id': to, 'uri': to}, where: 'id = ?', whereArgs: [from]);
        for (final table in ['playlist_tracks', 'history', 'listening_log', 'track_edits']) {
          await txn.update(table, {'track_id': to}, where: 'track_id = ?', whereArgs: [from]);
        }
        for (final table in ['favorites', 'plays']) {
          await txn.update(table, {'track_id': to}, where: 'track_id = ?', whereArgs: [from], conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await txn.update('download_history', {'path': to}, where: 'path = ?', whereArgs: [from]);
        await txn.update('track_loudness', {'track_id': to}, where: 'track_id = ?', whereArgs: [from], conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.delete('track_loudness', where: 'track_id = ?', whereArgs: [from]);
      }
    });
    _notify();
  }

  /// 刪除檔案 (1.20.0): the songs leave every playlist and the likes as the
  /// user's own action, so synced devices take them out of their lists too
  /// (their files stay). Folder removal and hiding don't do this.
  Future<void> takeOutOfLists(Iterable<String> ids) => exclusive(() async {
    final gone = ids.toSet();
    if (gone.isEmpty) return;
    final marks = List.filled(gone.length, '?').join(',');
    final lists = {for (final r in await db.query('playlist_tracks', columns: ['playlist_id'], where: 'track_id IN ($marks)', whereArgs: gone.toList())) r['playlist_id'] as int};
    for (final id in lists) {
      final rows = await playlistRows(id);
      await _rewritePlaylist(id, [for (final r in rows) if (!gone.contains(r.$1)) r]);
    }
    for (final t in await tracksByIds(gone.toList())) {
      if ((await db.query('favorites', where: 'track_id = ?', whereArgs: [t.id])).isNotEmpty) await setFavorite(t, false);
    }
  });

  Future<void> deleteTracks(Iterable<String> ids) => exclusive(() async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final marks = List.filled(list.length, '?').join(',');
    final gone = [for (final r in await db.query('tracks', columns: ['title', 'artist'], where: 'id IN ($marks)', whereArgs: list)) (r['title'] as String, (r['artist'] as String?) ?? '')];
    await db.delete('tracks', where: 'id IN ($marks)', whereArgs: list);
    await db.delete('playlist_tracks', where: 'track_id IN ($marks)', whereArgs: list);
    await db.delete('favorites', where: 'track_id IN ($marks)', whereArgs: list);
    await db.delete('track_edits', where: 'track_id IN ($marks)', whereArgs: list);
    // Songs leaving this device's library isn't a playlist action: synced
    // playlists keep them (greyed), and sync doesn't fetch them back.
    await syncHooks?.songsRemoved(gone);
    _notify();
  });


  /// Where removing these songs from the library takes them out of: the
  /// playlists holding them (name → rows), how many are liked, and the albums
  /// and artists left with no other song.
  Future<RemovalImpact> removalImpact(List<String> ids) async {
    final set = ids.toSet();
    final playlists = <String, int>{};
    var favorites = 0;
    final list = set.toList();
    for (var i = 0; i < list.length; i += 500) {
      final chunk = list.sublist(i, (i + 500).clamp(0, list.length));
      final marks = List.filled(chunk.length, '?').join(',');
      final rows = await db.rawQuery(
          'SELECT p.name AS name, COUNT(*) AS c FROM playlist_tracks pt JOIN playlists p ON p.id = pt.playlist_id '
          'WHERE pt.track_id IN ($marks) GROUP BY p.id ORDER BY p.name COLLATE NOCASE',
          chunk);
      for (final r in rows) {
        playlists.update(r['name'] as String, (v) => v + (r['c'] as int), ifAbsent: () => r['c'] as int);
      }
      final f = await db.rawQuery('SELECT COUNT(*) AS c FROM favorites WHERE track_id IN ($marks)', chunk);
      favorites += f.first['c'] as int;
    }
    final all = await tracks();
    final removed = all.where((t) => set.contains(t.id));
    final kept = all.where((t) => !set.contains(t.id));
    final keptAlbums = kept.map((t) => t.album).toSet();
    final dir = ArtistDirectory(all.map((t) => t.artist));
    final keptArtists = {for (final t in kept) dir.primaryKey(t.artist)};
    return RemovalImpact(
      playlists: playlists,
      favorites: favorites,
      emptyAlbums: removed.map((t) => t.album).toSet().where((a) => !keptAlbums.contains(a) && a != '未知專輯').toList(),
      emptyArtists: [
        for (final e in {for (final t in removed) if (dir.primary(t.artist) != null) dir.keyOf(dir.primary(t.artist)!): dir.primary(t.artist)!}.entries)
          if (!keptArtists.contains(e.key)) e.value,
      ],
    );
  }

  Future<List<Track>> search(String q) async {
    final like = '%$q%';
    final rows = await db.query('tracks',
        where: "source NOT IN ('url', 'podcast', 'preview', 'missing') AND (title LIKE ? OR artist LIKE ? OR album LIKE ?)",
        whereArgs: [like, like, like],
        orderBy: 'title COLLATE NOCASE',
        limit: 200);
    return rows.map(Track.fromMap).toList();
  }

  Future<List<Album>> albums() async {
    final rows = await db.rawQuery('''SELECT album, MAX(artist) AS artist, MAX(art) AS art, COUNT(*) AS c, MAX(added_at) AS a
      FROM tracks WHERE source NOT IN ('url', 'podcast', 'preview', 'missing') GROUP BY album ORDER BY album COLLATE NOCASE''');
    return rows
        .map((r) => Album(r['album'] as String? ?? '未知專輯', r['artist'] as String? ?? '', r['art'] as String?, r['c'] as int, (r['a'] as int?) ?? 0))
        .toList();
  }

  Future<List<Album>> recentAlbums({int limit = 12}) async {
    final rows = await db.rawQuery('''SELECT album, MAX(artist) AS artist, MAX(art) AS art, COUNT(*) AS c, MAX(added_at) AS a
      FROM tracks WHERE source NOT IN ('url', 'podcast', 'preview', 'missing') GROUP BY album ORDER BY a DESC LIMIT ?''', [limit]);
    return rows.map((r) => Album(r['album'] as String? ?? '未知專輯', r['artist'] as String? ?? '', r['art'] as String?, r['c'] as int)).toList();
  }

  /// One entry per artist, by the first artist credited: 「YOASOBI, Ayase」
  /// counts for YOASOBI only; spellings are merged (see ArtistDirectory).
  Future<List<Artist>> artists() async {
    final rows = await db.rawQuery('''SELECT artist, art, added_at FROM tracks
      WHERE source NOT IN ('url', 'podcast', 'preview', 'missing')''');
    final dir = ArtistDirectory(rows.map((r) => r['artist'] as String? ?? ''));
    final byKey = <String, (String, String?, int, int)>{};
    for (final r in rows) {
      final name = dir.primary(r['artist'] as String? ?? '') ?? '未知演出者';
      final k = name == '未知演出者' ? '' : dir.keyOf(name);
      final (n, art, count, added) = byKey[k] ?? (name, null, 0, 0);
      byKey[k] = (n, art ?? r['art'] as String?, count + 1, max(added, (r['added_at'] as int?) ?? 0));
    }
    return [for (final v in byKey.values) Artist(v.$1, v.$2, v.$3, v.$4)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }


  /// Tracks stored under [folder] (path prefix match; avoids LIKE wildcards in paths).
  Future<List<Track>> folderTracks(String folder) async {
    final prefix = _folderPrefix(folder);
    final rows = await db.query('tracks',
        where: "source NOT IN ('url', 'podcast', 'preview', 'missing') AND substr(uri, 1, ?) = ?",
        whereArgs: [prefix.length, prefix],
        orderBy: 'title COLLATE NOCASE');
    return rows.map(Track.fromMap).toList();
  }

  Future<int> folderTrackCount(String folder) async {
    final prefix = _folderPrefix(folder);
    final r = await db.rawQuery(
        "SELECT COUNT(*) AS c FROM tracks WHERE source NOT IN ('url', 'podcast', 'preview', 'missing') AND substr(uri, 1, ?) = ?",
        [prefix.length, prefix]);
    return r.first['c'] as int;
  }

  static String _folderPrefix(String folder) {
    final sep = Platform.isWindows ? r'\' : '/';
    return folder.endsWith(sep) ? folder : '$folder$sep';
  }

  Future<List<Track>> albumTracks(String album) async {
    final rows = await db.query('tracks', where: 'album = ?', whereArgs: [album], orderBy: 'track_no, title COLLATE NOCASE');
    return rows.map(Track.fromMap).toList();
  }

  /// The songs listed under [artist]: those crediting it first (any spelling).
  Future<List<Track>> artistTracks(String artist) async {
    final rows = await db.query('tracks',
        where: "source NOT IN ('url', 'podcast', 'preview', 'missing')", orderBy: 'album COLLATE NOCASE, track_no, title COLLATE NOCASE');
    final all = rows.map(Track.fromMap).toList();
    final dir = ArtistDirectory(all.map((t) => t.artist));
    if (artist == '未知演出者') return [for (final t in all) if (dir.primary(t.artist) == null) t];
    final key = dir.keyOf(artist);
    return [for (final t in all) if (dir.primaryKey(t.artist) == key) t];
  }


  // ---------- favorites ----------
  Future<Set<String>> favoriteIds() async {
    final rows = await db.query('favorites', columns: ['track_id']);
    return rows.map((r) => r['track_id'] as String).toSet();
  }

  Future<List<Track>> favorites() async {
    final rows = await db.rawQuery('SELECT t.* FROM favorites f JOIN tracks t ON t.id = f.track_id ORDER BY f.added_at DESC');
    return rows.map(Track.fromMap).toList();
  }

  Future<void> setFavorite(Track t, bool fav) => exclusive(() async {
    if (fav) {
      await db.insert('tracks', t.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      await db.insert('favorites', {'track_id': t.id, 'added_at': DateTime.now().millisecondsSinceEpoch},
          conflictAlgorithm: ConflictAlgorithm.replace);
    } else {
      await db.delete('favorites', where: 'track_id = ?', whereArgs: [t.id]);
    }
    await syncHooks?.likesEdited();
    _notify();
  });

  // ---------- history ----------
  Future<void> addHistory(Track t) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('tracks', t.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.insert('history', {'track_id': t.id, 'played_at': now});
    // No UPSERT: older Android versions ship SQLite without it.
    await db.rawInsert('INSERT OR IGNORE INTO plays(track_id, count, last_played) VALUES(?, 0, ?)', [t.id, now]);
    await db.rawUpdate('UPDATE plays SET count = count + 1, last_played = ? WHERE track_id = ?', [now, t.id]);
    _notify();
  }

  // ---------- smart playlists ----------
  static const _music = "t.source NOT IN ('url', 'podcast', 'preview', 'missing')";

  Future<List<Track>> smartTracks(SmartList kind, {int limit = 100}) async {
    final monthAgo = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final rows = switch (kind) {
      SmartList.mostPlayed => await db.rawQuery(
          'SELECT t.* FROM plays pl JOIN tracks t ON t.id = pl.track_id WHERE $_music ORDER BY pl.count DESC, pl.last_played DESC LIMIT ?',
          [limit]),
      SmartList.recentlyAdded => await db.rawQuery('SELECT t.* FROM tracks t WHERE $_music ORDER BY t.added_at DESC LIMIT ?', [limit]),
      SmartList.notPlayedLately => await db.rawQuery(
          'SELECT t.* FROM plays pl JOIN tracks t ON t.id = pl.track_id WHERE $_music AND pl.last_played < ? ORDER BY pl.last_played LIMIT ?',
          [monthAgo, limit]),
      SmartList.neverPlayed => await db.rawQuery(
          'SELECT t.* FROM tracks t LEFT JOIN plays pl ON pl.track_id = t.id WHERE $_music AND pl.track_id IS NULL ORDER BY t.added_at DESC LIMIT ?',
          [limit]),
    };
    return rows.map(Track.fromMap).toList();
  }

  /// track id → times played.
  Future<Map<String, int>> playCounts() async {
    final rows = await db.query('plays', columns: ['track_id', 'count']);
    return {for (final r in rows) r['track_id'] as String: r['count'] as int};
  }

  /// Ids of the songs really listened to: 30 seconds in one play, or 90% of a
  /// shorter song. A song skipped straight away stays unheard.
  Future<Set<String>> heardTracks() async {
    final rows = await db.rawQuery('SELECT DISTINCT l.track_id AS id FROM listening_log l LEFT JOIN tracks t ON t.id = l.track_id '
        'WHERE l.listened_ms >= MIN(30000, COALESCE(NULLIF(t.duration_ms, 0) * 9 / 10, 30000))');
    return {for (final r in rows) r['id'] as String};
  }

  // ---------- clearing play data ----------
  /// Removes the chosen kinds of play data; songs, playlists and likes stay.
  Future<void> clearPlayData(Set<PlayData> kinds) async {
    await db.transaction((txn) async {
      for (final k in kinds) {
        await txn.delete(switch (k) {
          PlayData.listening => 'listening_log',
          PlayData.playCounts => 'plays',
          PlayData.recent => 'history',
          PlayData.podcastProgress => 'podcast_progress',
        });
      }
    });
    _notify();
  }

  // ---------- listening log ----------
  /// Starts a log entry for a play; returns its id for [updateListening].
  Future<int> startListening(Track t, DateTime at) => db.insert('listening_log', {
        'track_id': t.id,
        'played_at': at.millisecondsSinceEpoch,
        'listened_ms': 0,
        'source': t.source,
        'parts': '{}',
      });

  /// 接續播放 (1.20.9): carries on the play that began at [began] on
  /// another device. Its entry here (sent over by sync, or this device's own
  /// when coming back) is used and becomes this device's, so the time heard
  /// here is sent on; else one is made with that start. Returns the entry,
  /// the time heard so far, and whether it was new here.
  Future<(int, int, bool)> continueListening(Track t, int began, int heard, {Map<String, int>? parts}) async {
    final me = (await allSettings())['sync_device_id'];
    // [parts] (1.23.0): what each of the others heard of it.
    final theirs = parts == null ? null : ({...parts}..remove(me));
    final rows = await db.query('listening_log', where: 'played_at = ?', whereArgs: [began], limit: 1);
    if (rows.isNotEmpty) {
      final row = rows.first;
      final id = row['id'] as int;
      var ms = row['listened_ms'] as int;
      final origin = row['origin'] as String?;
      final change = <String, Object?>{'origin': null, 'remote_id': null};
      if (row['parts'] == null && origin == null) {
        ms = max(ms, heard);
      } else {
        final known = row['parts'] == null ? {origin!: ms} : partsFrom(row['parts']);
        // All of another device's play is theirs: no share of this one's yet.
        var here = origin == null ? ms - partsTotal(known) : 0;
        here += known.remove(me) ?? 0;
        if (theirs != null) {
          theirs.forEach((device, v) => known[device] = max(known[device] ?? 0, v));
        } else {
          // Only a total: what it has beyond this is of whoever's play it is.
          final more = heard - max<int>(0, here) - partsTotal(known);
          if (more > 0) {
            if (origin == null) {
              here += more;
            } else {
              known[origin] = (known[origin] ?? 0) + more;
            }
          }
        }
        ms = max(0, here) + partsTotal(known);
        change['parts'] = jsonEncode(known);
      }
      change['listened_ms'] = ms;
      await db.update('listening_log', change, where: 'id = ?', whereArgs: [id]);
      return (id, ms, false);
    }
    final ms = parts == null ? heard : partsTotal(parts);
    final id = await db.insert('listening_log', {
      'track_id': t.id,
      'played_at': began,
      'listened_ms': ms,
      'source': t.source,
      'parts': theirs == null ? null : jsonEncode(theirs),
    });
    return (id, ms, true);
  }

  /// [ms] more heard here of a play.
  Future<void> addListened(int id, int ms) =>
      db.rawUpdate('UPDATE listening_log SET listened_ms = listened_ms + ? WHERE id = ?', [ms, id]);

  Future<void> updateListening(int id, Duration listened) =>
      db.update('listening_log', {'listened_ms': listened.inMilliseconds}, where: 'id = ?', whereArgs: [id]);

  /// Plays from [from] (inclusive) to [to] (exclusive), oldest first.
  Future<List<ListeningEntry>> listening(DateTime from, DateTime to) async {
    final rows = await db.query('listening_log',
        where: 'played_at >= ? AND played_at < ?', whereArgs: [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch], orderBy: 'played_at');
    return [
      for (final r in rows)
        ListeningEntry(
          trackId: r['track_id'] as String,
          playedAt: DateTime.fromMillisecondsSinceEpoch(r['played_at'] as int),
          listened: Duration(milliseconds: r['listened_ms'] as int),
          source: r['source'] as String?,
          estimated: r['estimated'] == 1,
        ),
    ];
  }

  /// Songs only played on another device (sync): id → a stand-in song.
  Future<Map<String, Track>> remoteSongs() async => {
        for (final r in await db.query('remote_songs'))
          r['id'] as String: Track(
            id: r['id'] as String,
            uri: '',
            title: r['title'] as String,
            artist: (r['artist'] as String?) ?? '未知演出者',
            album: (r['album'] as String?) ?? '未知專輯',
            durationMs: r['duration_ms'] as int?,
            source: TrackSource.missing,
            addedAt: 0,
          ),
      };

  // ---------- podcast progress ----------
  /// [notify] refreshes the episode lists; the periodic saves while playing
  /// skip it so the whole UI isn't rebuilt every few seconds.
  Future<void> savePodcastProgress(String uri, Duration position, Duration? duration, {bool finished = false, bool notify = true}) async {
    await db.insert(
      'podcast_progress',
      {
        'uri': uri,
        'position_ms': position.inMilliseconds,
        'duration_ms': duration?.inMilliseconds,
        'finished': finished ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (notify) _notify();
  }

  /// uri → (position, finished) for podcast episodes started before.
  Future<Map<String, ({Duration position, Duration? duration, bool finished})>> podcastProgress() async {
    final rows = await db.query('podcast_progress');
    return {
      for (final r in rows)
        r['uri'] as String: (
          position: Duration(milliseconds: (r['position_ms'] as int?) ?? 0),
          duration: r['duration_ms'] == null ? null : Duration(milliseconds: r['duration_ms'] as int),
          finished: r['finished'] == 1,
        ),
    };
  }

  /// 標記為未聽 (1.26.0): kept as a row from the start, so the mark goes to
  /// the other devices too (a row taken away came back with the next sync).
  Future<void> markPodcastUnheard(Iterable<String> uris) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (final uri in uris) {
      batch.insert('podcast_progress', {'uri': uri, 'position_ms': 0, 'duration_ms': null, 'finished': 0, 'updated_at': now},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    _notify();
  }

  /// 標記為已聽, for several episodes at once.
  Future<void> markPodcastHeard(Iterable<Track> episodes) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (final e in episodes) {
      batch.insert('podcast_progress', {'uri': e.uri, 'position_ms': 0, 'duration_ms': e.duration?.inMilliseconds, 'finished': 1, 'updated_at': now},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    _notify();
  }

  Future<void> clearPodcastProgress(String uri) async {
    await db.delete('podcast_progress', where: 'uri = ?', whereArgs: [uri]);
    _notify();
  }

  Future<List<Track>> recentlyPlayed({int limit = 20}) async {
    final rows = await db.rawQuery('''SELECT t.*, MAX(h.played_at) AS p FROM history h JOIN tracks t ON t.id = h.track_id
      GROUP BY h.track_id ORDER BY p DESC LIMIT ?''', [limit]);
    return rows.map(Track.fromMap).toList();
  }

  // ---------- playlists ----------
  /// All playlists, or only those in [folder] / outside any folder ([topLevel]).
  Future<List<Playlist>> playlists({int? folder, bool topLevel = false}) async {
    final where = folder != null ? 'WHERE p.folder_id = ?' : (topLevel ? 'WHERE p.folder_id IS NULL' : '');
    // Placeholders for songs not on the device count apart (「缺 N 首」).
    final rows = await db.rawQuery('''SELECT p.id, p.name, p.cover, p.folder_id, p.sort,
      COUNT(CASE WHEN t0.source IS NULL OR t0.source != 'missing' THEN pt.track_id END) AS c,
      COUNT(CASE WHEN t0.source = 'missing' THEN 1 END) AS m,
      COUNT(CASE WHEN t0.source = 'podcast' THEN 1 END) AS e,
      (SELECT t.art FROM playlist_tracks x JOIN tracks t ON t.id = x.track_id WHERE x.playlist_id = p.id AND t.art IS NOT NULL ORDER BY x.position LIMIT 1) AS art
      FROM playlists p LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id LEFT JOIN tracks t0 ON t0.id = pt.track_id
      $where GROUP BY p.id ORDER BY p.created_at DESC''',
        [if (folder != null) folder]);
    return rows
        .map((r) => Playlist(
              r['id'] as int,
              r['name'] as String,
              r['c'] as int,
              (r['cover'] as String?) ?? r['art'] as String?,
              cover: r['cover'] as String?,
              folderId: r['folder_id'] as int?,
              missing: (r['m'] as int?) ?? 0,
              sort: r['sort'] as String?,
              episodes: (r['e'] as int?) ?? 0,
            ))
        .toList();
  }

  /// 1.27.3: how many of the liked are podcast episodes.
  Future<int> favoriteEpisodeCount() async {
    final r = await db.rawQuery("SELECT COUNT(*) AS c FROM favorites f JOIN tracks t ON t.id = f.track_id WHERE t.source = 'podcast'");
    return (r.first['c'] as int?) ?? 0;
  }

  Future<void> setPlaylistCover(int id, String? cover) async {
    await db.update('playlists', {'cover': cover}, where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  /// Only how the list is shown here: never synced.
  Future<void> setPlaylistSort(int id, String sort) async {
    await db.update('playlists', {'sort': sort}, where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  Future<void> setPlaylistFolder(int id, int? folderId) async {
    await db.update('playlists', {'folder_id': folderId}, where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  // ---------- download history ----------
  Future<void> recordDownload(String source, String path) async {
    await db.insert('download_history', {'source': source, 'path': path, 'created_at': DateTime.now().millisecondsSinceEpoch},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> downloadedPath(String source) async {
    final rows = await db.query('download_history', where: 'source = ?', whereArgs: [source], limit: 1);
    return rows.isEmpty ? null : rows.first['path'] as String;
  }

  // ---------- playlist folders ----------
  Future<List<PlaylistFolder>> folders() async {
    final rows = await db.query('playlist_folders', orderBy: 'created_at DESC');
    final all = await playlists();
    return [
      for (final r in rows)
        () {
          final inside = all.where((p) => p.folderId == r['id']).toList();
          return PlaylistFolder(r['id'] as int, r['name'] as String, inside.length,
              [for (final p in inside) if (p.art != null) p.art!].take(4).toList());
        }(),
    ];
  }

  Future<int> createFolder(String name) async {
    final id = await db.insert('playlist_folders', {'name': name, 'created_at': DateTime.now().millisecondsSinceEpoch});
    _notify();
    return id;
  }

  Future<void> renameFolder(int id, String name) async {
    await db.update('playlist_folders', {'name': name}, where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  /// Deletes the folder only; its playlists move back to the top level.
  Future<void> deleteFolder(int id) async {
    await db.update('playlists', {'folder_id': null}, where: 'folder_id = ?', whereArgs: [id]);
    await db.delete('playlist_folders', where: 'id = ?', whereArgs: [id]);
    _notify();
  }

  Future<int> createPlaylist(String name) async {
    final id = await db.insert('playlists', {'name': name, 'created_at': DateTime.now().millisecondsSinceEpoch});
    _notify();
    return id;
  }

  Future<void> renamePlaylist(int id, String name) => exclusive(() async {
    await db.update('playlists', {'name': name}, where: 'id = ?', whereArgs: [id]);
    await syncHooks?.playlistEdited(id);
    _notify();
  });

  Future<void> deletePlaylist(int id) => exclusive(() async {
    final row = await db.query('playlists', columns: ['uid', 'synced'], where: 'id = ?', whereArgs: [id]);
    await db.delete('playlists', where: 'id = ?', whereArgs: [id]);
    await db.delete('playlist_tracks', where: 'playlist_id = ?', whereArgs: [id]);
    if (row.isNotEmpty && row.first['synced'] == 1) await syncHooks?.playlistDeleted(row.first['uid'] as String?);
    _notify();
  });

  /// A playlist's rows in order: (song id, entry id or null).
  Future<List<(String, String?)>> playlistRows(int id) async {
    final rows = await db.query('playlist_tracks', columns: ['track_id', 'item_id'], where: 'playlist_id = ?', whereArgs: [id], orderBy: 'position');
    return [for (final r in rows) (r['track_id'] as String, r['item_id'] as String?)];
  }

  /// Sync: the playlist becomes exactly [rows] (song id, entry id). Not a
  /// user action, so not reported to [syncHooks].
  Future<void> setPlaylistRows(int id, List<(String, String?)> rows) async {
    await db.transaction((txn) async {
      await txn.delete('playlist_tracks', where: 'playlist_id = ?', whereArgs: [id]);
      for (var i = 0; i < rows.length; i++) {
        await txn.insert('playlist_tracks', {'playlist_id': id, 'track_id': rows[i].$1, 'item_id': rows[i].$2, 'position': i});
      }
    });
    _notify();
  }

  Future<List<Track>> playlistTracks(int id) async {
    final rows = await db.rawQuery(
        'SELECT t.* FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id WHERE pt.playlist_id = ? ORDER BY pt.position',
        [id]);
    return rows.map(Track.fromMap).toList();
  }

  /// Appends songs that aren't in the playlist yet (each song appears once),
  /// or all of them with [allowDuplicates]. Returns how many were added.
  Future<int> addToPlaylist(int id, List<Track> tracks, {bool allowDuplicates = false}) => exclusive(() async {
    final r = await db.rawQuery('SELECT COALESCE(MAX(position), -1) AS m FROM playlist_tracks WHERE playlist_id = ?', [id]);
    var pos = (r.first['m'] as int) + 1;
    final have = await _playlistTrackIds(id);
    final batch = db.batch();
    var added = 0;
    for (final t in tracks) {
      if (!have.add(t.id) && !allowDuplicates) continue;
      batch.insert('tracks', t.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      batch.insert('playlist_tracks', {'playlist_id': id, 'track_id': t.id, 'position': pos++});
      added++;
    }
    await batch.commit(noResult: true);
    if (added > 0) await syncHooks?.playlistEdited(id);
    _notify();
    return added;
  });

  Future<Set<String>> _playlistTrackIds(int id) async {
    final rows = await db.query('playlist_tracks', columns: ['track_id'], where: 'playlist_id = ?', whereArgs: [id]);
    return {for (final r in rows) r['track_id'] as String};
  }

  /// Removes repeated songs from a playlist, keeping each song's first
  /// occurrence and the order. Returns how many rows were removed.
  Future<int> removePlaylistDuplicates(int id) async {
    final tracks = await playlistTracks(id);
    final unique = withoutDuplicates(tracks).map((t) => t.id).toSet();
    final rows = await playlistRows(id);
    final seen = <String>{};
    final kept = [for (final r in rows) if (unique.contains(r.$1) && seen.add(r.$1)) r];
    final removed = rows.length - kept.length;
    if (removed > 0) await _rewritePlaylist(id, kept);
    return removed;
  }

  Future<void> removeFromPlaylist(int id, int index) async {
    final rows = await playlistRows(id);
    if (index < 0 || index >= rows.length) return;
    rows.removeAt(index);
    await _rewritePlaylist(id, rows);
  }

  /// Position after the last song of a playlist.
  Future<int> nextPlaylistPosition(int id) async {
    final r = await db.rawQuery('SELECT COALESCE(MAX(position), -1) AS m FROM playlist_tracks WHERE playlist_id = ?', [id]);
    return (r.first['m'] as int) + 1;
  }

  /// Puts a song at a given position (gaps are fine: the list is ordered by
  /// position), so songs downloaded in parallel keep the source order.
  /// Does nothing if the song is already in the playlist; returns whether it
  /// was added.
  Future<bool> addToPlaylistAt(int id, Track track, int position) => exclusive(() async {
    final have = await db.query('playlist_tracks',
        columns: ['track_id'], where: 'playlist_id = ? AND track_id = ?', whereArgs: [id, track.id], limit: 1);
    if (have.isNotEmpty) return false;
    await db.insert('tracks', track.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.insert('playlist_tracks', {'playlist_id': id, 'track_id': track.id, 'position': position});
    await syncHooks?.playlistEdited(id);
    _notify();
    return true;
  });

  /// Ids of the playlists [trackId] is in.
  Future<Set<int>> playlistsWith(String trackId) async {
    final rows = await db.query('playlist_tracks', columns: ['playlist_id'], where: 'track_id = ?', whereArgs: [trackId]);
    return {for (final r in rows) r['playlist_id'] as int};
  }

  /// Takes [trackIds] out of playlist [id] (every time each is there).
  Future<void> removeTracksFromPlaylist(int id, Set<String> trackIds) async {
    final rows = await playlistRows(id);
    final at = [for (var i = 0; i < rows.length; i++) if (trackIds.contains(rows[i].$1)) i];
    if (at.isNotEmpty) await removeFromPlaylistAt(id, at);
  }

  /// For each playlist holding any of [trackIds]: which of them it holds.
  Future<Map<int, Set<String>>> playlistMembers(Set<String> trackIds) async {
    final out = <int, Set<String>>{};
    final list = trackIds.toList();
    for (var i = 0; i < list.length; i += 500) {
      final chunk = list.sublist(i, min(i + 500, list.length));
      final rows = await db.query('playlist_tracks',
          columns: ['playlist_id', 'track_id'], where: 'track_id IN (${List.filled(chunk.length, '?').join(',')})', whereArgs: chunk);
      for (final r in rows) {
        out.putIfAbsent(r['playlist_id'] as int, () => {}).add(r['track_id'] as String);
      }
    }
    return out;
  }

  /// Removes several rows (by position) from a playlist at once.
  Future<void> removeFromPlaylistAt(int id, List<int> indexes) async {
    final rows = await playlistRows(id);
    final drop = indexes.toSet();
    await _rewritePlaylist(id, [for (var i = 0; i < rows.length; i++) if (!drop.contains(i)) rows[i]]);
  }

  /// The playlist becomes exactly [trackIds], in order (sync).
  Future<void> replacePlaylistTracks(int id, List<String> trackIds) async {
    await db.transaction((txn) async {
      await txn.delete('playlist_tracks', where: 'playlist_id = ?', whereArgs: [id]);
      for (var i = 0; i < trackIds.length; i++) {
        await txn.insert('playlist_tracks', {'playlist_id': id, 'track_id': trackIds[i], 'position': i});
      }
    });
    _notify();
  }

  Future<void> reorderPlaylist(int id, int oldIndex, int newIndex) async {
    final rows = await playlistRows(id);
    final t = rows.removeAt(oldIndex);
    rows.insert(newIndex.clamp(0, rows.length), t);
    await _rewritePlaylist(id, rows);
  }

  /// A user change to the rows (entry ids kept), reported to [syncHooks].
  Future<void> _rewritePlaylist(int id, List<(String, String?)> rows) => exclusive(() async {
    await db.transaction((txn) async {
      await txn.delete('playlist_tracks', where: 'playlist_id = ?', whereArgs: [id]);
      for (var i = 0; i < rows.length; i++) {
        await txn.insert('playlist_tracks', {'playlist_id': id, 'track_id': rows[i].$1, 'item_id': rows[i].$2, 'position': i});
      }
    });
    await syncHooks?.playlistEdited(id);
    _notify();
  });

  // ---------- podcasts ----------
  Future<List<Podcast>> podcasts() async {
    final rows = await db.query('podcasts', orderBy: 'added_at DESC');
    return rows
        .map((r) => Podcast(r['feed_url'] as String, r['title'] as String? ?? '', r['author'] as String? ?? '', r['image'] as String?))
        .toList();
  }

  // ---------- MVs (1.29.0) ----------

  /// Every song's MV entry (removed ones too), by song key.
  Future<Map<String, MvEntry>> mvs() async => {for (final r in await db.query('mvs')) '${r['key']}': MvEntry.fromRow(r)};

  Future<MvEntry?> mvOf(String key) async {
    final r = (await db.query('mvs', where: 'key = ?', whereArgs: [key], limit: 1)).firstOrNull;
    return r == null ? null : MvEntry.fromRow(r);
  }

  Future<void> putMv(MvEntry e, {bool notify = true}) async {
    await db.insert('mvs', e.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    if (notify) _notify();
  }

  // ---------- podcast downloads (1.25.0) ----------

  /// Episode address → its file here.
  Future<Map<String, String>> podcastDownloads() async =>
      {for (final r in await db.query('podcast_downloads')) '${r['uri']}': '${r['path']}'};

  Future<void> savePodcastDownload(String uri, String path, {String? feedUrl, String? title}) async {
    await db.insert('podcast_downloads', {'uri': uri, 'path': path, 'feed_url': feedUrl, 'title': title, 'at': DateTime.now().millisecondsSinceEpoch},
        conflictAlgorithm: ConflictAlgorithm.replace);
    _notify();
  }

  /// 1.27.3: an episode's show notes and its show's feed, as kept.
  Future<({String notes, String? feedUrl})?> episodeNotes(String uri) async {
    final r = (await db.query('episode_notes', where: 'uri = ?', whereArgs: [uri], limit: 1)).firstOrNull;
    return r == null ? null : (notes: '${r['notes']}', feedUrl: r['feed_url'] as String?);
  }

  Future<void> saveEpisodeNotes(String uri, String notes, {String? feedUrl}) =>
      db.insert('episode_notes', {'uri': uri, 'notes': notes, 'feed_url': feedUrl}, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The show an episode was downloaded from, if this device knows.
  Future<String?> episodeFeedUrl(String uri) async {
    final d = (await db.query('podcast_downloads', columns: ['feed_url'], where: 'uri = ?', whereArgs: [uri], limit: 1)).firstOrNull;
    return d?['feed_url'] as String? ?? (await episodeNotes(uri))?.feedUrl;
  }

  /// 1.27.0: the episodes in playlists, as tracks (a synced list brings
  /// them; this device downloads them).
  Future<List<Track>> podcastTracksInPlaylists() async {
    final rows = await db.rawQuery(
        "SELECT DISTINCT t.* FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id WHERE t.source = 'podcast'");
    return rows.map(Track.fromMap).toList();
  }

  /// 1.27.0: episodes in a playlist (kept by 聽完自動刪除).
  Future<Set<String>> podcastsInPlaylists() async {
    final rows = await db.rawQuery(
        "SELECT DISTINCT t.uri FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id WHERE t.source = 'podcast'");
    return {for (final r in rows) '${r['uri']}'};
  }

  Future<void> deletePodcastDownload(String uri) async {
    await db.delete('podcast_downloads', where: 'uri = ?', whereArgs: [uri]);
    _notify();
  }

  /// Unsubscribed podcasts and when (sync).
  Future<Map<String, int>> podcastsRemoved() async =>
      {for (final r in await db.query('podcast_removed')) '${r['feed_url']}': r['at'] as int};

  /// When each podcast was subscribed.
  Future<Map<String, int>> podcastsAdded() async =>
      {for (final r in await db.query('podcasts', columns: ['feed_url', 'added_at'])) '${r['feed_url']}': (r['added_at'] as int?) ?? 0};

  /// A podcast as another device has it (sync): subscribed at [at].
  Future<void> putPodcast(Podcast p, int at) async {
    await db.insert('podcasts', {'feed_url': p.feedUrl, 'title': p.title, 'author': p.author, 'image': p.image, 'added_at': at},
        conflictAlgorithm: ConflictAlgorithm.replace);
    await db.delete('podcast_removed', where: 'feed_url = ?', whereArgs: [p.feedUrl]);
    _notify();
  }

  /// Unsubscribed on another device at [at] (sync).
  Future<void> removePodcastAt(String feedUrl, int at) async {
    await db.delete('podcasts', where: 'feed_url = ?', whereArgs: [feedUrl]);
    await db.insert('podcast_removed', {'feed_url': feedUrl, 'at': at}, conflictAlgorithm: ConflictAlgorithm.replace);
    _notify();
  }

  /// Another device's progress of an episode (sync), as it was there at [at].
  Future<void> putPodcastProgress(String uri, int positionMs, int? durationMs, bool finished, int at) async {
    await db.insert(
      'podcast_progress',
      {'uri': uri, 'position_ms': positionMs, 'duration_ms': durationMs, 'finished': finished ? 1 : 0, 'updated_at': at},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notify();
  }

  /// Progress rows with their time (sync).
  Future<List<Map<String, Object?>>> podcastProgressRows() => db.query('podcast_progress');

  Future<void> savePodcast(Podcast p) async {
    await db.insert(
        'podcasts',
        {'feed_url': p.feedUrl, 'title': p.title, 'author': p.author, 'image': p.image, 'added_at': DateTime.now().millisecondsSinceEpoch},
        conflictAlgorithm: ConflictAlgorithm.replace);
    await db.delete('podcast_removed', where: 'feed_url = ?', whereArgs: [p.feedUrl]);
    _notify();
  }

  Future<void> deletePodcast(String feedUrl) async {
    await db.delete('podcasts', where: 'feed_url = ?', whereArgs: [feedUrl]);
    // Remembered: the other devices unsubscribe too (1.25.0).
    await db.insert('podcast_removed', {'feed_url': feedUrl, 'at': DateTime.now().millisecondsSinceEpoch}, conflictAlgorithm: ConflictAlgorithm.replace);
    _notify();
  }
}

/// [tracks] with each song kept only the first time it appears.
List<Track> withoutDuplicates(List<Track> tracks) {
  final seen = <String>{};
  return [for (final t in tracks) if (seen.add(t.id)) t];
}

/// See [AppDatabase.removalImpact].
class RemovalImpact {
  const RemovalImpact({this.playlists = const {}, this.favorites = 0, this.emptyAlbums = const [], this.emptyArtists = const []});
  final Map<String, int> playlists;
  final int favorites;
  final List<String> emptyAlbums;
  final List<String> emptyArtists;
}

/// Playlists made from the play counts; they update by themselves.
enum SmartList {
  mostPlayed('最常播放', '播放次數最多的歌'),
  recentlyAdded('最近加入', '最新加入音樂庫的歌'),
  notPlayedLately('很久沒聽', '超過 30 天沒播放的歌'),
  neverPlayed('從沒播過', '還沒播放過的歌');

  const SmartList(this.label, this.description);
  final String label;
  final String description;
}

/// One play in the listening log.
class ListeningEntry {
  const ListeningEntry({required this.trackId, required this.playedAt, required this.listened, this.source, this.estimated = false});
  final String trackId;
  final DateTime playedAt;
  final Duration listened;
  final String? source;

  /// From the history before v0.12.0: the song's length, not measured.
  final bool estimated;
}

/// What 清除播放資料 can remove.
enum PlayData {
  listening('收聽統計紀錄', '統計頁和年度回顧的資料'),
  playCounts('播放次數', '智慧播放清單「最常播放」「很久沒聽」「從沒播過」的依據'),
  recent('最近播放', '首頁和車上的「最近播放」'),
  podcastProgress('Podcast 收聽進度', '每一集聽到哪裡、是否已聽完');

  const PlayData(this.label, this.description);
  final String label;
  final String description;
}

/// What playlist sync wants to hear from the library (see AppDatabase.syncHooks).
abstract class SyncHooks {
  Future<void> playlistEdited(int playlistId);
  Future<void> playlistDeleted(String? uid);
  Future<void> likesEdited();
  /// (title, artist) of the songs that left this device's library.
  Future<void> songsRemoved(List<(String, String)> songs);
  /// The user changed a song's details (編輯資訊, 找封面, 找原文歌名…).
  Future<void> trackEdited(Track before, Track after);
}
