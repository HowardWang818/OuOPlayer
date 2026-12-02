// 1.25.2: a downloaded podcast episode's message has no 「更改」 (which picks
// the playlists a song goes into): an episode is not a song in the library.
import 'package:flutter_test/flutter_test.dart';
import 'package:ouoplayer/app.dart' show downloadDoneMessage;
import 'package:ouoplayer/services/download_service.dart';

DownloadTask task({String title = '第 1 集', String? playlistName, int? playlistId}) =>
    DownloadTask(id: '1', url: 'https://example.com/1.mp3', kind: DownloadKind.values.first, title: title, playlistName: playlistName, playlistId: playlistId);

void main() {
  test('Podcast 單集下載完：只說已下載，沒有「更改」', () {
    final t = task()..saveTo = r'C:\podcasts\1.mp3';
    expect(downloadDoneMessage(t), ('已下載「第 1 集」', false));
  });

  test('歌曲下載完：說加到哪裡，照樣有「更改」', () {
    expect(downloadDoneMessage(task(title: '夜に駆ける')), ('已下載「夜に駆ける」', true));
    expect(downloadDoneMessage(task(title: '夜に駆ける', playlistName: '通勤', playlistId: 3)), ('已下載「夜に駆ける」，已加入「通勤」', true));
    expect(downloadDoneMessage(task(title: '夜に駆ける')..like = true), ('已下載「夜に駆ける」，已加入已按讚的歌曲', true));
  });

  test('播放清單連結下載完：沒有「更改」', () {
    final t = DownloadTask(id: '2', url: 'https://example.com/list', kind: DownloadKind.values.first, playlist: true, playlistName: '合輯');
    expect(downloadDoneMessage(t), ('已下載「合輯」', false));
  });
}
