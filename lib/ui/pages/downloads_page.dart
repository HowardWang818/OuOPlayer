import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../services/network_check.dart';
import '../../services/download_service.dart';
import '../../theme/app_theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/links.dart';
import 'download_detail_page.dart';
import '../widgets/song_actions.dart' show showSongMenu;
import '../widgets/track_links.dart' show showInFolder;
import 'help_page.dart';
import '../widgets/empty_state.dart';
import '../widgets/cover_progress.dart';
import '../widgets/download_actions.dart';
import '../../services/download_match.dart' show isPlaylistUrl;
import '../../services/download_target.dart';
import '../../services/mv/mv_service.dart' show mvSizeMb;

/// youtube-dl-gui style downloader: paste URL → pick format → queue with progress.
class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  final _ctrl = TextEditingController();
  bool _playlist = false;

  /// 1.29.0 一起下載 MV.
  bool _mv = false;
  bool _direct = false;
  String? _toolStatus;
  String? _version;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refreshVersion();
  }

  Future<void> _refreshVersion() async {
    final yt = ref.read(downloadServiceProvider).ytdlp;
    if (yt == null) return;
    try {
      final ready = await yt.isReady();
      final v = ready ? await yt.version() : null;
      if (mounted) setState(() => _version = ready ? (v ?? '已安裝') : null);
    } catch (_) {}
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _ctrl.text = data!.text!.trim();
  }

  Future<void> _start() async {
    final urls = _ctrl.text.split(RegExp(r'\s+')).where((u) => u.startsWith('http')).toList();
    if (urls.isEmpty) {
      toast(context, '請輸入有效的網址');
      return;
    }
    if (!await acceptDownloadTerms(context) || !mounted) return;
    if (!await okToDownload(context, warn: ref.read(settingsProvider).wifiWarning) || !mounted) return;
    // Single songs go into the playlist picked (asked at most once an hour);
    // playlist links make their own.
    bool single(String u) => !_playlist && !isPlaylistUrl(u);
    DownloadTarget? target;
    if (urls.any(single)) {
      target = await pickDownloadTarget(context);
      if (target == null || !mounted) return;
    }
    final svc = ref.read(downloadServiceProvider);
    final fmt = ref.read(settingsProvider).ytFormat;
    for (final u in urls) {
      svc.add(u,
          kind: _direct ? DownloadKind.direct : null,
          format: fmt,
          playlist: _playlist,
          playlistId: single(u) ? target?.playlistId : null,
          playlistName: single(u) ? target?.name : null,
          mv: _mv);
    }
    _ctrl.clear();
  }

  Future<void> _installOrUpdate() async {
    final yt = ref.read(downloadServiceProvider).ytdlp;
    if (yt == null) return;
    setState(() => _busy = true);
    try {
      if (!await yt.isReady()) {
        await yt.prepare((s) => mounted ? setState(() => _toolStatus = s) : null);
      } else {
        setState(() => _toolStatus = '正在更新 yt-dlp…');
        final msg = await yt.update();
        ref.read(settingsProvider.notifier).setYtLastUpdate(DateTime.now());
        setState(() => _toolStatus = msg);
      }
    } catch (e) {
      setState(() => _toolStatus = '失敗：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      _refreshVersion();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(downloadsProvider).value ?? const [];
    final settings = ref.watch(settingsProvider);
    final svc = ref.read(downloadServiceProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final hasYt = svc.ytdlp != null;

    return Scaffold(
      appBar: AppBar(title: const Text('下載'), actions: [
        IconButton(
          tooltip: 'Help',
          icon: const Icon(Icons.help_outline),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpPage())),
        ),
        if (tasks.any((t) => !t.active)) TextButton(
            onPressed: () async {
              if (await confirmDelete(context,
                  title: '清除已完成的下載紀錄？', message: '只會清除清單上的紀錄，已下載的檔案不會被刪除。', action: '清除')) {
                svc.clearFinished();
              }
            },
            child: const Text('清除已完成'),
          ),
      ]),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _ctrl,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: '貼上影片 / 音樂 / 播放清單網址（可一次貼多個）',
              prefixIcon: const Icon(Icons.link),
              suffixIcon: IconButton(icon: const Icon(Icons.content_paste), tooltip: '貼上', onPressed: _paste),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (hasYt && !_direct)
              DropdownButton<String>(
                value: settings.ytFormat,
                underline: const SizedBox(),
                items: const [
                  // 較慢 = re-encoded on the phone; 較快 = usually just repackaged.
                  DropdownMenuItem(value: 'mp3', child: Text('MP3（較慢）')),
                  DropdownMenuItem(value: 'm4a', child: Text('M4A（較快）')),
                  DropdownMenuItem(value: 'opus', child: Text('Opus（較快）')),
                  DropdownMenuItem(value: 'flac', child: Text('FLAC（較慢）')),
                  DropdownMenuItem(value: 'best', child: Text('原始最佳音質（較快）')),
                ],
                onChanged: (v) => ref.read(settingsProvider.notifier).setYtFormat(v!),
              ),
            if (hasYt && !_direct)
              FilterChip(
                label: const Text('下載整個播放清單'),
                selected: _playlist,
                onSelected: (v) => setState(() => _playlist = v),
              ),
            // 1.29.0: each song's MV too (很佔空間, said beside it).
            if (hasYt && !_direct)
              FilterChip(
                avatar: const Icon(Icons.tv, size: 18),
                label: Text(_mv ? '一起下載 MV（很佔空間，一首約 ${mvSizeMb(settings.mvHeight)} MB）' : '一起下載 MV'),
                selected: _mv,
                onSelected: (v) => setState(() => _mv = v),
              ),
            FilterChip(
              label: const Text('直接下載檔案'),
              selected: _direct || !hasYt,
              onSelected: hasYt ? (v) => setState(() => _direct = v) : null,
            ),
            FilledButton.icon(onPressed: _start, icon: const Icon(Icons.download), label: const Text('下載')),
          ]),
        ),
        if (hasYt)
          Card(
            margin: const EdgeInsets.all(16),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Icon(_version == null ? Icons.build_circle_outlined : Icons.check_circle, color: _version == null ? muted : AppTheme.accent(context)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_version == null ? 'yt-dlp 尚未安裝' : 'yt-dlp $_version', style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(_toolStatus ?? '下載位置：${settings.downloadDir}', style: TextStyle(fontSize: 12, color: muted)),
                  ]),
                ),
                _busy
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                    : TextButton(onPressed: _installOrUpdate, child: Text(_version == null ? '安裝' : '更新')),
              ]),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('請只下載你有權利保存的內容，並遵守來源網站的服務條款與著作權法。',
              style: TextStyle(fontSize: 12, color: muted)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text.rich(
            TextSpan(style: TextStyle(fontSize: 12, color: muted), children: [
              const TextSpan(text: '如果平台不支援，可以使用 '),
              TextSpan(
                text: 'Soundiiz',
                style: TextStyle(color: AppTheme.accent(context), decoration: TextDecoration.underline),
                recognizer: TapGestureRecognizer()..onTap = () => openExternal(context, 'https://soundiiz.com'),
              ),
              const TextSpan(text: ' 轉換歌單。'),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        if (tasks.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: EmptyState(icon: Icons.download_rounded, title: '尚無下載'),
          ),
        for (final t in tasks) _TaskTile(task: t),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
          child: Text(downloadTerms, style: TextStyle(fontSize: 12, color: muted)),
        ),
      ]),
    );
  }
}

/// ⋮ of a finished download: the song menu, as in the library (1.20.10),
/// with 從下載清單移除; a playlist download: 打開資料夾 and 從下載清單移除.
class _DoneMenu extends ConsumerWidget {
  const _DoneMenu({required this.task});
  final DownloadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      IconButton(icon: const Icon(Icons.more_vert), tooltip: '更多', onPressed: () => _open(context, ref));

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    if (!context.mounted) return;
    if (await confirmDelete(context, title: '從下載清單移除？', message: '只會移除這筆紀錄，已下載的檔案不會被刪除。')) {
      ref.read(downloadServiceProvider).remove(task);
    }
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final song = await ref.read(downloadServiceProvider).songOf(task);
    if (!context.mounted) return;
    final removeEntry = (label: '從下載清單移除', run: () => _remove(context, ref));
    if (song != null) {
      await showSongMenu(context, ref, song, extra: [removeEntry]);
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const Divider(),
          if (task.files.isNotEmpty) ListTile(title: const Text('打開資料夾'), onTap: () => Navigator.pop(ctx, 'folder')),
          ListTile(title: const Text('從下載清單移除'), onTap: () => Navigator.pop(ctx, 'remove')),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (picked == 'folder') {
      await showInFolder(context, task.files.first);
    } else if (picked == 'remove') {
      await _remove(context, ref);
    }
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});
  final DownloadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final svc = ref.read(downloadServiceProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final (icon, color) = downloadStatusIcon(task.status, muted, AppTheme.accent(context));
    final failed = task.status == DownloadStatus.failed;
    // Errors can be long; the list only hints, the detail page shows everything.
    final statusText = failed ? '失敗，點擊查看原因' : downloadStatusText(task);
    return ListTile(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DownloadDetailPage(taskId: task.id))),
      leading: task.art == null && task.status != DownloadStatus.running && task.status != DownloadStatus.queued
          ? Icon(icon, color: color)
          : CoverProgress(art: task.art, task: task),
      title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: failed ? Colors.redAccent : muted)),
        if (task.status == DownloadStatus.running)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: LinearProgressIndicator(value: task.progress > 0 ? task.progress : null, minHeight: 3),
          ),
      ]),
      trailing: switch (task.status) {
        DownloadStatus.queued || DownloadStatus.running =>
          IconButton(icon: const Icon(Icons.close), tooltip: '取消', onPressed: () => svc.cancel(task)),
        DownloadStatus.failed || DownloadStatus.cancelled =>
          IconButton(icon: const Icon(Icons.refresh), tooltip: '重試', onPressed: () => svc.retry(task)),
        DownloadStatus.done => _DoneMenu(task: task),
      },
    );
  }
}
