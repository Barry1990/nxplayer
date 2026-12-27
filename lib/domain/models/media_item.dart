enum MediaType {
  movie,
  series,
  season,
  episode,
  video,
  unknown;

  static MediaType fromEmbyType(String? type) {
    switch (type) {
      case 'Movie':
        return MediaType.movie;
      case 'Series':
        return MediaType.series;
      case 'Season':
        return MediaType.season;
      case 'Episode':
        return MediaType.episode;
      case 'Video':
        return MediaType.video;
      default:
        return MediaType.unknown;
    }
  }

  bool get isPlayable =>
      this == MediaType.movie ||
      this == MediaType.episode ||
      this == MediaType.video;

  String get displayLabel {
    switch (this) {
      case MediaType.movie:
        return '电影';
      case MediaType.series:
        return '剧集';
      case MediaType.season:
        return '季';
      case MediaType.episode:
        return '分集';
      case MediaType.video:
        return '视频';
      case MediaType.unknown:
        return '媒体';
    }
  }
}

class MediaLibrary {
  final String id;
  final String name;
  final String collectionType;
  final String? imageUrl;

  const MediaLibrary({
    required this.id,
    required this.name,
    required this.collectionType,
    this.imageUrl,
  });
}

class PersonInfo {
  final String id;
  final String name;
  final String? role;
  final String type;
  final String? imageUrl;

  const PersonInfo({
    required this.id,
    required this.name,
    this.role,
    this.type = 'Actor',
    this.imageUrl,
  });

  bool get isDirector => type.toLowerCase() == 'director';
}

class MediaTechInfo {
  final String? resolution;
  final String? dynamicRange;
  final String? videoCodec;
  final String? audioLabel;
  final String? container;
  final int? bitrate;
  final int? sizeBytes;

  const MediaTechInfo({
    this.resolution,
    this.dynamicRange,
    this.videoCodec,
    this.audioLabel,
    this.container,
    this.bitrate,
    this.sizeBytes,
  });

  List<String> get badges {
    return [
      if (resolution != null && resolution!.isNotEmpty) resolution!,
      if (dynamicRange != null && dynamicRange!.isNotEmpty) dynamicRange!,
      if (videoCodec != null && videoCodec!.isNotEmpty) videoCodec!,
      if (audioLabel != null && audioLabel!.isNotEmpty) audioLabel!,
      if (container != null && container!.isNotEmpty) container!,
    ];
  }
}

class MediaItem {
  final String id;
  final String name;
  final MediaType type;
  final String? overview;
  final String? tagline;
  final String? officialRating;
  final int? productionYear;
  final double? communityRating;
  final int? runTimeTicks;
  final int playbackPositionTicks;
  final bool played;
  final String? posterUrl;
  final String? backdropUrl;
  final String? logoUrl;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final int? parentIndexNumber;
  final int? indexNumber;
  final List<String> genres;
  final List<String> studios;
  final List<PersonInfo> people;
  final MediaTechInfo? techInfo;

  const MediaItem({
    required this.id,
    required this.name,
    required this.type,
    this.overview,
    this.tagline,
    this.officialRating,
    this.productionYear,
    this.communityRating,
    this.runTimeTicks,
    this.playbackPositionTicks = 0,
    this.played = false,
    this.posterUrl,
    this.backdropUrl,
    this.logoUrl,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.parentIndexNumber,
    this.indexNumber,
    this.genres = const [],
    this.studios = const [],
    this.people = const [],
    this.techInfo,
  });

  /// 播放总时长
  Duration? get duration => runTimeTicks != null && runTimeTicks! > 0
      ? Duration(microseconds: runTimeTicks! ~/ 10)
      : null;

  /// 已播放位置
  Duration get playbackPosition => playbackPositionTicks > 0
      ? Duration(microseconds: playbackPositionTicks ~/ 10)
      : Duration.zero;

  /// 进度百分比 (0.0 ~ 1.0)
  double get progressFraction {
    if (runTimeTicks == null || runTimeTicks! <= 0) return 0;
    if (playbackPositionTicks <= 0) return 0;
    return (playbackPositionTicks / runTimeTicks!).clamp(0.0, 1.0);
  }

  /// 是否应该断点续播（> 5 秒且 < 95%）
  bool get shouldResume {
    if (playbackPosition < const Duration(seconds: 5)) return false;
    if (duration == null) return false;
    return progressFraction < 0.95;
  }

  /// 剧集副标题（如 S1 E03）
  String? get episodeLabel {
    if (type != MediaType.episode) return null;
    final parts = <String>[];
    if (parentIndexNumber != null) parts.add('S$parentIndexNumber');
    if (indexNumber != null) {
      parts.add('E${indexNumber.toString().padLeft(2, '0')}');
    }
    return parts.isEmpty ? null : parts.join(' ');
  }

  /// 显示标题（如果是分集且包含剧集名，组合展示）
  String get displayTitle {
    if (type == MediaType.episode && seriesName != null && seriesName!.isNotEmpty) {
      final ep = episodeLabel;
      if (ep != null) return '$seriesName · $ep';
      return '$seriesName · $name';
    }
    return name;
  }
}

class MediaPage {
  final List<MediaItem> items;
  final int totalCount;

  const MediaPage({
    required this.items,
    required this.totalCount,
  });
}

enum MediaSortOption {
  dateCreatedDesc('DateCreated', 'Descending', '最近添加'),
  sortNameAsc('SortName', 'Ascending', '名称 A-Z'),
  communityRatingDesc('CommunityRating', 'Descending', '评分最高'),
  premiereDateDesc('PremiereDate', 'Descending', '发行时间');

  final String sortBy;
  final String sortOrder;
  final String label;

  const MediaSortOption(this.sortBy, this.sortOrder, this.label);
}
