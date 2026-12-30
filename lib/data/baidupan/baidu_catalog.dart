import 'dart:convert';

import '../../domain/baidupan/media_name_parser.dart';
import '../../domain/models/media_item.dart';
import '../../domain/scraping/scrape_entry.dart';

const int _ticksPerMs = 10000; // 1ms = 10000 * 100ns ticks

// ---------------------------------------------------------------------------
// ID 编解码
// ---------------------------------------------------------------------------

String encodeBaiduKey(String key) =>
    base64Url.encode(utf8.encode(key)).replaceAll('=', '');

String decodeBaiduKey(String encoded) =>
    utf8.decode(base64Url.decode(base64Url.normalize(encoded)));

String baiduLibraryId(String root) => 'bplib_${encodeBaiduKey(root)}';

String? baiduLibraryRoot(String id) {
  if (!id.startsWith('bplib_')) return null;
  try {
    return decodeBaiduKey(id.substring('bplib_'.length));
  } catch (_) {
    return null;
  }
}

String baiduSeriesId(String key) => 'bpseries_${encodeBaiduKey(key)}';

String? baiduSeriesKey(String id) {
  if (!id.startsWith('bpseries_')) return null;
  try {
    return decodeBaiduKey(id.substring('bpseries_'.length));
  } catch (_) {
    return null;
  }
}

String baiduSeasonId(String seriesKey, int season) =>
    'bpseason_${encodeBaiduKey(seriesKey)}~$season';

({String seriesKey, int season})? parseBaiduSeasonId(String id) {
  if (!id.startsWith('bpseason_')) return null;
  final body = id.substring('bpseason_'.length);
  final sep = body.lastIndexOf('~');
  if (sep <= 0) return null;
  final season = int.tryParse(body.substring(sep + 1));
  if (season == null) return null;
  try {
    return (
      seriesKey: decodeBaiduKey(body.substring(0, sep)),
      season: season,
    );
  } catch (_) {
    return null;
  }
}

String baiduPlayableId(int fsId) => 'bpfile_$fsId';

int? parseBaiduPlayableId(String id) {
  if (!id.startsWith('bpfile_')) return null;
  return int.tryParse(id.substring('bpfile_'.length));
}

// ---------------------------------------------------------------------------
// 本地缓存模型
// ---------------------------------------------------------------------------

class BaiduVideoRecord {
  final int fsId;
  final String path;
  final String name;
  final String root;
  final int size;
  final int mtime; // 秒级时间戳
  final String? thumbUrl;
  final int? durationMs;
  final int? width;
  final int? height;

  /// 由 `.strm` 映射或目录解析得到的展示标题（优先于原始文件名，如 `ADN-796`）。
  final String? displayTitle;

  /// `.strm` 指向的目标 URL 或 `media_<hex>` 标识（用于按需定位加密 HLS 目录，免扫 TS）。
  final String? targetRef;

  const BaiduVideoRecord({
    required this.fsId,
    required this.path,
    required this.name,
    required this.root,
    required this.size,
    required this.mtime,
    this.thumbUrl,
    this.durationMs,
    this.width,
    this.height,
    this.displayTitle,
    this.targetRef,
  });

  bool get isThumbFromBaidu => thumbUrl != null && thumbUrl!.isNotEmpty;

  BaiduVideoRecord copyWith({
    String? root,
    String? thumbUrl,
    int? durationMs,
    int? width,
    int? height,
    String? displayTitle,
    String? targetRef,
  }) {
    return BaiduVideoRecord(
      fsId: fsId,
      path: path,
      name: name,
      root: root ?? this.root,
      size: size,
      mtime: mtime,
      thumbUrl: thumbUrl ?? this.thumbUrl,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      displayTitle: displayTitle ?? this.displayTitle,
      targetRef: targetRef ?? this.targetRef,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'fsId': fsId,
      'path': path,
      'name': name,
      'root': root,
      'size': size,
      'mtime': mtime,
      if (thumbUrl != null) 'thumbUrl': thumbUrl,
      if (durationMs != null) 'durationMs': durationMs,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (displayTitle != null && displayTitle!.isNotEmpty)
        'displayTitle': displayTitle,
      if (targetRef != null && targetRef!.isNotEmpty) 'targetRef': targetRef,
    };
  }

  factory BaiduVideoRecord.fromJson(Map<String, dynamic> json) {
    final path = json['path'] as String? ?? '';
    return BaiduVideoRecord(
      fsId: (json['fsId'] as num?)?.toInt() ?? 0,
      path: path,
      name: json['name'] as String? ?? _basename(path),
      root: json['root'] as String? ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      mtime: (json['mtime'] as num?)?.toInt() ?? 0,
      thumbUrl: json['thumbUrl'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      displayTitle: json['displayTitle'] as String?,
      targetRef: json['targetRef'] as String?,
    );
  }
}

class BaiduProgressEntry {
  final int positionMs;
  final int updatedAtMs;
  final bool played;
  final int? durationMs;

  const BaiduProgressEntry({
    required this.positionMs,
    required this.updatedAtMs,
    this.played = false,
    this.durationMs,
  });

  double progressFraction(int? durationMs) {
    final total = durationMs ?? this.durationMs;
    if (total == null || total <= 0 || positionMs <= 0) return 0;
    return (positionMs / total).clamp(0.0, 1.0);
  }

  BaiduProgressEntry copyWith({
    int? positionMs,
    int? updatedAtMs,
    bool? played,
    int? durationMs,
  }) {
    return BaiduProgressEntry(
      positionMs: positionMs ?? this.positionMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      played: played ?? this.played,
      durationMs: durationMs ?? this.durationMs,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'positionMs': positionMs,
      'updatedAtMs': updatedAtMs,
      'played': played,
      if (durationMs != null) 'durationMs': durationMs,
    };
  }

  factory BaiduProgressEntry.fromJson(Map<String, dynamic> json) {
    return BaiduProgressEntry(
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      played: json['played'] == true,
      durationMs: (json['durationMs'] as num?)?.toInt(),
    );
  }
}

class BaiduCatalogCache {
  static const int currentVersion = 1;

  final int scannedAtMs;
  final List<String> roots;
  final List<BaiduVideoRecord> videos;

  const BaiduCatalogCache({
    required this.scannedAtMs,
    required this.roots,
    required this.videos,
  });

  factory BaiduCatalogCache.empty() =>
      const BaiduCatalogCache(scannedAtMs: 0, roots: [], videos: []);

  bool get isEmpty => videos.isEmpty;

  Map<String, dynamic> toJson() {
    return {
      'version': currentVersion,
      'scannedAtMs': scannedAtMs,
      'roots': roots,
      'videos': videos.map((v) => v.toJson()).toList(),
    };
  }

  factory BaiduCatalogCache.fromJson(Map<String, dynamic> json) {
    final roots = (json['roots'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList();
    final videos = (json['videos'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(BaiduVideoRecord.fromJson)
        .toList();
    return BaiduCatalogCache(
      scannedAtMs: (json['scannedAtMs'] as num?)?.toInt() ?? 0,
      roots: roots,
      videos: videos,
    );
  }

  String encode() => jsonEncode(toJson());
}

/// 归一化授权根目录：去重、去除子目录、按长度倒序（保证优先匹配最长前缀）。
List<String> normalizeBaiduRoots(Iterable<String> rawRoots) {
  final normalized = <String>{};
  for (final raw in rawRoots) {
    var path = raw.trim().replaceAll(RegExp(r'/+'), '/');
    if (path.isEmpty) continue;
    if (!path.startsWith('/')) path = '/$path';
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    normalized.add(path);
  }
  if (normalized.isEmpty) return const ['/'];
  // 授权了根目录时，其余目录都被覆盖
  if (normalized.contains('/')) return const ['/'];
  final sorted = normalized.toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  final kept = <String>[];
  for (final path in sorted) {
    final coveredByParent =
        kept.any((parent) => path == parent || path.startsWith('$parent/'));
    if (!coveredByParent) kept.add(path);
  }
  // 返回按长度倒序，保证匹配时优先命中更具体的子目录
  kept.sort((a, b) => b.length.compareTo(a.length));
  return kept;
}

/// 判断 path 是否位于 root 之下（root 为 '/' 时匹配全部）。
bool baiduPathUnderRoot(String path, String root) {
  if (root == '/') return path.startsWith('/');
  return path == root || path.startsWith('$root/');
}

// ---------------------------------------------------------------------------
// 目录索引
// ---------------------------------------------------------------------------

class BaiduMovieEntry {
  final BaiduVideoRecord record;
  final ParsedMediaName parsed;

  const BaiduMovieEntry({required this.record, required this.parsed});
}

class BaiduEpisodeEntry {
  final BaiduVideoRecord record;
  final ParsedMediaName parsed;
  final int season;
  final int episode;

  const BaiduEpisodeEntry({
    required this.record,
    required this.parsed,
    required this.season,
    required this.episode,
  });
}

class BaiduSeriesEntry {
  final String key;
  final String root;
  final String title;
  final int? year;
  final String? posterUrl;
  final int latestMtime;
  final List<BaiduEpisodeEntry> episodes;

  const BaiduSeriesEntry({
    required this.key,
    required this.root,
    required this.title,
    required this.year,
    required this.posterUrl,
    required this.latestMtime,
    required this.episodes,
  });

  List<int> get seasons {
    final set = episodes.map((e) => e.season).toSet().toList()..sort();
    return set;
  }
}

class _MutableSeries {
  final String key;
  final String root;
  final List<BaiduEpisodeEntry> entries = [];

  _MutableSeries({required this.key, required this.root});
}

class BaiduCatalogIndex {
  final List<String> roots;
  final Map<String, String> libraryNames;
  final Map<int, BaiduVideoRecord> recordsByFsId;
  final Map<int, ParsedMediaName> parsedByFsId;
  final Map<String, List<BaiduMovieEntry>> moviesByRoot;
  final Map<String, List<BaiduSeriesEntry>> seriesByRoot;
  final Map<String, BaiduSeriesEntry> seriesByKey;
  final Map<int, String> seriesKeyByFsId;
  final Map<int, BaiduEpisodeEntry> episodesByFsId;

  const BaiduCatalogIndex._({
    required this.roots,
    required this.libraryNames,
    required this.recordsByFsId,
    required this.parsedByFsId,
    required this.moviesByRoot,
    required this.seriesByRoot,
    required this.seriesByKey,
    required this.seriesKeyByFsId,
    required this.episodesByFsId,
  });

  factory BaiduCatalogIndex.build({
    required List<BaiduVideoRecord> videos,
    required List<String> configuredRoots,
  }) {
    final List<String> roots;
    if (configuredRoots.isNotEmpty) {
      roots = normalizeBaiduRoots(configuredRoots);
    } else {
      final derived =
          videos.map((v) => v.root).where((r) => r.isNotEmpty).toSet();
      roots = derived.isEmpty ? const [] : normalizeBaiduRoots(derived);
    }

    final moviesByRoot = <String, List<BaiduMovieEntry>>{
      for (final r in roots) r: <BaiduMovieEntry>[],
    };
    final buckets = <String, _MutableSeries>{};
    final recordsByFsId = <int, BaiduVideoRecord>{};
    final parsedByFsId = <int, ParsedMediaName>{};

    for (final record in videos) {
      if (record.fsId == 0) continue;
      if (recordsByFsId.containsKey(record.fsId)) continue;
      recordsByFsId[record.fsId] = record;

      final root = _resolveRoot(record, roots);
      final parsed = parseMediaName(record.name);
      parsedByFsId[record.fsId] = parsed;

      // .strm 索引通常以番号命名（如 ADN-796.strm），不能误归为剧集第 796 集
      final isStrm = record.name.toLowerCase().endsWith('.strm');
      if (parsed.isEpisode && !isStrm) {
        final dir = _parentDir(record.path);
        final seasonOfDir = _seasonFromFolderName(_basename(dir));
        final String seriesDir;
        if (dir.isEmpty || dir == root || dir == '/') {
          seriesDir = '$root#${parsed.title}';
        } else if (seasonOfDir != null) {
          seriesDir = _parentDir(dir);
        } else {
          seriesDir = dir;
        }
        final bucket =
            buckets.putIfAbsent(seriesDir, () => _MutableSeries(key: seriesDir, root: root));
        bucket.entries.add(
          BaiduEpisodeEntry(
            record: record,
            parsed: parsed,
            season: parsed.season ?? seasonOfDir ?? 1,
            episode: parsed.episode!,
          ),
        );
      } else {
        moviesByRoot
            .putIfAbsent(root, () => <BaiduMovieEntry>[])
            .add(BaiduMovieEntry(record: record, parsed: parsed));
      }
    }

    final seriesByRoot = <String, List<BaiduSeriesEntry>>{
      for (final r in roots) r: <BaiduSeriesEntry>[],
    };
    final seriesByKey = <String, BaiduSeriesEntry>{};
    final seriesKeyByFsId = <int, String>{};
    final episodesByFsId = <int, BaiduEpisodeEntry>{};

    for (final bucket in buckets.values) {
      final entries = bucket.entries.toList()
        ..sort((a, b) {
          final bySeason = a.season.compareTo(b.season);
          if (bySeason != 0) return bySeason;
          final byEpisode = a.episode.compareTo(b.episode);
          if (byEpisode != 0) return byEpisode;
          final byMtime = a.record.mtime.compareTo(b.record.mtime);
          if (byMtime != 0) return byMtime;
          return a.record.name.compareTo(b.record.name);
        });

      // 出现次数最多的标题作为剧名，避免个别异常文件名污染
      final titleCounts = <String, int>{};
      final titleOrder = <String>[];
      for (final e in entries) {
        final candidate = _seriesTitleCandidate(e.parsed, bucket.key, bucket.root);
        if (!titleCounts.containsKey(candidate)) titleOrder.add(candidate);
        titleCounts[candidate] = (titleCounts[candidate] ?? 0) + 1;
      }
      var title = titleOrder.isNotEmpty ? titleOrder.first : '未命名剧集';
      var bestCount = titleCounts[title] ?? 0;
      for (final candidate in titleOrder) {
        final count = titleCounts[candidate] ?? 0;
        if (count > bestCount) {
          bestCount = count;
          title = candidate;
        }
      }

      int? year;
      String? posterUrl;
      var latestMtime = 0;
      for (final e in entries) {
        year ??= e.parsed.year;
        if (posterUrl == null &&
            e.record.thumbUrl != null &&
            e.record.thumbUrl!.isNotEmpty) {
          posterUrl = e.record.thumbUrl;
        }
        if (e.record.mtime > latestMtime) latestMtime = e.record.mtime;
      }

      final series = BaiduSeriesEntry(
        key: bucket.key,
        root: bucket.root,
        title: title,
        year: year,
        posterUrl: posterUrl,
        latestMtime: latestMtime,
        episodes: entries,
      );
      seriesByKey[bucket.key] = series;
      seriesByRoot
          .putIfAbsent(bucket.root, () => <BaiduSeriesEntry>[])
          .add(series);
      for (final e in entries) {
        seriesKeyByFsId[e.record.fsId] = bucket.key;
        episodesByFsId[e.record.fsId] = e;
      }
    }

    final libraryNames = <String, String>{
      for (final r in roots)
        r: r == '/' ? '全部视频' : _basename(r).trim().isEmpty ? '百度网盘' : _basename(r),
    };

    return BaiduCatalogIndex._(
      roots: roots,
      libraryNames: libraryNames,
      recordsByFsId: recordsByFsId,
      parsedByFsId: parsedByFsId,
      moviesByRoot: moviesByRoot,
      seriesByRoot: seriesByRoot,
      seriesByKey: seriesByKey,
      seriesKeyByFsId: seriesKeyByFsId,
      episodesByFsId: episodesByFsId,
    );
  }

  Iterable<BaiduMovieEntry> get allMovies =>
      moviesByRoot.values.expand((list) => list);

  Iterable<BaiduSeriesEntry> get allSeries =>
      seriesByRoot.values.expand((list) => list);

  /// 同剧集（优先同季）用于批量获取直链的 fsId 列表，目标文件排第一。
  List<int> siblingFsIdsFor(int fsId, {int limit = 100}) {
    final result = <int>[fsId];
    final key = seriesKeyByFsId[fsId];
    if (key == null) return result;
    final series = seriesByKey[key];
    if (series == null) return result;
    final target = episodesByFsId[fsId];
    final sameSeason = <int>[];
    final otherSeason = <int>[];
    for (final e in series.episodes) {
      if (e.record.fsId == fsId) continue;
      if (target != null && e.season == target.season) {
        sameSeason.add(e.record.fsId);
      } else {
        otherSeason.add(e.record.fsId);
      }
    }
    for (final id in [...sameSeason, ...otherSeason]) {
      if (result.length >= limit) break;
      result.add(id);
    }
    return result;
  }

  static String _resolveRoot(BaiduVideoRecord record, List<String> roots) {
    final declared = record.root;
    if (declared.isNotEmpty && roots.contains(declared)) return declared;
    for (final root in roots) {
      if (baiduPathUnderRoot(record.path, root)) return root;
    }
    return roots.isNotEmpty ? roots.first : '/';
  }
}

// ---------------------------------------------------------------------------
// 构建 MediaItem（叠加本地播放进度）
// ---------------------------------------------------------------------------

String baiduSeasonName(int season) => season <= 0 ? '特别篇' : '第 $season 季';

MediaItem buildBaiduMovieItem(
  BaiduMovieEntry entry,
  Map<int, BaiduProgressEntry> progress, {
  ScrapeEntry? meta,
  String imageBase = tmdbDefaultImageBase,
}) {
  final record = entry.record;
  final parsed = entry.parsed;
  final prog = progress[record.fsId];
  final m = (meta != null && meta.isMatched) ? meta : null;
  final durationMs = record.durationMs ??
      prog?.durationMs ??
      (m?.runtimeMinutes != null && m!.runtimeMinutes! > 0
          ? m.runtimeMinutes! * 60000
          : null);
  final runTimeTicks =
      durationMs != null && durationMs > 0 ? durationMs * _ticksPerMs : null;
  final tmdbPoster = m?.posterUrl(imageBase);
  final tmdbBackdrop = m?.backdropUrl(imageBase) ??
      m?.posterUrl(imageBase, size: 'w780');
  return MediaItem(
    id: baiduPlayableId(record.fsId),
    name: (m != null && m.title.trim().isNotEmpty)
        ? m.title.trim()
        : _movieTitle(parsed, record),
    type: MediaType.movie,
    overview: m?.overview,
    tagline: m?.tagline,
    productionYear: m?.year ?? parsed.year,
    communityRating: m?.rating,
    runTimeTicks: runTimeTicks,
    playbackPositionTicks: _positionTicks(prog, runTimeTicks),
    played: prog?.played ?? false,
    posterUrl: tmdbPoster ?? record.thumbUrl,
    backdropUrl: tmdbBackdrop ?? tmdbPoster ?? record.thumbUrl,
    logoUrl: m?.logoUrl(imageBase),
    genres: m?.genres ?? const [],
    studios: m?.studios ?? const [],
    people: m?.people.map((p) => p.toPersonInfo(imageBase)).toList() ??
        const [],
    techInfo: _techWithSize(parsed.techInfo, record.size),
  );
}

MediaItem buildBaiduEpisodeItem(
  BaiduEpisodeEntry entry,
  BaiduSeriesEntry series,
  Map<int, BaiduProgressEntry> progress, {
  ScrapeEntry? meta,
  String imageBase = tmdbDefaultImageBase,
}) {
  final record = entry.record;
  final parsed = entry.parsed;
  final prog = progress[record.fsId];
  final m = (meta != null && meta.isMatched) ? meta : null;
  final epMeta = m?.episode(entry.season, entry.episode);
  final durationMs = record.durationMs ??
      prog?.durationMs ??
      (epMeta?.runtimeMinutes != null && epMeta!.runtimeMinutes! > 0
          ? epMeta.runtimeMinutes! * 60000
          : (m?.runtimeMinutes != null && m!.runtimeMinutes! > 0
              ? m.runtimeMinutes! * 60000
              : null));
  final runTimeTicks =
      durationMs != null && durationMs > 0 ? durationMs * _ticksPerMs : null;
  final seriesTitle =
      (m != null && m.title.trim().isNotEmpty) ? m.title.trim() : series.title;
  final stillUrl = tmdbImageUrl(epMeta?.stillPath, imageBase, 'w780');
  final seriesPoster = m?.posterUrl(imageBase);
  final seriesBackdrop = m?.backdropUrl(imageBase) ?? seriesPoster;
  final poster = stillUrl ??
      seriesPoster ??
      record.thumbUrl ??
      series.posterUrl;
  final backdrop = stillUrl ?? seriesBackdrop ?? record.thumbUrl ?? series.posterUrl;
  return MediaItem(
    id: baiduPlayableId(record.fsId),
    name: (epMeta?.name != null && epMeta!.name!.trim().isNotEmpty)
        ? epMeta.name!.trim()
        : _episodeDisplayName(parsed, series, entry.episode),
    type: MediaType.episode,
    overview: epMeta?.overview,
    productionYear: parsed.year,
    runTimeTicks: runTimeTicks,
    playbackPositionTicks: _positionTicks(prog, runTimeTicks),
    played: prog?.played ?? false,
    posterUrl: poster,
    backdropUrl: backdrop,
    seriesId: baiduSeriesId(series.key),
    seriesName: seriesTitle,
    seasonId: baiduSeasonId(series.key, entry.season),
    parentIndexNumber: entry.season,
    indexNumber: entry.episode,
    techInfo: _techWithSize(parsed.techInfo, record.size),
  );
}

MediaItem buildBaiduSeriesItem(
  BaiduSeriesEntry series, {
  ScrapeEntry? meta,
  String imageBase = tmdbDefaultImageBase,
}) {
  final firstTech =
      series.episodes.isNotEmpty ? series.episodes.first.parsed.techInfo : null;
  final m = (meta != null && meta.isMatched) ? meta : null;
  final tmdbPoster = m?.posterUrl(imageBase);
  final tmdbBackdrop = m?.backdropUrl(imageBase) ??
      m?.posterUrl(imageBase, size: 'w780');
  return MediaItem(
    id: baiduSeriesId(series.key),
    name: (m != null && m.title.trim().isNotEmpty)
        ? m.title.trim()
        : series.title,
    type: MediaType.series,
    overview: m?.overview,
    tagline: m?.tagline,
    productionYear: m?.year ?? series.year,
    communityRating: m?.rating,
    posterUrl: tmdbPoster ?? series.posterUrl,
    backdropUrl: tmdbBackdrop ?? tmdbPoster ?? series.posterUrl,
    logoUrl: m?.logoUrl(imageBase),
    genres: m?.genres ?? const [],
    studios: m?.studios ?? const [],
    people: m?.people.map((p) => p.toPersonInfo(imageBase)).toList() ??
        const [],
    techInfo: firstTech != null ? _techWithSize(firstTech, null) : null,
  );
}

MediaItem buildBaiduSeasonItem(
  BaiduSeriesEntry series,
  int season, {
  ScrapeEntry? meta,
  String imageBase = tmdbDefaultImageBase,
}) {
  final m = (meta != null && meta.isMatched) ? meta : null;
  final sMeta = m?.season(season);
  final tmdbPoster = tmdbImageUrl(sMeta?.posterPath, imageBase, 'w500') ??
      m?.posterUrl(imageBase);
  final tmdbBackdrop = m?.backdropUrl(imageBase) ??
      tmdbImageUrl(sMeta?.posterPath, imageBase, 'w780');
  final seasonTitle = (sMeta?.name != null && sMeta!.name!.trim().isNotEmpty)
      ? sMeta.name!.trim()
      : baiduSeasonName(season);
  return MediaItem(
    id: baiduSeasonId(series.key, season),
    name: seasonTitle,
    type: MediaType.season,
    overview: sMeta?.overview,
    productionYear: m?.year ?? series.year,
    communityRating: m?.rating,
    posterUrl: tmdbPoster ?? series.posterUrl,
    backdropUrl: tmdbBackdrop ?? tmdbPoster ?? series.posterUrl,
    seriesId: baiduSeriesId(series.key),
    seriesName: (m != null && m.title.trim().isNotEmpty)
        ? m.title.trim()
        : series.title,
    indexNumber: season,
  );
}

int _positionTicks(BaiduProgressEntry? prog, int? runTimeTicks) {
  if (prog == null || prog.played || prog.positionMs <= 0) return 0;
  if (runTimeTicks == null || runTimeTicks <= 0) return 0;
  final ticks = prog.positionMs * _ticksPerMs;
  return ticks > runTimeTicks ? runTimeTicks : ticks;
}

MediaTechInfo _techWithSize(MediaTechInfo tech, int? sizeBytes) {
  return MediaTechInfo(
    resolution: tech.resolution,
    dynamicRange: tech.dynamicRange,
    videoCodec: tech.videoCodec,
    audioLabel: tech.audioLabel,
    container: tech.container,
    bitrate: tech.bitrate,
    sizeBytes: sizeBytes ?? tech.sizeBytes,
  );
}

final RegExp _hlsHashFolderRe = RegExp(r'^media_[0-9a-f]{6,}$', caseSensitive: false);
const Set<String> _genericHlsFolders = {
  'hls',
  'm3u8',
  'stream',
  'video',
  'videos',
  'media',
  'data',
  'upload',
  'cloud_upload',
  'downloads',
};

/// 从 HLS 清单路径向上提取真实片名（遇到 `media_<hex>` 容器目录则返回 null，交由 `.strm` 映射回填）。
String? resolveHlsTitleFromPath(String path, {String? root}) {
  final normRoot = (root ?? '').trim().replaceAll(RegExp(r'/+$'), '');
  var current = path;
  for (var i = 0; i < 4; i++) {
    final slash = current.lastIndexOf('/');
    if (slash <= 0) break;
    current = current.substring(0, slash);
    if (normRoot.isNotEmpty && current == normRoot) break;
    final folder = _basename(current).trim();
    if (folder.isEmpty || folder == '/') break;
    if (_hlsHashFolderRe.hasMatch(folder)) {
      // `media_<hex>` 通常是独立随机目录，上层往往是公共目录（如 cloud_upload），交由 .strm 映射回填
      return null;
    }
    if (_genericHlsFolders.contains(folder.toLowerCase())) continue;
    return folder;
  }
  return null;
}

String _movieTitle(ParsedMediaName parsed, BaiduVideoRecord record) {
  final override = record.displayTitle?.trim() ?? '';
  if (override.isNotEmpty) return override;
  final lowerName = record.name.trim().toLowerCase();
  if (lowerName.endsWith('.strm')) {
    final base = _stripExt(record.name).trim();
    if (base.isNotEmpty) return base;
  }
  if (lowerName == 'index.m3u8' ||
      lowerName == 'master.m3u8' ||
      lowerName == 'playlist.m3u8') {
    final fromPath = resolveHlsTitleFromPath(record.path, root: record.root);
    if (fromPath != null && fromPath.isNotEmpty) return fromPath;
    final slash = record.path.lastIndexOf('/');
    if (slash > 0) {
      final parent = _basename(record.path.substring(0, slash)).trim();
      if (parent.isNotEmpty && parent != '/') return parent;
    }
  }
  final t = parsed.title.trim();
  if (t.isNotEmpty && !RegExp(r'^[\d\s._\-–—]+$').hasMatch(t)) return t;
  final fallback = _stripExt(record.name).trim();
  if (fallback.isNotEmpty) return fallback;
  return t.isNotEmpty ? t : '未命名视频';
}

String _episodeDisplayName(
  ParsedMediaName parsed,
  BaiduSeriesEntry series,
  int episode,
) {
  final t = parsed.title.trim();
  if (_isMeaningfulTitle(t) && t != series.title) return t;
  if (series.title.trim().isNotEmpty) return series.title;
  return '第 $episode 集';
}

String _seriesTitleCandidate(ParsedMediaName parsed, String key, String root) {
  final t = parsed.title.trim();
  if (_isMeaningfulTitle(t)) return t;
  if (!key.contains('#')) {
    final name = _basename(key).trim();
    if (name.isNotEmpty && name != '/') return name;
  }
  return t.isNotEmpty ? t : '未命名剧集';
}

bool _isMeaningfulTitle(String t) {
  if (t.isEmpty) return false;
  if (RegExp(r'^[\d\s._\-–—]+$').hasMatch(t)) return false;
  return true;
}

final RegExp _seasonFolderRe = RegExp(r'^(?:season|s)[\s._-]*(\d{1,2})$');
final RegExp _cnSeasonFolderRe =
    RegExp(r'^第\s*([0-9]+|[零〇一二两三四五六七八九十百]+)\s*季$');

int? _seasonFromFolderName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  final m1 = _seasonFolderRe.firstMatch(lower);
  if (m1 != null) return int.tryParse(m1.group(1)!);
  final m2 = _cnSeasonFolderRe.firstMatch(trimmed);
  if (m2 != null) {
    final raw = m2.group(1)!;
    final ascii = int.tryParse(raw);
    return ascii ?? chineseNumeralToInt(raw);
  }
  if (lower == 'specials' || trimmed == '特别篇' || trimmed == '番外') return 0;
  return null;
}

String _basename(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final idx = trimmed.lastIndexOf('/');
  return idx >= 0 && idx < trimmed.length - 1
      ? trimmed.substring(idx + 1)
      : trimmed;
}

String _parentDir(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final idx = trimmed.lastIndexOf('/');
  if (idx <= 0) return '/';
  return trimmed.substring(0, idx);
}

String _stripExt(String filename) {
  final idx = filename.lastIndexOf('.');
  if (idx <= 0) return filename;
  final ext = filename.substring(idx + 1);
  if (ext.length > 5 || !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(ext)) {
    return filename;
  }
  return filename.substring(0, idx);
}
