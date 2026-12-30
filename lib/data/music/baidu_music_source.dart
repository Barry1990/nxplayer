import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/utils/app_logger.dart';
import '../../domain/models/server_config.dart';
import '../../domain/music/music_source.dart';
import '../baidupan/baidu_oauth.dart';
import '../baidupan/baidu_pan_client.dart';
import '../baidupan/baidu_token_manager.dart';
import '../baidupan/baidu_token_store.dart';
import 'emby_music_source.dart';

int _asInt(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

int? _parseBitrate(Map<String, dynamic>? info) {
  if (info == null) return null;
  for (final key in const ['bit_rate', 'bitrate', 'bitRate']) {
    final v = info[key];
    final parsed = _asInt(v);
    if (parsed > 0) return parsed;
  }
  return null;
}

class _CachedGrant {
  final MusicDlinkGrant grant;

  const _CachedGrant(this.grant);
}

class _ContentRange {
  final int start;
  final int end;
  final int? total;

  const _ContentRange(this.start, this.end, this.total);
}

_ContentRange? _parseContentRange(String? header) {
  if (header == null || header.trim().isEmpty) return null;
  final match = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(header);
  if (match == null) return null;
  final start = int.tryParse(match.group(1) ?? '');
  final end = int.tryParse(match.group(2) ?? '');
  if (start == null || end == null) return null;
  final totalRaw = match.group(3);
  final total = totalRaw == '*' ? null : int.tryParse(totalRaw ?? '');
  return _ContentRange(start, end, total);
}

/// 百度网盘音乐来源：音频分类扫描 / 目录浏览 / 直链解析（带缓存）/ Range 流式读取。
class BaiduMusicSource implements MusicSource {
  static const int _dlinkTtlMs = 6 * 60 * 60 * 1000;
  static const int _batchSize = 100;
  static const String _userAgent = 'pan.baidu.com';

  final ServerConfig config;
  final BaiduPanClient client;
  final BaiduTokenManager tokenManager;
  final Dio _dio;

  final Map<int, _CachedGrant> _grants = {};
  final Map<int, MusicFileMetaInfo> _metaInfos = {};

  BaiduMusicSource({
    required this.config,
    required this.client,
    required this.tokenManager,
    Dio? dio,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(minutes: 10),
               headers: const {'Accept': '*/*'},
             ),
           );

  @override
  String get serverId => config.id;

  @override
  Future<MusicScanPage> scanAudioPage({
    required String root,
    int start = 0,
    int limit = 1000,
  }) async {
    final page = await client.categoryListAudio(
      root,
      start: start,
      limit: limit,
    );
    return MusicScanPage(
      files: [
        for (final f in page.files)
          MusicCloudFile(
            fsId: f.fsId,
            name: f.name,
            path: f.path,
            size: f.size,
            mtime: f.mtime,
            isDir: f.isDir,
          ),
      ],
      nextStart: page.nextStart,
      hasMore: page.hasMore,
    );
  }

  @override
  Future<List<MusicCloudFile>> listDir(String dir) async {
    final files = await client.listDir(dir);
    return [
      for (final f in files)
        MusicCloudFile(
          fsId: f.fsId,
          name: f.name,
          path: f.path,
          size: f.size,
          mtime: f.mtime,
          isDir: f.isDir,
        ),
    ];
  }

  @override
  Future<Map<int, MusicFileMetaInfo>> probeFileMetas(List<int> fsIds) async {
    final unique = fsIds.toSet().toList();
    final result = <int, MusicFileMetaInfo>{};
    final missing = <int>[];
    for (final id in unique) {
      final cached = _metaInfos[id];
      if (cached != null) {
        result[id] = cached;
      } else {
        missing.add(id);
      }
    }
    for (var i = 0; i < missing.length; i += _batchSize) {
      final batch = missing.sublist(
        i,
        i + _batchSize > missing.length ? missing.length : i + _batchSize,
      );
      try {
        final metas = await client.fileMetas(batch, needMedia: true);
        for (final meta in metas) {
          if (meta.errno != 0) continue;
          final info = MusicFileMetaInfo(
            durationMs: meta.durationMs,
            bitrate: _parseBitrate(meta.mediaInfo),
          );
          _metaInfos[meta.fsId] = info;
          result[meta.fsId] = info;
        }
      } catch (_) {
        // 元信息探测失败不阻塞主流程，后续可重试
      }
    }
    return result;
  }

  @override
  Future<MusicDlinkGrant?> resolveDlink(int fsId) async {
    final cached = _freshGrant(fsId);
    if (cached != null) return cached;
    final map = await resolveDlinks([fsId]);
    return map[fsId];
  }

  MusicDlinkGrant? _freshGrant(int fsId) {
    final cached = _grants[fsId];
    if (cached == null) return null;
    final age = DateTime.now().millisecondsSinceEpoch - cached.grant.resolvedAtMs;
    if (age > _dlinkTtlMs) {
      _grants.remove(fsId);
      return null;
    }
    return cached.grant;
  }

  @override
  Future<Map<int, MusicDlinkGrant>> resolveDlinks(List<int> fsIds) async {
    final result = <int, MusicDlinkGrant>{};
    final missing = <int>[];
    for (final id in fsIds.toSet()) {
      final fresh = _freshGrant(id);
      if (fresh != null) {
        result[id] = fresh;
      } else {
        missing.add(id);
      }
    }
    if (missing.isEmpty) return result;

    for (var i = 0; i < missing.length; i += _batchSize) {
      final batch = missing.sublist(
        i,
        i + _batchSize > missing.length ? missing.length : i + _batchSize,
      );
      final metas = await client.fileMetas(
        batch,
        dlink: true,
        needMedia: true,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      String? token;
      for (final meta in metas) {
        final info = MusicFileMetaInfo(
          durationMs: meta.durationMs,
          bitrate: _parseBitrate(meta.mediaInfo),
        );
        if (info.durationMs != null || info.bitrate != null) {
          _metaInfos[meta.fsId] = info;
        }
        final dlink = meta.dlink;
        if (meta.errno != 0 || dlink == null || dlink.isEmpty) continue;
        token ??= await tokenManager.ensureValidToken();
        final grant = MusicDlinkGrant(
          url: BaiduPanClient.buildDownloadUrl(dlink, token),
          headers: const {'User-Agent': _userAgent},
          resolvedAtMs: now,
        );
        _grants[meta.fsId] = _CachedGrant(grant);
        result[meta.fsId] = grant;
      }
    }
    return result;
  }

  @override
  void invalidateDlink(int fsId) {
    _grants.remove(fsId);
  }

  @override
  Future<MusicUpstreamResponse> openStream(
    int fsId, {
    int? start,
    int? end,
    bool refresh = false,
  }) async {
    if (refresh) invalidateDlink(fsId);
    var lastError = '音频直链解析失败';
    for (var attempt = 0; attempt < 2; attempt++) {
      final grant = await resolveDlink(fsId);
      if (grant == null) {
        lastError = '无法获取音频下载直链（文件可能已失效或无权限）';
        if (attempt == 0) continue;
        break;
      }
      final headers = <String, dynamic>{
        'User-Agent': _userAgent,
        'Accept': '*/*',
        if (start != null || end != null)
          'Range': 'bytes=${start ?? 0}-${end ?? ''}',
      };
      Response<ResponseBody>? response;
      var currentUrl = grant.url;
      String? networkError;
      // 手动处理 301/302/303/307/308 重定向，确保每一跳都携带 User-Agent: pan.baidu.com 和 Range，
      // 且保留原始 Location URL 以免重编码破坏 sign 签名。
      for (var hop = 0; hop <= 8; hop++) {
        try {
          response = await _dio.get<ResponseBody>(
            currentUrl,
            options: Options(
              responseType: ResponseType.stream,
              followRedirects: false,
              validateStatus: (status) => status != null && status < 600,
              headers: headers,
            ),
          );
        } on DioException catch (e) {
          networkError = '网络异常，无法连接音频源（${e.type.name}）';
          response = null;
          break;
        }
        final status = response.statusCode ?? 0;
        if (status == 301 ||
            status == 302 ||
            status == 303 ||
            status == 307 ||
            status == 308) {
          final loc = response.headers.value('location');
          _discardBody(response.data);
          if (loc == null || loc.trim().isEmpty) {
            networkError = '音频源重定向缺少 Location（HTTP $status）';
            response = null;
            break;
          }
          if (loc.startsWith('http://') || loc.startsWith('https://')) {
            currentUrl = loc;
          } else {
            final baseUri = Uri.tryParse(currentUrl);
            currentUrl = baseUri != null ? baseUri.resolve(loc).toString() : loc;
          }
          continue;
        }
        break;
      }
      if (networkError != null || response == null) {
        lastError = networkError ?? '音频源重定向次数过多';
        AppLogger.w('BaiduMusicSource', 'openStream fail fsId=$fsId: $lastError');
        if (attempt == 0) continue;
        break;
      }

      final status = response.statusCode ?? 0;
      final body = response.data;
      if (status == 400 ||
          status == 401 ||
          status == 403 ||
          status == 410 ||
          status == 404) {
        _discardBody(body);
        invalidateDlink(fsId);
        lastError = '音频直链已失效（HTTP $status）';
        AppLogger.w(
          'BaiduMusicSource',
          'openStream rejected fsId=$fsId HTTP $status host=${Uri.tryParse(currentUrl)?.host}',
        );
        if (attempt == 0) continue;
        break;
      }
      if (body == null) {
        lastError = '音频源返回空响应';
        if (attempt == 0) continue;
        break;
      }
      if (status < 200 || status >= 300) {
        _discardBody(body);
        lastError = '音频源返回异常（HTTP $status）';
        break;
      }

      final headersMap = <String, String>{};
      response.headers.forEach((name, values) {
        headersMap[name.toLowerCase()] = values.join(', ');
      });
      final range = _parseContentRange(headersMap['content-range']);
      final contentLength = int.tryParse(headersMap['content-length'] ?? '');
      final totalSize = range?.total ??
          (status == 200 ? contentLength : null);
      return MusicUpstreamResponse(
        statusCode: status,
        contentLength: contentLength,
        contentRangeStart: range?.start,
        contentRangeEnd: range?.end,
        totalSize: totalSize,
        headers: headersMap,
        stream: body.stream,
      );
    }
    throw MusicSourceException(lastError);
  }

  void _discardBody(ResponseBody? body) {
    if (body == null) return;
    try {
      final sub = body.stream.listen((_) {}, onError: (_) {});
      unawaited(sub.cancel());
    } catch (_) {}
  }

  @override
  Future<Uint8List> fetchBytes(
    int fsId, {
    int? start,
    int? end,
    int maxBytes = 8 * 1024 * 1024,
  }) async {
    final response = await openStream(fsId, start: start, end: end);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      final remaining = maxBytes - builder.length;
      if (remaining <= 0) break;
      if (chunk.length <= remaining) {
        builder.add(chunk);
      } else {
        builder.add(chunk.sublist(0, remaining));
        break;
      }
    }
    return builder.takeBytes();
  }
}

/// 使用本地安全存储与 OAuth 配置构建百度音乐来源。
MusicSource? createMusicSource({
  required ServerConfig server,
  required BaiduTokenStore tokenStore,
  required BaiduOAuthService oauth,
}) {
  switch (server.type) {
    case ServerType.baiduPan:
      final tokenManager = BaiduTokenManager(
        serverId: server.id,
        store: tokenStore,
        oauth: oauth,
      );
      return BaiduMusicSource(
        config: server,
        tokenManager: tokenManager,
        client: BaiduPanClient(tokenManager: tokenManager),
      );
    case ServerType.emby:
      return EmbyMusicSource(config: server);
    case ServerType.jellyfin:
    case ServerType.plex:
    case ServerType.webdav:
    case ServerType.smb:
      // 预留：其它网盘与媒体服务器来源在后续阶段接入同一抽象
      return null;
  }
}
