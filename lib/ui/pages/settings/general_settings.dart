import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/providers.dart';
import '../../../services/desktop_tray.dart';
import '../../../services/discord_presence.dart' show DiscordPresenceOn, discordPresenceOnProvider;
import '../../../services/file_trash.dart' show trashName;
import '../../widgets/power_tile.dart';
import 'db_switch.dart';
import 'section_page.dart';

/// 1.25.1 一般: the app itself rather than playing — the window and Discord
/// (Windows), battery saving (Android), how files are deleted.
class GeneralSettingsPage extends ConsumerWidget {
  const GeneralSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    return SettingsSectionPage(title: '一般', children: [
      if (Platform.isWindows) ...[
        DbSwitch(
          keyName: 'close_to_tray',
          icon: Icons.minimize,
          title: '關閉視窗時縮到系統匣繼續播放',
          subtitle: '開啟後按 ✕ 會縮到右下角系統匣，音樂繼續播；要結束請在系統匣圖示按右鍵 → 結束。關閉時按 ✕ 就是結束',
          onChanged: DesktopTray.setEnabled,
        ),
        const DbSwitch(
          keyName: 'start_with_windows',
          icon: Icons.power_settings_new,
          title: '開機時自動啟動',
          subtitle: '登入 Windows 時打開 OuOPlayer（系統匣選項開著時，直接縮在系統匣）',
          onChanged: DesktopTray.setStartWithWindows,
        ),
        if (DiscordPresenceOn.offered)
          SettingSwitch(
            secondary: const Icon(Icons.headset_outlined),
            title: const Text('在 Discord 顯示正在聽的歌'),
            subtitle: const Text('Discord 開著時顯示歌名、歌手和進度，暫停時不顯示'),
            value: ref.watch(discordPresenceOnProvider),
            onChanged: ref.read(discordPresenceOnProvider.notifier).set,
          ),
      ],
      if (Platform.isAndroid) const PowerTile(),
      SettingSwitch(
        secondary: const Icon(Icons.delete_forever_outlined),
        title: const Text('刪除檔案時直接永久刪除'),
        subtitle: Text(s.deletePermanently
            ? '已開啟：刪除的檔案無法還原。不是 OuOPlayer 下載的檔案，系統會再請你確認一次'
            : '關閉時，刪除的檔案會移到$trashName，可以還原'),
        value: s.deletePermanently,
        onChanged: n.setDeletePermanently,
      ),
    ]);
  }
}
