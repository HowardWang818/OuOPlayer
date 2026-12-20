import 'dart:convert';

import '../../data/db/database.dart';
import '../../data/models/mv.dart';
import '../sync/drive_client.dart';

/// 1.29.0: which MV each song has and how it lines up, on every device, in
/// each one's `v2-mv-<device>.json` (older versions don't read it, so they
/// can't undo it). The latest change wins. Video files are never sent: a
/// device downloads the same video itself, and keeps an MV it has
/// downloaded until it is removed there.
class MvSync {
  MvSync(this.db, this.drive);
  final AppDatabase db;
  final DriveStore drive;
  String? _sent;

  static const prefix = 'v2-mv-';

  Future<Map<String, Object?>> export(String me) async {
    final all = await db.mvs();
    final keys = all.keys.toList()..sort();
    return {
      'device': me,
      'mv': {
        for (final k in keys)
          k: {
            'v': all[k]!.videoId,
            'o': all[k]!.offsetMs,
            't': all[k]!.title,
            'at': all[k]!.at,
            'a': all[k]!.aligned,
            // 1.29.1 自動對齊.
            if (all[k]!.autoMs != null) 'ao': all[k]!.autoMs,
          },
      },
    };
  }

  /// The other devices' files taken in. Returns how many changed here.
  Future<int> apply(List<Map> theirs) async {
    final mine = await db.mvs();
    final newest = <String, Map>{};
    for (final dev in theirs) {
      for (final e in ((dev['mv'] as Map?) ?? const {}).entries) {
        final m = e.value as Map;
        final cur = newest['${e.key}'];
        if (cur == null || _at(m) > _at(cur)) newest['${e.key}'] = m;
      }
    }
    var changed = 0;
    for (final MapEntry(key: key, value: m) in newest.entries) {
      final here = mine[key];
      if (here != null && _at(m) <= here.at) continue;
      // An MV downloaded here stays as it is until removed here.
      if (here != null && here.downloaded) continue;
      await db.putMv(
          MvEntry(
            key: key,
            videoId: m['v'] as String?,
            offsetMs: (m['o'] as num?)?.toInt() ?? 0,
            title: m['t'] as String?,
            at: _at(m),
            aligned: m['a'] == true,
            autoMs: (m['ao'] as num?)?.toInt(),
          ),
          notify: false);
      changed++;
    }
    return changed;
  }

  static int _at(Map m) => (m['at'] as num?)?.toInt() ?? 0;

  /// Up (when it changed) and in. Returns (sent, received).
  Future<(int, int)> run(String me, List<DriveFile> files) async {
    final name = '$prefix$me.json';
    final theirs = <Map>[];
    for (final f in files.where((f) => f.name.startsWith(prefix) && f.name != name)) {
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
