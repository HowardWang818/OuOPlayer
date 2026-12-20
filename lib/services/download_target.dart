import 'dart:convert';

/// Which playlist downloaded songs go into: asked once, then used without
/// asking for an hour (so a run of downloads isn't interrupted).
class DownloadTarget {
  const DownloadTarget({this.playlistId, this.name, required this.at, this.mv = false});

  /// 1.29.0 一起下載 MV.
  final bool mv;

  /// Null: only into the library.
  final int? playlistId;
  final String? name;
  final DateTime at;

  static const key = 'download_target';

  /// 1.27.2: Podcast episodes' own (an hour of songs into a list doesn't
  /// send episodes there).
  static const podcastKey = 'podcast_download_target';
  static const remember = Duration(hours: 1);

  /// Still within the hour after it was picked.
  bool freshAt(DateTime now) => now.difference(at) < remember;

  String encode() => jsonEncode({'id': playlistId, 'name': name, 'at': at.millisecondsSinceEpoch, if (mv) 'mv': true});

  static DownloadTarget? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      final m = jsonDecode(s) as Map;
      return DownloadTarget(
        playlistId: (m['id'] as num?)?.toInt(),
        name: m['name'] as String?,
        at: DateTime.fromMillisecondsSinceEpoch((m['at'] as num).toInt()),
        mv: m['mv'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
