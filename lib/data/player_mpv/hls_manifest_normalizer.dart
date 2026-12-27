import 'dart:io';

import 'package:dio/dio.dart';

class NormalizedHlsResult {
  final String localFilePath;
  final File tempFile;

  const NormalizedHlsResult({
    required this.localFilePath,
    required this.tempFile,
  });

  Future<void> cleanup() async {
    try {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {
      // 忽略临时文件删除失败
    }
  }
}

/// 客户端 HLS / m3u8 点播索引规范化器：
/// 部分 Emby / 网盘 / `.strm` 源返回的 `.m3u8` 缺少 `#EXT-X-PLAYLIST-TYPE:VOD` 或 `#EXT-X-ENDLIST`，
/// 会导致 FFmpeg/libmpv 把它误判为无结束时间的直播流，只能在缓存窗口内播放而无法任意前后 Seek。
class HlsManifestNormalizer {
  final Dio _dio;

  HlsManifestNormalizer({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                followRedirects: true,
                maxRedirects: 5,
                responseType: ResponseType.plain,
              ),
            );

  /// 判断片源是否可能是 HLS / m3u8（避免对普通大体积 MKV/MP4 做额外请求）
  static bool isPotentialHls({
    required String url,
    String? container,
    int? sizeBytes,
  }) {
    final c = (container ?? '').trim().toLowerCase();
    if (c == 'hls' || c == 'm3u8' || c.contains('m3u8')) return true;

    final lowerUrl = url.toLowerCase();
    final pathOnly = Uri.tryParse(lowerUrl)?.path ?? lowerUrl;
    if (pathOnly.endsWith('.m3u8') || lowerUrl.contains('.m3u8?')) return true;

    if (sizeBytes != null && sizeBytes > 0 && sizeBytes < 1024 * 1024) {
      return true;
    }
    return false;
  }

  /// 如果是 HLS/m3u8，拉取并在本地生成补全 VOD 与 ENDLIST 的临时播放列表；否则返回 null。
  Future<NormalizedHlsResult?> prepareIfHls({
    required String url,
    Map<String, String>? headers,
    String? container,
    int? sizeBytes,
  }) async {
    if (!isPotentialHls(url: url, container: container, sizeBytes: sizeBytes)) {
      return null;
    }

    try {
      var currentUrl = url;
      String? body;
      Uri? effectiveUri;

      // 最多解析一层 Master Playlist -> 最高码率子清单
      for (var depth = 0; depth < 2; depth++) {
        final response = await _dio.get<String>(
          currentUrl,
          options: Options(
            headers: headers,
            responseType: ResponseType.plain,
          ),
        );
        final text = response.data ?? '';
        final trimmed = text.replaceFirst('\uFEFF', '').trimLeft();
        if (!trimmed.startsWith('#EXTM3U')) {
          return null;
        }
        effectiveUri = response.realUri;
        if (trimmed.contains('#EXT-X-STREAM-INF')) {
          final bestVariant = selectBestVariantUrl(
            masterContent: trimmed,
            baseUri: effectiveUri,
          );
          if (bestVariant == null || bestVariant == currentUrl) {
            body = trimmed;
            break;
          }
          currentUrl = bestVariant;
          continue;
        }
        body = trimmed;
        break;
      }

      if (body == null || effectiveUri == null) return null;

      final normalized = normalizeMediaPlaylist(
        content: body,
        baseUri: effectiveUri,
      );

      final tempFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'nxplayer_hls_${DateTime.now().microsecondsSinceEpoch}.m3u8',
      );
      await tempFile.writeAsString(normalized, flush: true);

      return NormalizedHlsResult(
        localFilePath: tempFile.path,
        tempFile: tempFile,
      );
    } catch (_) {
      // 拉取或写入失败时无感回退到原始直链
      return null;
    }
  }

  /// 从 Master Playlist 中挑选最高 BANDWIDTH 的子清单 URL
  static String? selectBestVariantUrl({
    required String masterContent,
    required Uri baseUri,
  }) {
    final lines = masterContent
        .replaceFirst('\uFEFF', '')
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .toList();

    int bestBandwidth = -1;
    String? bestUrl;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;

      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bandwidth = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;

      // 找到紧随其后的第一个非空、非注释行作为 URI
      for (var j = i + 1; j < lines.length; j++) {
        final candidate = lines[j];
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        final resolved = _resolveSegmentUri(candidate, baseUri);
        if (bandwidth > bestBandwidth || bestUrl == null) {
          bestBandwidth = bandwidth;
          bestUrl = resolved;
        }
        break;
      }
    }

    return bestUrl;
  }

  /// 规范化 Media Playlist：
  /// 1. 相对路径分片、`#EXT-X-KEY`、`#EXT-X-MAP` 解析为绝对 URL（同源保留 api_key）。
  /// 2. 若缺失 `#EXT-X-PLAYLIST-TYPE`，注入 `#EXT-X-PLAYLIST-TYPE:VOD`。
  /// 3. 若缺失 `#EXT-X-ENDLIST`，在末尾追加 `#EXT-X-ENDLIST`。
  static String normalizeMediaPlaylist({
    required String content,
    required Uri baseUri,
  }) {
    final rawLines = content
        .replaceFirst('\uFEFF', '')
        .split(RegExp(r'\r?\n'));

    final hasVersion = rawLines.any(
      (l) => l.trimLeft().startsWith('#EXT-X-VERSION:'),
    );
    final hasTargetDuration = rawLines.any(
      (l) => l.trimLeft().startsWith('#EXT-X-TARGETDURATION:'),
    );
    final hasPlaylistType = rawLines.any(
      (l) => l.trimLeft().startsWith('#EXT-X-PLAYLIST-TYPE:'),
    );
    final hasEndList = rawLines.any(
      (l) => l.trim() == '#EXT-X-ENDLIST',
    );

    // 扫描所有 #EXTINF 计算最大分片时长，确保缺失 TARGETDURATION 时可正确补全
    double maxExtInf = 0;
    final extInfRegex = RegExp(r'^#EXTINF:([0-9]+(?:\.[0-9]+)?)');
    for (final rawLine in rawLines) {
      final m = extInfRegex.firstMatch(rawLine.trim());
      if (m != null) {
        final sec = double.tryParse(m.group(1) ?? '') ?? 0;
        if (sec > maxExtInf) maxExtInf = sec;
      }
    }
    final computedTargetDuration = maxExtInf.ceil() < 10 ? 10 : maxExtInf.ceil();

    final out = <String>[];
    var injectedHeaderExtras = false;

    void injectMissingHeaders() {
      if (injectedHeaderExtras) return;
      injectedHeaderExtras = true;
      if (!hasVersion) out.add('#EXT-X-VERSION:3');
      if (!hasTargetDuration) {
        out.add('#EXT-X-TARGETDURATION:$computedTargetDuration');
      }
      if (!hasPlaylistType) out.add('#EXT-X-PLAYLIST-TYPE:VOD');
    }

    for (final rawLine in rawLines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXT-X-PLAYLIST-TYPE:')) {
        out.add('#EXT-X-PLAYLIST-TYPE:VOD');
        continue;
      }

      if (line.startsWith('#EXT-X-KEY:') || line.startsWith('#EXT-X-MAP:')) {
        out.add(_rewriteQuotedUriAttribute(line, baseUri));
        continue;
      }

      if (line.startsWith('#')) {
        out.add(line);
        if (line == '#EXTM3U') {
          injectMissingHeaders();
        }
        continue;
      }

      // 分片 URI 行
      out.add(_resolveSegmentUri(line, baseUri));
    }

    if (!injectedHeaderExtras) {
      final insertExtras = <String>[
        if (!hasVersion) '#EXT-X-VERSION:3',
        if (!hasTargetDuration) '#EXT-X-TARGETDURATION:$computedTargetDuration',
        if (!hasPlaylistType) '#EXT-X-PLAYLIST-TYPE:VOD',
      ];
      if (out.isNotEmpty && out.first == '#EXTM3U') {
        out.insertAll(1, insertExtras);
      } else {
        out.insertAll(0, ['#EXTM3U', ...insertExtras]);
      }
    }

    if (!hasEndList) {
      out.add('#EXT-X-ENDLIST');
    }

    return '${out.join('\n')}\n';
  }

  static String _rewriteQuotedUriAttribute(String line, Uri baseUri) {
    return line.replaceAllMapped(
      RegExp(r'URI="([^"]+)"'),
      (match) {
        final rawUri = match.group(1) ?? '';
        if (rawUri.isEmpty) return match.group(0)!;
        final resolved = _resolveSegmentUri(rawUri, baseUri);
        return 'URI="$resolved"';
      },
    );
  }

  static String _resolveSegmentUri(String rawUri, Uri baseUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return trimmed;
    final resolved = baseUri.resolve(trimmed);

    final sameOrigin = resolved.scheme == baseUri.scheme &&
        resolved.host == baseUri.host &&
        resolved.port == baseUri.port;
    if (!sameOrigin) {
      return resolved.toString();
    }

    final baseApiKeyEntry = baseUri.queryParameters.entries.cast<MapEntry<String, String>?>().firstWhere(
          (e) =>
              e != null &&
              (e.key.toLowerCase() == 'api_key' ||
                  e.key.toLowerCase() == 'apikey'),
          orElse: () => null,
        );
    if (baseApiKeyEntry == null || baseApiKeyEntry.value.isEmpty) {
      return resolved.toString();
    }

    final hasKey = resolved.queryParameters.keys.any(
      (k) => k.toLowerCase() == 'api_key' || k.toLowerCase() == 'apikey',
    );
    if (hasKey) {
      return resolved.toString();
    }

    final updatedParams = Map<String, String>.from(resolved.queryParameters)
      ..[baseApiKeyEntry.key] = baseApiKeyEntry.value;
    return resolved.replace(queryParameters: updatedParams).toString();
  }
}
