import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/utils/app_logger.dart';
import '../../domain/models/server_config.dart';
import '../../domain/music/music_source.dart';
import '../emby/emby_provider.dart';

class _EmbyContentRange {
  final int start;
  final int end;
  final int? total;

  const _EmbyContentRange(this.start, this.end, this.total);
}

_EmbyContentRange? _parseEmbyContentRange(String? header) {
  if (header == null || header.trim().isEmpty) return null;
  final match = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(header);
  if (match == null) return null;
  final start = int.tryParse(match.group(1) ?? '');
  final end = int.tryParse(match.group(2) ?? '');
  if (start == null || end == null) return null;
  final totalRaw = match.group(3);
  final total = totalRaw == '*' ? null : int.tryParse(totalRaw ?? '');
  return _EmbyContentRange(start, end, total);
}

/// 生成稳定正整数 ID（纯数字 Emby ID 直接解析，GUID 使用 53 位 FNV-1a 哈希）。
int stableEmbyFsId(String itemId) {
  final parsed = int.tryParse(itemId);
  if (parsed != null && parsed > 0) return parsed;
  var hash = 0x811c9dc5;
  for (final code in itemId.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash == 0 ? 1 : hash;
}

/// Emby 音乐库实现：复用现有 [MusicSource] 抽象与本地代理/缓存链路。
class EmbyMusicSource implements MusicSource {
  final ServerConfig config;
  final Dio _dio;

  final Map<int, String> _itemIdByFsId = {};
  final Map<int, MusicFileMetaInfo> _metaInfos = {};

  EmbyMusicSource({
    required this.config,
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 60),
                sendTimeout: const Duration(seconds: 15),
                headers: const {'Accept': 'application/json'},
              ),
            );

  @override
  String get serverId => config.id;

  String get _baseUrl => EmbyProvider.normalizeServerUrl(config.url);

  Map<String, String> get _authHeaders => {
        'X-Emby-Authorization': EmbyProvider.buildAuthHeader(
          deviceName: 'nxplayer',
          deviceId: config.id,
          token: config.accessToken,
          userId: config.userId,
        ),
      };

  String _streamUrl(String itemId) {
    final encoded = Uri.encodeQueryComponent(config.accessToken);
    return '$_baseUrl/Audio/$itemId/stream?static=true&api_key=$encoded';
  }

  /// 通过 Emby 服务端 `Items` 接口分页拉取全部 Audio 条目。
  @override
  Future<MusicScanPage> scanAudioPage({
    required String root,
    int start = 0,
    int limit = 1000,
  }) async {
    if (!config.isAuthenticated || _baseUrl.isEmpty) {
      throw const MusicSourceException('Emby 服务器未登录或地址无效');
    }
    final url = '$_baseUrl/Users/${config.userId}/Items';
    final Response<dynamic> resp;
    try {
      resp = await _dio.get<dynamic>(
        url,
        queryParameters: {
          'IncludeItemTypes': 'Audio',
          'Recursive': 'true',
          'SortBy': 'SortName',
          'SortOrder': 'Ascending',
          'Fields':
              'Path,MediaSources,Artists,Album,AlbumArtist,RunTimeTicks,DateCreated',
          'StartIndex': start,
          'Limit': limit,
        },
        options: Options(headers: _authHeaders),
      );
    } on DioException catch (e) {
      throw MusicSourceException('Emby 音乐库扫描失败：${e.message ?? e.type.name}');
    }

    final data = resp.data;
    if (data is! Map<String, dynamic>) {
      throw const MusicSourceException('Emby 返回了无法识别的音乐库响应');
    }
    final rawItems = (data['Items'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final totalCount = (data['TotalRecordCount'] as num?)?.toInt() ?? rawItems.length;

    final files = <MusicCloudFile>[];
    for (final item in rawItems) {
      final itemId = (item['Id'] ?? '').toString();
      if (itemId.isEmpty) continue;
      final fsId = stableEmbyFsId(itemId);
      _itemIdByFsId[fsId] = itemId;

      final mediaSources = (item['MediaSources'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final source0 = mediaSources.isNotEmpty ? mediaSources.first : null;
      final container = (source0?['Container'] as String? ?? 'mp3')
          .split(',')
          .first
          .trim()
          .toLowerCase();
      final size = (source0?['Size'] as num?)?.toInt() ?? 0;
      final bitrate = (source0?['Bitrate'] as num?)?.toInt();
      final ticks = (item['RunTimeTicks'] as num?)?.toInt() ?? 0;
      if (ticks > 0 || (bitrate != null && bitrate > 0)) {
        _metaInfos[fsId] = MusicFileMetaInfo(
          durationMs: ticks > 0 ? ticks ~/ 10000 : null,
          bitrate: bitrate != null && bitrate > 0 ? bitrate : null,
        );
      }

      final title = (item['Name'] as String? ?? '未知曲目').trim();
      final artist = _extractArtist(item);
      final album = (item['Album'] as String? ?? '').trim();
      final fileName = _buildFileName(item['Path'] as String?, title, container);
      final virtualPath = _buildVirtualPath(artist, album, fileName);
      final createdRaw = item['DateCreated'] as String?;
      final mtime = createdRaw != null
          ? (DateTime.tryParse(createdRaw)?.millisecondsSinceEpoch ?? 0) ~/ 1000
          : 0;

      files.add(
        MusicCloudFile(
          fsId: fsId,
          name: fileName,
          path: virtualPath,
          size: size,
          mtime: mtime,
        ),
      );
    }

    final nextStart = start + rawItems.length;
    return MusicScanPage(
      files: files,
      nextStart: nextStart,
      hasMore: rawItems.isNotEmpty && nextStart < totalCount,
    );
  }

  static String _extractArtist(Map<String, dynamic> item) {
    final albumArtist = (item['AlbumArtist'] as String? ?? '').trim();
    if (albumArtist.isNotEmpty) return albumArtist;
    final artists = (item['Artists'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return artists.isNotEmpty ? artists.first : '';
  }

  static String _buildFileName(
    String? rawPath,
    String title,
    String container,
  ) {
    if (rawPath != null && rawPath.trim().isNotEmpty) {
      final normalized = rawPath.replaceAll('\\', '/');
      final last = normalized.split('/').last.trim();
      if (last.contains('.')) return last;
    }
    final ext = container.isEmpty ? 'mp3' : container;
    final safeTitle = title.replaceAll(RegExp(r'[/\\]'), '_');
    return '$safeTitle.$ext';
  }

  static String _buildVirtualPath(
    String artist,
    String album,
    String fileName,
  ) {
    final parts = <String>[
      if (artist.isNotEmpty) artist.replaceAll(RegExp(r'[/\\]'), '_'),
      if (album.isNotEmpty) album.replaceAll(RegExp(r'[/\\]'), '_'),
      fileName,
    ];
    return '/${parts.join('/')}';
  }

  @override
  Future<List<MusicCloudFile>> listDir(String dir) async => const [];

  @override
  Future<Map<int, MusicDlinkGrant>> resolveDlinks(List<int> fsIds) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = <int, MusicDlinkGrant>{};
    for (final fsId in fsIds) {
      final itemId = _itemIdByFsId[fsId] ?? fsId.toString();
      result[fsId] = MusicDlinkGrant(
        url: _streamUrl(itemId),
        headers: _authHeaders,
        resolvedAtMs: now,
      );
    }
    return result;
  }

  @override
  Future<MusicDlinkGrant?> resolveDlink(int fsId) async {
    final map = await resolveDlinks([fsId]);
    return map[fsId];
  }

  @override
  void invalidateDlink(int fsId) {
    // Emby 直链基于 api_key，无需失效缓存。
  }

  @override
  Future<Map<int, MusicFileMetaInfo>> probeFileMetas(List<int> fsIds) async {
    return {
      for (final id in fsIds)
        if (_metaInfos.containsKey(id)) id: _metaInfos[id]!,
    };
  }

  @override
  Future<MusicUpstreamResponse> openStream(
    int fsId, {
    int? start,
    int? end,
    bool refresh = false,
  }) async {
    final grant = await resolveDlink(fsId);
    if (grant == null) {
      throw const MusicSourceException('无法解析 Emby 音频地址');
    }
    final headers = <String, String>{...grant.headers};
    if (start != null || end != null) {
      final s = start ?? 0;
      headers['Range'] = end != null ? 'bytes=$s-$end' : 'bytes=$s-';
    }
    final Response<ResponseBody> response;
    try {
      response = await _dio.get<ResponseBody>(
        grant.url,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (status) => status != null && status < 600,
          headers: headers,
        ),
      );
    } on DioException catch (e) {
      AppLogger.w('EmbyMusicSource', 'openStream fail fsId=$fsId', e);
      throw MusicSourceException('无法连接 Emby 音频流：${e.message ?? e.type.name}');
    }

    final status = response.statusCode ?? 0;
    final body = response.data;
    if (body == null || status < 200 || status >= 300) {
      throw MusicSourceException('Emby 音频流响应异常（HTTP $status）');
    }
    final cr = _parseEmbyContentRange(response.headers.value('content-range'));
    final cl = int.tryParse(response.headers.value('content-length') ?? '');
    final totalSize = cr?.total ?? (status == 200 ? cl : null);
    final respHeaders = <String, String>{};
    response.headers.forEach((k, v) {
      if (v.isNotEmpty) respHeaders[k.toLowerCase()] = v.first;
    });
    return MusicUpstreamResponse(
      statusCode: status,
      contentLength: cl,
      contentRangeStart: cr?.start,
      contentRangeEnd: cr?.end,
      totalSize: totalSize,
      headers: respHeaders,
      stream: body.stream,
    );
  }

  @override
  Future<Uint8List> fetchBytes(
    int fsId, {
    int? start,
    int? end,
    int maxBytes = 8 * 1024 * 1024,
  }) async {
    final res = await openStream(fsId, start: start, end: end);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res.stream) {
      if (builder.length + chunk.length > maxBytes) {
        final remain = maxBytes - builder.length;
        if (remain > 0) builder.add(chunk.sublist(0, remain));
        break;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}
