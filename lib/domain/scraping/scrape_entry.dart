import '../models/media_item.dart';

/// 默认 TMDB 图片尺寸前缀（相对路径拼接）。
const String tmdbDefaultImageBase = 'https://image.tmdb.org/t/p';

/// 拼装 TMDB 图片地址；[path] 为 `/xxx.jpg` 形式的相对路径。
String? tmdbImageUrl(String? path, String imageBase, String size) {
  if (path == null || path.isEmpty) return null;
  final base = imageBase.endsWith('/')
      ? imageBase.substring(0, imageBase.length - 1)
      : imageBase;
  if (path.startsWith('http://') || path.startsWith('https://')) return path;
  final normalized = path.startsWith('/') ? path : '/$path';
  return '$base/$size$normalized';
}

/// 刮削得到的演职员信息（头像存相对路径）。
class ScrapePerson {
  final String name;
  final String? role;
  final String type; // 'Actor' / 'Director'
  final String? profilePath;

  const ScrapePerson({
    required this.name,
    this.role,
    this.type = 'Actor',
    this.profilePath,
  });

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      if (role != null && role!.isNotEmpty) 'role': role,
      'type': type,
      if (profilePath != null && profilePath!.isNotEmpty)
        'profilePath': profilePath,
    };
  }

  factory ScrapePerson.fromJson(Map<String, dynamic> json) {
    return ScrapePerson(
      name: json['name'] as String? ?? '',
      role: json['role'] as String?,
      type: json['type'] as String? ?? 'Actor',
      profilePath: json['profilePath'] as String?,
    );
  }

  PersonInfo toPersonInfo(String imageBase) {
    return PersonInfo(
      id: name,
      name: name,
      role: role,
      type: type,
      imageUrl: tmdbImageUrl(profilePath, imageBase, 'w185'),
    );
  }
}

/// TMDB 季级信息。
class ScrapeSeason {
  final String? name;
  final String? overview;
  final String? posterPath;
  final String? airDate;

  const ScrapeSeason({
    this.name,
    this.overview,
    this.posterPath,
    this.airDate,
  });

  Map<String, dynamic> toJson() {
    return {
      if (name != null && name!.isNotEmpty) 'name': name,
      if (overview != null && overview!.isNotEmpty) 'overview': overview,
      if (posterPath != null && posterPath!.isNotEmpty)
        'posterPath': posterPath,
      if (airDate != null && airDate!.isNotEmpty) 'airDate': airDate,
    };
  }

  factory ScrapeSeason.fromJson(Map<String, dynamic> json) {
    return ScrapeSeason(
      name: json['name'] as String?,
      overview: json['overview'] as String?,
      posterPath: json['posterPath'] as String?,
      airDate: json['airDate'] as String?,
    );
  }
}

/// TMDB 分集信息（仅缓存本地存在的集数）。
class ScrapeEpisode {
  final String? name;
  final String? overview;
  final String? stillPath;
  final int? runtimeMinutes;
  final String? airDate;

  const ScrapeEpisode({
    this.name,
    this.overview,
    this.stillPath,
    this.runtimeMinutes,
    this.airDate,
  });

  Map<String, dynamic> toJson() {
    return {
      if (name != null && name!.isNotEmpty) 'name': name,
      if (overview != null && overview!.isNotEmpty) 'overview': overview,
      if (stillPath != null && stillPath!.isNotEmpty) 'stillPath': stillPath,
      if (runtimeMinutes != null && runtimeMinutes! > 0)
        'runtimeMinutes': runtimeMinutes,
      if (airDate != null && airDate!.isNotEmpty) 'airDate': airDate,
    };
  }

  factory ScrapeEpisode.fromJson(Map<String, dynamic> json) {
    return ScrapeEpisode(
      name: json['name'] as String?,
      overview: json['overview'] as String?,
      stillPath: json['stillPath'] as String?,
      runtimeMinutes: (json['runtimeMinutes'] as num?)?.toInt(),
      airDate: json['airDate'] as String?,
    );
  }
}

/// 一条刮削结果（对应一部电影或一部剧集），持久化到本地缓存。
class ScrapeEntry {
  /// TMDB 条目 ID；未匹配/未找到时为 null。
  final int? tmdbId;
  final bool isTv;
  final String title;
  final String? originalTitle;
  final String? overview;
  final String? tagline;
  final int? year;
  final double? rating;
  final int? runtimeMinutes;
  final String? posterPath;
  final String? backdropPath;
  final String? logoPath;
  final List<String> genres;
  final List<String> studios;
  final List<ScrapePerson> people;
  final Map<int, ScrapeSeason> seasons;
  final Map<int, Map<int, ScrapeEpisode>> episodes;
  final List<int> recommendationIds;

  /// 送入搜索的解析标题与年份，用于检测重扫后是否需要重新匹配。
  final String sourceTitle;
  final int? sourceYear;
  final double confidence;
  final int matchedAtMs;
  final bool notFound;

  const ScrapeEntry({
    this.tmdbId,
    required this.isTv,
    this.title = '',
    this.originalTitle,
    this.overview,
    this.tagline,
    this.year,
    this.rating,
    this.runtimeMinutes,
    this.posterPath,
    this.backdropPath,
    this.logoPath,
    this.genres = const [],
    this.studios = const [],
    this.people = const [],
    this.seasons = const {},
    this.episodes = const {},
    this.recommendationIds = const [],
    required this.sourceTitle,
    this.sourceYear,
    this.confidence = 0,
    required this.matchedAtMs,
    this.notFound = false,
  });

  bool get isMatched => tmdbId != null && !notFound;

  factory ScrapeEntry.notFound({
    required bool isTv,
    required String sourceTitle,
    int? sourceYear,
    required int nowMs,
    String? reason,
  }) {
    return ScrapeEntry(
      isTv: isTv,
      sourceTitle: sourceTitle,
      sourceYear: sourceYear,
      matchedAtMs: nowMs,
      notFound: true,
    );
  }

  ScrapeEpisode? episode(int season, int episode) => episodes[season]?[episode];

  ScrapeSeason? season(int season) => seasons[season];

  /// 是否覆盖本地已有的全部集数。
  bool coversEpisodes(Map<int, Set<int>> wanted) {
    for (final entry in wanted.entries) {
      final cached = episodes[entry.key];
      for (final ep in entry.value) {
        if (cached == null || !cached.containsKey(ep)) return false;
      }
    }
    return true;
  }

  String? posterUrl(String imageBase, {String size = 'w500'}) =>
      tmdbImageUrl(posterPath, imageBase, size);

  String? backdropUrl(String imageBase, {String size = 'w1280'}) =>
      tmdbImageUrl(backdropPath, imageBase, size);

  String? logoUrl(String imageBase, {String size = 'w500'}) =>
      tmdbImageUrl(logoPath, imageBase, size);

  List<String> get searchAliases {
    return [
      title,
      if (originalTitle != null && originalTitle!.isNotEmpty) originalTitle!,
      if (sourceTitle.isNotEmpty) sourceTitle,
    ];
  }

  Map<String, dynamic> toJson() {
    return {
      if (tmdbId != null) 'tmdbId': tmdbId,
      'isTv': isTv,
      if (title.isNotEmpty) 'title': title,
      if (originalTitle != null && originalTitle!.isNotEmpty)
        'originalTitle': originalTitle,
      if (overview != null && overview!.isNotEmpty) 'overview': overview,
      if (tagline != null && tagline!.isNotEmpty) 'tagline': tagline,
      if (year != null) 'year': year,
      if (rating != null) 'rating': rating,
      if (runtimeMinutes != null && runtimeMinutes! > 0)
        'runtimeMinutes': runtimeMinutes,
      if (posterPath != null && posterPath!.isNotEmpty)
        'posterPath': posterPath,
      if (backdropPath != null && backdropPath!.isNotEmpty)
        'backdropPath': backdropPath,
      if (logoPath != null && logoPath!.isNotEmpty) 'logoPath': logoPath,
      if (genres.isNotEmpty) 'genres': genres,
      if (studios.isNotEmpty) 'studios': studios,
      if (people.isNotEmpty) 'people': people.map((p) => p.toJson()).toList(),
      if (seasons.isNotEmpty)
        'seasons': {
          for (final e in seasons.entries) '${e.key}': e.value.toJson(),
        },
      if (episodes.isNotEmpty)
        'episodes': {
          for (final season in episodes.entries)
            '${season.key}': {
              for (final ep in season.value.entries)
                '${ep.key}': ep.value.toJson(),
            },
        },
      if (recommendationIds.isNotEmpty)
        'recommendationIds': recommendationIds,
      'sourceTitle': sourceTitle,
      if (sourceYear != null) 'sourceYear': sourceYear,
      'confidence': confidence,
      'matchedAtMs': matchedAtMs,
      if (notFound) 'notFound': true,
    };
  }

  factory ScrapeEntry.fromJson(Map<String, dynamic> json) {
    final seasonsRaw = json['seasons'];
    final seasons = <int, ScrapeSeason>{};
    if (seasonsRaw is Map<String, dynamic>) {
      seasonsRaw.forEach((key, value) {
        final numKey = int.tryParse(key);
        if (numKey != null && value is Map<String, dynamic>) {
          seasons[numKey] = ScrapeSeason.fromJson(value);
        }
      });
    }
    final episodesRaw = json['episodes'];
    final episodes = <int, Map<int, ScrapeEpisode>>{};
    if (episodesRaw is Map<String, dynamic>) {
      episodesRaw.forEach((seasonKey, seasonValue) {
        final seasonNum = int.tryParse(seasonKey);
        if (seasonNum == null || seasonValue is! Map<String, dynamic>) return;
        final map = <int, ScrapeEpisode>{};
        seasonValue.forEach((epKey, epValue) {
          final epNum = int.tryParse(epKey);
          if (epNum != null && epValue is Map<String, dynamic>) {
            map[epNum] = ScrapeEpisode.fromJson(epValue);
          }
        });
        if (map.isNotEmpty) episodes[seasonNum] = map;
      });
    }
    return ScrapeEntry(
      tmdbId: (json['tmdbId'] as num?)?.toInt(),
      isTv: json['isTv'] == true,
      title: json['title'] as String? ?? '',
      originalTitle: json['originalTitle'] as String?,
      overview: json['overview'] as String?,
      tagline: json['tagline'] as String?,
      year: (json['year'] as num?)?.toInt(),
      rating: (json['rating'] as num?)?.toDouble(),
      runtimeMinutes: (json['runtimeMinutes'] as num?)?.toInt(),
      posterPath: json['posterPath'] as String?,
      backdropPath: json['backdropPath'] as String?,
      logoPath: json['logoPath'] as String?,
      genres: (json['genres'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      studios: (json['studios'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      people: (json['people'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ScrapePerson.fromJson)
          .toList(),
      seasons: seasons,
      episodes: episodes,
      recommendationIds: (json['recommendationIds'] as List<dynamic>? ?? const [])
          .whereType<num>()
          .map((e) => e.toInt())
          .toList(),
      sourceTitle: json['sourceTitle'] as String? ?? '',
      sourceYear: (json['sourceYear'] as num?)?.toInt(),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      matchedAtMs: (json['matchedAtMs'] as num?)?.toInt() ?? 0,
      notFound: json['notFound'] == true,
    );
  }
}
