import 'package:audio_service/audio_service.dart';

/// 播放控制器与系统媒体会话（通知栏/锁屏/耳机按键）之间的桥接接口。
abstract class MusicAudioController {
  Future<void> audioPlay();
  Future<void> audioPause();
  Future<void> audioSkipToNext();
  Future<void> audioSkipToPrevious();
  Future<void> audioSeek(Duration position);
  Future<void> audioStop();
}

/// audio_service 处理器：将系统媒体按钮事件转发给播放器，并接收播放状态更新。
class MusicAudioHandler extends BaseAudioHandler with SeekHandler {
  MusicAudioController? controller;

  @override
  Future<void> play() async {
    await controller?.audioPlay();
  }

  @override
  Future<void> pause() async {
    await controller?.audioPause();
  }

  @override
  Future<void> skipToNext() async {
    await controller?.audioSkipToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    await controller?.audioSkipToPrevious();
  }

  @override
  Future<void> seek(Duration position) async {
    await controller?.audioSeek(position);
  }

  @override
  Future<void> stop() async {
    await controller?.audioStop();
    await super.stop();
  }

  void publishMediaItem(MediaItem item) {
    mediaItem.add(item);
  }

  void publishQueue(List<MediaItem> items) {
    queue.add(items);
  }

  void publishPlaybackState(PlaybackState state) {
    playbackState.add(state);
  }
}
