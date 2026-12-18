import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/track.dart';
import '../../../providers/providers.dart';
import '../devices_page.dart';
import 'section_page.dart';

/// 藍牙與車用 (Android only): headphones and Android Auto.
class DevicesSettingsPage extends ConsumerWidget {
  const DevicesSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    return SettingsSectionPage(title: '藍牙與車用', children: [
      SwitchListTile(
        secondary: const Icon(Icons.bluetooth_audio),
        title: const Text('藍牙耳機連線時自動播放'),
        subtitle: const Text('接續上次的播放佇列；斷線時一律自動暫停'),
        value: s.btAutoPlay,
        onChanged: n.setBtAutoPlay,
      ),
      ListTile(
        leading: const Icon(Icons.devices),
        title: const Text('藍牙裝置'),
        subtitle: const Text('掃描、配對與連接'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const DevicesPage())),
      ),
      // 1.27.4: one row, its choices in a drop-down (不選擇 by default).
      // 1.28.2: also 已按讚的歌曲 and each playlist (its own queue).
      ListTile(
        leading: const Icon(Icons.directions_car_filled_outlined),
        title: const Text('連上車子時切回音樂'),
        subtitle: const Text('在別處聽 Podcast 後連上 Android Auto，記下 Podcast 聽到哪，改播音樂'),
        trailing: _CarMusicMenu(value: s.carMusic, onChanged: n.setCarMusic),
      ),
      // 1.27.8: what sits either side of play while an episode plays.
      ListTile(
        leading: const Icon(Icons.swap_horiz),
        title: const Text('Podcast 左右鍵'),
        subtitle: const Text('車上和通知列，播放鍵左右兩邊'),
        trailing: DropdownButton<PodcastSideKeys>(
          value: s.podcastSideKeys,
          underline: const SizedBox.shrink(),
          items: [for (final k in PodcastSideKeys.values) DropdownMenuItem(value: k, child: Text(k.label))],
          onChanged: (v) {
            if (v != null) n.setPodcastSideKeys(v);
          },
        ),
      ),
      ListTile(
        leading: const Icon(Icons.directions_car_outlined),
        title: const Text('Android Auto'),
        subtitle: const Text('在車上瀏覽播放清單、專輯、Podcast'),
        trailing: const Icon(Icons.help_outline),
        onTap: () => showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('在 Android Auto 使用 OuOPlayer'),
            content: const Text('Android Auto 預設只顯示從 Play 商店安裝的 App，所以要先開啟「不明來源」：\n\n'
                '1. 打開手機的 Android Auto 設定（設定 → 已連結的裝置 → Android Auto，或在設定裡搜尋「Android Auto」）。\n'
                '2. 往下找到「版本」，連續點擊約 10 次，出現提示後允許開啟開發人員設定。\n'
                '3. 右上角「⋮」→「開發人員設定」→ 勾選「不明來源」。\n'
                '4. 重新連接車子，OuOPlayer 就會出現在車上的媒體 App 裡。'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
          ),
        ),
      ),
    ]);
  }
}

/// 1.28.2 連上車子時切回音樂: 不選擇／音樂庫／上次的佇列／已按讚的歌曲／
/// each playlist. A list no longer there shows as 音樂庫 (what the car then
/// plays); long names are cut short.
class _CarMusicMenu extends ConsumerWidget {
  const _CarMusicMenu({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  static const maxWidth = 150.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider).value;
    final choices = <(String, String)>[
      for (final c in CarMusic.values) (c.name, c.label),
      (carMusicFavorites, '已按讚的歌曲'),
      for (final p in lists ?? const <Playlist>[]) ('playlist:${p.id}', p.name),
    ];
    final String? shown;
    if (choices.any((c) => c.$1 == value)) {
      shown = value;
    } else if (!isCarMusicList(value)) {
      shown = CarMusic.off.name;
    } else {
      // Playlists still loading: nothing shown yet; else the list is gone.
      shown = lists == null ? null : CarMusic.library.name;
    }
    Widget label(String text) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    return DropdownButton<String>(
      value: shown,
      underline: const SizedBox.shrink(),
      items: [for (final c in choices) DropdownMenuItem(value: c.$1, child: label(c.$2))],
      selectedItemBuilder: (_) => [for (final c in choices) Align(alignment: Alignment.centerRight, child: label(c.$2))],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}
