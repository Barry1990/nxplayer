import 'dart:io';

import 'ebook_models.dart';

/// 解析产物清单（落盘到书籍缓存目录 manifest.json）
class BookManifest {
  final String bookId;
  final String fingerprint;
  final String title;
  final String? author;
  final String? publisher;
  final String? description;
  final BookKind kind;

  /// 漫画：相对书籍目录的图片路径列表（按阅读顺序）
  final List<String> pages;

  /// 漫画：逐页图片像素尺寸（用于纵向连续滚动的精确偏移与定位，可为空）
  final List<int> pageWidths;
  final List<int> pageHeights;

  /// 文字书：章节文件列表
  final List<BookChapter> chapters;

  /// 封面图相对路径
  final String? coverFile;
  final int createdAtMs;

  const BookManifest({
    required this.bookId,
    required this.fingerprint,
    required this.title,
    required this.kind,
    this.author,
    this.publisher,
    this.description,
    this.pages = const [],
    this.pageWidths = const [],
    this.pageHeights = const [],
    this.chapters = const [],
    this.coverFile,
    required this.createdAtMs,
  });

  /// 第 [index] 页的高度/宽度比；缺少尺寸信息时回退常见漫画比例
  double pageHeightRatio(int index) {
    if (index >= 0 &&
        index < pageWidths.length &&
        index < pageHeights.length) {
      final w = pageWidths[index];
      final h = pageHeights[index];
      if (w > 0 && h > 0) return h / w;
    }
    return 1.42;
  }

  Map<String, dynamic> toJson() {
    return {
      'bookId': bookId,
      'fingerprint': fingerprint,
      'title': title,
      if (author != null) 'author': author,
      if (publisher != null) 'publisher': publisher,
      if (description != null) 'description': description,
      'kind': kind.name,
      'pages': pages,
      if (pageWidths.isNotEmpty) 'pageWidths': pageWidths,
      if (pageHeights.isNotEmpty) 'pageHeights': pageHeights,
      'chapters': chapters.map((c) => c.toJson()).toList(),
      if (coverFile != null) 'coverFile': coverFile,
      'createdAtMs': createdAtMs,
    };
  }

  factory BookManifest.fromJson(Map<String, dynamic> json) {
    List<int> intList(String key) {
      return (json[key] as List<dynamic>? ?? const [])
          .map((e) => e is num ? e.toInt() : 0)
          .toList();
    }

    return BookManifest(
      bookId: json['bookId'] as String? ?? '',
      fingerprint: json['fingerprint'] as String? ?? '',
      title: json['title'] as String? ?? '',
      author: json['author'] as String?,
      publisher: json['publisher'] as String?,
      description: json['description'] as String?,
      kind: BookKind.fromName(json['kind'] as String?) ?? BookKind.text,
      pages: (json['pages'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      pageWidths: intList('pageWidths'),
      pageHeights: intList('pageHeights'),
      chapters: (json['chapters'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(BookChapter.fromJson)
          .toList(),
      coverFile: json['coverFile'] as String?,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class BookChapter {
  final String title;
  final String file;

  const BookChapter({required this.title, required this.file});

  Map<String, dynamic> toJson() => {'title': title, 'file': file};

  factory BookChapter.fromJson(Map<String, dynamic> json) {
    return BookChapter(
      title: json['title'] as String? ?? '',
      file: json['file'] as String? ?? '',
    );
  }
}

/// 已准备好阅读的书籍文档（本地缓存目录 + 清单）
class BookDocument {
  final BookManifest manifest;
  final String directory;

  const BookDocument({required this.manifest, required this.directory});

  String resolve(String relativePath) {
    if (relativePath.startsWith('/') || relativePath.contains(':')) {
      return relativePath;
    }
    final sep = Platform.pathSeparator;
    final base = directory.endsWith(sep)
        ? directory.substring(0, directory.length - 1)
        : directory;
    final cleaned = relativePath
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '.')
        .join(sep);
    return '$base$sep$cleaned';
  }

  File? coverFile() {
    final cover = manifest.coverFile;
    if (cover == null || cover.isEmpty) return null;
    final file = File(resolve(cover));
    return file.existsSync() ? file : null;
  }

  File pageFile(int index) {
    return File(resolve(manifest.pages[index]));
  }

  File chapterFile(int index) {
    return File(resolve(manifest.chapters[index].file));
  }
}
