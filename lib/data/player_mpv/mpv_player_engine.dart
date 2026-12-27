import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../domain/models/player_settings.dart';
import '../../domain/player/player_engine.dart';

/// 基于 media_kit (libmpv + FFmpeg) 的四端硬解播放器引擎实现
class MpvPlayerEngine implements PlayerEngine {
  final Player player;
  late final VideoController controller;

  MpvPlayerEngine({PlayerSettings? initialSettings})
      : player = Player(
          configuration: PlayerConfiguration(
            bufferSize: (initialSettings?.cacheSizeMb ?? 64) * 1024 * 1024,
            logLevel: MPVLogLevel.warn,
          ),
        ) {
    controller = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration:
            (initialSettings?.hwDecMode ?? HwDecMode.autoSafe) !=
                HwDecMode.software,
      ),
    );
  }

  @override
  Stream<bool> get playingStream => player.stream.playing;

  @override
  Stream<bool> get bufferingStream => player.stream.buffering;

  @override
  Stream<Duration> get positionStream => player.stream.position;

  @override
  Stream<Duration> get durationStream => player.stream.duration;

  @override
  Stream<Duration> get bufferStream => player.stream.buffer;

  @override
  Stream<double> get volumeStream => player.stream.volume;

  @override
  Stream<double> get rateStream => player.stream.rate;

  @override
  Stream<List<EngineTrack>> get audioTracksStream =>
      player.stream.tracks.map(
        (tracks) => tracks.audio
            .where((t) => t.id != 'auto' && t.id != 'no')
            .map(
              (t) => EngineTrack(
                id: t.id,
                title: t.title ?? '',
                language: t.language,
              ),
            )
            .toList(),
      );

  @override
  Stream<List<EngineTrack>> get subtitleTracksStream =>
      player.stream.tracks.map((tracks) {
        final result = <EngineTrack>[
          const EngineTrack(id: 'no', title: '关闭', isNone: true),
        ];
        for (final t in tracks.subtitle) {
          if (t.id == 'auto' || t.id == 'no') continue;
          result.add(
            EngineTrack(
              id: t.id,
              title: t.title ?? '',
              language: t.language,
              isExternal: t.uri,
            ),
          );
        }
        return result;
      });

  @override
  Stream<EngineTrack?> get activeAudioTrackStream =>
      player.stream.track.map((t) {
        final audio = t.audio;
        if (audio.id == 'no') return null;
        return EngineTrack(
          id: audio.id,
          title: audio.title ?? '',
          language: audio.language,
        );
      });

  @override
  Stream<EngineTrack?> get activeSubtitleTrackStream =>
      player.stream.track.map((t) {
        final sub = t.subtitle;
        if (sub.id == 'no') {
          return const EngineTrack(id: 'no', title: '关闭', isNone: true);
        }
        return EngineTrack(
          id: sub.id,
          title: sub.title ?? '',
          language: sub.language,
          isExternal: sub.uri,
        );
      });

  @override
  Stream<String> get errorStream => player.stream.error;

  @override
  bool get isPlaying => player.state.playing;

  @override
  Duration get position => player.state.position;

  @override
  Duration get duration => player.state.duration;

  @override
  double get volume => player.state.volume;

  @override
  double get rate => player.state.rate;

  @override
  Future<void> applySettings(PlayerSettings settings) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await _safeSetProperty(platform, 'hwdec', settings.hwDecMode.mpvValue);
      await _safeSetProperty(platform, 'cache', 'yes');
      final bytes = settings.cacheSizeMb * 1024 * 1024;
      await _safeSetProperty(platform, 'demuxer-max-bytes', '$bytes');
      await _safeSetProperty(platform, 'demuxer-max-back-bytes', '${bytes ~/ 4}');
      await _safeSetProperty(platform, 'sub-auto', 'fuzzy');
      await _safeSetProperty(platform, 'ytdl', 'no');
      // HLS / m3u8 多 TS 分片时长解析与跨分片 Seek 优化
      await _safeSetProperty(platform, 'force-seekable', 'yes');
      await _safeSetProperty(platform, 'hls-bitrate', 'max');
      await _safeSetProperty(platform, 'hr-seek', 'yes');
      await _safeSetProperty(platform, 'demuxer-lavf-o', 'allowed_extensions=ALL');
    }
    await player.setRate(settings.defaultSpeed);
  }

  Future<void> _safeSetProperty(
    NativePlayer platform,
    String name,
    String value,
  ) async {
    try {
      await platform.setProperty(name, value);
    } catch (_) {
      // 忽略当前 libmpv 构建不支持的可选属性
    }
  }

  @override
  Future<void> open({
    required String url,
    Duration startPosition = Duration.zero,
    Map<String, String>? headers,
    bool autoPlay = true,
  }) async {
    await player.open(
      Media(
        url,
        start: startPosition > Duration.zero ? startPosition : null,
        httpHeaders: headers,
      ),
      play: autoPlay,
    );
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> playOrPause() => player.playOrPause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      player.setVolume(volume.clamp(0.0, 100.0));

  @override
  Future<void> setRate(double rate) => player.setRate(rate.clamp(0.5, 3.0));

  @override
  Future<void> setAudioTrack(String trackId) async {
    final track = player.state.tracks.audio.firstWhere(
      (t) => t.id == trackId,
      orElse: AudioTrack.auto,
    );
    await player.setAudioTrack(track);
  }

  @override
  Future<void> setSubtitleTrack(String trackId) async {
    if (trackId == 'no') {
      await player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final track = player.state.tracks.subtitle.firstWhere(
      (t) => t.id == trackId,
      orElse: SubtitleTrack.auto,
    );
    await player.setSubtitleTrack(track);
  }

  @override
  Future<void> loadExternalSubtitle({
    required String url,
    String? title,
    String? language,
  }) async {
    await player.setSubtitleTrack(
      SubtitleTrack.uri(
        url,
        title: title,
        language: language,
      ),
    );
  }

  @override
  Future<DecoderStats> getDecoderStats() async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return const DecoderStats(hwdecCurrent: 'N/A');
    }

    String readOr(String value, String fallback) =>
        value.trim().isEmpty ? fallback : value.trim();

    final results = await Future.wait([
      _safeGetProperty(platform, 'hwdec-current'),
      _safeGetProperty(platform, 'video-codec'),
      _safeGetProperty(platform, 'audio-codec-name'),
      _safeGetProperty(platform, 'width'),
      _safeGetProperty(platform, 'height'),
      _safeGetProperty(platform, 'estimated-vf-fps'),
      _safeGetProperty(platform, 'file-format'),
      _safeGetProperty(platform, 'playlist-count'),
    ]);

    return DecoderStats(
      hwdecCurrent: readOr(results[0], 'no'),
      videoCodec: readOr(results[1], '-'),
      audioCodec: readOr(results[2], '-'),
      width: int.tryParse(results[3]) ?? 0,
      height: int.tryParse(results[4]) ?? 0,
      fps: double.tryParse(results[5]) ?? 0,
      fileFormat: readOr(results[6], '-'),
      playlistCount: int.tryParse(results[7]) ?? 1,
    );
  }

  Future<String> _safeGetProperty(NativePlayer platform, String name) async {
    try {
      return await platform.getProperty(name);
    } catch (_) {
      return '';
    }
  }

  @override
  Future<void> dispose() => player.dispose();
}
