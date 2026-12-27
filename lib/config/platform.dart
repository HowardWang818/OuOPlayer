import 'dart:io';

/// Tests only: draws the app as it is on the Mac.
bool? debugMac;

bool get isMac => debugMac ?? Platform.isMacOS;

/// The versions with a window, a mouse and a keyboard: Windows and the Mac.
bool get isDesktop => Platform.isWindows || isMac;

/// What the Mac version doesn't have yet (Mac 0.1.0): its places in the app
/// stay hidden, so nothing there does nothing.
bool get hasDownloads => !isMac;
bool get hasMvs => !isMac;

/// 等化器 and 音量標準化 (mpv's filters, or Android's own).
bool get hasSoundEffects => !isMac;

/// The user's own folder.
String get homeFolder => Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? '';

/// The file selected in File Explorer, or in the Finder.
Future<void> revealFile(String path) async =>
    Platform.isWindows ? await Process.run('explorer.exe', ['/select,', path]) : await Process.run('open', ['-R', path]);
