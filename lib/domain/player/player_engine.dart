import '../models/player_settings.dart';

class EngineTrack {
  final String id;
  final String title;
  final String? language;
  final bool isExternal;
  final bool isNone;
  final bool isDefault;

  const EngineTrack({
    required this.id,
    required this.title,
    this.language,
    this.isExternal = false,
    this.isNone = false,
    this.isDefault = false,
  });

  String get displayLabel {
    if (isNone) return '关闭';
    final parts = <String>[];
    if (title.trim().isNotEmpty) {
      parts.add(title.trim());
    } else if (language != null && language!.trim().isNotEmpty) {
      parts.add(language!.toUpperCase());
    } else {
      parts.add('轨道 $id');
    }
    if (isExternal) parts.add('外挂');
    return parts.join(' · ');
  }
}

class DecoderStats {
  final String hwdecCurrent;
  final String videoCodec;
  final String audioCodec;
  final int width;
  final int height;
  final double fps;
  final String fileFormat;
  final int playlistCount;
  final int videoBitrate;
  final bool seekable;

  const DecoderStats({
    this.hwdecCurrent = '检测中...',
    this.videoCodec = '-',
    this.audioCodec = '-',
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.fileFormat = '-',
    this.playlistCount = 1,
    this.videoBitrate = 0,
    this.seekable = true,
  });

  bool get isHardwareDecoding =>
      hwdecCurrent.isNotEmpty &&
      hwdecCurrent != 'no' &&
      hwdecCurrent != '检测中...';
}

/// 跨内核播放器引擎抽象接口（默认 libmpv / media_kit，预留 iOS 原生 KSPlayer / AVPlayer 替换）
abstract class PlayerEngine {
  Stream<bool> get playingStream;
  Stream<bool> get bufferingStream;
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<Duration> get bufferStream;
  Stream<double> get volumeStream;
  Stream<double> get rateStream;
  Stream<List<EngineTrack>> get audioTracksStream;
  Stream<List<EngineTrack>> get subtitleTracksStream;
  Stream<EngineTrack?> get activeAudioTrackStream;
  Stream<EngineTrack?> get activeSubtitleTrackStream;
  Stream<String> get errorStream;

  bool get isPlaying;
  Duration get position;
  Duration get duration;
  double get volume;
  double get rate;

  Future<void> applySettings(PlayerSettings settings);

  Future<void> open({
    required String url,
    Duration startPosition = Duration.zero,
    Map<String, String>? headers,
    bool autoPlay = true,
    bool forceHlsDemuxer = false,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setRate(double rate);

  Future<void> setAudioTrack(String trackId);
  Future<void> setSubtitleTrack(String trackId);
  Future<void> loadExternalSubtitle({
    required String url,
    String? title,
    String? language,
  });

  Future<DecoderStats> getDecoderStats();
  Future<void> dispose();
}
