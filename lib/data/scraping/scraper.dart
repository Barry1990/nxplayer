import '../../domain/scraping/media_matcher.dart';
import '../../domain/scraping/scrape_entry.dart';
import 'tmdb_client.dart';

/// 一个待刮削目标：一部电影（fsId）或一部剧集（剧集目录 key）。
class ScrapeTarget {
  final String key;
  final bool isTv;
  final String title;
  final int? year;

  /// 剧集本地已有的季/集映射（仅抓取这些分集）。
  final Map<int, Set<int>> wantedEpisodes;

  const ScrapeTarget({
    required this.key,
    required this.isTv,
    required this.title,
    this.year,
    this.wantedEpisodes = const {},
  });
}

/// 执行单条目标的「搜索 → 打分 → 详情 → 季集」抓取。
class Scraper {
  final TmdbClient client;

  Scraper({required this.client});

  Future<ScrapeEntry> scrape(ScrapeTarget target) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final query = target.title.trim();
    if (query.isEmpty) {
      return ScrapeEntry.notFound(
        isTv: target.isTv,
        sourceTitle: target.title,
        sourceYear: target.year,
        nowMs: now,
      );
    }

    final candidates = await client.searchWithFallback(
      query,
      isTv: target.isTv,
      year: target.year,
    );
    final best = pickBestCandidate(
      query: query,
      year: target.year,
      candidates: candidates,
    );
    if (best == null) {
      return ScrapeEntry.notFound(
        isTv: target.isTv,
        sourceTitle: query,
        sourceYear: target.year,
        nowMs: now,
      );
    }

    Map<String, dynamic> detail;
    try {
      detail = target.isTv
          ? await client.tvDetail(best.candidate.id)
          : await client.movieDetail(best.candidate.id);
    } on TmdbException catch (e) {
      if (e.statusCode == 404) {
        return ScrapeEntry.notFound(
          isTv: target.isTv,
          sourceTitle: query,
          sourceYear: target.year,
          nowMs: now,
        );
      }
      rethrow;
    }

    return _buildEntry(
      target: target,
      query: query,
      detail: detail,
      candidate: best.candidate,
      score: best.score,
      nowMs: now,
    );
  }

  Future<ScrapeEntry> _buildEntry({
    required ScrapeTarget target,
    required String query,
    required Map<String, dynamic> detail,
    required ScrapeCandidate candidate,
    required double score,
    required int nowMs,
  }) async {
    final isTv = target.isTv;
    final rawTitle = isTv ? detail['name'] : detail['title'];
    final rawOriginal = isTv ? detail['original_name'] : detail['original_title'];
    final title = _nonEmpty(rawTitle) ?? candidate.title;
    final originalTitle = _nonEmpty(rawOriginal) ?? candidate.originalTitle;
    final date = isTv
        ? detail['first_air_date'] as String?
        : detail['release_date'] as String?;
    final vote = (detail['vote_average'] as num?)?.toDouble();
    final rating = vote != null && vote > 0 ? vote : null;
    final posterPath = _nonEmpty(detail['poster_path']) ?? candidate.posterPath;
    final backdropPath =
        _nonEmpty(detail['backdrop_path']) ?? candidate.backdropPath;
    final logoPath = _pickLogoPath(detail['images']);

    final genres = <String>[];
    final rawGenres = detail['genres'];
    if (rawGenres is List) {
      for (final g in rawGenres) {
        if (g is Map && g['name'] is String) {
          final name = (g['name'] as String).trim();
          if (name.isNotEmpty && !genres.contains(name)) genres.add(name);
        }
      }
    }

    final studios = <String>[];
    void addStudios(Object? list) {
      if (list is! List) return;
      for (final s in list) {
        if (s is Map && s['name'] is String) {
          final name = (s['name'] as String).trim();
          if (name.isNotEmpty && !studios.contains(name)) studios.add(name);
        }
      }
    }

    if (isTv) {
      addStudios(detail['networks']);
      addStudios(detail['production_companies']);
    } else {
      addStudios(detail['production_companies']);
    }

    final people = _buildPeople(detail, isTv: isTv);
    final runtimeMinutes = _runtimeMinutes(detail, isTv: isTv);
    final recommendations = _recommendationIds(detail, candidate.id);

    final seasons = <int, ScrapeSeason>{};
    final episodes = <int, Map<int, ScrapeEpisode>>{};
    if (isTv && target.wantedEpisodes.isNotEmpty) {
      final rawSeasons = detail['seasons'];
      if (rawSeasons is List) {
        for (final s in rawSeasons) {
          if (s is! Map) continue;
          final number = (s['season_number'] as num?)?.toInt();
          if (number == null || !target.wantedEpisodes.containsKey(number)) {
            continue;
          }
          seasons[number] = ScrapeSeason(
            name: _nonEmpty(s['name']),
            overview: _nonEmpty(s['overview']),
            posterPath: _nonEmpty(s['poster_path']),
            airDate: _nonEmpty(s['air_date']),
          );
        }
      }

      final seasonNumbers = target.wantedEpisodes.keys.toList()..sort();
      for (final seasonNumber in seasonNumbers) {
        Map<String, dynamic> seasonData;
        try {
          seasonData = await client.tvSeason(candidate.id, seasonNumber);
        } on TmdbException catch (e) {
          if (e.statusCode == 404) continue;
          rethrow;
        }
        final wantedEpisodes = target.wantedEpisodes[seasonNumber] ?? const {};
        final rawEpisodes = seasonData['episodes'];
        if (rawEpisodes is! List) continue;
        final map = <int, ScrapeEpisode>{};
        for (final e in rawEpisodes) {
          if (e is! Map) continue;
          final epNumber = (e['episode_number'] as num?)?.toInt();
          if (epNumber == null || !wantedEpisodes.contains(epNumber)) continue;
          final runtime = (e['runtime'] as num?)?.toInt();
          map[epNumber] = ScrapeEpisode(
            name: _nonEmpty(e['name']),
            overview: _nonEmpty(e['overview']),
            stillPath: _nonEmpty(e['still_path']),
            runtimeMinutes: runtime != null && runtime > 0 ? runtime : null,
            airDate: _nonEmpty(e['air_date']),
          );
        }
        if (map.isNotEmpty) episodes[seasonNumber] = map;
      }
    }

    return ScrapeEntry(
      tmdbId: candidate.id,
      isTv: isTv,
      title: title,
      originalTitle: originalTitle,
      overview: _nonEmpty(detail['overview']),
      tagline: _nonEmpty(detail['tagline']),
      year: yearFromDate(date) ?? candidate.year,
      rating: rating,
      runtimeMinutes: runtimeMinutes,
      posterPath: posterPath,
      backdropPath: backdropPath,
      logoPath: logoPath,
      genres: genres.take(8).toList(),
      studios: studios.take(3).toList(),
      people: people,
      seasons: seasons,
      episodes: episodes,
      recommendationIds: recommendations,
      sourceTitle: query,
      sourceYear: target.year,
      confidence: score,
      matchedAtMs: nowMs,
    );
  }

  String? _pickLogoPath(Object? images) {
    if (images is! Map) return null;
    final logos = images['logos'];
    if (logos is! List) return null;
    final candidates = <({String path, String? lang, int priority})>[];
    for (final logo in logos) {
      if (logo is! Map) continue;
      final path = _nonEmpty(logo['file_path']);
      if (path == null || path.toLowerCase().endsWith('.svg')) continue;
      final lang = logo['iso_639_1'] as String?;
      final priority = lang == 'zh'
          ? 0
          : lang == 'en'
              ? 1
              : 2;
      candidates.add((path: path, lang: lang, priority: priority));
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.priority.compareTo(b.priority));
    return candidates.first.path;
  }

  List<ScrapePerson> _buildPeople(Map<String, dynamic> detail, {required bool isTv}) {
    final result = <ScrapePerson>[];
    final directorNames = <String>{};

    void addDirector(String? name) {
      final trimmed = name?.trim() ?? '';
      if (trimmed.isEmpty || !directorNames.add(trimmed)) return;
      result.add(ScrapePerson(name: trimmed, type: 'Director'));
    }

    if (isTv) {
      final creators = detail['created_by'];
      if (creators is List) {
        for (final c in creators) {
          if (c is Map) addDirector(c['name'] as String?);
        }
      }
    }

    final credits = detail['credits'];
    if (credits is Map) {
      final crew = credits['crew'];
      if (crew is List) {
        for (final c in crew) {
          if (c is Map && c['job'] == 'Director') {
            addDirector(c['name'] as String?);
          }
        }
      }
    }

    final cast = <ScrapePerson>[];
    final creditsMap = detail['credits'];
    if (creditsMap is Map) {
      final rawCast = creditsMap['cast'];
      if (rawCast is List) {
        for (final c in rawCast) {
          if (cast.length >= 14) break;
          if (c is! Map) continue;
          final name = _nonEmpty(c['name']);
          if (name == null) continue;
          final character = _nonEmpty(c['character']);
          cast.add(
            ScrapePerson(
              name: name,
              role: character,
              type: 'Actor',
              profilePath: _nonEmpty(c['profile_path']),
            ),
          );
        }
      }
    }
    result.addAll(cast);
    return result.take(18).toList();
  }

  int? _runtimeMinutes(Map<String, dynamic> detail, {required bool isTv}) {
    if (!isTv) {
      final runtime = (detail['runtime'] as num?)?.toInt();
      return runtime != null && runtime > 0 ? runtime : null;
    }
    final list = detail['episode_run_time'];
    if (list is List) {
      for (final item in list) {
        final value = (item as num?)?.toInt();
        if (value != null && value > 0) return value;
      }
    }
    final last = detail['last_episode_to_air'];
    if (last is Map) {
      final runtime = (last['runtime'] as num?)?.toInt();
      if (runtime != null && runtime > 0) return runtime;
    }
    return null;
  }

  List<int> _recommendationIds(Map<String, dynamic> detail, int selfId) {
    final rec = detail['recommendations'];
    if (rec is! Map) return const [];
    final list = rec['results'];
    if (list is! List) return const [];
    final ids = <int>[];
    for (final item in list) {
      if (ids.length >= 12) break;
      if (item is! Map) continue;
      final id = (item['id'] as num?)?.toInt();
      if (id != null && id != selfId && !ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  String? _nonEmpty(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
