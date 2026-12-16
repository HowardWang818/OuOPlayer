import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart' show carConnectedProvider;
import '../../../config/version.dart';
import '../../../providers/providers.dart';
import '../../../services/debug_log.dart';
import '../../../services/volume_normalizer.dart' show songGainProvider;
import '../../widgets/dialogs.dart';
import 'section_page.dart';

/// 1.28.0 開發人員選項 (關於與更新 → version tapped 7 times): what happened
/// lately, to send to the developer.
class DeveloperSettingsPage extends ConsumerStatefulWidget {
  const DeveloperSettingsPage({super.key});

  /// App, Android and phone (the top of what is shared).
  static Future<String> deviceText() async {
    final lines = ['OuOPlayer $appVersion'];
    if (Platform.isAndroid) {
      try {
        final m = await const MethodChannel('ouo/device').invokeMapMethod<String, dynamic>('info');
        if (m != null) lines.add('Android ${m['android']}（SDK ${m['sdk']}）• ${m['model']}');
      } catch (_) {}
    } else {
      lines.add(Platform.operatingSystemVersion);
    }
    return lines.join('\n');
  }

  /// Everything, for 分享.
  static Future<String> shareText() async => [
        await deviceText(),
        '',
        '== 播放紀錄 ==',
        ...DebugLog.merged([DebugLog.play, DebugLog.car]),
        '',
        '== 錯誤紀錄 ==',
        ...DebugLog.errors.lines,
      ].join('\n');

  @override
  ConsumerState<DeveloperSettingsPage> createState() => _DeveloperSettingsPageState();
}

class _DeveloperSettingsPageState extends ConsumerState<DeveloperSettingsPage> {
  late Future<String> _device = DeveloperSettingsPage.deviceText();
  late Future<Map<String, dynamic>?> _output = _readOutput();

  static Future<Map<String, dynamic>?> _readOutput() async {
    if (!Platform.isAndroid) return null;
    try {
      return await const MethodChannel('ouo/device').invokeMapMethod<String, dynamic>('output');
    } catch (_) {
      return null;
    }
  }

  Future<void> _share() async {
    final text = await DeveloperSettingsPage.shareText();
    if (!mounted) return;
    if (Platform.isAndroid) {
      await const MethodChannel('ouo/share').invokeMethod('text', {'text': text});
    } else {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) toast(context, '已複製紀錄');
    }
  }

  Future<void> _clear() async {
    if (!await confirmDelete(context, title: '清除紀錄？', message: '播放紀錄、車機紀錄、錯誤紀錄都會清除', action: '清除')) return;
    await DebugLog.clearAll();
    if (mounted) toast(context, '已清除紀錄');
  }

  @override
  Widget build(BuildContext context) {
    final n = ref.read(settingsProvider.notifier);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final car = ref.watch(carConnectedProvider).value ?? false;
    final gain = ref.watch(songGainProvider);
    return ValueListenableBuilder<int>(
      valueListenable: DebugLog.changes,
      builder: (context, revision, child) => SettingsSectionPage(title: '開發人員選項', children: [
        SwitchListTile(
          secondary: const Icon(Icons.developer_mode),
          title: const Text('開發人員選項'),
          value: true,
          onChanged: (_) {
            n.setDevOptions(false);
            if (!SettingsOnOnePage.of(context)) Navigator.of(context).maybePop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.receipt_long_outlined),
          title: const Text('播放紀錄'),
          subtitle: Text('${DebugLog.play.lines.length + DebugLog.car.lines.length} 筆', style: TextStyle(color: muted)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => LogPage(title: '播放紀錄', lines: () => DebugLog.merged([DebugLog.play, DebugLog.car])))),
        ),
        ListTile(
          leading: const Icon(Icons.error_outline),
          title: const Text('錯誤紀錄'),
          subtitle: Text('${DebugLog.errors.lines.length} 筆', style: TextStyle(color: muted)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LogPage(title: '錯誤紀錄', lines: () => DebugLog.errors.lines))),
        ),
        FutureBuilder<String>(
          future: _device,
          builder: (_, snap) => ListTile(
            leading: const Icon(Icons.phone_android),
            title: const Text('裝置資訊'),
            subtitle: Text(snap.data ?? '…', style: TextStyle(color: muted)),
            trailing: IconButton(
              tooltip: '複製',
              icon: const Icon(Icons.copy),
              onPressed: snap.data == null
                  ? null
                  : () async {
                      await Clipboard.setData(ClipboardData(text: snap.data!));
                      if (context.mounted) toast(context, '已複製');
                    },
            ),
          ),
        ),
        FutureBuilder<Map<String, dynamic>?>(
          future: _output,
          builder: (_, snap) {
            final o = snap.data;
            final outputs = (o?['outputs'] as List?)?.cast<String>() ?? const <String>[];
            return ListTile(
              leading: const Icon(Icons.speaker_outlined),
              title: const Text('目前的聲音狀態'),
              subtitle: Text(
                [
                  if (o != null) '輸出：${o['route'] ?? '—'}',
                  if (outputs.isNotEmpty) '連接中：${outputs.join('、')}',
                  if (Platform.isAndroid) 'Android Auto：${car ? '已連線' : '未連線'}',
                  '音量平衡：${gain == null ? '—' : '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB'}',
                ].join('\n'),
                style: TextStyle(color: muted),
              ),
              trailing: IconButton(
                tooltip: '重新整理',
                icon: const Icon(Icons.refresh),
                onPressed: () => setState(() {
                  _output = _readOutput();
                  _device = DeveloperSettingsPage.deviceText();
                }),
              ),
            );
          },
        ),
        ListTile(
          leading: Icon(Platform.isAndroid ? Icons.share_outlined : Icons.copy),
          title: Text(Platform.isAndroid ? '分享紀錄' : '複製紀錄'),
          subtitle: Text('裝置資訊、播放紀錄、錯誤紀錄', style: TextStyle(color: muted)),
          onTap: _share,
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('清除紀錄'),
          onTap: _clear,
        ),
      ]),
    );
  }
}

/// One log, newest first; long-press a line to copy it.
class LogPage extends StatelessWidget {
  const LogPage({super.key, required this.title, required this.lines});
  final String title;
  final List<String> Function() lines;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ValueListenableBuilder<int>(
        valueListenable: DebugLog.changes,
        builder: (context, revision, child) {
          final list = lines().reversed.toList();
          if (list.isEmpty) return const Center(child: Text('沒有紀錄'));
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) => ListTile(
              dense: true,
              title: Text(list[i], style: const TextStyle(fontSize: 13)),
              onLongPress: () async {
                await Clipboard.setData(ClipboardData(text: list[i]));
                if (context.mounted) toast(context, '已複製');
              },
            ),
          );
        },
      ),
    );
  }
}
