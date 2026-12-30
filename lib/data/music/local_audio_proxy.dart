import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../../core/utils/app_logger.dart';
import '../../domain/music/music_models.dart';
import '../../domain/music/music_source.dart';
import 'audio_cache_manager.dart';

/// 本地音频代理解析器依赖（由播放服务注入）。
class LocalAudioProxy {
  HttpServer? _server;
  int? _port;

  final Future<MusicSource?> Function(String serverId) resolveSource;
  final Future<MusicTrack?> Function(String serverId, String trackId)
  resolveTrack;
  final AudioCacheManager Function(String serverId) cacheFor;
  final MusicSettings Function() settings;
  final Set<String> Function() protectedTrackIds;

  final Map<String, Future<void>> _trackLocks = {};
  final Set<String> _activeKeys = {};

  LocalAudioProxy({
    required this.resolveSource,
    required this.resolveTrack,
    required this.cacheFor,
    required this.settings,
    this.protectedTrackIds = _emptySet,
  });

  static Set<String> _emptySet() => const <String>{};

  int get port => _port ?? 0;

  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    _server = server;
    _port = server.port;
    unawaited(_listen(server));
  }

  Future<void> _listen(HttpServer server) async {
    await for (final request in server) {
      unawaited(_handle(request));
    }
  }

  Future<void> dispose() async {
    final server = _server;
    _server = null;
    _port = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
  }

  String audioUrl(String serverId, String trackId) {
    final p = _port;
    if (p == null || p == 0) return '';
    return 'http://127.0.0.1:$p/audio/${Uri.encodeComponent(serverId)}/'
        '${Uri.encodeComponent(trackId)}';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    // 客户端中途断开时避免未处理的 socket 异常
    unawaited(res.done.then((_) {}, onError: (_) {}));
    try {
      if (req.method != 'GET' && req.method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        await res.close();
        return;
      }
      final segments = req.uri.pathSegments;
      AppLogger.d(
        'LocalAudioProxy',
        '${req.method} ${req.uri.path} range=${req.headers.value(HttpHeaders.rangeHeader)}',
      );
      if (segments.length != 3 || segments[0] != 'audio') {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final serverId = segments[1];
      final trackId = segments[2];
      final track = await resolveTrack(serverId, trackId);
      if (track == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final source = await resolveSource(serverId);
      if (source == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final cache = cacheFor(serverId);
      await cache.ensureLoaded();
      final size = track.size > 0 ? track.size : 0;
      final range = _parseRange(req.headers.value(HttpHeaders.rangeHeader), size);
      if (!range.valid) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        if (size > 0) {
          res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        }
        await res.close();
        return;
      }
      final headOnly = req.method == 'HEAD';
      final activeKey = '$serverId/$trackId';
      _activeKeys.add(activeKey);
      try {
        final completeFile = await cache.completeFile(trackId);
        if (completeFile != null) {
          await cache.markAccess(trackId);
          await _serveCompleteFile(
            res: res,
            file: completeFile,
            start: range.isRange ? range.start : 0,
            end: range.end,
            size: size,
            isRange: range.isRange,
            mime: _mimeFor(track.format),
            headOnly: headOnly,
          );
          return;
        }
        final currentSettings = settings();
        final cacheable = currentSettings.cacheOnPlay && size > 0;
        final downloaded = cacheable
            ? await cache.prepareForPlayback(
                trackId,
                track.format.toLowerCase(),
                size,
              )
            : 0;
        final start = range.isRange ? range.start : 0;
        final end = range.end;
        if (!cacheable || start > downloaded) {
          await _serveUpstream(
            res: res,
            source: source,
            track: track,
            start: start,
            end: end,
            knownSize: size,
            isRange: range.isRange,
            headOnly: headOnly,
          );
          return;
        }
        await _serveCachedAndAppend(
          req: req,
          res: res,
          source: source,
          cache: cache,
          track: track,
          start: start,
          end: end,
          size: size,
          isRange: range.isRange,
          downloaded: downloaded,
          headOnly: headOnly,
        );
      } finally {
        _activeKeys.remove(activeKey);
      }
    } catch (e, st) {
      AppLogger.e('LocalAudioProxy', 'proxy error', e, st);
      try {
        res.statusCode = HttpStatus.badGateway;
        res.headers.contentType = ContentType.text;
        res.write('音频代理错误：$e');
      } catch (_) {}
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _serveCompleteFile({
    required HttpResponse res,
    required File file,
    required int start,
    required int? end,
    required int size,
    required bool isRange,
    required String mime,
    required bool headOnly,
  }) async {
    final fileLen = file.lengthSync();
    final total = size > 0 ? size : fileLen;
    final effectiveEnd = end ?? (total - 1);
    if (start < 0 || start > effectiveEnd || start >= fileLen) {
      res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await res.close();
      return;
    }
    final clampedEnd = math.min(effectiveEnd, math.min(total - 1, fileLen - 1));
    final length = clampedEnd - start + 1;
    res.statusCode = isRange ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentTypeHeader, mime);
    res.headers.set(HttpHeaders.contentLengthHeader, '$length');
    if (isRange) {
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$clampedEnd/$total',
      );
    }
    if (headOnly) {
      await res.close();
      return;
    }
    await for (final chunk in file.openRead(start, clampedEnd + 1)) {
      res.add(chunk);
    }
    await res.close();
  }

  Future<void> _serveUpstream({
    required HttpResponse res,
    required MusicSource source,
    required MusicTrack track,
    required int start,
    required int? end,
    required int knownSize,
    required bool isRange,
    required bool headOnly,
  }) async {
    final requestRange = isRange || start > 0;
    final upstream = await source.openStream(
      track.fsId,
      start: requestRange ? start : null,
      end: requestRange ? end : null,
    );
    final total = upstream.totalSize ??
        (knownSize > 0
            ? knownSize
            : (upstream.statusCode == 200 ? upstream.contentLength : null));
    final respStart = upstream.contentRangeStart ??
        (upstream.statusCode == 206 ? start : 0);
    final respEnd = upstream.contentRangeEnd ??
        end ??
        (upstream.statusCode == 206
            ? (total != null ? total - 1 : null)
            : (upstream.contentLength != null && respStart == 0
                ? upstream.contentLength! - 1
                : null));
    final length = respEnd != null ? respEnd - respStart + 1 : upstream.contentLength;
    final clientRange = isRange || start > 0 || respStart > 0;
    res.statusCode = clientRange ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentTypeHeader, _mimeFor(track.format));
    if (length != null && length >= 0) {
      res.headers.set(HttpHeaders.contentLengthHeader, '$length');
    }
    if (clientRange && respEnd != null && total != null) {
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $respStart-$respEnd/$total',
      );
    }
    if (headOnly) {
      final sub = upstream.stream.listen((_) {}, onError: (_) {});
      unawaited(sub.cancel());
      await res.close();
      return;
    }
    var skip = 0;
    if (upstream.statusCode == 200 && start > 0) {
      skip = start;
    } else if (upstream.statusCode == 206 &&
        upstream.contentRangeStart != null &&
        upstream.contentRangeStart! < start) {
      skip = start - upstream.contentRangeStart!;
    }
    var remaining = length;
    await for (final chunk in upstream.stream) {
      var data = chunk;
      if (skip > 0) {
        if (data.length <= skip) {
          skip -= data.length;
          continue;
        }
        data = data.sublist(skip);
        skip = 0;
      }
      if (remaining != null) {
        if (remaining <= 0) break;
        if (data.length > remaining) {
          data = data.sublist(0, remaining);
        }
        remaining -= data.length;
      }
      res.add(data);
    }
    await res.close();
  }

  Future<void> _serveCachedAndAppend({
    required HttpRequest req,
    required HttpResponse res,
    required MusicSource source,
    required AudioCacheManager cache,
    required MusicTrack track,
    required int start,
    required int? end,
    required int size,
    required bool isRange,
    required int downloaded,
    required bool headOnly,
  }) async {
    final effectiveEnd = end ?? (size - 1);
    final total = size;
    res.statusCode = isRange ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentTypeHeader, _mimeFor(track.format));
    res.headers.set(
      HttpHeaders.contentLengthHeader,
      '${effectiveEnd - start + 1}',
    );
    if (isRange) {
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$effectiveEnd/$total',
      );
    }
    if (headOnly) {
      await res.close();
      return;
    }
    var position = start;
    final cachedEndExclusive = math.min(downloaded, effectiveEnd + 1);
    final file = cache.fileFor(track.id, track.format.toLowerCase());
    if (cachedEndExclusive > position && file.existsSync()) {
      final fileLen = file.lengthSync();
      final endExclusive = math.min(cachedEndExclusive, fileLen);
      if (endExclusive > position) {
        await for (final chunk in file.openRead(position, endExclusive)) {
          res.add(chunk);
        }
        position = endExclusive;
      }
    }
    if (position <= effectiveEnd) {
      await _appendAndStream(
        res: res,
        source: source,
        cache: cache,
        track: track,
        from: position,
        to: effectiveEnd,
        totalSize: size,
      );
    }
    try {
      await res.close();
    } catch (_) {}
  }

  Future<void> _appendAndStream({
    required HttpResponse res,
    required MusicSource source,
    required AudioCacheManager cache,
    required MusicTrack track,
    required int from,
    required int to,
    required int totalSize,
  }) async {
    final lockKey = '${track.serverId}/${track.id}';
    final advanced = await _withTrackLock(lockKey, () async {
      var position = from;
      // 重新读取当前前缀：另一路并发请求可能已推进缓存
      final latest = await cache.prepareForPlayback(
        track.id,
        track.format.toLowerCase(),
        totalSize,
      );
      if (latest > position) {
        final file = cache.fileFor(track.id, track.format.toLowerCase());
        if (file.existsSync()) {
          final endExclusive = math.min(latest, to + 1);
          final fileLen = file.lengthSync();
          final clamped = math.min(endExclusive, fileLen);
          if (clamped > position) {
            await for (final chunk in file.openRead(position, clamped)) {
              res.add(chunk);
            }
            position = clamped;
          }
        }
      }
      if (position > to) return true;

      final file = await cache.ensureFile(
        track.id,
        track.format.toLowerCase(),
      );
      final raf = await file.open(mode: FileMode.writeOnlyAppend);
      var written = position;
      try {
        final upstream = await source.openStream(
          track.fsId,
          start: position,
          end: to,
        );
        var skip = 0;
        if (upstream.statusCode == 200 && position > 0) {
          skip = position;
        } else if (upstream.statusCode == 206 &&
            upstream.contentRangeStart != null) {
          if (upstream.contentRangeStart! < position) {
            skip = position - upstream.contentRangeStart!;
          } else if (upstream.contentRangeStart! > position) {
            // 上游未按请求起点返回，放弃本次追加
            return false;
          }
        }
        var remaining = to - position + 1;
        await for (final chunk in upstream.stream) {
          if (remaining <= 0) break;
          var data = chunk;
          if (skip > 0) {
            if (data.length <= skip) {
              skip -= data.length;
              continue;
            }
            data = data.sublist(skip);
            skip = 0;
          }
          if (data.length > remaining) {
            data = data.sublist(0, remaining);
          }
          if (data.isEmpty) continue;
          await raf.writeFrom(data);
          written += data.length;
          remaining -= data.length;
          await cache.recordProgress(
            trackId: track.id,
            format: track.format.toLowerCase(),
            size: totalSize,
            downloadedBytes: written,
          );
          res.add(data);
          try {
            await res.flush();
          } catch (_) {
            // 客户端断开：保留已缓存前缀，中断追加
            break;
          }
          if (remaining <= 0) break;
        }
      } catch (_) {
        // 中断或上游错误：保留已经写入的连续前缀
      } finally {
        try {
          await raf.close();
        } catch (_) {}
        await cache.recordProgress(
          trackId: track.id,
          format: track.format.toLowerCase(),
          size: totalSize,
          downloadedBytes: written,
          forceSave: written >= totalSize,
        );
      }
      return written >= totalSize;
    });
    if (advanced) {
      final activeIds = <String>{
        for (final key in _activeKeys)
          if (key.startsWith('${track.serverId}/')) key.substring(track.serverId.length + 1),
      };
      await cache.evictIfNeeded(
        maxBytes: settings().cacheMaxBytes,
        protectedIds: {...activeIds, ...protectedTrackIds()},
      );
    }
  }

  Future<T> _withTrackLock<T>(String key, Future<T> Function() action) async {
    final previous = _trackLocks[key] ?? Future<void>.value();
    final completer = Completer<void>();
    final mine = completer.future;
    _trackLocks[key] = mine;
    try {
      try {
        await previous;
      } catch (_) {}
      return await action();
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_trackLocks[key], mine)) {
        _trackLocks.remove(key);
      }
    }
  }

  static String _mimeFor(String format) {
    switch (format.toUpperCase()) {
      case 'MP3':
        return 'audio/mpeg';
      case 'FLAC':
        return 'audio/flac';
      case 'WAV':
      case 'WAVE':
        return 'audio/wav';
      case 'M4A':
      case 'ALAC':
      case 'MP4':
        return 'audio/mp4';
      case 'AAC':
        return 'audio/aac';
      case 'OGG':
      case 'OPUS':
        return 'audio/ogg';
      case 'WMA':
        return 'audio/x-ms-wma';
      case 'APE':
        return 'audio/ape';
      case 'AIFF':
      case 'AIF':
        return 'audio/aiff';
      default:
        return 'application/octet-stream';
    }
  }
}

class _ParsedRange {
  final bool valid;
  final bool isRange;
  final int start;
  final int? end;

  const _ParsedRange({
    this.valid = true,
    this.isRange = false,
    this.start = 0,
    this.end,
  });

  static const none = _ParsedRange();
  static const invalid = _ParsedRange(valid: false, isRange: true);
}

final RegExp _rangeRe = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false);

_ParsedRange _parseRange(String? header, int size) {
  if (header == null || header.trim().isEmpty) return _ParsedRange.none;
  final trimmed = header.trim();
  // 多段 Range 暂不支持，退化为首页透传
  if (trimmed.contains(',')) return _ParsedRange.none;
  final match = _rangeRe.firstMatch(trimmed);
  if (match == null) return _ParsedRange.invalid;
  final startRaw = match.group(1) ?? '';
  final endRaw = match.group(2) ?? '';
  if (startRaw.isEmpty && endRaw.isEmpty) return _ParsedRange.invalid;
  if (startRaw.isEmpty) {
    // 后缀范围 bytes=-N
    final suffix = int.tryParse(endRaw);
    if (suffix == null || suffix <= 0) return _ParsedRange.invalid;
    if (size <= 0) return _ParsedRange.invalid;
    final start = math.max(0, size - suffix);
    return _ParsedRange(isRange: true, start: start, end: size - 1);
  }
  final start = int.tryParse(startRaw);
  if (start == null || start < 0) return _ParsedRange.invalid;
  int? end;
  if (endRaw.isNotEmpty) {
    end = int.tryParse(endRaw);
    if (end == null || end < start) return _ParsedRange.invalid;
    if (size > 0 && end >= size) end = size - 1;
  } else if (size > 0) {
    end = size - 1;
  }
  if (size > 0 && start >= size) return _ParsedRange.invalid;
  return _ParsedRange(isRange: true, start: start, end: end);
}
