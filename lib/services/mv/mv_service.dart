import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/db/database.dart';
import '../../data/models/mv.dart';
import '../../data/models/track.dart';
import '../debug_log.dart';
import '../online/ytmusic.dart' show sameVersion;
import '../song_matcher.dart';
import '../sync2/merge.dart' show songKey;
import '../ytdlp/ytdlp_downloader.dart';
import 'mv_align.dart';

/// 1.29.0: an MV found on YouTube for a song.
class MvCandidate {
  const MvCandidate({required this.videoId, required this.title, required this.channel, this.durationMs, this.thumb, this.official = false, this.verified = false});
  final String videoId;
  final String title;
  final String channel;
  final int? durationMs;
  final String? thumb;

  /// From the artist's own channel (YouTube's verified-artist badge).
  final bool official;

  /// From a verified channel (a label's, say).
  final bool verified;

  String get url => 'https://www.youtube.com/watch?v=$videoId';
}

/// The key a song's MV is kept by.
String mvKeyOf(Track t) => songKey(t.title, t.artist);

/// MV 畫質 (設定 → 下載): the picture's height.
const mvHeights = [480, 720, 1080];
const mvHeightKey = 'mv_height';

/// About how big a 4-minute MV is at [height], in MB (for the warnings).
int mvSizeMb(int height) => switch (height) { <= 480 => 20, <= 720 => 40, _ => 90 };

/// The YouTube video in [url] (youtube.com/watch?v=, youtu.be/, YT Music).
String? videoIdOf(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  if (u.host.endsWith('youtu.be')) return u.pathSegments.firstOrNull;
  if (u.host.contains('youtube.com')) {
    final v = u.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    final i = u.pathSegments.indexOf('shorts');
    if (i >= 0 && i + 1 < u.pathSegments.length) return u.pathSegments[i + 1];
  }
  return null;
}

/// The video of [url] is itself the MV (a YouTube video, not YT Music's
/// song track, whose picture is only the cover).
bool urlIsTheVideo(String url) {
  final u = Uri.tryParse(url);
  return u != null && (u.host.endsWith('youtu.be') || (u.host.contains('youtube.com') && !u.host.startsWith('music.')));
}

/// 1.29.0: YouTube's video search. YT Music's own videos search hides many
/// official MVs (those tied to a song), so the MV is looked for on YouTube,
/// where the artist's own channel carries the 「♪」 verified-artist badge.
class MvSearch {
  MvSearch({Dio? dio}) : _dio = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 20)));
  final Dio _dio;

  static const _endpoint = 'https://www.youtube.com/youtubei/v1/search?prettyPrint=false';

  /// The "videos" filter of the search page.
  static const _videosOnly = 'EgIQAQ%3D%3D';

  Future<List<MvCandidate>> search(String query) async {
    final res = await _dio.post<Map<String, dynamic>>(
      _endpoint,
      data: {
        'context': {
          'client': {'clientName': 'WEB', 'clientVersion': '2.20241106.01.00', 'hl': 'zh-TW', 'gl': 'TW'},
        },
        'query': query,
        'params': _videosOnly,
      },
      options: Options(headers: {'User-Agent': 'Mozilla/5.0'}),
    );
    return parse(res.data ?? const {});
  }

  static List<MvCandidate> parse(Map<String, dynamic> json) {
    final out = <MvCandidate>[];
    void walk(Object? node) {
      if (node is Map) {
        final item = node['videoRenderer'];
        if (item is Map) {
          final v = _video(item);
          if (v != null) out.add(v);
          return;
        }
        node.values.forEach(walk);
      } else if (node is List) {
        node.forEach(walk);
      }
    }

    walk(json['contents']);
    return out;
  }

  static final _time = RegExp(r'^(\d+):(\d{2})(?::(\d{2}))?$');

  static String _runs(Object? text) {
    if (text is! Map) return '';
    final s = text['simpleText'];
    if (s is String) return s;
    return [for (final r in (text['runs'] as List? ?? const [])) '${(r as Map)['text']}'].join();
  }

  static MvCandidate? _video(Map item) {
    final id = item['videoId'] as String?;
    final title = _runs(item['title']).trim();
    if (id == null || title.isEmpty) return null;
    int? ms;
    final m = _time.firstMatch(_runs(item['lengthText']).trim());
    if (m != null) {
      final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!), c = m.group(3) == null ? null : int.parse(m.group(3)!);
      ms = (c == null ? a * 60 + b : a * 3600 + b * 60 + c) * 1000;
    }
    final thumbs = (item['thumbnail'] as Map?)?['thumbnails'] as List?;
    final badges = [
      for (final b in (item['ownerBadges'] as List? ?? const [])) '${((b as Map)['metadataBadgeRenderer'] as Map?)?['style']}',
    ];
    return MvCandidate(
      videoId: id,
      title: title,
      channel: _runs(item['ownerText']).trim(),
      durationMs: ms,
      thumb: thumbs == null || thumbs.isEmpty ? null : '${(thumbs.last as Map)['url']}',
      official: badges.contains('BADGE_STYLE_TYPE_VERIFIED_ARTIST'),
      verified: badges.contains('BADGE_STYLE_TYPE_VERIFIED'),
    );
  }
}

/// Not the MV itself: live takes, lyric videos, covers, teasers…
final _notTheMv = RegExp(
    r'@ |live|tour|ライブ|巡迴|巡回|演唱會|演唱会|concert|lyric|歌詞|歌词|first take|home take|cover|カバー|翻唱|remix|teaser|trailer|預告|预告|short|karaoke|カラオケ|instrumental|伴奏|reaction|making|メイキング|花絮|dance practice|performance|acoustic|piano|ピアノ|ver\.',
    caseSensitive: false);

/// The title says it is the music video.
final _saysMv = RegExp(r'music\s*video|official\s*video|\bm/?v\b|ミュージックビデオ|ＭＶ|官方', caseSensitive: false);

/// [title] by [artist]'s own MV among [found]: from a verified artist's
/// channel (or a verified label's, saying 「Official MV」 with the artist's
/// name), the song's name in it, not a live take, lyric video or cover
/// (unless the song itself is one), not a Short.
bool isOwnMv(String title, String artist, MvCandidate v) {
  final label = v.verified && _saysMv.hasMatch(v.title) && foldText(v.title).contains(foldText(artist));
  if (!v.official && !label) return false;
  if (v.durationMs != null && v.durationMs! < 60000) return false;
  final name = foldText(v.title);
  if (!name.contains(foldText(title))) return false;
  final extra = v.title.replaceAll(RegExp(RegExp.escape(title), caseSensitive: false), '');
  if (_notTheMv.hasMatch(extra) && !_notTheMv.hasMatch(title)) return false;
  return sameVersion(title, _bare(v.title, artist));
}

/// An MV title without its artist and the usual 「Official Music Video」 marks.
String _bare(String title, String artist) => title
    .replaceAll(RegExp(r'[\(\[（【「『].*?(official|music video|mv|ＭＶ|ミュージックビデオ).*?[\)\]）】」』]', caseSensitive: false), '')
    .replaceAll(RegExp(r'(official\s*)?(music\s*video|mv)$', caseSensitive: false), '')
    .replaceAll(artist, '')
    .trim();

/// Candidates for picking by hand: the song's own MVs first (those saying
/// 「Music Video」 first, the artist's channel before a label's), then other
/// official videos, then the rest (in YouTube's order).
List<MvCandidate> mvsFirst(String title, String artist, List<MvCandidate> found) {
  int rank(MvCandidate v) {
    if (!isOwnMv(title, artist, v)) return v.official ? 3 : 4;
    if (!_saysMv.hasMatch(v.title)) return 2;
    return v.official ? 0 : 1;
  }

  final indexed = [for (var i = 0; i < found.length; i++) (i, rank(found[i]), found[i])]
    ..sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
  return [for (final x in indexed) x.$3];
}

/// Where a download of an MV stands (the MV page and the batch message).
class MvJob {
  MvJob(this.track, this.videoId, {this.title, this.sameAsSong = false});
  final Track track;
  final String? videoId;
  final String? title;
  final bool sameAsSong;
  double progress = 0;
  String status = '等待中';
  bool done = false;
  String? error;
}

/// 1.29.0 MV: finding, downloading (picture only), lining up, removing.
/// Downloads go one at a time; [changes] tells the pages.
class MvService {
  MvService(this.db, this.ytdlp, {MvSearch? search, Future<String> Function()? dirOf}) : _search = search ?? MvSearch(), _dirOf = dirOf ?? _defaultDir;
  final AppDatabase db;
  final YtDlpBackend? ytdlp;
  final MvSearch _search;
  final Future<String> Function() _dirOf;

  /// Height of the picture (設定 → 下載 → MV 畫質).
  int height = 720;

  final changes = ValueNotifier<int>(0);
  final _queue = <MvJob>[];
  MvJob? current;
  bool _running = false;
  int _seq = 0;

  /// The job for [t], if it is waiting or downloading.
  MvJob? jobFor(Track t) {
    final k = mvKeyOf(t);
    if (current != null && mvKeyOf(current!.track) == k) return current;
    return _queue.where((j) => mvKeyOf(j.track) == k).firstOrNull;
  }

  int get waiting => _queue.length + (current == null ? 0 : 1);

  static Future<String> _defaultDir() async => p.join((await getApplicationSupportDirectory()).path, 'mv');

  /// The MV of [t] on this device (or known from another device).
  Future<MvEntry?> of(Track t) async {
    final e = await db.mvOf(mvKeyOf(t));
    return e == null || e.removed ? null : e;
  }

  /// MVs to pick from for [t]: its own official MV first.
  Future<List<MvCandidate>> candidates(Track t) async {
    var found = await _search.search('${t.title} ${t.artist}');
    if (!found.any((v) => isOwnMv(t.title, t.artist, v))) {
      // 「Official Music Video」 brings up the MV when the name alone doesn't.
      try {
        final more = await _search.search('${t.title} ${t.artist} MV');
        final seen = {for (final v in found) v.videoId};
        found = [...found, for (final v in more) if (!seen.contains(v.videoId)) v];
      } catch (_) {}
    }
    return mvsFirst(t.title, t.artist, found);
  }

  /// The song's own official MV, or null (batches download only these).
  Future<MvCandidate?> best(Track t) async {
    final list = await candidates(t);
    return list.where((v) => isOwnMv(t.title, t.artist, v)).firstOrNull;
  }

  /// Queues [videoId] as [t]'s MV. [sameAsSong]: the song came from this
  /// very video (starts together, nothing to line up).
  MvJob enqueue(Track t, String? videoId, {String? title, bool sameAsSong = false}) {
    final have = jobFor(t);
    if (have != null) return have;
    final job = MvJob(t, videoId, title: title, sameAsSong: sameAsSong);
    _queue.add(job);
    _changed();
    unawaited(_pump());
    return job;
  }

  /// Several songs (多選, a playlist): each one's own official MV, found
  /// and downloaded one after another. [onDone]: the songs none was found
  /// for, once all are through.
  Future<List<Track>> downloadBest(List<Track> tracks, {void Function(int done, int total)? onProgress}) async {
    final none = <Track>[];
    final jobs = <MvJob>[];
    var i = 0;
    for (final t in tracks) {
      i++;
      onProgress?.call(i - 1, tracks.length);
      final have = await of(t);
      if (have != null && have.downloaded) continue;
      MvCandidate? v;
      if (have != null && have.videoId != null) {
        jobs.add(enqueue(t, have.videoId, title: have.title));
        continue;
      }
      try {
        v = await best(t);
      } catch (e, st) {
        DebugLog.error(e, st);
      }
      if (v == null) {
        none.add(t);
      } else {
        jobs.add(enqueue(t, v.videoId, title: v.title));
      }
    }
    // Wait for these downloads; failed ones count as not found.
    while (jobs.any((j) => !j.done)) {
      await Future.delayed(const Duration(milliseconds: 300));
    }
    none.addAll([for (final j in jobs) if (j.error != null) j.track]);
    onProgress?.call(tracks.length, tracks.length);
    return none;
  }

  /// After a song download (一起下載 MV): the same video when the link was
  /// a YouTube video, else the song's own MV from the artist's channel.
  Future<bool> afterDownload(Track t, String url) async {
    if (urlIsTheVideo(url)) {
      final id = videoIdOf(url);
      if (id == null) return false;
      enqueue(t, id, sameAsSong: true);
      return true;
    }
    final v = await best(t);
    if (v == null) return false;
    enqueue(t, v.videoId, title: v.title);
    return true;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final job = current = _queue.removeAt(0);
        _changed();
        try {
          await _download(job);
        } catch (e, st) {
          job.error = '$e';
          DebugLog.error(e, st);
        }
        job.done = true;
        current = null;
        _changed();
      }
    } finally {
      _running = false;
    }
  }

  void _changed() => changes.value++;

  Future<void> _download(MvJob job) async {
    final backend = ytdlp;
    if (backend == null) throw '這個平台不能下載 MV';
    if (!await backend.isReady()) {
      await backend.prepare((s) {
        job.status = s;
        _changed();
      });
    }
    final key = mvKeyOf(job.track);
    var id = job.videoId;
    String? title = job.title;
    final before = await db.mvOf(key);
    id ??= before?.videoId;
    if (id == null) throw '找不到 MV';
    final dir = await _dirOf();
    await Directory(dir).create(recursive: true);
    job.status = '下載 MV…';
    _changed();
    final h = height;
    final path = await _fetch(backend, id, dir, [
      '-f', 'bv*[height<=$h][vcodec^=avc1]/bv*[height<=$h][ext=mp4]/bv*[height<=$h]/bv*',
      '-o', p.join(dir, '$id.%(ext)s'),
    ], (pct) {
      job.progress = pct * (job.sameAsSong ? 1 : 0.85);
      _changed();
    });
    if (path == null) throw 'MV 下載失敗';
    var offset = 0;
    var aligned = job.sameAsSong;
    int? auto = 0;
    // 1.29.1: the same video another device lined up (「下載 MV」 of a known
    // one): its offset, moved by hand or not, stays; no listening again.
    final known = !job.sameAsSong && before != null && before.videoId == id && before.autoMs != null;
    if (known) {
      offset = before.offsetMs;
      auto = before.autoMs;
      aligned = before.aligned;
    } else if (!job.sameAsSong) {
      job.status = '對齊中…';
      _changed();
      try {
        final r = await align(backend, job.track, id, dir);
        if (r != null && r.sure) {
          offset = r.offsetMs;
          auto = r.offsetMs;
          aligned = true;
        }
        DebugLog.play.add('MV 對齊 ${job.track.title}：${r == null ? '失敗' : '${r.offsetMs} ms（${r.score.toStringAsFixed(2)}）'}');
      } catch (e, st) {
        DebugLog.error(e, st);
      }
    }
    // A different video picked: the old file goes.
    final old = before?.path;
    if (old != null && old != path && File(old).existsSync()) await File(old).delete();
    await db.putMv(MvEntry(
      key: key,
      videoId: id,
      offsetMs: offset,
      path: path,
      title: title ?? before?.title,
      at: DateTime.now().millisecondsSinceEpoch,
      aligned: aligned,
      height: h,
      autoMs: auto,
    ));
    job.progress = 1;
    job.status = '完成';
  }

  /// Runs yt-dlp for [id]; the file it wrote, or null. Tried twice (YouTube
  /// sometimes answers 403 once).
  Future<String?> _fetch(YtDlpBackend backend, String id, String dir, List<String> args, void Function(double pct) onProgress) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      String? file;
      var ok = false;
      await for (final e in backend.run('mv_${id}_${_seq++}', 'https://www.youtube.com/watch?v=$id', [
        ...args,
        '--no-playlist',
        '--newline',
        '--no-mtime',
        '--no-simulate',
        '--progress',
        '--progress-template',
        'download:OUOPROG %(progress._percent_str)s|%(progress._eta_str)s',
        '--print',
        'after_move:OUOFILE %(filepath)s',
      ])) {
        switch (e) {
          case YtDlpProgress():
            onProgress(e.percent / 100);
          case YtDlpFileDone():
            file = e.path;
          case YtDlpFinished():
            ok = e.success;
          default:
        }
      }
      if (ok && file != null && File(file).existsSync()) return file;
    }
    return null;
  }

  /// MV 對齊: the MV's sound (fetched small, deleted after) against the song's.
  Future<AlignResult?> align(YtDlpBackend backend, Track t, String id, String dir) async {
    final tmp = Directory(p.join(dir, 'align_${_seq++}'));
    await tmp.create(recursive: true);
    try {
      final sound = await _fetch(backend, id, tmp.path, ['-f', 'wa[ext=m4a]/ba[ext=m4a]/wa/ba', '-o', p.join(tmp.path, 'mv.%(ext)s')], (_) {});
      if (sound == null) return null;
      final a = await pcmOf(t.uri, p.join(tmp.path, 'song.pcm'));
      final b = await pcmOf(sound, p.join(tmp.path, 'mv.pcm'));
      if (a == null || b == null) return null;
      return await Isolate.run(() => alignOffset(envelopeOf(a), envelopeOf(b)));
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// [path]'s sound as mono 8 kHz 16-bit samples (Android: decoded by the
  /// phone; Windows: by the ffmpeg downloads use).
  static Future<Int16List?> pcmOf(String path, String out) async {
    if (Platform.isAndroid) {
      final ok = await const MethodChannel('ouo/normalize').invokeMethod<bool>('pcm', {'path': path, 'out': out});
      if (ok != true) return null;
    } else {
      final ffmpeg = p.join((await getApplicationSupportDirectory()).path, 'bin', 'ffmpeg.exe');
      if (!File(ffmpeg).existsSync()) return null;
      final r = await Process.run(ffmpeg, ['-v', 'error', '-y', '-i', path, '-vn', '-ac', '1', '-ar', '$alignRate', '-f', 's16le', out]);
      if (r.exitCode != 0) return null;
    }
    final bytes = await File(out).readAsBytes();
    return bytes.buffer.asInt16List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 2);
  }

  /// 刪除 MV: the file here, and the song's MV everywhere (sync).
  Future<void> remove(Track t) async {
    final e = await db.mvOf(mvKeyOf(t));
    if (e == null) return;
    if (e.path != null && File(e.path!).existsSync()) await File(e.path!).delete();
    await db.putMv(MvEntry(key: e.key, at: DateTime.now().millisecondsSinceEpoch));
  }

  /// A song deleted: its MV file goes (the entry stays for its other copies).
  Future<void> forgetFile(Track t) async {
    final e = await db.mvOf(mvKeyOf(t));
    if (e?.path == null) return;
    if (File(e!.path!).existsSync()) await File(e.path!).delete();
    await db.putMv(e.copyWith(clearPath: true));
  }

  /// 1.29.1 「自動對齊」: back to where listening lined it up. MVs lined up
  /// before 1.29.1 kept no such value: listened to again (false when that
  /// fails).
  Future<bool> autoAlign(Track t) async {
    final e = await db.mvOf(mvKeyOf(t));
    if (e == null || e.removed) return false;
    var auto = e.autoMs;
    var aligned = e.aligned;
    if (auto == null) {
      final backend = ytdlp;
      final id = e.videoId;
      if (backend == null || id == null) return false;
      if (!await backend.isReady()) await backend.prepare((_) {});
      final dir = await _dirOf();
      await Directory(dir).create(recursive: true);
      final r = await align(backend, t, id, dir);
      if (r == null) return false;
      auto = r.sure ? r.offsetMs : 0;
      aligned = r.sure;
      DebugLog.play.add('MV 重新對齊 ${t.title}：${r.offsetMs} ms（${r.score.toStringAsFixed(2)}）');
    }
    await db.putMv(e.copyWith(offsetMs: auto, autoMs: auto, aligned: aligned, at: DateTime.now().millisecondsSinceEpoch));
    return true;
  }

  /// MV 對齊 by hand.
  Future<void> setOffset(Track t, int ms) async {
    final e = await db.mvOf(mvKeyOf(t));
    if (e == null || e.removed) return;
    await db.putMv(e.copyWith(offsetMs: ms, at: DateTime.now().millisecondsSinceEpoch));
  }

  /// How much the MVs here take (bytes).
  Future<int> usage() async {
    final d = Directory(await _dirOf());
    if (!d.existsSync()) return 0;
    var n = 0;
    await for (final f in d.list(recursive: true)) {
      if (f is File) n += await f.length();
    }
    return n;
  }

  /// 刪除全部 MV (this device's files; which MV each song has is kept).
  Future<void> removeAllFiles() async {
    final all = await db.mvs();
    for (final e in all.values) {
      if (e.path != null) await db.putMv(e.copyWith(clearPath: true), notify: false);
    }
    final d = Directory(await _dirOf());
    if (d.existsSync()) await d.delete(recursive: true);
    db.notifyChanged();
  }
}
