import 'dart:convert';

import '../../core/storage/local_storage.dart';
import '../../domain/baidupan/media_name_parser.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/playback_info.dart';
import '../../domain/models/server_config.dart';
import '../../domain/providers/media_server_provider.dart';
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

  @override
  final ServerConfig config;
  final BaiduPanClient client;
  final BaiduTokenManager tokenManager;
  final LocalStorage storage;

  BaiduCatalogCache? _cache;
  BaiduCatalogIndex? _index;
  Map<int, BaiduProgressEntry>? _progress;
  final Map<int, _CachedBaiduMeta> _metaCache = {};

  BaiduPanProvider({
    required this.config,
    required this.client,
    required this.tokenManager,
    required this.storage,
  });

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

  BaiduCatalogIndex _getIndex() {
    final cached = _index;
    if (cached != null) return cached;
    final cache = _loadCache();
    final roots = config.authorizedPaths.isNotEmpty
        ? config.authorizedPaths
        : cache.roots;
    final index = BaiduCatalogIndex.build(
      videos: cache.videos,
      configuredRoots: roots,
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

  /// 全量扫描授权目录，重建视频缓存（保留已获取的时长/分辨率等元信息）。
  Future<BaiduScanResult> rescan({
    void Function(BaiduScanProgress progress)? onProgress,
  }) async {
    final roots = normalizeBaiduRoots(config.authorizedPaths);
    final oldCache = _loadCache();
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
    return index.roots.map((root) {
      String? cover;
      final seriesList = index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[];
      for (final s in seriesList) {
        if (s.posterUrl != null && s.posterUrl!.isNotEmpty) {
          cover = s.posterUrl;
          break;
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
        name: index.libraryNames[root] ?? '百度网盘',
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
      consider(buildBaiduMovieItem(movie, progress), movie.record.fsId);
    }
    for (final series in index.allSeries) {
      for (final ep in series.episodes) {
        consider(buildBaiduEpisodeItem(ep, series, progress), ep.record.fsId);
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
        item: buildBaiduMovieItem(movie, progress),
      ));
    }
    for (final series in index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[]) {
      entries.add((mtime: series.latestMtime, item: buildBaiduSeriesItem(series)));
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
    final entries = <({int mtime, int? year, MediaItem item})>[];

    for (final movie in index.moviesByRoot[root] ?? const <BaiduMovieEntry>[]) {
      entries.add((
        mtime: movie.record.mtime,
        year: movie.parsed.year,
        item: buildBaiduMovieItem(movie, progress),
      ));
    }
    for (final series in index.seriesByRoot[root] ?? const <BaiduSeriesEntry>[]) {
      entries.add((
        mtime: series.latestMtime,
        year: series.year,
        item: buildBaiduSeriesItem(series),
      ));
    }

    switch (sort) {
      case MediaSortOption.sortNameAsc:
        entries.sort(
          (a, b) => a.item.name.toLowerCase().compareTo(b.item.name.toLowerCase()),
        );
      case MediaSortOption.premiereDateDesc:
        entries.sort((a, b) {
          final byYear = (b.year ?? 0).compareTo(a.year ?? 0);
          if (byYear != 0) return byYear;
          return b.mtime.compareTo(a.mtime);
        });
      case MediaSortOption.communityRatingDesc:
      case MediaSortOption.dateCreatedDesc:
        // 百度网盘无评分数据，评分排序回退为最近添加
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
      final item = buildBaiduMovieItem(movie, progress);
      final titleMatch = item.name.toLowerCase().contains(q);
      final fileMatch = movie.record.name.toLowerCase().contains(q);
      if (!titleMatch && !fileMatch) continue;
      entries.add((
        score: titleMatch ? 0 : 1,
        mtime: movie.record.mtime,
        item: item,
      ));
    }
    for (final series in index.allSeries) {
      final titleMatch = series.title.toLowerCase().contains(q);
      var episodeMatch = false;
      if (!titleMatch) {
        for (final e in series.episodes) {
          if (e.record.name.toLowerCase().contains(q)) {
            episodeMatch = true;
            break;
          }
        }
      }
      if (!titleMatch && !episodeMatch) continue;
      entries.add((
        score: titleMatch ? 0 : 1,
        mtime: series.latestMtime,
        item: buildBaiduSeriesItem(series),
      ));
    }
    entries.sort((a, b) {
      final byScore = a.score.compareTo(b.score);
      if (byScore != 0) return byScore;
      return b.mtime.compareTo(a.mtime);
    });
    return entries.take(limit).map((e) => e.item).toList();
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
        if (series != null) return buildBaiduEpisodeItem(ep, series, progress);
      }
      for (final movie in index.allMovies) {
        if (movie.record.fsId == fsId) {
          return buildBaiduMovieItem(movie, progress);
        }
      }
      throw StateError('未找到该视频，可能已被删除或尚未完成扫描');
    }

    final seriesKey = baiduSeriesKey(itemId);
    if (seriesKey != null) {
      final series = index.seriesByKey[seriesKey];
      if (series != null) return buildBaiduSeriesItem(series);
      throw StateError('未找到该剧集，请重新扫描网盘');
    }

    final seasonRef = parseBaiduSeasonId(itemId);
    if (seasonRef != null) {
      final series = index.seriesByKey[seasonRef.seriesKey];
      if (series != null) return buildBaiduSeasonItem(series, seasonRef.season);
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
    return seasons.map((s) => buildBaiduSeasonItem(series, s)).toList();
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
        .map((e) => buildBaiduEpisodeItem(e, series, progress))
        .toList();
  }

  @override
  Future<List<MediaItem>> getSimilarItems(String itemId, {int limit = 12}) async {
    return const [];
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
  );
}

/// 文件名解析结果是否可作为可播放视频（供后续过滤扩展）。
bool isBaiduVideoFileName(String name) {
  return isSupportedVideoExtension(name);
}
