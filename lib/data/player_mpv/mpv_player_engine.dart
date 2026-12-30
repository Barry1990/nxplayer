import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../domain/models/player_settings.dart';
import '../../domain/player/player_engine.dart';

/// 基于 media_kit (libmpv + FFmpeg) 的四端硬解播放器引擎实现
class MpvPlayerEngine implements PlayerEngine {
  final Player player;
  late final VideoController controller;
  String _currentFileFormat = '';
  bool _formatCheckedForCurrentMedia = false;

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
  Stream<List<EngineTrack>> get audioTracksStream => player.stream.tracks.map(
    (tracks) => tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .map(
          (t) => EngineTrack(
            id: t.id,
            title: t.title ?? '',
            language: t.language,
            isDefault: t.isDefault ?? false,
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
              isDefault: t.isDefault ?? false,
            ),
          );
        }
        return result;
      });

  @override
  Stream<EngineTrack?> get activeAudioTrackStream =>
      player.stream.track.map((t) {
        final audio = t.audio;
        if (audio.id == 'no' || audio.id == 'auto') return null;
        return EngineTrack(
          id: audio.id,
          title: audio.title ?? '',
          language: audio.language,
          isDefault: audio.isDefault ?? false,
        );
      });

  @override
  Stream<EngineTrack?> get activeSubtitleTrackStream =>
      player.stream.track.map((t) {
        final sub = t.subtitle;
        if (sub.id == 'no') {
          return const EngineTrack(id: 'no', title: '关闭', isNone: true);
        }
        if (sub.id == 'auto') return null;
        return EngineTrack(
          id: sub.id,
          title: sub.title ?? '',
          language: sub.language,
          isExternal: sub.uri,
          isDefault: sub.isDefault ?? false,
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
      await _safeSetProperty(
        platform,
        'demuxer-max-back-bytes',
        '${bytes ~/ 4}',
      );
      await _safeSetProperty(platform, 'sub-auto', 'fuzzy');
      await _safeSetProperty(platform, 'ytdl', 'no');
      // HLS / m3u8 多 TS 分片时长解析与安全 Seek 优化
      await _safeSetProperty(platform, 'force-seekable', 'yes');
      await _safeSetProperty(platform, 'hls-bitrate', 'max');
      await _safeSetProperty(platform, 'hr-seek', 'default');
      await _safeSetProperty(platform, 'hr-seek-framedrop', 'yes');
      await _safeSetProperty(platform, 'demuxer-seekable-cache', 'yes');
      const whitelist = 'file,http,https,tcp,tls,crypto,data';
      await _safeSetProperty(
        platform,
        'demuxer-lavf-o',
        'allowed_extensions=ALL,protocol_whitelist=%${whitelist.length}%$whitelist',
      );
      // 底层 TCP/HTTP 瞬断自动重连，降低远程代理或 4K 流偶发 0xffffff99/断流影响
      await _safeSetProperty(
        platform,
        'stream-lavf-o',
        'reconnect=1,reconnect_streamed=1,reconnect_delay_max=2',
      );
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
    bool forceHlsDemuxer = false,
  }) async {
    _currentFileFormat = forceHlsDemuxer ? 'hls' : '';
    _formatCheckedForCurrentMedia = forceHlsDemuxer;
    final platform = player.platform;
    if (platform is NativePlayer) {
      if (forceHlsDemuxer) {
        // 强制走 FFmpeg HLS 点播解复用器，禁止 mpv 内置 M3U 解析器将分片拆成多段 playlist
        await _safeSetProperty(platform, 'demuxer', 'lavf');
        await _safeSetProperty(platform, 'demuxer-lavf-format', 'hls');
      } else {
        await _safeSetProperty(platform, 'demuxer', '');
        await _safeSetProperty(platform, 'demuxer-lavf-format', '');
      }
    }
    await player.open(
      Media(
        url,
        start: startPosition > Duration.zero ? startPosition : null,
        httpHeaders: headers,
      ),
      play: autoPlay,
    );
  }

  Future<void> _refreshFileFormatIfNeeded() async {
    if (_formatCheckedForCurrentMedia) return;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final fmt = (await _safeGetProperty(platform, 'file-format')).toLowerCase();
    if (fmt.isNotEmpty) {
      _currentFileFormat = fmt;
      _formatCheckedForCurrentMedia = true;
    }
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> playOrPause() => player.playOrPause();

  @override
  Future<void> seek(Duration position) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await _refreshFileFormatIfNeeded();
      final isHlsOrTs =
          _currentFileFormat.contains('hls') ||
          _currentFileFormat.contains('mpegts');
      // 对 HLS / MPEG-TS 使用关键帧安全 Seek，避免 hr-seek 在回拖时因 PTS 偏移过冲到后面分片
      await _safeSetProperty(platform, 'hr-seek', isHlsOrTs ? 'no' : 'default');
    }
    await player.seek(position);
  }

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
      SubtitleTrack.uri(url, title: title, language: language),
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
      _safeGetProperty(platform, 'video-format'),
      _safeGetProperty(platform, 'video-codec'),
      _safeGetProperty(platform, 'audio-codec-name'),
      _safeGetProperty(platform, 'width'),
      _safeGetProperty(platform, 'height'),
      _safeGetProperty(platform, 'estimated-vf-fps'),
      _safeGetProperty(platform, 'file-format'),
      _safeGetProperty(platform, 'playlist-count'),
      _safeGetProperty(platform, 'video-bitrate'),
      _safeGetProperty(platform, 'seekable'),
    ]);

    String cleanVideoCodec(String format, String codec) {
      final fmt = format.trim();
      if (fmt.isNotEmpty) return fmt;
      final cleaned = codec
          .replaceAll(RegExp(r'\s*\(\(null\)\)\s*'), ' ')
          .trim();
      return cleaned.isEmpty ? '-' : cleaned;
    }

    return DecoderStats(
      hwdecCurrent: readOr(results[0], 'no'),
      videoCodec: cleanVideoCodec(results[1], results[2]),
      audioCodec: readOr(results[3], '-'),
      width: int.tryParse(results[4]) ?? 0,
      height: int.tryParse(results[5]) ?? 0,
      fps: double.tryParse(results[6]) ?? 0,
      fileFormat: readOr(results[7], '-'),
      playlistCount: int.tryParse(results[8]) ?? 1,
      videoBitrate: double.tryParse(results[9])?.round() ?? 0,
      seekable: results[10].trim().toLowerCase() != 'no',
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
