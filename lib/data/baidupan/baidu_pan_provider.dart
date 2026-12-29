import 'dart:convert';

import '../../core/storage/local_storage.dart';
import '../../domain/baidupan/media_name_parser.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/playback_info.dart';
import '../../domain/models/server_config.dart';
import '../../domain/providers/media_server_provider.dart';
import '../../domain/scraping/scrape_entry.dart';
import '../scraping/scrape_store.dart';
import '../scraping/scraper.dart';
import '../scraping/tmdb_client.dart';
import '../scraping/tmdb_config.dart';
import 'baidu_catalog.dart';
import 'baidu_exceptions.dart';
import 'baidu_oauth.dart';
import 'baidu_pan_client.dart';
import 'baidu_token_manager.dart';
import 'baidu_token_store.dart';

/// 扫描进度（每个授权目录分页拉取时回调）。
class BaiduScanProgress {
  final String root;
  final int scanned;
  final int page;

  const BaiduScanProgress({
    required this.root,
    required this.scanned,
    required this.page,
  });
}

class BaiduScanResult {
  final int totalVideos;
  final int pages;
  final List<String> roots;

  const BaiduScanResult({
    required this.totalVideos,
    required this.pages,
    required this.roots,
  });
}

/// 刮削进度回调数据。
class ScrapeProgress {
  final int total;
  final int done;
  final int matched;
  final int notFound;
  final int failed;
  final String currentTitle;

  const ScrapeProgress({
    required this.total,
    required this.done,
    required this.matched,
    required this.notFound,
    required this.failed,
    this.currentTitle = '',
  });
}

/// 一次刮削运行的汇总结果。
class ScrapeRunSummary {
  final int total;
  final int matched;
  final int notFound;
  final int failed;
  final String? error;

  const ScrapeRunSummary({
    required this.total,
    required this.matched,
    required this.notFound,
    required this.failed,
    this.error,
  });

  bool get didWork => matched + notFound > 0;
}

class _CachedBaiduMeta {
  final BaiduFileMeta meta;
  final int fetchedAtMs;

  const _CachedBaiduMeta({required this.meta, required this.fetchedAtMs});
}

/// 百度网盘媒体源：扫描云端视频目录到本地缓存，基于文件名解析构建电影/剧集，
/// 播放时通过 filemetas 获取直链（带内存缓存），播放进度保存在本地。
class BaiduPanProvider implements MediaServerProvider {
  static const int _dlinkTtlMs = 6 * 60 * 60 * 1000;
  static const int _pageLimit = 1000;
  static const int _scanPacingMs = 300;
  static const int _maxPagesPerRoot = 200;
  static const String _playbackUserAgent = 'pan.baidu.com';
  static const int _scrapeTtlMs = 30 * 24 * 60 * 60 * 1000;
  static const int _notFoundRetryMs = 7 * 24 * 60 * 60 * 1000;

  @override
  final ServerConfig config;
  final BaiduPanClient client;
  final BaiduTokenManager tokenManager;
  final LocalStorage storage;
  final TmdbConfig tmdbConfig;
  final ScrapeStore? scrapeStore;
  final void Function()? onScrapeChanged;

  BaiduCatalogCache? _cache;
  BaiduCatalogIndex? _index;
  Map<int, BaiduProgressEntry>? _progress;
  final Map<int, _CachedBaiduMeta> _metaCache = {};
  int _lastScrapeNotifyMs = 0;

  BaiduPanProvider({
    required this.config,
    required this.client,
    required this.tokenManager,
    required this.storage,
    this.tmdbConfig = const TmdbConfig(
      apiKey: '',
      apiBase: TmdbConfig.defaultApiBase,
      imageBase: TmdbConfig.defaultImageBase,
    ),
    this.scrapeStore,
    this.onScrapeChanged,
  });

  String get _imageBase => tmdbConfig.normalizedImageBase;

  ScrapeEntry? _movieMeta(int fsId) => scrapeStore?.get('movie:$fsId');

  ScrapeEntry? _seriesMeta(String seriesKey) =>
      scrapeStore?.get('series:$seriesKey');

  @override
  Map<String, String> get playbackHeaders =>
      const {'User-Agent': _playbackUserAgent};

  @override
  Future<ServerConfig> authenticate({
    required String serverUrl,
    required String username,
    required String password,
    String? displayName,
  }) {
    throw UnsupportedError('百度网盘请使用 OAuth 授权流程');
  }

  // -------------------------------------------------------------------------
  // 本地缓存 / 进度读写
  // -------------------------------------------------------------------------

  BaiduCatalogCache _loadCache() {
    final cached = _cache;
    if (cached != null) return cached;
    final raw = storage.loadBaiduCacheRaw(config.id);
    var cache = BaiduCatalogCache.empty();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          cache = BaiduCatalogCache.fromJson(decoded);
        }
      } catch (_) {
        cache = BaiduCatalogCache.empty();
      }
    }
    _cache = cache;
    return cache;
  }

  /// 视频扫描根目录：已配置媒体库时只扫描影视/混合库，否则回退到全部授权目录。
  List<String> _resolveVideoRoots(BaiduCatalogCache cache) {
    final libraries = storage.loadCloudLibraries(config.id);
    if (libraries.isNotEmpty) {
      final roots = mediaLibraryRoots(libraries, CloudMediaType.video);
      return roots.isEmpty ? const <String>[] : normalizeBaiduRoots(roots);
    }
    return normalizeBaiduRoots(
      config.authorizedPaths.isNotEmpty ? config.authorizedPaths : cache.roots,
    );
  }

  BaiduCatalogIndex _getIndex() {
    final cached = _index;
    if (cached != null) return cached;
    final cache = _loadCache();
    final index = BaiduCatalogIndex.build(
      videos: cache.videos,
      configuredRoots: _resolveVideoRoots(cache),
    );
    _index = index;
    return index;
  }

  Map<int, BaiduProgressEntry> _getProgress() {
    final cached = _progress;
    if (cached != null) return cached;
    final raw = storage.loadBaiduProgressRaw(config.id);
    final map = <int, BaiduProgressEntry>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((key, value) {
            final fsId = int.tryParse(key);
            if (fsId != null && value is Map<String, dynamic>) {
              map[fsId] = BaiduProgressEntry.fromJson(value);
            }
          });
        }
      } catch (_) {
        map.clear();
      }
    }
    _progress = map;
    return map;
  }

  Future<void> _persistProgress() async {
    final map = _getProgress();
    final encoded = jsonEncode({
      for (final entry in map.entries) '${entry.key}': entry.value.toJson(),
    });
    await storage.saveBaiduProgressRaw(config.id, encoded);
  }

  // -------------------------------------------------------------------------
  // 扫描云端目录
  // -------------------------------------------------------------------------

  /// 全量扫描媒体库目录（未配置媒体库时为授权目录），重建视频缓存
  /// （保留已获取的时长/分辨率等元信息）。
  Future<BaiduScanResult> rescan({
    void Function(BaiduScanProgress progress)? onProgress,
  }) async {
    final oldCache = _loadCache();
    final roots = _resolveVideoRoots(oldCache);
    final oldByFsId = {for (final v in oldCache.videos) v.fsId: v};
    final seen = <int>{};
    final videos = <BaiduVideoRecord>[];
    var pages = 0;

    for (final root in roots) {
      var start = 0;
      var page = 0;
      while (true) {
        if (page > 0) {
          await Future<void>.delayed(const Duration(milliseconds: _scanPacingMs));
        }
        final result = await client.categoryListVideos(
          root,
          start: start,
          limit: _pageLimit,
        );
        page += 1;
        pages += 1;
        for (final file in result.files) {
          if (file.fsId == 0 || seen.contains(file.fsId)) continue;
          seen.add(file.fsId);
          final old = oldByFsId[file.fsId];
          videos.add(
            BaiduVideoRecord(
              fsId: file.fsId,
              path: file.path.isNotEmpty ? file.path : _joinPath(root, file.name),
              name: file.name,
              root: root,
              size: file.size,
              mtime: file.mtime,
              thumbUrl: file.thumbUrl ?? old?.thumbUrl,
              durationMs: old?.durationMs,
              width: old?.width,
              height: old?.height,
            ),
          );
        }
        onProgress?.call(
          BaiduScanProgress(root: root, scanned: videos.length, page: page),
        );
        if (!result.hasMore || result.files.isEmpty || result.nextStart <= start) {
          break;
        }
        start = result.nextStart;
        if (page >= _maxPagesPerRoot) break;
      }
    }

    final cache = BaiduCatalogCache(
      scannedAtMs: DateTime.now().millisecondsSinceEpoch,
      roots: roots,
      videos: videos,
    );
    _cache = cache;
    _index = null;
    _metaCache.removeWhere((fsId, _) => !seen.contains(fsId));
    await storage.saveBaiduCacheRaw(config.id, cache.encode());
    return BaiduScanResult(totalVideos: videos.length, pages: pages, roots: roots);
  }

  // -------------------------------------------------------------------------
  // 媒体浏览
  // -------------------------------------------------------------------------

  @override
  Future<List<MediaLibrary>> getLibraries() async {
    final index = _getIndex();
    final nameByPath = {
      for (final lib in storage.loadCloudLibraries(config.id)) lib.path: lib.name,
    };
    return index.roots.map((root) {
      String? cover;
      final seriesList = index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[];
      for (final s in seriesList) {
        final meta = _seriesMeta(s.key);
        final tmdbCover = meta?.backdropUrl(_imageBase) ??
            meta?.posterUrl(_imageBase, size: 'w780');
        if (tmdbCover != null && tmdbCover.isNotEmpty) {
          cover = tmdbCover;
          break;
        }
      }
      if (cover == null) {
        final movieList = index.moviesByRoot[root] ?? const <BaiduMovieEntry>[];
        for (final m in movieList) {
          final meta = _movieMeta(m.record.fsId);
          final tmdbCover = meta?.backdropUrl(_imageBase) ??
              meta?.posterUrl(_imageBase, size: 'w780');
          if (tmdbCover != null && tmdbCover.isNotEmpty) {
            cover = tmdbCover;
            break;
          }
        }
      }
      if (cover == null) {
        for (final s in seriesList) {
          if (s.posterUrl != null && s.posterUrl!.isNotEmpty) {
            cover = s.posterUrl;
            break;
          }
        }
      }
      if (cover == null) {
        final movieList = index.moviesByRoot[root] ?? const <BaiduMovieEntry>[];
        for (final m in movieList) {
          if (m.record.isThumbFromBaidu) {
            cover = m.record.thumbUrl;
            break;
          }
        }
      }
      return MediaLibrary(
        id: baiduLibraryId(root),
        name: nameByPath[root] ?? index.libraryNames[root] ?? '百度网盘',
        collectionType: 'movies',
        imageUrl: cover,
      );
    }).toList();
  }

  @override
  Future<List<MediaItem>> getResumeItems({int limit = 20}) async {
    final index = _getIndex();
    final progress = _getProgress();
    final entries = <({int updatedAt, MediaItem item})>[];

    void consider(MediaItem item, int fsId) {
      final prog = progress[fsId];
      if (prog == null || prog.played) return;
      if (!item.shouldResume) return;
      entries.add((updatedAt: prog.updatedAtMs, item: item));
    }

    for (final movie in index.allMovies) {
      consider(
        buildBaiduMovieItem(
          movie,
          progress,
          meta: _movieMeta(movie.record.fsId),
          imageBase: _imageBase,
        ),
        movie.record.fsId,
      );
    }
    for (final series in index.allSeries) {
      final meta = _seriesMeta(series.key);
      for (final ep in series.episodes) {
        consider(
          buildBaiduEpisodeItem(
            ep,
            series,
            progress,
            meta: meta,
            imageBase: _imageBase,
          ),
          ep.record.fsId,
        );
      }
    }
    entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return entries.take(limit).map((e) => e.item).toList();
  }

  @override
  Future<List<MediaItem>> getLatestItems({
    required String libraryId,
    int limit = 20,
  }) async {
    final root = baiduLibraryRoot(libraryId);
    if (root == null) return const [];
    final index = _getIndex();
    final progress = _getProgress();
    final entries = <({int mtime, MediaItem item})>[];

    for (final movie in index.moviesByRoot[root] ?? const <BaiduMovieEntry>[]) {
      entries.add((
        mtime: movie.record.mtime,
        item: buildBaiduMovieItem(
          movie,
          progress,
          meta: _movieMeta(movie.record.fsId),
          imageBase: _imageBase,
        ),
      ));
    }
    for (final series in index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[]) {
      entries.add((
        mtime: series.latestMtime,
        item: buildBaiduSeriesItem(
          series,
          meta: _seriesMeta(series.key),
          imageBase: _imageBase,
        ),
      ));
    }
    entries.sort((a, b) => b.mtime.compareTo(a.mtime));
    return entries.take(limit).map((e) => e.item).toList();
  }

  @override
  Future<MediaPage> getItems({
    required String libraryId,
    int startIndex = 0,
    int limit = 30,
    MediaSortOption sort = MediaSortOption.dateCreatedDesc,
  }) async {
    final all = _sortedLibraryItems(libraryId, sort);
    if (startIndex < 0 || startIndex >= all.length) {
      return MediaPage(items: const [], totalCount: all.length);
    }
    final end = (startIndex + limit).clamp(0, all.length);
    return MediaPage(
      items: all.sublist(startIndex, end),
      totalCount: all.length,
    );
  }

  List<MediaItem> _sortedLibraryItems(String libraryId, MediaSortOption sort) {
    final root = baiduLibraryRoot(libraryId);
    if (root == null) return const [];
    final index = _getIndex();
    final progress = _getProgress();
    final entries = <({int mtime, MediaItem item})>[];

    for (final movie in index.moviesByRoot[root] ?? const <BaiduMovieEntry>[]) {
      entries.add((
        mtime: movie.record.mtime,
        item: buildBaiduMovieItem(
          movie,
          progress,
          meta: _movieMeta(movie.record.fsId),
          imageBase: _imageBase,
        ),
      ));
    }
    for (final series in index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[]) {
      entries.add((
        mtime: series.latestMtime,
        item: buildBaiduSeriesItem(
          series,
          meta: _seriesMeta(series.key),
          imageBase: _imageBase,
        ),
      ));
    }

    switch (sort) {
      case MediaSortOption.sortNameAsc:
        entries.sort(
          (a, b) => a.item.name.toLowerCase().compareTo(b.item.name.toLowerCase()),
        );
      case MediaSortOption.premiereDateDesc:
        entries.sort((a, b) {
          final byYear =
              (b.item.productionYear ?? 0).compareTo(a.item.productionYear ?? 0);
          if (byYear != 0) return byYear;
          return b.mtime.compareTo(a.mtime);
        });
      case MediaSortOption.communityRatingDesc:
        entries.sort((a, b) {
          final byRating = (b.item.communityRating ?? 0)
              .compareTo(a.item.communityRating ?? 0);
          if (byRating != 0) return byRating;
          return b.mtime.compareTo(a.mtime);
        });
      case MediaSortOption.dateCreatedDesc:
        entries.sort((a, b) => b.mtime.compareTo(a.mtime));
    }
    return entries.map((e) => e.item).toList();
  }

  @override
  Future<List<MediaItem>> searchItems({
    required String query,
    int limit = 40,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final index = _getIndex();
    final progress = _getProgress();
    final entries = <({int score, int mtime, MediaItem item})>[];

    for (final movie in index.allMovies) {
      final meta = _movieMeta(movie.record.fsId);
      final item = buildBaiduMovieItem(
        movie,
        progress,
        meta: meta,
        imageBase: _imageBase,
      );
      final titleMatch = _haystackMatches([item.name, ...?meta?.searchAliases], q);
      final fileMatch = _haystackMatches(
        [movie.parsed.title, movie.record.name],
        q,
      );
      if (!titleMatch && !fileMatch) continue;
      entries.add((
        score: titleMatch ? 0 : 1,
        mtime: movie.record.mtime,
        item: item,
      ));
    }
    for (final series in index.allSeries) {
      final meta = _seriesMeta(series.key);
      final item = buildBaiduSeriesItem(
        series,
        meta: meta,
        imageBase: _imageBase,
      );
      final titleMatch = _haystackMatches(
        [series.title, item.name, ...?meta?.searchAliases],
        q,
      );
      var episodeMatch = false;
      if (!titleMatch) {
        for (final e in series.episodes) {
          if (_haystackMatches([e.record.name], q)) {
            episodeMatch = true;
            break;
          }
        }
        if (!episodeMatch && meta != null) {
          for (final season in meta.episodes.values) {
            for (final ep in season.values) {
              if (ep.name != null && _haystackMatches([ep.name!], q)) {
                episodeMatch = true;
                break;
              }
            }
            if (episodeMatch) break;
          }
        }
      }
      if (!titleMatch && !episodeMatch) continue;
      entries.add((
        score: titleMatch ? 0 : 1,
        mtime: series.latestMtime,
        item: item,
      ));
    }
    entries.sort((a, b) {
      final byScore = a.score.compareTo(b.score);
      if (byScore != 0) return byScore;
      return b.mtime.compareTo(a.mtime);
    });
    return entries.take(limit).map((e) => e.item).toList();
  }

  bool _haystackMatches(Iterable<String> haystack, String query) {
    final q = query.toLowerCase();
    final compactQ = q.replaceAll(RegExp(r'\s+'), ' ');
    for (final raw in haystack) {
      final text = raw.toLowerCase();
      if (text.contains(q)) return true;
      if (text.replaceAll(RegExp(r'[._]+'), ' ').contains(compactQ)) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<MediaItem> getItemDetail(String itemId) async {
    final index = _getIndex();
    final progress = _getProgress();

    final fsId = parseBaiduPlayableId(itemId);
    if (fsId != null) {
      final ep = index.episodesByFsId[fsId];
      if (ep != null) {
        final key = index.seriesKeyByFsId[fsId];
        final series = key != null ? index.seriesByKey[key] : null;
        if (series != null) {
          return buildBaiduEpisodeItem(
            ep,
            series,
            progress,
            meta: _seriesMeta(series.key),
            imageBase: _imageBase,
          );
        }
      }
      for (final movie in index.allMovies) {
        if (movie.record.fsId == fsId) {
          return buildBaiduMovieItem(
            movie,
            progress,
            meta: _movieMeta(fsId),
            imageBase: _imageBase,
          );
        }
      }
      throw StateError('未找到该视频，可能已被删除或尚未完成扫描');
    }

    final seriesKey = baiduSeriesKey(itemId);
    if (seriesKey != null) {
      final series = index.seriesByKey[seriesKey];
      if (series != null) {
        return buildBaiduSeriesItem(
          series,
          meta: _seriesMeta(seriesKey),
          imageBase: _imageBase,
        );
      }
      throw StateError('未找到该剧集，请重新扫描网盘');
    }

    final seasonRef = parseBaiduSeasonId(itemId);
    if (seasonRef != null) {
      final series = index.seriesByKey[seasonRef.seriesKey];
      if (series != null) {
        return buildBaiduSeasonItem(
          series,
          seasonRef.season,
          meta: _seriesMeta(seasonRef.seriesKey),
          imageBase: _imageBase,
        );
      }
      throw StateError('未找到该季，请重新扫描网盘');
    }

    throw StateError('不支持的条目类型');
  }

  @override
  Future<List<MediaItem>> getSeasons(String seriesId) async {
    final key = baiduSeriesKey(seriesId);
    if (key == null) return const [];
    final index = _getIndex();
    final series = index.seriesByKey[key];
    if (series == null) return const [];
    final seasons = series.seasons.toList()
      ..sort((a, b) {
        // 特别篇（0）排在有编号的季之后
        if (a == 0 && b != 0) return 1;
        if (b == 0 && a != 0) return -1;
        return a.compareTo(b);
      });
    final meta = _seriesMeta(key);
    return seasons
        .map(
          (s) => buildBaiduSeasonItem(
            series,
            s,
            meta: meta,
            imageBase: _imageBase,
          ),
        )
        .toList();
  }

  @override
  Future<List<MediaItem>> getEpisodes({
    required String seriesId,
    String? seasonId,
  }) async {
    final key = baiduSeriesKey(seriesId);
    if (key == null) return const [];
    final index = _getIndex();
    final series = index.seriesByKey[key];
    if (series == null) return const [];

    int? season;
    if (seasonId != null) {
      final ref = parseBaiduSeasonId(seasonId);
      if (ref != null && ref.seriesKey == key) season = ref.season;
    }
    final progress = _getProgress();
    final episodes = series.episodes
        .where((e) => season == null || e.season == season)
        .toList()
      ..sort((a, b) {
        final bySeason = a.season.compareTo(b.season);
        if (bySeason != 0) return bySeason;
        return a.episode.compareTo(b.episode);
      });
    return episodes
        .map(
          (e) => buildBaiduEpisodeItem(
            e,
            series,
            progress,
            meta: _seriesMeta(key),
            imageBase: _imageBase,
          ),
        )
        .toList();
  }

  @override
  Future<List<MediaItem>> getSimilarItems(String itemId, {int limit = 12}) async {
    final index = _getIndex();
    final progress = _getProgress();
    ScrapeEntry? selfMeta;
    final fsId = parseBaiduPlayableId(itemId);
    if (fsId != null) {
      final ep = index.episodesByFsId[fsId];
      if (ep != null) {
        final seriesKey = index.seriesKeyByFsId[fsId];
        if (seriesKey != null) selfMeta = _seriesMeta(seriesKey);
      } else {
        selfMeta = _movieMeta(fsId);
      }
    } else {
      final seriesKey = baiduSeriesKey(itemId);
      if (seriesKey != null) selfMeta = _seriesMeta(seriesKey);
      final seasonRef = parseBaiduSeasonId(itemId);
      if (seasonRef != null) selfMeta = _seriesMeta(seasonRef.seriesKey);
    }
    if (selfMeta == null || !selfMeta.isMatched) return const [];
    final recIds = selfMeta.recommendationIds.toSet();
    if (recIds.isEmpty) return const [];
    final selfTmdbId = selfMeta.tmdbId;
    final results = <MediaItem>[];
    if (selfMeta.isTv) {
      for (final series in index.allSeries) {
        if (results.length >= limit) break;
        final meta = _seriesMeta(series.key);
        if (meta == null || !meta.isMatched) continue;
        if (meta.tmdbId == selfTmdbId || !recIds.contains(meta.tmdbId)) continue;
        results.add(
          buildBaiduSeriesItem(series, meta: meta, imageBase: _imageBase),
        );
      }
    } else {
      for (final movie in index.allMovies) {
        if (results.length >= limit) break;
        final meta = _movieMeta(movie.record.fsId);
        if (meta == null || !meta.isMatched) continue;
        if (meta.tmdbId == selfTmdbId || !recIds.contains(meta.tmdbId)) continue;
        results.add(
          buildBaiduMovieItem(
            movie,
            progress,
            meta: meta,
            imageBase: _imageBase,
          ),
        );
      }
    }
    return results;
  }

  // -------------------------------------------------------------------------
  // TMDB 刮削
  // -------------------------------------------------------------------------

  List<ScrapeTarget> _scrapeTargets() {
    final index = _getIndex();
    final targets = <ScrapeTarget>[];
    for (final movie in index.allMovies) {
      final record = movie.record;
      final parsed = movie.parsed;
      final fallbackName = record.name
          .replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '')
          .trim();
      final title = parsed.title.trim().isNotEmpty
          ? parsed.title.trim()
          : fallbackName;
      targets.add(
        ScrapeTarget(
          key: 'movie:${record.fsId}',
          isTv: false,
          title: title,
          year: parsed.year,
        ),
      );
    }
    for (final series in index.allSeries) {
      final wanted = <int, Set<int>>{};
      for (final e in series.episodes) {
        wanted.putIfAbsent(e.season, () => <int>{}).add(e.episode);
      }
      targets.add(
        ScrapeTarget(
          key: 'series:${series.key}',
          isTv: true,
          title: series.title,
          year: series.year,
          wantedEpisodes: wanted,
        ),
      );
    }
    return targets;
  }

  bool _needsScrape(ScrapeTarget target, {required bool force}) {
    final store = scrapeStore;
    if (store == null) return false;
    if (force) return true;
    final entry = store.get(target.key);
    if (entry == null) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    final age = now - entry.matchedAtMs;
    if (entry.notFound) {
      return age > _notFoundRetryMs ||
          entry.sourceTitle != target.title ||
          entry.sourceYear != target.year;
    }
    if (!entry.isMatched) return true;
    if (age > _scrapeTtlMs) return true;
    if (entry.sourceTitle != target.title || entry.sourceYear != target.year) {
      return true;
    }
    if (target.isTv && !entry.coversEpisodes(target.wantedEpisodes)) return true;
    return false;
  }

  /// 是否存在待刮削目标（纯本地判断，不发起网络请求）。
  bool hasPendingScrape({bool force = false}) {
    if (!tmdbConfig.isConfigured || scrapeStore == null) return false;
    for (final target in _scrapeTargets()) {
      if (_needsScrape(target, force: force)) return true;
    }
    return false;
  }

  void _notifyScrapeChanged({bool force = false}) {
    final cb = onScrapeChanged;
    if (cb == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastScrapeNotifyMs < 900) return;
    _lastScrapeNotifyMs = now;
    cb();
  }

  /// 后台刮削待处理目标（自动流程调用）；`force` 为全量重新匹配。
  Future<ScrapeRunSummary> scrapePending({
    bool force = false,
    void Function(ScrapeProgress progress)? onProgress,
  }) async {
    if (!tmdbConfig.isConfigured) {
      return const ScrapeRunSummary(
        total: 0,
        matched: 0,
        notFound: 0,
        failed: 0,
        error: '未配置 TMDB API Key',
      );
    }
    final store = scrapeStore;
    if (store == null) {
      return const ScrapeRunSummary(
        total: 0,
        matched: 0,
        notFound: 0,
        failed: 0,
        error: '刮削缓存不可用',
      );
    }
    final targets = _scrapeTargets()
        .where((t) => _needsScrape(t, force: force))
        .toList();
    if (targets.isEmpty) {
      return const ScrapeRunSummary(
        total: 0,
        matched: 0,
        notFound: 0,
        failed: 0,
      );
    }

    final scraper = Scraper(client: TmdbClient(config: tmdbConfig));
    var done = 0;
    var matched = 0;
    var notFound = 0;
    var failed = 0;
    String? error;

    void report(String currentTitle) {
      onProgress?.call(
        ScrapeProgress(
          total: targets.length,
          done: done,
          matched: matched,
          notFound: notFound,
          failed: failed,
          currentTitle: currentTitle,
        ),
      );
    }

    for (final target in targets) {
      report(target.title);
      try {
        final entry = await scraper.scrape(target);
        await store.put(target.key, entry);
        done++;
        if (entry.isMatched) {
          matched++;
        } else {
          notFound++;
        }
        _notifyScrapeChanged();
      } on TmdbException catch (e) {
        if (e.isAuthError) {
          error = e.message;
          break;
        }
        failed++;
        _notifyScrapeChanged();
      } catch (_) {
        failed++;
      }
    }
    report('');
    if (done > 0) _notifyScrapeChanged(force: true);
    return ScrapeRunSummary(
      total: targets.length,
      matched: matched,
      notFound: notFound,
      failed: failed,
      error: error,
    );
  }

  // -------------------------------------------------------------------------
  // 播放
  // -------------------------------------------------------------------------

  _CachedBaiduMeta? _freshMeta(int fsId) {
    final cached = _metaCache[fsId];
    if (cached == null) return null;
    final dlink = cached.meta.dlink;
    if (dlink == null || dlink.isEmpty) return null;
    final age = DateTime.now().millisecondsSinceEpoch - cached.fetchedAtMs;
    if (age > _dlinkTtlMs) {
      _metaCache.remove(fsId);
      return null;
    }
    return cached;
  }

  @override
  Future<PlaybackInfo> getPlaybackInfo(String itemId) async {
    final fsId = parseBaiduPlayableId(itemId);
    if (fsId == null) {
      throw const BaiduApiException(-1, '暂不支持播放该条目');
    }
    final index = _getIndex();
    final record = index.recordsByFsId[fsId];

    BaiduFileMeta? meta = _freshMeta(fsId)?.meta;
    if (meta == null) {
      // 批量获取同剧集直链（最多 100 个/次），减少接口配额消耗
      final ids = index.siblingFsIdsFor(fsId, limit: 100);
      final metas = await client.fileMetas(
        ids,
        dlink: true,
        thumb: true,
        needMedia: true,
        detail: true,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final m in metas) {
        if (m.errno == 0 && m.dlink != null && m.dlink!.isNotEmpty) {
          _metaCache[m.fsId] = _CachedBaiduMeta(meta: m, fetchedAtMs: now);
        }
      }
      for (final m in metas) {
        if (m.fsId == fsId) {
          meta = m;
          break;
        }
      }
    }

    if (meta == null) {
      throw const BaiduApiException(-1, '无法获取播放直链，请稍后重试');
    }
    if (meta.errno != 0) {
      throw BaiduApiException(
        meta.errno,
        BaiduPanClient.friendlyErrorText(meta.errno, null),
      );
    }
    final dlink = meta.dlink;
    if (dlink == null || dlink.isEmpty) {
      throw const BaiduApiException(-1, '无法获取播放直链（文件可能已失效或无权限）');
    }
    if (record != null) {
      await _mergeMetaIntoCache(fsId, meta);
    }

    final accessToken = await tokenManager.ensureValidToken();
    final url = BaiduPanClient.buildDownloadUrl(dlink, accessToken);
    final progress = _getProgress();
    final durationMs = meta.durationMs ??
        record?.durationMs ??
        progress[fsId]?.durationMs;
    final runTimeTicks =
        durationMs != null && durationMs > 0 ? durationMs * 10000 : null;
    final fileName = record?.name ?? meta.filename;
    final sizeBytes = record != null && record.size > 0
        ? record.size
        : (meta.size > 0 ? meta.size : null);

    return PlaybackInfo(
      itemId: itemId,
      playSessionId: 'baidu_${DateTime.now().millisecondsSinceEpoch}',
      mediaSources: [
        MediaSourceInfo(
          id: 'bp_$fsId',
          name: fileName.isNotEmpty ? fileName : '百度网盘视频',
          container: _extensionOf(fileName),
          sizeBytes: sizeBytes,
          runTimeTicks: runTimeTicks,
          directPlayUrl: url,
          httpHeaders: const {'User-Agent': _playbackUserAgent},
        ),
      ],
    );
  }

  Future<void> _mergeMetaIntoCache(int fsId, BaiduFileMeta meta) async {
    final cache = _loadCache();
    final idx = cache.videos.indexWhere((v) => v.fsId == fsId);
    if (idx < 0) return;
    final rec = cache.videos[idx];
    final newDuration = meta.durationMs ?? rec.durationMs;
    final newWidth = meta.width ?? rec.width;
    final newHeight = meta.height ?? rec.height;
    final newThumb =
        (rec.thumbUrl != null && rec.thumbUrl!.isNotEmpty)
            ? rec.thumbUrl
            : meta.thumbUrl;
    if (newDuration == rec.durationMs &&
        newWidth == rec.width &&
        newHeight == rec.height &&
        newThumb == rec.thumbUrl) {
      return;
    }
    final updated = rec.copyWith(
      durationMs: newDuration,
      width: newWidth,
      height: newHeight,
      thumbUrl: newThumb,
    );
    final videos = [...cache.videos];
    videos[idx] = updated;
    final newCache = BaiduCatalogCache(
      scannedAtMs: cache.scannedAtMs,
      roots: cache.roots,
      videos: videos,
    );
    _cache = newCache;
    _index = null; // 分集条目持有 record 引用，重建索引以同步元信息
    await storage.saveBaiduCacheRaw(config.id, newCache.encode());
  }

  // -------------------------------------------------------------------------
  // 本地播放进度
  // -------------------------------------------------------------------------

  Future<void> _saveProgress(
    String itemId,
    Duration position, {
    required bool markPlayed,
  }) async {
    final fsId = parseBaiduPlayableId(itemId);
    if (fsId == null) return;
    final index = _getIndex();
    final record = index.recordsByFsId[fsId];
    if (record == null) return;

    final map = _getProgress();
    final existing = map[fsId];
    final positionMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    if (!markPlayed && positionMs == 0 && existing == null) return;

    final durationMs = record.durationMs ?? existing?.durationMs;
    var played = existing?.played ?? false;
    if (markPlayed) {
      played = true;
    } else if (durationMs != null && durationMs > 0) {
      final fraction = positionMs / durationMs;
      if (fraction >= 0.95) {
        played = true;
      } else if (positionMs >= 5000) {
        // 已看完后重新观看，恢复为未看完状态
        played = false;
      }
    }

    map[fsId] = BaiduProgressEntry(
      positionMs: played ? 0 : positionMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      played: played,
      durationMs: durationMs,
    );
    await _persistProgress();
  }

  @override
  Future<void> reportPlaybackStart({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  }) async {
    await _saveProgress(itemId, position, markPlayed: false);
  }

  @override
  Future<void> reportPlaybackProgress({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
    required bool isPaused,
  }) async {
    await _saveProgress(itemId, position, markPlayed: false);
  }

  @override
  Future<void> reportPlaybackStopped({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  }) async {
    await _saveProgress(itemId, position, markPlayed: false);
  }

  // -------------------------------------------------------------------------
  // 工具方法
  // -------------------------------------------------------------------------

  static String _joinPath(String root, String name) {
    if (root == '/') return '/$name';
    if (root.endsWith('/')) return '$root$name';
    return '$root/$name';
  }

  static String? _extensionOf(String filename) {
    final idx = filename.lastIndexOf('.');
    if (idx <= 0 || idx >= filename.length - 1) return null;
    final ext = filename.substring(idx + 1);
    if (ext.length > 5 || !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(ext)) return null;
    return ext.toUpperCase();
  }
}

/// 使用本地安全存储与 OAuth 配置构建 Provider。
BaiduPanProvider createBaiduPanProvider({
  required ServerConfig config,
  required LocalStorage storage,
  required BaiduTokenStore tokenStore,
  required BaiduOAuthService oauth,
  TmdbConfig? tmdbConfig,
  ScrapeStore? scrapeStore,
  void Function()? onScrapeChanged,
}) {
  final tokenManager = BaiduTokenManager(
    serverId: config.id,
    store: tokenStore,
    oauth: oauth,
  );
  final client = BaiduPanClient(tokenManager: tokenManager);
  return BaiduPanProvider(
    config: config,
    client: client,
    tokenManager: tokenManager,
    storage: storage,
    tmdbConfig: tmdbConfig ??
        const TmdbConfig(
          apiKey: '',
          apiBase: TmdbConfig.defaultApiBase,
          imageBase: TmdbConfig.defaultImageBase,
        ),
    scrapeStore: scrapeStore,
    onScrapeChanged: onScrapeChanged,
  );
}

/// 文件名解析结果是否可作为可播放视频（供后续过滤扩展）。
bool isBaiduVideoFileName(String name) {
  return isSupportedVideoExtension(name);
}
