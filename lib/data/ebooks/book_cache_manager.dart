import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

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
      Object? lastError;
      for (var attempt = 0; attempt < 2 && !downloaded; attempt++) {
        try {
          await _downloadToFile(
            grant: grant,
            entry: entry,
            target: tempFile,
            onProgress: onProgress,
          );
          downloaded = true;
        } on _DownloadAuthException catch (e) {
          lastError = e;
          if (attempt == 0) {
            // 直链过期：刷新直链后重试一次
            grant = await source.resolveDownload(entry);
          }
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
        throw BookOpenException('解析失败：$e');
      }
      throw BookOpenException('打开失败：$e');
    }
  }

  Future<void> _downloadToFile({
    required CloudDownloadGrant grant,
    required EbookEntry entry,
    required File target,
    void Function(BookOpenProgress progress)? onProgress,
  }) async {
    final cancelToken = CancelToken();
    var currentUrl = grant.url;
    Response<ResponseBody>? response;

    // 手动处理 301/302/303/307/308 重定向，确保每一跳都携带原始请求头（如 User-Agent: pan.baidu.com）。
    for (var hop = 0; hop <= 8; hop++) {
      final reqUri = Uri.tryParse(currentUrl);
      // ignore: avoid_print
      print(
        '[BookCacheManager] hop=$hop GET '
        '${reqUri?.host ?? ''}${reqUri?.path ?? ''} '
        'headers=${grant.headers.keys.toList()} '
        'ua=${grant.headers['User-Agent'] ?? grant.headers['user-agent'] ?? ''}',
      );
      try {
        response = await _dio.get<ResponseBody>(
          currentUrl,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 600,
            headers: {
              'Accept': '*/*',
              ...grant.headers,
            },
          ),
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        throw BookOpenException('网络异常，无法下载电子书（${e.message ?? e.type.name}）');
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
        // ignore: avoid_print
        print(
          '[BookCacheManager] hop=$hop -> HTTP $status '
          'Location ${nextUri.host}${nextUri.path} '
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
    if (status == 401 || status == 403 || status == 400) {
      final detail = await _readErrorSnippet(response);
      final targetUri = response.realUri;
      final hostInfo =
          targetUri.host.isNotEmpty ? '${targetUri.host}${targetUri.path}' : '';
      final msg =
          'HTTP $status${hostInfo.isNotEmpty ? ' ($hostInfo)' : ''}${detail.isNotEmpty ? '：$detail' : ''}';
      // ignore: avoid_print
      print('[BookCacheManager] 下载被拒绝: $msg');
      throw _DownloadAuthException('下载被拒绝 $msg');
    }
    if (status < 200 || status >= 300) {
      final detail = await _readErrorSnippet(response);
      throw BookOpenException(
        '下载失败（HTTP $status${detail.isNotEmpty ? '：$detail' : ''}）',
      );
    }
    final body = response.data;
    if (body == null) {
      throw const BookOpenException('下载失败：服务器返回空内容');
    }

    final headerLength = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    );
    final total = (headerLength != null && headerLength > 0)
        ? headerLength
        : entry.size;

    final sink = target.openWrite();
    var received = 0;
    var lastTick = DateTime.now().millisecondsSinceEpoch;
    var lastBytes = 0;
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
        await sink.close();
      } catch (_) {}
      throw BookOpenException('下载中断：$e');
    }

    if (received <= 0) {
      throw const BookOpenException('下载失败：文件内容为空');
    }
    onProgress?.call(
      BookOpenProgress(
        stage: BookOpenStage.downloading,
        receivedBytes: received,
        totalBytes: received,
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

  String _friendlyError(Object? error) {
    if (error == null) return '请稍后重试';
    if (error is BookOpenException) return error.message;
    return '$error';
  }
}

class _DownloadAuthException implements Exception {
  final String message;

  const _DownloadAuthException(this.message);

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
