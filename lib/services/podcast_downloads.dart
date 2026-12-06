import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/models/track.dart';
import 'download_service.dart';
import 'network_check.dart';
import 'podcast_service.dart';
import 'song_matcher.dart' show foldText;

/// What an episode's download button shows.
enum EpisodeDownload { none, queued, running, done }

/// 1.25.0: podcast episodes kept on the device, as the episode's offline
/// copy (played from the file, never a song in the library), new episodes
/// downloaded by themselves, and the ones listened to removed a day later.
class PodcastDownloads {
  PodcastDownloads(this.db, this.downloads, {required this.dir, required this.fetch, DateTime Function()? clock, this.mayDownload})
      : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DownloadService downloads;

  /// The app's own folder for episodes (not scanned into the library).
  final Future<String> Function() dir;
  final Future<PodcastFeed> Function(String feedUrl) fetch;
  final DateTime Function() _clock;

  /// Phone: only over Wi-Fi (null: always).
  final Future<bool> Function()? mayDownload;

  /// Episode address → its file (kept in step with the library).
  Map<String, String> files = {};
  late final Future<void> ready = reload();

  static const autoDownloadKey = 'podcast_auto_download';
  static const autoDeleteKey = 'podcast_auto_delete';
  static const _seenKey = 'podcast_seen';
  static const _declinedKey = 'podcast_reclaim_declined';
  static const keepAfterListened = Duration(hours: 24);
  static const newPerShow = 3;

  Future<void> reload() async {
    try {
      files = await db.podcastDownloads();
    } catch (_) {}
  }

  /// The file to play for [uri], if it is here.
  String? fileFor(String uri) {
    final f = files[uri];
    return f != null && File(f).existsSync() ? f : null;
  }

  DownloadTask? _task(String uri) =>
      downloads.allTasks.where((t) => t.url == uri && t.saveTo != null && t.active).firstOrNull;

  EpisodeDownload stateOf(String uri) {
    if (fileFor(uri) != null) return EpisodeDownload.done;
    final t = _task(uri);
    if (t == null) return EpisodeDownload.none;
    return t.status == DownloadStatus.running ? EpisodeDownload.running : EpisodeDownload.queued;
  }

  /// 1.27.3: the show [episode] belongs to: where it was downloaded from,
  /// else a subscribed show of its name.
  Future<String?> feedUrlOf(Track episode) async {
    final known = await db.episodeFeedUrl(episode.uri);
    if (known != null) return known;
    for (final p in await db.podcasts()) {
      if (p.title == episode.artist) return p.feedUrl;
    }
    return null;
  }

  /// Shows read lately, so a batch of episodes reads its show once.
  final _feeds = <String, (DateTime, Future<PodcastFeed>)>{};

  Future<PodcastFeed> _feed(String url) {
    final had = _feeds[url];
    if (had != null && _clock().difference(had.$1) < const Duration(minutes: 10)) return had.$2;
    final f = fetch(url);
    _feeds[url] = (_clock(), f);
    f.then((_) {}, onError: (_) {
      _feeds.remove(url);
    });
    return f;
  }

  /// 1.27.3: [episode]'s show notes: as kept, else read from its show (and
  /// kept). Null when there are none, or no network and none kept.
  Future<String?> notesOf(Track episode) async {
    final kept = await db.episodeNotes(episode.uri);
    if (kept != null) return kept.notes;
    final url = await feedUrlOf(episode);
    if (url == null) return null;
    final feed = await _feed(url);
    final notes = feed.notes[episode.uri];
    if (notes == null || notes.isEmpty) return null;
    await db.saveEpisodeNotes(episode.uri, notes, feedUrl: url);
    return notes;
  }

  /// 0–1 while it downloads.
  double progressOf(String uri) => _task(uri)?.progress ?? 0;

  Future<String> _pathFor(String uri) async {
    var ext = p.extension(Uri.tryParse(uri)?.path ?? '').toLowerCase();
    if (ext.isEmpty || ext.length > 5) ext = '.mp3';
    return p.join(await dir(), '${sha1.convert(utf8.encode(uri)).toString().substring(0, 20)}$ext');
  }

  /// Downloads [episode] of [feedUrl] (nothing when it's already here or on
  /// its way: null).
  /// 1.27.2 [into]: picked in 下載至 (empty: 只下載); once saved the episode
  /// goes into the task's playlists then (so 「更改」 meanwhile counts).
  /// [intoName]: the first one's name, for the messages; [batch]: see
  /// [DownloadTask.batch].
  Future<DownloadTask?> download(Track episode, {String? feedUrl, List<int>? into, String? intoName, String? batch}) async {
    await ready;
    if (stateOf(episode.uri) != EpisodeDownload.none) return null;
    final target = await _pathFor(episode.uri);
    final task = downloads.add(episode.uri, kind: DownloadKind.direct, title: episode.title, art: episode.art);
    if (into != null) {
      task
        ..episode = episode
        ..batch = batch
        ..playlistId = into.firstOrNull
        ..playlistName = into.isEmpty ? null : intoName
        ..alsoInto.addAll(into.skip(1));
    }
    task
      ..saveTo = target
      ..onSaved = (path) async {
        await db.savePodcastDownload(episode.uri, path, feedUrl: feedUrl, title: episode.title);
        files[episode.uri] = path;
        // 1.27.3: its notes kept too, for reading offline.
        unawaited(notesOf(episode).then((_) {}, onError: (_) {}));
        for (final id in {if (task.playlistId != null) task.playlistId!, ...task.alsoInto}) {
          await db.addToPlaylist(id, [episode]);
        }
      };
    return task;
  }

  /// 1.26.0 全部下載: of [episodes], the ones not here nor on their way;
  /// with [unheardOnly], only those not finished ([finished] holds the
  /// finished ones' addresses).
  List<Track> missing(List<Track> episodes, {bool unheardOnly = false, Set<String> finished = const {}}) => [
        for (final e in episodes)
          if (stateOf(e.uri) == EpisodeDownload.none && !(unheardOnly && finished.contains(e.uri))) e
      ];

  /// Downloads all of [episodes] (those already here or on their way are
  /// left). Returns how many were started.
  /// [into], [intoName], [batch]: see [download]; [tasks] gets the ones started.
  Future<int> downloadAll(List<Track> episodes,
      {String? feedUrl, List<int>? into, String? intoName, String? batch, List<DownloadTask>? tasks}) async {
    await ready;
    var started = 0;
    for (final e in episodes) {
      if (stateOf(e.uri) != EpisodeDownload.none) continue;
      final t = await download(e, feedUrl: feedUrl, into: into, intoName: intoName, batch: batch);
      if (t != null) tasks?.add(t);
      started++;
    }
    return started;
  }

  /// Removes the downloads of [uris] (the episodes stay). Returns how many
  /// files went.
  Future<int> deleteAll(Iterable<String> uris) async {
    await ready;
    var gone = 0;
    for (final uri in uris.toList()) {
      if (!files.containsKey(uri)) continue;
      await delete(uri);
      gone++;
    }
    return gone;
  }

  Future<void> cancel(String uri) async {
    final t = _task(uri);
    if (t != null) await downloads.cancel(t);
  }

  /// The file goes, the episode stays (streamed again).
  Future<void> delete(String uri) async {
    await ready;
    final f = files.remove(uri);
    if (f != null) {
      try {
        await File(f).delete();
      } catch (_) {}
    }
    await db.deletePodcastDownload(uri);
  }

  /// 聽完自動刪除: episodes listened to more than [keepAfterListened] ago.
  Future<int> cleanUp() async {
    await ready;
    if ((await db.allSettings())[autoDeleteKey] == 'false') return 0;
    final before = _clock().subtract(keepAfterListened).millisecondsSinceEpoch;
    // 1.27.0: an episode in a playlist is kept (the list plays it offline).
    final listed = await db.podcastsInPlaylists();
    var gone = 0;
    for (final r in await db.podcastProgressRows()) {
      final uri = '${r['uri']}';
      if (r['finished'] != 1 || ((r['updated_at'] as int?) ?? 0) > before || !files.containsKey(uri) || listed.contains(uri)) continue;
      await delete(uri);
      gone++;
    }
    return gone;
  }

  /// 自動下載新集數: episodes out since the last look, the newest
  /// [newPerShow] of each show. The first look only notes where shows are.
  Future<int> downloadNew() async {
    await ready;
    final s = await db.allSettings();
    if (s[autoDownloadKey] != 'true') return 0;
    if (mayDownload != null && !await mayDownload!()) return 0;
    Map<String, Object?> seen;
    try {
      seen = (jsonDecode(s[_seenKey] ?? '{}') as Map).cast<String, Object?>();
    } catch (_) {
      seen = {};
    }
    var started = 0;
    for (final show in await db.podcasts()) {
      final PodcastFeed feed;
      try {
        feed = await fetch(show.feedUrl);
      } catch (_) {
        continue;
      }
      final dates = feed.published.values;
      if (dates.isEmpty) continue;
      final newest = dates.reduce((a, b) => a.isAfter(b) ? a : b).millisecondsSinceEpoch;
      final last = (seen[show.feedUrl] as num?)?.toInt();
      seen[show.feedUrl] = newest;
      if (last == null) continue;
      final fresh = [for (final e in feed.episodes) if ((feed.published[e.uri]?.millisecondsSinceEpoch ?? 0) > last) e]
        ..sort((a, b) => feed.published[b.uri]!.compareTo(feed.published[a.uri]!));
      for (final e in fresh.take(newPerShow)) {
        await download(e, feedUrl: show.feedUrl);
        started++;
      }
    }
    await db.setSetting(_seenKey, jsonEncode(seen));
    return started;
  }

  /// Episodes downloaded before 1.25.0, now songs in the library: (the song,
  /// the episode it is, its show). Ones turned down before aren't asked again.
  Future<List<(Track, Track, String)>> oldDownloads() async {
    await ready;
    final declined = <String>{};
    try {
      declined.addAll(((jsonDecode((await db.allSettings())[_declinedKey] ?? '[]') as List).cast<String>()));
    } catch (_) {}
    final byTitle = <String, (Track, String)>{};
    for (final show in await db.podcasts()) {
      try {
        final feed = await fetch(show.feedUrl);
        for (final e in feed.episodes) {
          if (!files.containsKey(e.uri)) byTitle.putIfAbsent(foldText(e.title), () => (e, show.feedUrl));
        }
      } catch (_) {}
    }
    if (byTitle.isEmpty) return const [];
    final out = <(Track, Track, String)>[];
    for (final t in await db.tracks()) {
      if (t.source != TrackSource.download || declined.contains(t.id) || !File(t.uri).existsSync()) continue;
      final hit = byTitle[foldText(t.title)] ?? byTitle[foldText(p.basenameWithoutExtension(t.uri))];
      if (hit != null) out.add((t, hit.$1, hit.$2));
    }
    return out;
  }

  /// [found] become the episodes' downloads: the files move into the
  /// episodes' folder (none is deleted) and leave the library.
  Future<void> takeBack(List<(Track, Track, String)> found) async {
    for (final (song, episode, feedUrl) in found) {
      final target = await _pathFor(episode.uri);
      try {
        await Directory(p.dirname(target)).create(recursive: true);
        try {
          await File(song.uri).rename(target);
        } on FileSystemException {
          await File(song.uri).copy(target);
          await File(song.uri).delete();
        }
      } catch (_) {
        continue;
      }
      await db.savePodcastDownload(episode.uri, target, feedUrl: feedUrl, title: episode.title);
      files[episode.uri] = target;
      await db.deleteTracks([song.id]);
    }
  }

  /// Not asked about [found] again.
  Future<void> decline(List<(Track, Track, String)> found) async {
    final s = await db.allSettings();
    final declined = <String>{};
    try {
      declined.addAll(((jsonDecode(s[_declinedKey] ?? '[]') as List).cast<String>()));
    } catch (_) {}
    declined.addAll(found.map((f) => f.$1.id));
    await db.setSetting(_declinedKey, jsonEncode(declined.toList()));
  }

  /// 1.27.0: episodes a playlist holds (a synced one from the other device)
  /// that aren't here yet are downloaded, when allowed (phone: Wi-Fi). Run
  /// after every sync and at start; until then they play streamed.
  Future<int> downloadListed() async {
    await ready;
    final missing = [for (final t in await db.podcastTracksInPlaylists()) if (stateOf(t.uri) == EpisodeDownload.none) t];
    if (missing.isEmpty) return 0;
    if (mayDownload != null && !await mayDownload!()) return 0;
    return downloadAll(missing);
  }

  Timer? _timer;

  /// While the app runs: a look soon after start, then every three hours.
  void start() {
    Future<void> look() async {
      try {
        await cleanUp();
        await downloadNew();
        await downloadListed();
      } catch (_) {}
    }

    _timer = Timer(const Duration(seconds: 30), () {
      unawaited(look());
      _timer = Timer.periodic(const Duration(hours: 3), (_) => unawaited(look()));
    });
  }

  void dispose() => _timer?.cancel();

  /// Phone: Wi-Fi only (mobile data, or not known, waits).
  static Future<bool> wifiOnly() async => !Platform.isAndroid || await songsMayTransfer();
}
