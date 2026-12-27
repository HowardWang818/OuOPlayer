// Mac 0.1.0: Windows' layout with the Mac's own window buttons, ⌘ shortcuts,
// Finder and Trash; what the Mac doesn't have yet isn't shown.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/config/platform.dart';
import 'package:ouoplayer/services/bug_report.dart';
import 'package:ouoplayer/services/file_trash.dart';
import 'package:ouoplayer/services/track_sort.dart';
import 'package:ouoplayer/ui/shell/app_shortcuts.dart';
import 'package:ouoplayer/ui/widgets/setting_tiles.dart';
import 'package:ouoplayer/ui/widgets/sort_button.dart';
import 'package:ouoplayer/ui/widgets/title_bar.dart';
import 'package:window_manager/window_manager.dart';

String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugMac = true);
  tearDown(() => debugMac = null);

  void mock(String channel, Future<Object?>? Function(MethodCall) f) {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(MethodChannel(channel), f);
    addTearDown(() => m.setMockMethodCallHandler(MethodChannel(channel), null));
  }

  test('Mac 是電腦版，還沒做的功能先關著', () {
    expect(isDesktop, isTrue);
    expect([hasDownloads, hasMvs, hasSoundEffects], everyElement(isFalse));
    debugMac = false;
    expect([hasDownloads, hasMvs, hasSoundEffects], everyElement(isTrue));
  });

  test('快捷鍵寫成 ⌘，存的內容和 Windows 相同', () {
    final next = defaultShortcuts[AppAction.next]!;
    expect(next.label, '⌘→');
    expect(defaultShortcuts[AppAction.queue]!.label, '⇧N');
    expect(defaultShortcuts[AppAction.playPause]!.label, 'Space');
    final code = next.code;
    debugMac = false;
    expect(next.label, 'Ctrl+→');
    expect(KeyCombo.parse(code), next);
  });

  testWidgets('⌘ 按著時算 ⌘，Ctrl 不算', (t) async {
    final got = <KeyCombo>[];
    bool on(KeyEvent e) {
      if (e is KeyDownEvent) got.add(KeyCombo.ofEvent(e));
      return false;
    }

    HardwareKeyboard.instance.addHandler(on);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(on));
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(got.last, defaultShortcuts[AppAction.next]);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(got.last, isNot(defaultShortcuts[AppAction.next]));
  });

  testWidgets('標題列只留拖曳的地方，按鈕用 Mac 自己的', (t) async {
    final told = <Object?>[];
    mock('window_manager', (c) async {
      if (c.method == 'setBrightness') told.add((c.arguments as Map)['brightness']);
      return false;
    });
    Future<void> show() async {
      await t.pumpWidget(ProviderScope(key: UniqueKey(), child: const MaterialApp(home: Column(children: [TitleBar()]))));
      await t.pump(const Duration(milliseconds: 400));
    }

    await show();
    expect(find.byType(DragToMoveArea), findsOneWidget);
    expect(find.byType(WindowCaptionButton), findsNothing);
    expect(told, ['light'], reason: 'the three buttons as light or dark as the app');
    debugMac = false;
    await show();
    expect(find.byType(WindowCaptionButton), findsNWidgets(3));
    debugMac = true;
  });

  testWidgets('排序沒有「有MV」；設定的開關和 Windows 相同', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Material(
      child: Column(children: [
        TrackSortButton(sort: const TrackSort(TrackSortKey.title), onChanged: (_) {}),
        SettingSwitch(title: const Text('開關'), value: true, onChanged: (_) {}),
      ]),
    )));
    expect(find.byType(SwitchListTile), findsNothing);
    await t.tap(find.byIcon(Icons.sort));
    await t.pumpAndSettle();
    expect(find.text('歌名'), findsWidgets);
    expect(find.text('有MV'), findsNothing);
  });

  test('刪除是移到垃圾桶，失敗會說出來，不會直接刪掉', () async {
    final dir = await Directory.systemTemp.createTemp('ouo_mac');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/a.mp3')..writeAsStringSync('x');
    MethodCall? call;
    mock('ouo/trash', (c) async {
      call = c;
      return true;
    });
    expect(await moveToTrash([f.path]), isTrue);
    expect(call!.method, 'trash');
    expect(call!.arguments, {'paths': [f.path]});
    expect(f.existsSync(), isTrue, reason: 'only the system moves it');
    mock('ouo/trash', (c) async => throw PlatformException(code: 'trash', message: 'no'));
    await expectLater(moveToTrash([f.path]), throwsA('無法移到垃圾桶：no'));
    expect(f.existsSync(), isTrue);
    final swift = read('macos/Runner/MainFlutterWindow.swift');
    expect(swift, contains('name: "ouo/trash"'));
    expect(swift, contains('FileManager.default.trashItem'));
  });

  test('回報問題寫 Mac', () async {
    expect(await BugReport.deviceLine(), startsWith('macOS'));
    expect(Uri.decodeFull(BugReport.url('x')), contains('Mac'));
  });

  test('Mac 專案：名稱、沒有沙盒、⌘A 留給清單的全選', () {
    expect(read('macos/Runner/Configs/AppInfo.xcconfig'), contains('PRODUCT_NAME = OuOPlayer\n'));
    for (final f in ['Release', 'DebugProfile']) {
      expect(read('macos/Runner/$f.entitlements'), contains('<key>com.apple.security.app-sandbox</key>\n\t<false/>'));
    }
    expect(read('macos/Runner/Info.plist'), contains('<key>FLTEnableImpeller</key>\n\t<false/>'), reason: 'the new renderer breaks letters');
    final menu = read('macos/Runner/Base.lproj/MainMenu.xib');
    expect(menu, isNot(contains('keyEquivalent="a"')));
    expect(menu, isNot(contains('keyEquivalent="f" id="Xz5')));
    final app = RegExp(r'property="applicationMenu" destination="([^"]+)"').firstMatch(menu)![1]!;
    expect(menu, contains('systemMenu="apple" id="$app"'));
  });
}
