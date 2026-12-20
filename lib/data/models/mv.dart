import 'dart:io';

/// 1.29.0: a song's MV, kept by the song's names ([key] = songKey(title,
/// artist)), so the same song on another device finds it.
class MvEntry {
  const MvEntry({required this.key, this.videoId, this.offsetMs = 0, this.path, this.title, required this.at, this.aligned = false, this.height, this.autoMs});

  /// songKey(title, artist).
  final String key;

  /// The YouTube video; null once removed (kept so sync tells the others).
  final String? videoId;

  /// How far into the MV the song's first second is (its intro); negative
  /// when the MV starts later than the song.
  final int offsetMs;

  /// The video file on this device (never synced).
  final String? path;

  /// The video's own title (shown on the MV page).
  final String? title;

  /// When it was picked, changed or removed (the latest wins on sync).
  final int at;

  /// Lined up by listening (else it starts with the song).
  final bool aligned;

  /// The picture's height it was downloaded in (480 / 720 / 1080).
  final int? height;

  /// 1.29.1: where listening lined it up (0 when it couldn't tell, or the
  /// MV is the song's own video), for 「自動對齊」 after moving it by hand.
  /// Null: lined up before 1.29.1 (listened to again when asked).
  final int? autoMs;

  bool get removed => videoId == null;

  /// The video is on this device.
  bool get downloaded => path != null && File(path!).existsSync();

  MvEntry copyWith({String? videoId, int? offsetMs, String? path, bool clearPath = false, String? title, int? at, bool? aligned, int? height, int? autoMs}) => MvEntry(
        key: key,
        videoId: videoId ?? this.videoId,
        offsetMs: offsetMs ?? this.offsetMs,
        path: clearPath ? null : (path ?? this.path),
        title: title ?? this.title,
        at: at ?? this.at,
        aligned: aligned ?? this.aligned,
        height: height ?? this.height,
        autoMs: autoMs ?? this.autoMs,
      );

  static MvEntry fromRow(Map<String, Object?> r) => MvEntry(
        key: '${r['key']}',
        videoId: r['video_id'] as String?,
        offsetMs: (r['offset_ms'] as int?) ?? 0,
        path: r['path'] as String?,
        title: r['title'] as String?,
        at: (r['at'] as int?) ?? 0,
        aligned: r['aligned'] == 1,
        height: r['height'] as int?,
        autoMs: r['auto_ms'] as int?,
      );

  Map<String, Object?> toRow() => {
        'key': key,
        'video_id': videoId,
        'offset_ms': offsetMs,
        'path': path,
        'title': title,
        'at': at,
        'aligned': aligned ? 1 : 0,
        'height': height,
        'auto_ms': autoMs,
      };
}
