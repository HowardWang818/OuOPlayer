import 'package:audio_service/audio_service.dart';

import 'audio_handler.dart';
import 'debug_log.dart';

/// 1.28.0: what the media session hands over — the car, the notification,
/// the lock screen, headset and steering-wheel keys — goes through here, so
/// the 播放紀錄 can tell those presses from the app's own.
class SessionCommands extends CompositeAudioHandler {
  SessionCommands(this.handler) : super(handler);

  final OuoAudioHandler handler;

  static const from = '車子／通知列／耳機';

  void _note(String what) => DebugLog.play.add('$from：$what');

  @override
  Future<void> play() {
    handler.cause = from;
    return super.play();
  }

  @override
  Future<void> pause() {
    handler.cause = from;
    return super.pause();
  }

  @override
  Future<void> stop() {
    handler.cause = from;
    return super.stop();
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) {
    _note('按鍵 ${switch (button) { MediaButton.media => '播放／暫停', MediaButton.next => '下一首', MediaButton.previous => '上一首' }}');
    handler.cause = from;
    return super.click(button).whenComplete(() => handler.cause = null);
  }

  @override
  Future<void> skipToNext() {
    _note('下一首');
    return super.skipToNext();
  }

  @override
  Future<void> skipToPrevious() {
    _note('上一首');
    return super.skipToPrevious();
  }

  @override
  Future<void> skipToQueueItem(int index) {
    _note('跳到佇列第 ${index + 1} 首');
    return super.skipToQueueItem(index);
  }

  @override
  Future<void> seek(Duration position) {
    _note('跳到 ${position.inSeconds} 秒');
    return super.seek(position);
  }

  @override
  Future<void> fastForward() {
    _note('快轉');
    return super.fastForward();
  }

  @override
  Future<void> rewind() {
    _note('倒退');
    return super.rewind();
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) {
    _note('自訂按鈕 $name');
    return super.customAction(name, extras);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) {
    _note('隨機 ${shuffleMode.name}');
    return super.setShuffleMode(shuffleMode);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) {
    _note('重複 ${repeatMode.name}');
    return super.setRepeatMode(repeatMode);
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) {
    DebugLog.car.add('點 $mediaId');
    handler.cause = from;
    return super.playFromMediaId(mediaId, extras).whenComplete(() => handler.cause = null);
  }

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) {
    DebugLog.car.add('語音播放「$query」');
    handler.cause = from;
    return super.playFromSearch(query, extras).whenComplete(() => handler.cause = null);
  }

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) {
    DebugLog.car.add('搜尋「$query」');
    return super.search(query, extras);
  }

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) {
    DebugLog.car.add('打開 $parentMediaId');
    return super.getChildren(parentMediaId, options);
  }

  @override
  Future<void> onTaskRemoved() {
    _note('App 被滑掉');
    return super.onTaskRemoved();
  }

  @override
  Future<void> onNotificationDeleted() {
    _note('通知被滑掉');
    return super.onNotificationDeleted();
  }
}
