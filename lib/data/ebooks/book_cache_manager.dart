import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/app_logger.dart';
import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/cloud_ebook_source.dart';
import '../../domain/ebooks/ebook_models.dart';
import 'kindle_book_parser.dart';

enum BookOpenStage { resolving, downloading, parsing, ready }

class BookOpenProgress {
  final BookOpenStage stage;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;

  const BookOpenProgress({
    required this.stage,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
  });

  double get fraction {
    if (stage == BookOpenStage.parsing || stage == BookOpenStage.ready) return 1;
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }
}

class BookOpenException implements Exception {
  final String message;

  const BookOpenException(this.message);

  @override
  String toString() => message;
}

/// 电子书本地缓存与打开流程：
/// 下载原文件（带进度/直链过期重试）→ isolate 解析 → 落盘逐页图片或分章 HTML。
class BookCacheManager {
  final Dio _dio;

  BookCacheManager({Dio? dio}) : _dio = dio ?? Dio();

  static String? _baseDirPath;

  static Future<void> ensureInitialized() async {
    if (_baseDirPath != null) return;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(
      '${support.path}${Platform.pathSeparator}nxplayer_books',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _baseDirPath = dir.path;
  }

  static String _join(String a, String b) {
    final sep = Platform.pathSeparator;
    final left = a.endsWith(sep) ? a.substring(0, a.length - 1) : a;
    return '$left$sep$b';
  }

  static String bookDirPath(String serverId, String bookId) {
    final base = _baseDirPath;
    if (base == null) return '';
    return _join(_join(base, serverId), bookId);
  }

  static String _fingerprint(EbookEntry entry) => '${entry.size}:${entry.mtime}';

  /// 获取已解析缓存的封面文件（未缓存或文件缺失返回 null）
  static File? cachedCoverFile(EbookEntry entry) {
    final cover = entry.coverFile;
    if (cover == null || cover.isEmpty) return null;
    final dir = bookDirPath(entry.serverId, entry.id);
    if (dir.isEmpty) return null;
    final sep = Platform.pathSeparator;
    final rel = cover
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '.')
        .join(sep);
    final file = File('$dir$sep$rel');
    return file.existsSync() ? file : null;
  }

  /// 同步读取已解析缓存（指纹一致才命中）
  BookDocument? loadCached(EbookEntry entry) {
    final dir = bookDirPath(entry.serverId, entry.id);
    if (dir.isEmpty) return null;
    final manifestFile = File(_join(dir, 'manifest.json'));
    if (!manifestFile.existsSync()) return null;
    try {
      final decoded = jsonDecode(manifestFile.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return null;
      final manifest = BookManifest.fromJson(decoded);
      if (manifest.fingerprint != _fingerprint(entry)) return null;
      final doc = BookDocument(manifest: manifest, directory: dir);
      if (manifest.kind == BookKind.comic) {
        if (manifest.pages.isEmpty) return null;
        if (!doc.pageFile(0).existsSync()) return null;
      } else {
        if (manifest.chapters.isEmpty) return null;
        if (!doc.chapterFile(0).existsSync()) return null;
      }
      return doc;
    } catch (_) {
      return null;
    }
  }

  /// 打开书籍：优先本地缓存，否则下载并解析。
  Future<BookDocument> openBook({
    required EbookEntry entry,
    required CloudEbookSource source,
    void Function(BookOpenProgress progress)? onProgress,
  }) async {
    final cached = loadCached(entry);
    if (cached != null) {
      onProgress?.call(const BookOpenProgress(stage: BookOpenStage.ready));
      return cached;
    }

    await ensureInitialized();
    final dirPath = bookDirPath(entry.serverId, entry.id);
    final bookDir = Directory(dirPath);
    if (bookDir.existsSync()) {
      // 指纹变化或上次中断：清理旧产物
      try {
        bookDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    bookDir.createSync(recursive: true);
    final tempFile = File(_join(dirPath, 'source.tmp'));

    try {
      onProgress?.call(const BookOpenProgress(stage: BookOpenStage.resolving));
      var grant = await source.resolveDownload(entry);
      onProgress?.call(const BookOpenProgress(stage: BookOpenStage.downloading));

      var downloaded = false;
      var authRefreshed = 0;
      Object? lastError;
      const maxAttempts = 4;
      for (var attempt = 0; attempt < maxAttempts && !downloaded; attempt++) {
        final resumeOffset =
            tempFile.existsSync() ? tempFile.lengthSync() : 0;
        try {
          await _downloadToFile(
            grant: grant,
            entry: entry,
            target: tempFile,
            resumeOffset: resumeOffset,
            onProgress: onProgress,
          );
          downloaded = true;
        } on _DownloadAuthException catch (e) {
          lastError = e;
          if (authRefreshed >= 2) break;
          authRefreshed++;
          // 直链过期：刷新直链后重试（不丢弃已下载部分，交由服务端 206/200 决定续传或重下）
          grant = await source.resolveDownload(entry);
        } on _DownloadInterruptedException catch (e) {
          lastError = e;
          if (attempt == maxAttempts - 1) break;
          AppLogger.w(
            'BookCacheManager',
            '下载中断，准备续传重试 (${attempt + 1}/$maxAttempts) '
                'offset=${tempFile.existsSync() ? tempFile.lengthSync() : 0} '
                'reason=${e.message}',
          );
          await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
        }
      }
      if (!downloaded) {
        throw BookOpenException('下载失败：${_friendlyError(lastError)}');
      }

      onProgress?.call(const BookOpenProgress(stage: BookOpenStage.parsing));
      final task = <String, dynamic>{
        'sourcePath': tempFile.path,
        'outputDir': dirPath,
        'bookId': entry.id,
        'fingerprint': _fingerprint(entry),
        'fallbackTitle': entry.name,
      };
      final manifestJson = await Isolate.run(() => _runParseTask(task));
      final manifest = BookManifest.fromJson(
        Map<String, dynamic>.from(manifestJson),
      );

      if (manifest.kind == BookKind.comic && manifest.pages.isEmpty) {
        throw const BookOpenException('解析失败：未找到可显示的漫画页面');
      }
      if (manifest.kind == BookKind.text && manifest.chapters.isEmpty) {
        throw const BookOpenException('解析失败：未找到可阅读的正文内容');
      }

      File(
        _join(dirPath, 'manifest.json'),
      ).writeAsStringSync(jsonEncode(manifest.toJson()), flush: true);
      try {
        if (tempFile.existsSync()) tempFile.deleteSync();
      } catch (_) {}

      onProgress?.call(const BookOpenProgress(stage: BookOpenStage.ready));
      return BookDocument(manifest: manifest, directory: dirPath);
    } catch (e) {
      try {
        if (tempFile.existsSync()) tempFile.deleteSync();
      } catch (_) {}
      if (e is BookOpenException) rethrow;
      final message = '$e';
      if (message.contains('FormatException') ||
          message.contains('未能从') ||
          message.contains('HeaderException')) {
        throw BookOpenException('解析失败：${sanitizeErrorMessage(e)}');
      }
      throw BookOpenException('打开失败：${sanitizeErrorMessage(e)}');
    }
  }

  Future<void> _downloadToFile({
    required CloudDownloadGrant grant,
    required EbookEntry entry,
    required File target,
    int resumeOffset = 0,
    void Function(BookOpenProgress progress)? onProgress,
  }) async {
    final cancelToken = CancelToken();
    var currentUrl = grant.url;
    var activeOffset = resumeOffset > 0 ? resumeOffset : 0;
    Response<ResponseBody>? response;

    // 手动处理 301/302/303/307/308 重定向，确保每一跳都携带原始请求头（如 User-Agent: pan.baidu.com）。
    for (var hop = 0; hop <= 8; hop++) {
      final reqUri = Uri.tryParse(currentUrl);
      AppLogger.d(
        'BookCacheManager',
        'hop=$hop GET ${reqUri?.host ?? ''}${reqUri?.path ?? ''} '
            'offset=$activeOffset '
            'headers=${grant.headers.keys.toList()} '
            'ua=${grant.headers['User-Agent'] ?? grant.headers['user-agent'] ?? ''}',
      );
      try {
        final headers = <String, dynamic>{
          'Accept': '*/*',
          ...grant.headers,
        };
        if (activeOffset > 0) {
          headers[HttpHeaders.rangeHeader] = 'bytes=$activeOffset-';
        }
        response = await _dio.get<ResponseBody>(
          currentUrl,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 600,
            headers: headers,
          ),
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        throw _DownloadInterruptedException(sanitizeErrorMessage(e));
      }

      final status = response.statusCode ?? 0;
      if (status == 301 ||
          status == 302 ||
          status == 303 ||
          status == 307 ||
          status == 308) {
        final loc = response.headers.value(HttpHeaders.locationHeader);
        // 丢弃重定向响应体，避免连接泄漏
        try {
          await response.data?.stream.drain<void>();
        } catch (_) {}
        if (loc == null || loc.trim().isEmpty) {
          throw BookOpenException('下载失败：重定向缺少 Location（HTTP $status）');
        }
        final nextUri = reqUri != null ? reqUri.resolve(loc) : Uri.parse(loc);
        // 如果 loc 是绝对 URL，优先保留原始字符串以免重新编码 sign 参数
        currentUrl = loc.startsWith('http://') || loc.startsWith('https://')
            ? loc
            : nextUri.toString();
        AppLogger.d(
          'BookCacheManager',
          'hop=$hop -> HTTP $status Location ${nextUri.host}${nextUri.path} '
              'params=${nextUri.queryParameters.keys.toList()}',
        );
        continue;
      }
      break;
    }

    if (response == null) {
      throw const BookOpenException('下载失败：重定向次数过多');
    }

    final status = response.statusCode ?? 0;
    if (status == 416 && activeOffset > 0) {
      // 若本地临时文件大小已与记录一致，直接视为完成；否则清理重下。
      try {
        await response.data?.stream.drain<void>();
      } catch (_) {}
      if (entry.size > 0 && activeOffset >= entry.size) {
        onProgress?.call(
          BookOpenProgress(
            stage: BookOpenStage.downloading,
            receivedBytes: activeOffset,
            totalBytes: activeOffset,
          ),
        );
        return;
      }
      try {
        if (target.existsSync()) target.deleteSync();
      } catch (_) {}
      throw const _DownloadInterruptedException('续传位置失效，将重新下载');
    }
    if (status == 401 || status == 403 || status == 400) {
      final detail = await _readErrorSnippet(response);
      final targetUri = response.realUri;
      final hostInfo =
          targetUri.host.isNotEmpty ? '${targetUri.host}${targetUri.path}' : '';
      final msg =
          'HTTP $status${hostInfo.isNotEmpty ? ' ($hostInfo)' : ''}${detail.isNotEmpty ? '：${sanitizeErrorMessage(detail)}' : ''}';
      AppLogger.w('BookCacheManager', '下载被拒绝: $msg');
      throw _DownloadAuthException('下载被拒绝（HTTP $status）');
    }
    if (status < 200 || status >= 300) {
      final detail = await _readErrorSnippet(response);
      final cleanDetail = sanitizeErrorMessage(detail);
      throw BookOpenException(
        '下载失败（HTTP $status${cleanDetail.isNotEmpty && cleanDetail != '请稍后重试' ? '：$cleanDetail' : ''}）',
      );
    }
    final body = response.data;
    if (body == null) {
      throw const BookOpenException('下载失败：服务器返回空内容');
    }

    final isPartial = activeOffset > 0 && status == 206;
    if (activeOffset > 0 && !isPartial) {
      // 服务端未响应 206（忽略 Range 返回了完整 200），重置起点从头覆盖写入。
      activeOffset = 0;
    }

    final headerLength = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    );
    final rangeTotal =
        parseContentRangeTotal(response.headers.value(HttpHeaders.contentRangeHeader));
    final total = rangeTotal ??
        (isPartial && headerLength != null && headerLength > 0
            ? activeOffset + headerLength
            : (headerLength != null && headerLength > 0
                ? headerLength
                : entry.size));

    final sink = target.openWrite(
      mode: isPartial ? FileMode.append : FileMode.write,
    );
    var received = isPartial ? activeOffset : 0;
    var lastTick = DateTime.now().millisecondsSinceEpoch;
    var lastBytes = received;
    var speed = 0.0;
    try {
      await for (final chunk in body.stream) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now().millisecondsSinceEpoch;
        final elapsed = now - lastTick;
        if (elapsed >= 180) {
          speed = (received - lastBytes) * 1000 / elapsed;
          lastTick = now;
          lastBytes = received;
          onProgress?.call(
            BookOpenProgress(
              stage: BookOpenStage.downloading,
              receivedBytes: received,
              totalBytes: total,
              bytesPerSecond: speed,
            ),
          );
        }
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      try {
        await sink.flush();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
      throw _DownloadInterruptedException(sanitizeErrorMessage(e));
    }

    if (received <= 0) {
      throw const BookOpenException('下载失败：文件内容为空');
    }
    onProgress?.call(
      BookOpenProgress(
        stage: BookOpenStage.downloading,
        receivedBytes: received,
        totalBytes: total > received ? total : received,
        bytesPerSecond: speed,
      ),
    );
  }

  Future<void> deleteBook(String serverId, String bookId) async {
    await ensureInitialized();
    final dir = Directory(bookDirPath(serverId, bookId));
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> deleteServer(String serverId) async {
    await ensureInitialized();
    final dir = Directory(
      _join(_baseDirPath!, serverId),
    );
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<int> cacheSizeBytes(String serverId) async {
    await ensureInitialized();
    final dir = Directory(_join(_baseDirPath!, serverId));
    if (!dir.existsSync()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) total += await entity.length();
      }
    } catch (_) {}
    return total;
  }

  Future<String> _readErrorSnippet(Response<ResponseBody> response) async {
    final body = response.data;
    if (body == null) return '';
    try {
      final bytes = <int>[];
      await for (final chunk in body.stream) {
        bytes.addAll(chunk);
        if (bytes.length >= 1024) break;
      }
      if (bytes.isEmpty) return '';
      final text = utf8
          .decode(bytes.length > 1024 ? bytes.sublist(0, 1024) : bytes,
              allowMalformed: true)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return text;
    } catch (_) {
      return '';
    }
  }

  /// 从 `Content-Range: bytes 0-99/1024` 解析总字节数。
  static int? parseContentRangeTotal(String? header) {
    if (header == null || header.isEmpty) return null;
    final slash = header.lastIndexOf('/');
    if (slash < 0 || slash + 1 >= header.length) return null;
    final raw = header.substring(slash + 1).trim();
    if (raw == '*') return null;
    final parsed = int.tryParse(raw);
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// 对展示给用户的错误信息脱敏并转为简洁中文，避免将完整直链/签名参数暴露到 UI。
  static String sanitizeErrorMessage(Object? error) {
    if (error == null) return '请稍后重试';
    if (error is BookOpenException) return error.message;
    if (error is _DownloadInterruptedException) return error.message;
    if (error is _DownloadAuthException) return error.message;

    final raw = error is DioException
        ? '${error.message ?? ''} ${error.error ?? ''} ${error.type.name}'
        : '$error';
    final lower = raw.toLowerCase();

    if (lower.contains('connection closed while receiving data') ||
        lower.contains('connection closed before full header')) {
      return '连接意外中断，请检查网络后重试';
    }
    if (lower.contains('connection reset')) {
      return '连接被重置，请稍后重试';
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return '网络超时，请检查网络后重试';
    }
    if (lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused')) {
      return '网络连接失败，请检查网络设置';
    }

    var cleaned = raw
        .replaceAll(RegExp(r',?\s*uri\s*=\s*\S+', caseSensitive: false), '')
        .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length > 120) {
      cleaned = '${cleaned.substring(0, 120)}…';
    }
    return cleaned.isEmpty ? '请稍后重试' : cleaned;
  }

  String _friendlyError(Object? error) => sanitizeErrorMessage(error);
}

class _DownloadAuthException implements Exception {
  final String message;

  const _DownloadAuthException(this.message);

  @override
  String toString() => message;
}

class _DownloadInterruptedException implements Exception {
  final String message;

  const _DownloadInterruptedException(this.message);

  @override
  String toString() => message;
}

Map<String, dynamic> _runParseTask(Map<String, dynamic> task) {
  final manifest = KindleBookParser.extract(
    sourcePath: task['sourcePath'] as String,
    outputDir: task['outputDir'] as String,
    bookId: task['bookId'] as String,
    fingerprint: task['fingerprint'] as String,
    fallbackTitle: task['fallbackTitle'] as String? ?? '',
  );
  return manifest.toJson();
}
