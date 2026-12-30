import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/storage/hls_key_store.dart';
import '../../core/storage/local_storage.dart';
import '../../core/utils/app_logger.dart';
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
import 'local_hls_proxy.dart';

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
  final LocalHlsProxy? hlsProxy;
  final HlsKeyStore? hlsKeyStore;

  BaiduCatalogCache? _cache;
  BaiduCatalogIndex? _index;
  Map<int, BaiduProgressEntry>? _progress;
  final Map<int, _CachedBaiduMeta> _metaCache = {};
  final Map<String, String> _mediaDirCache = {};
  LocalHlsProxy? _ownedHlsProxy;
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
    this.hlsProxy,
    this.hlsKeyStore,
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

  /// 视频扫描根目录：已配置媒体库时包含影视/混合/STRM 库，否则回退到全部授权目录。
  List<String> _resolveVideoRoots(BaiduCatalogCache cache) {
    final libraries = storage.loadCloudLibraries(config.id);
    if (libraries.isNotEmpty) {
      final roots = <String>[
        ...mediaLibraryRoots(libraries, CloudMediaType.video),
        ...mediaLibraryRoots(libraries, CloudMediaType.strm),
      ];
      return roots.isEmpty ? const <String>[] : normalizeBaiduRoots(roots);
    }
    return normalizeBaiduRoots(
      config.authorizedPaths.isNotEmpty ? config.authorizedPaths : cache.roots,
    );
  }

  /// 仅标记为 STRM 的目录集合（跳过 category=1 视频扫描，避免拉取大量 .ts 分片）。
  Set<String> _resolveStrmOnlyRoots() {
    final libraries = storage.loadCloudLibraries(config.id);
    return {
      for (final lib in libraries)
        if (lib.type == CloudMediaType.strm)
          ...normalizeBaiduRoots([lib.path]),
    };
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
    final strmOnlyRoots = _resolveStrmOnlyRoots();
    final oldByFsId = {for (final v in oldCache.videos) v.fsId: v};
    final seen = <int>{};
    final videos = <BaiduVideoRecord>[];
    var pages = 0;

    final strmFiles = <BaiduCloudFile>[];
    for (final root in roots) {
      final isStrmOnly = strmOnlyRoots.contains(root);
      if (!isStrmOnly) {
        var start = 0;
        var page = 0;
        while (true) {
          if (page > 0) {
            await Future<void>.delayed(
              const Duration(milliseconds: _scanPacingMs),
            );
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
                path: file.path.isNotEmpty
                    ? file.path
                    : _joinPath(root, file.name),
                name: file.name,
                root: root,
                size: file.size,
                mtime: file.mtime,
                thumbUrl: file.thumbUrl ?? old?.thumbUrl,
                durationMs: old?.durationMs,
                width: old?.width,
                height: old?.height,
                displayTitle: old?.displayTitle,
                targetRef: old?.targetRef,
              ),
            );
          }
          onProgress?.call(
            BaiduScanProgress(root: root, scanned: videos.length, page: page),
          );
          if (!result.hasMore ||
              result.files.isEmpty ||
              result.nextStart <= start) {
            break;
          }
          start = result.nextStart;
          if (page >= _maxPagesPerRoot) break;
        }
      }

      // 百度常将 .m3u8 与 .strm 归类为 category=6（其他），补充扫描
      try {
        var otherStart = 0;
        var otherPage = 0;
        while (otherPage < 20) {
          final otherRes = await client.categoryListOther(
            root,
            start: otherStart,
            limit: _pageLimit,
          );
          otherPage += 1;
          pages += 1;
          for (final file in otherRes.files) {
            if (file.fsId == 0) continue;
            final lower = file.name.toLowerCase();
            if (lower.endsWith('.strm')) {
              strmFiles.add(file);
              if (isStrmOnly && !seen.contains(file.fsId)) {
                seen.add(file.fsId);
                final old = oldByFsId[file.fsId];
                final title = file.name
                    .replaceFirst(RegExp(r'\.strm$', caseSensitive: false), '')
                    .trim();
                videos.add(
                  BaiduVideoRecord(
                    fsId: file.fsId,
                    path: file.path.isNotEmpty
                        ? file.path
                        : _joinPath(root, file.name),
                    name: file.name,
                    root: root,
                    size: file.size,
                    mtime: file.mtime,
                    thumbUrl: old?.thumbUrl,
                    durationMs: old?.durationMs,
                    width: old?.width,
                    height: old?.height,
                    displayTitle: title.isNotEmpty ? title : old?.displayTitle,
                    targetRef: old?.targetRef,
                  ),
                );
              }
              continue;
            }
            if (isStrmOnly) continue;
            if (!lower.endsWith('.m3u8') || seen.contains(file.fsId)) continue;
            seen.add(file.fsId);
            final old = oldByFsId[file.fsId];
            videos.add(
              BaiduVideoRecord(
                fsId: file.fsId,
                path: file.path.isNotEmpty
                    ? file.path
                    : _joinPath(root, file.name),
                name: file.name,
                root: root,
                size: file.size,
                mtime: file.mtime,
                thumbUrl: file.thumbUrl ?? old?.thumbUrl,
                durationMs: old?.durationMs,
                width: old?.width,
                height: old?.height,
                displayTitle: old?.displayTitle,
                targetRef: old?.targetRef,
              ),
            );
          }
          if (isStrmOnly) {
            onProgress?.call(
              BaiduScanProgress(
                root: root,
                scanned: videos.length,
                page: otherPage,
              ),
            );
          }
          if (!otherRes.hasMore ||
              otherRes.files.isEmpty ||
              otherRes.nextStart <= otherStart) {
            break;
          }
          otherStart = otherRes.nextStart;
        }
      } catch (e) {
        AppLogger.w('BaiduPanProvider', '补充扫描 .m3u8 / .strm 失败，忽略继续', e);
      }
    }

    // 过滤与 .m3u8 位于同一目录下的 .ts 分片，避免分片刷屏媒体库；
    // 同目录同时存在 master.m3u8 与 index.m3u8 时仅保留 index.m3u8（避免重复卡片）
    final hlsDirs = <String>{
      for (final v in videos)
        if (v.name.toLowerCase().endsWith('.m3u8')) _parentDir(v.path),
    };
    if (hlsDirs.isNotEmpty) {
      final dirsWithIndex = <String>{
        for (final v in videos)
          if (v.name.toLowerCase() == 'index.m3u8') _parentDir(v.path),
      };
      videos.removeWhere((v) {
        final lower = v.name.toLowerCase();
        final dir = _parentDir(v.path);
        if (lower.endsWith('.ts') && hlsDirs.contains(dir)) return true;
        if (lower == 'master.m3u8' && dirsWithIndex.contains(dir)) return true;
        return false;
      });
      seen
        ..clear()
        ..addAll(videos.map((v) => v.fsId));
    }

    // 若 .strm 位于媒体库目录之外的其他已授权目录（如 /data/strm），补充扫描 .strm
    final strmSeen = {for (final f in strmFiles) f.fsId};
    final extraRoots = <String>{
      for (final p in config.authorizedPaths)
        if (p.trim().isNotEmpty && !roots.contains(p.trim())) p.trim(),
    };
    for (final er in extraRoots) {
      try {
        var otherStart = 0;
        for (var p = 0; p < 10; p++) {
          final otherRes = await client.categoryListOther(
            er,
            start: otherStart,
            limit: _pageLimit,
          );
          for (final file in otherRes.files) {
            if (file.fsId == 0 || strmSeen.contains(file.fsId)) continue;
            if (!file.name.toLowerCase().endsWith('.strm')) continue;
            strmSeen.add(file.fsId);
            strmFiles.add(file);
          }
          if (!otherRes.hasMore ||
              otherRes.files.isEmpty ||
              otherRes.nextStart <= otherStart) {
            break;
          }
          otherStart = otherRes.nextStart;
        }
      } catch (e) {
        AppLogger.d('BaiduPanProvider', '补充扫描授权目录 .strm 跳过: $er ($e)');
      }
    }

    // 通过 .strm 文件内容（指向 media_xxx）为无法从路径提取片名的 m3u8 回填真实番号
    final m3u8Count =
        videos.where((v) => v.name.toLowerCase().endsWith('.m3u8')).length;
    AppLogger.i(
      'BaiduPanProvider',
      '扫描汇总：视频/清单 ${videos.length}（其中 .m3u8 $m3u8Count），发现 .strm ${strmFiles.length}',
    );
    await _resolveStrmTitlesForHls(videos, strmFiles);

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

    // .strm 索引条目：免扫 1900 个 TS，直接按需定位目标 media_<hex> 目录或播放目标 URL
    if (record != null && record.name.toLowerCase().endsWith('.strm')) {
      final strmPlayback = await _buildStrmPlayback(
        itemId: itemId,
        record: record,
      );
      if (strmPlayback != null) return strmPlayback;
    }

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

    // 百度网盘加密/多 TS HLS 清单：通过本地回环代理直连百度分片并在 App 内完成 AES-128 解密
    if (fileName.toLowerCase().endsWith('.m3u8')) {
      final hlsResult = await _buildBaiduHlsPlayback(
        itemId: itemId,
        fsId: fsId,
        fileName: fileName,
        playlistUrl: url,
        record: record,
        durationMs: durationMs,
      );
      if (hlsResult != null) return hlsResult;
    }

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

  static String _parentDir(String path) {
    final slash = path.lastIndexOf('/');
    if (slash <= 0) return '/';
    return path.substring(0, slash);
  }

  static final RegExp _mediaHashRe = RegExp(
    r'(media_[0-9a-f]{6,})',
    caseSensitive: false,
  );

  /// 读取 `.strm` 文件（小文本）：
  /// 1. 为 `.strm` 自身记录 `targetRef`（目标 URL 或 `media_<hex>` 标识，供播放期按需定位，免扫 TS）；
  /// 2. 为路径含 `media_<hex>` 的 `.m3u8` 条目回填真实番号 `displayTitle`。
  Future<void> _resolveStrmTitlesForHls(
    List<BaiduVideoRecord> videos,
    List<BaiduCloudFile> strmFiles,
  ) async {
    if (strmFiles.isEmpty) return;
    final strmVideoIndexByFsId = <int, int>{};
    final neededM3u8Indices = <String, List<int>>{};
    for (var i = 0; i < videos.length; i++) {
      final v = videos[i];
      final lower = v.name.toLowerCase();
      if (lower.endsWith('.strm')) {
        if (v.targetRef == null || v.targetRef!.trim().isEmpty) {
          strmVideoIndexByFsId[v.fsId] = i;
        }
        continue;
      }
      if (!lower.endsWith('.m3u8')) continue;
      if (v.displayTitle != null && v.displayTitle!.trim().isNotEmpty) continue;
      final resolvedFromPath = resolveHlsTitleFromPath(v.path, root: v.root);
      if (resolvedFromPath != null && resolvedFromPath.isNotEmpty) continue;
      final match = _mediaHashRe.firstMatch(v.path);
      if (match != null) {
        final key = match.group(1)!.toLowerCase();
        neededM3u8Indices.putIfAbsent(key, () => []).add(i);
      }
    }
    if (strmVideoIndexByFsId.isEmpty && neededM3u8Indices.isEmpty) return;

    try {
      final strmByFsId = {
        for (final f in strmFiles)
          if (f.fsId > 0) f.fsId: f,
      };
      final idList = neededM3u8Indices.isNotEmpty
          ? strmByFsId.keys.toList()
          : strmVideoIndexByFsId.keys.toList();
      final dlinkMap = await _fetchDlinksBatch(idList);
      if (dlinkMap.isEmpty) return;

      final token = await tokenManager.ensureValidToken();
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 10),
          followRedirects: true,
          responseType: ResponseType.plain,
        ),
      );
      var mappedCount = 0;
      var strmCount = 0;
      for (final entry in dlinkMap.entries) {
        final file = strmByFsId[entry.key];
        if (file == null) continue;
        try {
          final url = BaiduPanClient.buildDownloadUrl(entry.value, token);
          final resp = await dio.get<String>(
            url,
            options: Options(headers: const {'User-Agent': _playbackUserAgent}),
          );
          final content = (resp.data ?? '').replaceFirst('\uFEFF', '').trim();
          final firstLine = content
              .split(RegExp(r'\r?\n'))
              .map((l) => l.trim())
              .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
          if (firstLine.isEmpty) continue;

          // 回填 .strm 记录自身的 targetRef
          final strmIdx = strmVideoIndexByFsId[entry.key];
          if (strmIdx != null) {
            videos[strmIdx] = videos[strmIdx].copyWith(targetRef: firstLine);
            strmCount++;
          }

          // 回填关联 .m3u8 记录的真实番号标题
          final match = _mediaHashRe.firstMatch(firstLine);
          if (match == null) continue;
          final key = match.group(1)!.toLowerCase();
          final targets = neededM3u8Indices[key];
          if (targets == null || targets.isEmpty) continue;
          final strmTitle = file.name
              .replaceFirst(RegExp(r'\.strm$', caseSensitive: false), '')
              .trim();
          if (strmTitle.isEmpty) continue;
          for (final idx in targets) {
            videos[idx] = videos[idx].copyWith(displayTitle: strmTitle);
            mappedCount++;
          }
        } catch (e) {
          AppLogger.d('BaiduPanProvider', '读取 .strm 跳过: ${file.name} ($e)');
        }
      }
      if (strmCount > 0 || mappedCount > 0) {
        AppLogger.i(
          'BaiduPanProvider',
          'STRM 解析完成：记录目标 $strmCount 个，回填 m3u8 标题 $mappedCount 个',
        );
      }
    } catch (e) {
      AppLogger.w('BaiduPanProvider', '解析 .strm 映射失败，忽略继续', e);
    }
  }

  /// 位置无关地查找 `media_<hex>` 目录（优先已授权目录与父级兄弟目录，顺便批量缓存同级目录）。
  Future<String?> _findBaiduMediaDir(String mediaHash, String? hintPath) async {
    final targetKey = mediaHash.toLowerCase();
    final cached = _mediaDirCache[targetKey];
    if (cached != null) return cached;

    final seeds = <String>[];
    final seenSeeds = <String>{};
    void addSeed(String raw) {
      final norm = raw.trim().replaceAll(RegExp(r'/+$'), '');
      final path = norm.isEmpty ? '/' : norm;
      if (seenSeeds.add(path)) seeds.add(path);
    }

    if (hintPath != null && hintPath.isNotEmpty) {
      final parent = _parentDir(hintPath);
      addSeed(_parentDir(parent)); // 例如 /qnap/data/emby_local/a.strm -> /qnap/data
      addSeed(parent);
    }
    for (final p in config.authorizedPaths) {
      addSeed(p);
    }
    addSeed('/');

    final visited = <String>{};
    final queue = <({String dir, int depth})>[
      for (final s in seeds) (dir: s, depth: 0),
    ];

    // 优先探索名字可能存放 HLS 的目录，且最多下探 3 层避免无谓遍历
    final preferredKeywords = ['cloud_upload', 'm3u8', 'hls', 'video', 'data'];
    var inspected = 0;
    while (queue.isNotEmpty && inspected < 40) {
      final current = queue.removeAt(0);
      if (!visited.add(current.dir)) continue;
      inspected++;

      List<BaiduCloudFile> entries;
      try {
        entries = await _listAllDirFiles(current.dir);
      } catch (e) {
        AppLogger.d('BaiduPanProvider', '列目录跳过: ${current.dir} ($e)');
        continue;
      }

      final subDirs = <String>[];
      for (final entry in entries) {
        if (!entry.isDir) continue;
        final lowerName = entry.name.toLowerCase();
        final fullPath = entry.path.isNotEmpty
            ? entry.path
            : _joinPath(current.dir, entry.name);
        if (_mediaHashRe.hasMatch(lowerName)) {
          final key = _mediaHashRe.firstMatch(lowerName)!.group(1)!.toLowerCase();
          _mediaDirCache[key] = fullPath;
          continue;
        }
        if (current.depth < 3) {
          subDirs.add(fullPath);
        }
      }

      final found = _mediaDirCache[targetKey];
      if (found != null) {
        AppLogger.i(
          'BaiduPanProvider',
          '已定位 $targetKey -> $found（已缓存 ${_mediaDirCache.length} 个 HLS 目录）',
        );
        return found;
      }

      // 将可能存放 HLS 分片的目录排到队首
      for (final sub in subDirs) {
        final lower = sub.toLowerCase();
        final isPreferred = preferredKeywords.any(lower.contains);
        if (isPreferred) {
          queue.insert(0, (dir: sub, depth: current.depth + 1));
        } else {
          queue.add((dir: sub, depth: current.depth + 1));
        }
      }
    }
    return null;
  }

  /// 点击 `.strm` 条目时按需定位并播放目标加密 HLS（不触碰其他视频的 TS 分片）。
  Future<PlaybackInfo?> _buildStrmPlayback({
    required String itemId,
    required BaiduVideoRecord record,
  }) async {
    var target = record.targetRef?.trim() ?? '';
    if (target.isEmpty) {
      // 兜底：若缓存里还没有 targetRef，实时读取一次 .strm 文本
      final metas = await client.fileMetas([record.fsId], dlink: true);
      if (metas.isNotEmpty &&
          metas.first.errno == 0 &&
          (metas.first.dlink?.isNotEmpty ?? false)) {
        final token = await tokenManager.ensureValidToken();
        final url = BaiduPanClient.buildDownloadUrl(metas.first.dlink!, token);
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 10),
            followRedirects: true,
            responseType: ResponseType.plain,
          ),
        );
        final resp = await dio.get<String>(
          url,
          options: Options(headers: const {'User-Agent': _playbackUserAgent}),
        );
        final lines = (resp.data ?? '')
            .replaceFirst('\uFEFF', '')
            .split(RegExp(r'\r?\n'))
            .map((l) => l.trim());
        target = lines.firstWhere(
          (l) => l.isNotEmpty && !l.startsWith('#'),
          orElse: () => '',
        );
      }
    }
    if (target.isEmpty) return null;

    final match = _mediaHashRe.firstMatch(target);
    if (match != null) {
      final mediaHash = match.group(1)!;
      final mediaDir = await _findBaiduMediaDir(mediaHash, record.path);
      if (mediaDir != null) {
        final dirFiles = await _listAllDirFiles(mediaDir);
        BaiduCloudFile? playlistFile;
        for (final f in dirFiles) {
          if (f.isDir) continue;
          final lower = f.name.toLowerCase();
          if (lower == 'index.m3u8') {
            playlistFile = f;
            break;
          }
          if (lower == 'master.m3u8' || lower.endsWith('.m3u8')) {
            playlistFile ??= f;
          }
        }
        if (playlistFile != null) {
          final metas = await client.fileMetas([playlistFile.fsId], dlink: true);
          if (metas.isNotEmpty &&
              metas.first.errno == 0 &&
              (metas.first.dlink?.isNotEmpty ?? false)) {
            final token = await tokenManager.ensureValidToken();
            final url = BaiduPanClient.buildDownloadUrl(metas.first.dlink!, token);
            final synthetic = BaiduVideoRecord(
              fsId: playlistFile.fsId,
              path: playlistFile.path.isNotEmpty
                  ? playlistFile.path
                  : _joinPath(mediaDir, playlistFile.name),
              name: playlistFile.name,
              root: record.root,
              size: playlistFile.size,
              mtime: playlistFile.mtime,
              displayTitle: record.displayTitle,
            );
            return _buildBaiduHlsPlayback(
              itemId: itemId,
              fsId: playlistFile.fsId,
              fileName: playlistFile.name,
              playlistUrl: url,
              record: synthetic,
              durationMs: record.durationMs,
            );
          }
        }
      }
    }

    // 兜底：若目标不是网盘 media_<hex>，直接交由播放器播放目标 URL
    if (target.startsWith('http://') || target.startsWith('https://')) {
      return PlaybackInfo(
        itemId: itemId,
        playSessionId: 'baidu_strm_${DateTime.now().millisecondsSinceEpoch}',
        mediaSources: [
          MediaSourceInfo(
            id: 'bp_strm_${record.fsId}',
            name: record.displayTitle ?? record.name,
            container: target.toLowerCase().contains('.m3u8') ? 'hls' : null,
            directPlayUrl: target,
          ),
        ],
      );
    }
    return null;
  }

  /// 分页列出目录全部文件（解决单目录超过 1000 个 TS 分片时截断的问题）。
  Future<List<BaiduCloudFile>> _listAllDirFiles(String dir) async {
    final all = <BaiduCloudFile>[];
    var start = 0;
    for (var page = 0; page < 20; page++) {
      final batch = await client.listDir(dir, start: start, limit: _pageLimit);
      if (batch.isEmpty) break;
      all.addAll(batch);
      if (batch.length < _pageLimit) break;
      start += batch.length;
    }
    return all;
  }

  Future<Map<int, String>> _fetchDlinksBatch(List<int> fsIds) async {
    final map = <int, String>{};
    for (var i = 0; i < fsIds.length; i += 100) {
      final batch = fsIds.sublist(
        i,
        i + 100 > fsIds.length ? fsIds.length : i + 100,
      );
      final metas = await client.fileMetas(batch, dlink: true);
      for (final m in metas) {
        if (m.errno == 0 && (m.dlink?.isNotEmpty ?? false)) {
          map[m.fsId] = m.dlink!;
        }
      }
    }
    return map;
  }

  Future<PlaybackInfo?> _buildBaiduHlsPlayback({
    required String itemId,
    required int fsId,
    required String fileName,
    required String playlistUrl,
    required BaiduVideoRecord? record,
    required int? durationMs,
  }) async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          followRedirects: true,
          responseType: ResponseType.plain,
        ),
      );
      final resp = await dio.get<String>(
        playlistUrl,
        options: Options(headers: const {'User-Agent': _playbackUserAgent}),
      );
      var rawPlaylist = resp.data ?? '';
      if (!rawPlaylist.replaceFirst('\uFEFF', '').trimLeft().startsWith('#EXTM3U')) {
        return null;
      }

      final dir = record != null ? _parentDir(record.path) : '/';
      final dirFiles = await _listAllDirFiles(dir);
      final fsIdByName = <String, int>{
        for (final f in dirFiles)
          if (!f.isDir && f.fsId > 0) f.name: f.fsId,
      };

      // 若用户点开的是 Master Playlist（如 master.m3u8 指向 index.m3u8），自动展开一层
      if (rawPlaylist.contains('#EXT-X-STREAM-INF')) {
        final variantRef = pickBestHlsVariantRef(rawPlaylist);
        if (variantRef != null) {
          final variantName = variantRef.split('?').first.split('/').last;
          final variantFsId = fsIdByName[variantRef] ?? fsIdByName[variantName];
          String? variantUrl;
          if (variantRef.startsWith('http://') ||
              variantRef.startsWith('https://')) {
            variantUrl = variantRef;
          } else if (variantFsId != null) {
            final vMetas = await client.fileMetas([variantFsId], dlink: true);
            if (vMetas.isNotEmpty &&
                vMetas.first.errno == 0 &&
                (vMetas.first.dlink?.isNotEmpty ?? false)) {
              final token = await tokenManager.ensureValidToken();
              variantUrl =
                  BaiduPanClient.buildDownloadUrl(vMetas.first.dlink!, token);
            }
          }
          if (variantUrl != null) {
            final vResp = await dio.get<String>(
              variantUrl,
              options: Options(headers: const {'User-Agent': _playbackUserAgent}),
            );
            final vBody = vResp.data ?? '';
            if (vBody.replaceFirst('\uFEFF', '').trimLeft().startsWith('#EXTM3U')) {
              rawPlaylist = vBody;
              AppLogger.i('BaiduPanProvider', 'Master Playlist 已展开为 $variantName');
            }
          }
        }
      }

      final segRefs = extractHlsSegments(rawPlaylist);

      final orderedFsIds = <int>[];
      final seenFsIds = <int>{};
      for (final ref in segRefs) {
        if (ref.startsWith('http://') || ref.startsWith('https://')) continue;
        final baseName = ref.split('?').first.split('/').last;
        final segFsId = fsIdByName[ref] ?? fsIdByName[baseName];
        if (segFsId != null && seenFsIds.add(segFsId)) {
          orderedFsIds.add(segFsId);
        }
      }

      // 起播仅预取前 100 个分片直链，其余分片由 LocalHlsProxy 按滑动窗口懒解析（防风控 + 秒开）
      final prefetchIds = orderedFsIds.length > 100
          ? orderedFsIds.sublist(0, 100)
          : orderedFsIds;
      final dlinksByFsId = await _fetchDlinksBatch(prefetchIds);

      final keyStore = hlsKeyStore ?? HlsKeyStore();
      await keyStore.ensureLoaded();
      final proxy = hlsProxy ?? (_ownedHlsProxy ??= LocalHlsProxy());
      final localUrl = await proxy.registerSession(
        rawPlaylist: rawPlaylist,
        fsIdBySegmentName: fsIdByName,
        dlinksByFsId: dlinksByFsId,
        orderedSegmentFsIds: orderedFsIds,
        keyBytes: keyStore.activeKeyBytes,
        fetchDlinksBatch: _fetchDlinksBatch,
        ensureToken: tokenManager.ensureValidToken,
      );

      // 若清单内含 #EXTINF 时长信息，计算总时长兜底
      int? computedDurationMs = durationMs;
      if (computedDurationMs == null || computedDurationMs <= 0) {
        var totalSec = 0.0;
        for (final m in RegExp(r'#EXTINF:([0-9]+(?:\.[0-9]+)?)')
            .allMatches(rawPlaylist)) {
          totalSec += double.tryParse(m.group(1) ?? '') ?? 0;
        }
        if (totalSec > 0) computedDurationMs = (totalSec * 1000).round();
      }

      AppLogger.i(
        'BaiduPanProvider',
        'HLS 会话就绪：总分片 ${orderedFsIds.length}，起播预取 ${dlinksByFsId.length}/${prefetchIds.length}，本地密钥=${keyStore.isConfigured}',
      );

      return PlaybackInfo(
        itemId: itemId,
        playSessionId: 'baidu_hls_${DateTime.now().millisecondsSinceEpoch}',
        mediaSources: [
          MediaSourceInfo(
            id: 'bp_hls_$fsId',
            name: fileName.isNotEmpty ? fileName : 'HLS 视频',
            container: 'hls',
            runTimeTicks:
                computedDurationMs != null && computedDurationMs > 0
                    ? computedDurationMs * 10000
                    : null,
            directPlayUrl: localUrl,
          ),
        ],
      );
    } catch (e, st) {
      AppLogger.e('BaiduPanProvider', '构建百度 HLS 播放代理失败', e, st);
      return null;
    }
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
  LocalHlsProxy? hlsProxy,
  HlsKeyStore? hlsKeyStore,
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
    hlsProxy: hlsProxy,
    hlsKeyStore: hlsKeyStore,
  );
}

/// 文件名解析结果是否可作为可播放视频（供后续过滤扩展）。
bool isBaiduVideoFileName(String name) {
  return isSupportedVideoExtension(name);
}
