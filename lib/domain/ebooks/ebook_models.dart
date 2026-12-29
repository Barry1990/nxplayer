import 'dart:convert';

/// 电子书文件格式（可扩展 EPUB / PDF 等）
enum EbookFormat {
  mobi('MOBI'),
  azw3('AZW3');

  const EbookFormat(this.label);

  final String label;

  static EbookFormat? fromFileName(String name) {
    final lower = name.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot <= 0) return null;
    switch (lower.substring(dot + 1)) {
      case 'mobi':
      case 'azw':
      case 'prc':
        return EbookFormat.mobi;
      case 'azw3':
        return EbookFormat.azw3;
      default:
        return null;
    }
  }

  static EbookFormat fromName(String? value) {
    return EbookFormat.values.firstWhere(
      (e) => e.name == value,
      orElse: () => EbookFormat.mobi,
    );
  }
}

/// 解析后的书籍类型：图片漫画 或 文字电子书
enum BookKind {
  comic('漫画'),
  text('电子书');

  const BookKind(this.label);

  final String label;

  static BookKind? fromName(String? value) {
    for (final k in BookKind.values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

/// 生成与路由安全兼容的书籍 ID（base64url，不含 `/` `?` 等字符）
String ebookEntryId(String serverId, String remoteId) {
  final raw = base64Url
      .encode(utf8.encode('$serverId|$remoteId'))
      .replaceAll('=', '');
  return 'bk_$raw';
}

/// 电子书索引条目（由网盘扫描生成，本地缓存解析结果）
class EbookEntry {
  final String id;
  final String serverId;
  final String remoteId;
  final String name;
  final String path;
  final EbookFormat format;
  final int size;
  final int mtime;
  final String root;

  /// 首次解析后回填的元信息
  final String? coverFile;
  final String? title;
  final String? author;
  final int? pageCount;
  final BookKind? kind;

  const EbookEntry({
    required this.id,
    required this.serverId,
    required this.remoteId,
    required this.name,
    required this.path,
    required this.format,
    required this.size,
    required this.mtime,
    required this.root,
    this.coverFile,
    this.title,
    this.author,
    this.pageCount,
    this.kind,
  });

  String get displayTitle {
    final t = title?.trim();
    if (t != null && t.isNotEmpty) return t;
    return _stripExtension(name);
  }

  String get displayAuthor {
    final a = author?.trim();
    return (a == null || a.isEmpty) ? format.label : a;
  }

  EbookEntry copyWith({
    String? coverFile,
    String? title,
    String? author,
    int? pageCount,
    BookKind? kind,
    bool clearCover = false,
  }) {
    return EbookEntry(
      id: id,
      serverId: serverId,
      remoteId: remoteId,
      name: name,
      path: path,
      format: format,
      size: size,
      mtime: mtime,
      root: root,
      coverFile: clearCover ? null : (coverFile ?? this.coverFile),
      title: title ?? this.title,
      author: author ?? this.author,
      pageCount: pageCount ?? this.pageCount,
      kind: kind ?? this.kind,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'serverId': serverId,
      'remoteId': remoteId,
      'name': name,
      'path': path,
      'format': format.name,
      'size': size,
      'mtime': mtime,
      'root': root,
      if (coverFile != null) 'coverFile': coverFile,
      if (title != null) 'title': title,
      if (author != null) 'author': author,
      if (pageCount != null) 'pageCount': pageCount,
      if (kind != null) 'kind': kind!.name,
    };
  }

  factory EbookEntry.fromJson(Map<String, dynamic> json) {
    return EbookEntry(
      id: json['id'] as String? ?? '',
      serverId: json['serverId'] as String? ?? '',
      remoteId: json['remoteId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
      format: EbookFormat.fromName(json['format'] as String?),
      size: (json['size'] as num?)?.toInt() ?? 0,
      mtime: (json['mtime'] as num?)?.toInt() ?? 0,
      root: json['root'] as String? ?? '',
      coverFile: json['coverFile'] as String?,
      title: json['title'] as String?,
      author: json['author'] as String?,
      pageCount: (json['pageCount'] as num?)?.toInt(),
      kind: BookKind.fromName(json['kind'] as String?),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is EbookEntry &&
            id == other.id &&
            serverId == other.serverId &&
            remoteId == other.remoteId &&
            name == other.name &&
            path == other.path &&
            format == other.format &&
            size == other.size &&
            mtime == other.mtime &&
            root == other.root &&
            coverFile == other.coverFile &&
            title == other.title &&
            author == other.author &&
            pageCount == other.pageCount &&
            kind == other.kind;
  }

  @override
  int get hashCode => Object.hash(
        id,
        serverId,
        remoteId,
        name,
        path,
        format,
        size,
        mtime,
        root,
        coverFile,
        title,
        author,
        pageCount,
        kind,
      );
}

/// 阅读进度：
/// - 漫画：记录页码 [page]
/// - 文字书：记录章节 [chapter] 与章节内滚动比例 [chapterFraction]
class EbookProgress {
  final int page;
  final int chapter;
  final double chapterFraction;
  final double fraction;
  final bool finished;
  final int updatedAtMs;

  const EbookProgress({
    this.page = 0,
    this.chapter = 0,
    this.chapterFraction = 0,
    this.fraction = 0,
    this.finished = false,
    this.updatedAtMs = 0,
  });

  static const EbookProgress initial = EbookProgress();

  EbookProgress copyWith({
    int? page,
    int? chapter,
    double? chapterFraction,
    double? fraction,
    bool? finished,
    int? updatedAtMs,
  }) {
    return EbookProgress(
      page: page ?? this.page,
      chapter: chapter ?? this.chapter,
      chapterFraction: chapterFraction ?? this.chapterFraction,
      fraction: fraction ?? this.fraction,
      finished: finished ?? this.finished,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'page': page,
      'chapter': chapter,
      'chapterFraction': chapterFraction,
      'fraction': fraction,
      'finished': finished,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory EbookProgress.fromJson(Map<String, dynamic> json) {
    return EbookProgress(
      page: (json['page'] as num?)?.toInt() ?? 0,
      chapter: (json['chapter'] as num?)?.toInt() ?? 0,
      chapterFraction: (json['chapterFraction'] as num?)?.toDouble() ?? 0,
      fraction: (json['fraction'] as num?)?.toDouble() ?? 0,
      finished: json['finished'] == true,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 电子书目录缓存（本地持久化，按网盘服务器 ID 隔离）
class EbookCatalogCache {
  static const int currentVersion = 1;

  final int scannedAtMs;
  final List<String> roots;
  final List<EbookEntry> entries;

  const EbookCatalogCache({
    required this.scannedAtMs,
    required this.roots,
    required this.entries,
  });

  factory EbookCatalogCache.empty() =>
      const EbookCatalogCache(scannedAtMs: 0, roots: [], entries: []);

  bool get isEmpty => entries.isEmpty;

  Map<String, dynamic> toJson() {
    return {
      'version': currentVersion,
      'scannedAtMs': scannedAtMs,
      'roots': roots,
      'entries': entries.map((e) => e.toJson()).toList(),
    };
  }

  factory EbookCatalogCache.fromJson(Map<String, dynamic> json) {
    final roots = (json['roots'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList();
    final entries = (json['entries'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(EbookEntry.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    return EbookCatalogCache(
      scannedAtMs: (json['scannedAtMs'] as num?)?.toInt() ?? 0,
      roots: roots,
      entries: entries,
    );
  }

  String encode() => jsonEncode(toJson());
}

String _stripExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0) return fileName;
  return fileName.substring(0, dot);
}
