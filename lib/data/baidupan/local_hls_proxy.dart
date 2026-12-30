import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/utils/app_logger.dart';
import 'baidu_pan_client.dart';

/// 重写百度网盘 HLS 播放清单：
/// - 将相对分片名（如 `seg_0000.ts`）映射为本地代理 URL；
/// - 若提供 [keyUrl]，将 `#EXT-X-KEY` 的 `URI="..."` 改写为本地密钥 URL（保留原 `METHOD` 与 `IV`）；
/// - 补齐 `#EXT-X-VERSION:3`、`#EXT-X-TARGETDURATION`、`#EXT-X-PLAYLIST-TYPE:VOD`、`#EXT-X-ENDLIST`。
String rewriteBaiduHlsPlaylist({
  required String content,
  required String Function(String segmentRef) segmentUrlBuilder,
  String? keyUrl,
}) {
  final rawLines = content.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  final hasVersion =
      rawLines.any((l) => l.trimLeft().startsWith('#EXT-X-VERSION:'));
  final hasTargetDuration =
      rawLines.any((l) => l.trimLeft().startsWith('#EXT-X-TARGETDURATION:'));
  final hasPlaylistType =
      rawLines.any((l) => l.trimLeft().startsWith('#EXT-X-PLAYLIST-TYPE:'));
  final hasEndList = rawLines.any((l) => l.trim() == '#EXT-X-ENDLIST');

  double maxExtInf = 0;
  final extInfRe = RegExp(r'^#EXTINF:([0-9]+(?:\.[0-9]+)?)');
  for (final raw in rawLines) {
    final m = extInfRe.firstMatch(raw.trim());
    if (m != null) {
      final sec = double.tryParse(m.group(1) ?? '') ?? 0;
      if (sec > maxExtInf) maxExtInf = sec;
    }
  }
  final computedTarget = maxExtInf.ceil() < 10 ? 10 : maxExtInf.ceil();

  final out = <String>[];
  var injectedHeaders = false;

  void injectMissing() {
    if (injectedHeaders) return;
    injectedHeaders = true;
    if (!hasVersion) out.add('#EXT-X-VERSION:3');
    if (!hasTargetDuration) out.add('#EXT-X-TARGETDURATION:$computedTarget');
    if (!hasPlaylistType) out.add('#EXT-X-PLAYLIST-TYPE:VOD');
  }

  for (final raw in rawLines) {
    final line = raw.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#EXT-X-PLAYLIST-TYPE:')) {
      out.add('#EXT-X-PLAYLIST-TYPE:VOD');
      continue;
    }

    if (line.startsWith('#EXT-X-KEY:')) {
      if (keyUrl != null && keyUrl.isNotEmpty) {
        out.add(
          line.replaceAllMapped(
            RegExp(r'URI="([^"]+)"'),
            (_) => 'URI="$keyUrl"',
          ),
        );
      } else {
        out.add(line);
      }
      continue;
    }

    if (line.startsWith('#')) {
      out.add(line);
      if (line == '#EXTM3U') {
        injectMissing();
      }
      continue;
    }

    // 分片 URI 行
    out.add(segmentUrlBuilder(line));
  }

  if (!injectedHeaders) {
    final extras = <String>[
      if (!hasVersion) '#EXT-X-VERSION:3',
      if (!hasTargetDuration) '#EXT-X-TARGETDURATION:$computedTarget',
      if (!hasPlaylistType) '#EXT-X-PLAYLIST-TYPE:VOD',
    ];
    if (out.isNotEmpty && out.first == '#EXTM3U') {
      out.insertAll(1, extras);
    } else {
      out.insertAll(0, ['#EXTM3U', ...extras]);
    }
  }

  if (!hasEndList) {
    out.add('#EXT-X-ENDLIST');
  }

  return '${out.join('\n')}\n';
}

/// 从 m3u8 文本中提取所有非注释分片引用名（保留出现顺序并去重）。
List<String> extractHlsSegments(String content) {
  final result = <String>[];
  final seen = <String>{};
  for (final raw in content.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (seen.add(line)) result.add(line);
  }
  return result;
}

/// 若为 Master Playlist（含 `#EXT-X-STREAM-INF`），选出最高码率子清单 URI。
String? pickBestHlsVariantRef(String masterContent) {
  final lines = masterContent
      .replaceFirst('\uFEFF', '')
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .toList();
  var bestBw = -1;
  String? bestRef;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    final bw = int.tryParse(
          RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
        ) ??
        0;
    for (var j = i + 1; j < lines.length; j++) {
      final cand = lines[j];
      if (cand.isEmpty || cand.startsWith('#')) continue;
      if (bw > bestBw || bestRef == null) {
        bestBw = bw;
        bestRef = cand;
      }
      break;
    }
  }
  return bestRef;
}

class _HlsSession {
  final String id;
  final String playlistContent;
  final Uint8List? keyBytes;
  final List<int> orderedSegmentFsIds;
  final Map<int, String> dlinksByFsId;
  final Future<Map<int, String>> Function(List<int> fsIds) fetchDlinksBatch;
  final Future<String> Function() ensureToken;
  final Map<int, Future<void>> _inflightBatches = {};

  _HlsSession({
    required this.id,
    required this.playlistContent,
    required this.keyBytes,
    required this.orderedSegmentFsIds,
    required this.dlinksByFsId,
    required this.fetchDlinksBatch,
    required this.ensureToken,
  });

  /// 按滑动窗口懒解析缺失或失效的 TS 分片直链（每批最多 100 片，并发去重）。
  Future<String?> ensureDlink(int fsId, {bool forceRefresh = false}) async {
    final cached = dlinksByFsId[fsId];
    if (!forceRefresh && cached != null && cached.isNotEmpty) {
      return cached;
    }
    final existing = _inflightBatches[fsId];
    if (existing != null) {
      await existing;
      return dlinksByFsId[fsId];
    }

    final idx = orderedSegmentFsIds.indexOf(fsId);
    final batch = <int>[];
    if (idx < 0) {
      batch.add(fsId);
    } else {
      final end = (idx + 100) > orderedSegmentFsIds.length
          ? orderedSegmentFsIds.length
          : idx + 100;
      for (var i = idx; i < end; i++) {
        final id = orderedSegmentFsIds[i];
        if (forceRefresh && i == idx) {
          batch.add(id);
        } else if (dlinksByFsId[id] == null || dlinksByFsId[id]!.isEmpty) {
          batch.add(id);
        }
      }
      if (batch.isEmpty) batch.add(fsId);
    }

    final completer = Completer<void>();
    for (final id in batch) {
      _inflightBatches[id] = completer.future;
    }
    try {
      final fetched = await fetchDlinksBatch(batch);
      dlinksByFsId.addAll(fetched);
      completer.complete();
    } catch (e, st) {
      completer.completeError(e, st);
      rethrow;
    } finally {
      for (final id in batch) {
        if (identical(_inflightBatches[id], completer.future)) {
          _inflightBatches.remove(id);
        }
      }
    }
    return dlinksByFsId[fsId];
  }
}

/// 百度网盘加密 HLS 本地回环代理：
/// - `/hls/playlist/<id>.m3u8`：返回重写后的 VOD 清单；
/// - `/hls/key/<id>`：返回本地 16 字节 AES-128 密钥；
/// - `/hls/seg/<id>/<fsId>`：携 `User-Agent: pan.baidu.com` 代理转发 TS 分片（支持 302、Range 与过期刷新）。
class LocalHlsProxy {
  static const String _userAgent = 'pan.baidu.com';

  final Dio _dio;
  HttpServer? _server;
  int? _port;
  int _seq = 0;
  final Map<String, _HlsSession> _sessions = {};

  LocalHlsProxy({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 60),
                sendTimeout: const Duration(seconds: 15),
                followRedirects: false,
                validateStatus: (status) => status != null && status < 600,
              ),
            );

  int? get port => _port;

  Future<int> ensureStarted() async {
    if (_server != null && _port != null) return _port!;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _port = server.port;
    unawaited(server.forEach(_handle));
    AppLogger.i('LocalHlsProxy', 'started on 127.0.0.1:${server.port}');
    return server.port;
  }

  /// 注册一个 HLS 播放会话并返回本地 `m3u8` 地址。
  Future<String> registerSession({
    required String rawPlaylist,
    required Map<String, int> fsIdBySegmentName,
    required Map<int, String> dlinksByFsId,
    required Future<Map<int, String>> Function(List<int> fsIds) fetchDlinksBatch,
    required Future<String> Function() ensureToken,
    List<int>? orderedSegmentFsIds,
    Uint8List? keyBytes,
  }) async {
    final port = await ensureStarted();
    final sessionId = 's_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final baseUrl = 'http://127.0.0.1:$port/hls';
    final keyUrl = keyBytes != null ? '$baseUrl/key/$sessionId' : null;
    final resolvedOrder = <int>[];
    final seenOrder = <int>{};

    final rewritten = rewriteBaiduHlsPlaylist(
      content: rawPlaylist,
      keyUrl: keyUrl,
      segmentUrlBuilder: (segRef) {
        if (segRef.startsWith('http://') || segRef.startsWith('https://')) {
          return segRef;
        }
        final baseName = segRef.split('?').first.split('/').last;
        final fsId = fsIdBySegmentName[segRef] ?? fsIdBySegmentName[baseName];
        if (fsId == null) return segRef;
        if (seenOrder.add(fsId)) resolvedOrder.add(fsId);
        return '$baseUrl/seg/$sessionId/$fsId';
      },
    );

    // 只保留最近 4 个会话避免内存无限制增长
    while (_sessions.length >= 4) {
      _sessions.remove(_sessions.keys.first);
    }
    _sessions[sessionId] = _HlsSession(
      id: sessionId,
      playlistContent: rewritten,
      keyBytes: keyBytes,
      orderedSegmentFsIds: orderedSegmentFsIds ?? resolvedOrder,
      dlinksByFsId: Map<int, String>.from(dlinksByFsId),
      fetchDlinksBatch: fetchDlinksBatch,
      ensureToken: ensureToken,
    );

    return '$baseUrl/playlist/$sessionId.m3u8';
  }

  Future<void> dispose() async {
    _sessions.clear();
    final s = _server;
    _server = null;
    _port = null;
    await s?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    unawaited(res.done.then((_) {}, onError: (_) {}));
    try {
      final segs = req.uri.pathSegments;
      // /hls/playlist/<id>.m3u8
      if (segs.length == 3 && segs[0] == 'hls' && segs[1] == 'playlist') {
        final rawId = segs[2];
        final id = rawId.endsWith('.m3u8')
            ? rawId.substring(0, rawId.length - '.m3u8'.length)
            : rawId;
        final session = _sessions[id];
        if (session == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
        res.write(session.playlistContent);
        await res.close();
        return;
      }

      // /hls/key/<id>
      if (segs.length == 3 && segs[0] == 'hls' && segs[1] == 'key') {
        final session = _sessions[segs[2]];
        final bytes = session?.keyBytes;
        if (bytes == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.binary;
        res.contentLength = bytes.length;
        res.add(bytes);
        await res.close();
        return;
      }

      // /hls/seg/<id>/<fsId>
      if (segs.length == 4 && segs[0] == 'hls' && segs[1] == 'seg') {
        final session = _sessions[segs[2]];
        final fsId = int.tryParse(segs[3]);
        if (session == null || fsId == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        await _proxySegment(req, res, session, fsId);
        return;
      }

      res.statusCode = HttpStatus.notFound;
      await res.close();
    } catch (e, st) {
      AppLogger.e('LocalHlsProxy', '请求处理异常', e, st);
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _proxySegment(
    HttpRequest req,
    HttpResponse res,
    _HlsSession session,
    int fsId,
  ) async {
    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    for (var attempt = 0; attempt < 2; attempt++) {
      final dlink = await session.ensureDlink(fsId, forceRefresh: attempt > 0);
      if (dlink == null || dlink.isEmpty) {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
        return;
      }

      final token = await session.ensureToken();
      var currentUrl = BaiduPanClient.buildDownloadUrl(dlink, token);
      Response<ResponseBody>? upstream;

      for (var hop = 0; hop <= 6; hop++) {
        upstream = await _dio.get<ResponseBody>(
          currentUrl,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'User-Agent': _userAgent,
              if (rangeHeader != null && rangeHeader.isNotEmpty)
                'Range': rangeHeader,
            },
          ),
        );
        final status = upstream.statusCode ?? 0;
        if (status == 301 ||
            status == 302 ||
            status == 303 ||
            status == 307 ||
            status == 308) {
          final loc = upstream.headers.value(HttpHeaders.locationHeader);
          unawaited(upstream.data?.stream.drain<void>().catchError((_) {}));
          if (loc == null || loc.trim().isEmpty) break;
          currentUrl = loc.startsWith('http://') || loc.startsWith('https://')
              ? loc
              : Uri.parse(currentUrl).resolve(loc).toString();
          continue;
        }
        break;
      }

      if (upstream == null) {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
        return;
      }

      final status = upstream.statusCode ?? 0;
      if ((status == 400 || status == 401 || status == 403 || status == 410) &&
          attempt == 0) {
        AppLogger.w('LocalHlsProxy', 'TS 直链失效 HTTP $status，刷新重试 fsId=$fsId');
        unawaited(upstream.data?.stream.drain<void>().catchError((_) {}));
        continue;
      }

      res.statusCode = status > 0 ? status : HttpStatus.badGateway;
      final ct = upstream.headers.value(HttpHeaders.contentTypeHeader);
      if (ct != null) res.headers.set(HttpHeaders.contentTypeHeader, ct);
      final cr = upstream.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null) res.headers.set(HttpHeaders.contentRangeHeader, cr);
      final ar = upstream.headers.value(HttpHeaders.acceptRangesHeader);
      if (ar != null) res.headers.set(HttpHeaders.acceptRangesHeader, ar);
      final cl = upstream.headers.value(HttpHeaders.contentLengthHeader);
      if (cl != null) {
        final len = int.tryParse(cl);
        if (len != null && len >= 0) res.contentLength = len;
      }

      final body = upstream.data;
      if (body != null) {
        await for (final chunk in body.stream) {
          res.add(chunk);
        }
      }
      await res.close();
      return;
    }
  }
}
