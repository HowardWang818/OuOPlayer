import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 1.28.0 開發人員選項: what happened lately, kept in files so it is still
/// there after the app is swiped away. Always recorded (the developer
/// options only show it), the newest [max] lines of each.
class DebugLog {
  DebugLog._(this.name, this.file);

  /// Who played and paused (the car, the notification, an interruption…).
  static final play = DebugLog._('播放', 'debug_play.txt');

  /// What the car asked for (lists opened, voice searches).
  static final car = DebugLog._('車機', 'debug_car.txt');

  /// Errors that didn't crash the app.
  static final errors = DebugLog._('錯誤', 'debug_errors.txt');

  static List<DebugLog> get all => [play, car, errors];

  static const max = 200;

  final String name;
  final String file;
  final List<String> _lines = [];
  Timer? _save;

  /// Bumped on every change: pages showing a log follow it.
  static final changes = ValueNotifier<int>(0);

  /// Where the files go; null (tests) keeps them in memory only.
  static Directory? dir;

  static Future<void> init() async {
    try {
      dir = await getApplicationSupportDirectory();
      for (final l in all) {
        await l._load();
      }
    } catch (_) {
      dir = null;
    }
  }

  List<String> get lines => List.unmodifiable(_lines);

  /// 「12/16 20:19:40.249」
  static String stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.month}/${t.day} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${t.millisecond.toString().padLeft(3, '0')}';
  }

  void add(String text, {DateTime? at}) {
    _lines.add('${stamp(at ?? DateTime.now())}  ${text.replaceAll('\n', ' ⏎ ')}');
    if (_lines.length > max) _lines.removeRange(0, _lines.length - max);
    changes.value++;
    _save ??= Timer(const Duration(seconds: 1), () {
      _save = null;
      unawaited(_write());
    });
  }

  Future<void> clear() async {
    _lines.clear();
    changes.value++;
    await _write();
  }

  static Future<void> clearAll() async {
    for (final l in all) {
      await l.clear();
    }
  }

  /// The car and play lines together, oldest first (each line starts with
  /// its time; within a log they are already in order).
  static List<String> merged(List<DebugLog> logs) {
    final out = <({String line, int order, int log})>[];
    for (var j = 0; j < logs.length; j++) {
      for (var i = 0; i < logs[j]._lines.length; i++) {
        out.add((line: '[${logs[j].name}] ${logs[j]._lines[i]}', order: i, log: j));
      }
    }
    int key(String line) {
      // [x] M/D HH:mm:ss.mmm — compare by the time; the year is not kept.
      final m = RegExp(r'\] (\d+)/(\d+) (\d+):(\d+):(\d+)\.(\d+)').firstMatch(line);
      if (m == null) return 0;
      final v = [for (var k = 1; k <= 6; k++) int.parse(m.group(k)!)];
      return ((((v[0] * 32 + v[1]) * 24 + v[2]) * 60 + v[3]) * 60 + v[4]) * 1000 + v[5];
    }

    out.sort((a, b) {
      final c = key(a.line).compareTo(key(b.line));
      if (c != 0) return c;
      return a.log == b.log ? a.order.compareTo(b.order) : a.log.compareTo(b.log);
    });
    return [for (final o in out) o.line];
  }

  Future<void> _load() async {
    final d = dir;
    if (d == null) return;
    final f = File('${d.path}/$file');
    if (!await f.exists()) return;
    final read = await f.readAsLines();
    _lines
      ..clear()
      ..addAll(read.length > max ? read.sublist(read.length - max) : read);
  }

  Future<void> _write() async {
    final d = dir;
    if (d == null) return;
    try {
      await File('${d.path}/$file').writeAsString(_lines.isEmpty ? '' : '${_lines.join('\n')}\n');
    } catch (_) {}
  }

  /// An error with the first lines of where it happened.
  static void error(Object e, StackTrace? st) {
    final where = st == null ? '' : st.toString().split('\n').where((l) => l.trim().isNotEmpty).take(3).map((l) => l.trim()).join(' | ');
    errors.add(where.isEmpty ? '$e' : '$e  @ $where');
  }
}
