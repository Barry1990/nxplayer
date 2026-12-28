enum MediaTrackType {
  video,
  audio,
  subtitle,
}

class MediaTrack {
  final int index;
  final MediaTrackType type;
  final String title;
  final String? language;
  final String? codec;
  final bool isExternal;
  final bool isDefault;
  final String? externalUrl;

  const MediaTrack({
    required this.index,
    required this.type,
    required this.title,
    this.language,
    this.codec,
    this.isExternal = false,
    this.isDefault = false,
    this.externalUrl,
  });

  String get displayName {
    final parts = <String>[];
    if (title.trim().isNotEmpty) {
      parts.add(title.trim());
    } else if (language != null && language!.trim().isNotEmpty) {
      parts.add(language!.toUpperCase());
    } else {
      parts.add('轨道 #$index');
    }
    if (codec != null && codec!.isNotEmpty) {
      parts.add(codec!.toUpperCase());
    }
    if (isExternal) {
      parts.add('外挂');
    }
    return parts.join(' · ');
  }
}

class MediaSourceInfo {
  final String id;
  final String name;
  final String? container;
  final int? bitrate;
  final int? sizeBytes;
  final int? runTimeTicks;
  final String directPlayUrl;
  final List<MediaTrack> audioTracks;
  final List<MediaTrack> subtitleTracks;

  /// 片源级播放请求头（例如百度网盘直链需要 User-Agent: pan.baidu.com）
  final Map<String, String> httpHeaders;

  const MediaSourceInfo({
    required this.id,
    required this.name,
    required this.directPlayUrl,
    this.container,
    this.bitrate,
    this.sizeBytes,
    this.runTimeTicks,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.httpHeaders = const {},
  });

  /// 片源总时长（来自媒体服务器元数据，用于 HLS/m3u8 分片时长兜底）
  Duration? get duration => runTimeTicks != null && runTimeTicks! > 0
      ? Duration(microseconds: runTimeTicks! ~/ 10)
      : null;

  List<MediaTrack> get externalSubtitles =>
      subtitleTracks.where((t) => t.isExternal && t.externalUrl != null).toList();
}

class PlaybackInfo {
  final String itemId;
  final String playSessionId;
  final List<MediaSourceInfo> mediaSources;

  const PlaybackInfo({
    required this.itemId,
    required this.playSessionId,
    required this.mediaSources,
  });

  MediaSourceInfo? get primarySource =>
      mediaSources.isNotEmpty ? mediaSources.first : null;
}
