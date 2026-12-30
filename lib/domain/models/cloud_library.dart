/// 云盘媒体库：把网盘目录显式绑定到一种媒体类型，
/// 扫描时只沿对应类型的目录进行，避免全盘递归遍历。
enum CloudMediaType {
  video('影视', '只扫描该目录下的视频文件'),
  strm('STRM', '只扫描 .strm 索引（不扫 .ts 分片），按需直连解密对应 HLS'),
  ebook('电子书', '只扫描该目录下的 .mobi / .azw3 电子书'),
  mixed('混合', '按扩展名自动区分视频与电子书'),
  music('音乐', '扫描该目录下的音频文件（MP3 / FLAC / WAV 等）');

  const CloudMediaType(this.label, this.description);

  final String label;
  final String description;

  static CloudMediaType fromName(String? value) {
    for (final type in CloudMediaType.values) {
      if (type.name == value) return type;
    }
    return CloudMediaType.mixed;
  }
}

class CloudLibrary {
  final String name;
  final String path;
  final CloudMediaType type;

  const CloudLibrary({
    required this.name,
    required this.path,
    required this.type,
  });

  /// 该媒体库是否参与指定类型的扫描（混合库参与影视/电子书/音乐，不自动变为 STRM-only）。
  bool covers(CloudMediaType media) =>
      type == media ||
      (type == CloudMediaType.mixed && media != CloudMediaType.strm);

  CloudLibrary copyWith({String? name, String? path, CloudMediaType? type}) {
    return CloudLibrary(
      name: name ?? this.name,
      path: path ?? this.path,
      type: type ?? this.type,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'path': path,
      'type': type.name,
    };
  }

  factory CloudLibrary.fromJson(Map<String, dynamic> json) {
    final path = normalizeCloudPath(json['path'] as String? ?? '');
    final rawName = json['name'] as String? ?? '';
    return CloudLibrary(
      name: rawName.trim().isEmpty ? cloudPathBasename(path) : rawName.trim(),
      path: path,
      type: CloudMediaType.fromName(json['type'] as String?),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CloudLibrary &&
            name == other.name &&
            path == other.path &&
            type == other.type;
  }

  @override
  int get hashCode => Object.hash(name, path, type);

  @override
  String toString() => 'CloudLibrary($type $path)';
}

/// 规范化网盘路径：折叠重复斜杠、补全前导斜杠、去除末尾斜杠。
String normalizeCloudPath(String raw) {
  var path = raw.trim().replaceAll(RegExp(r'/+'), '/');
  if (path.isEmpty) return '/';
  if (!path.startsWith('/')) path = '/$path';
  if (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return path;
}

/// 取路径最后一级目录名（根目录返回「网盘根目录」）。
String cloudPathBasename(String path) {
  final normalized = normalizeCloudPath(path);
  if (normalized == '/') return '网盘根目录';
  return normalized.substring(normalized.lastIndexOf('/') + 1);
}

/// 判断 path 是否位于 root 之下（root 为 '/' 时匹配全部）。
bool cloudPathUnderRoot(String path, String root) {
  final normalizedPath = normalizeCloudPath(path);
  final normalizedRoot = normalizeCloudPath(root);
  if (normalizedRoot == '/') return normalizedPath.startsWith('/');
  return normalizedPath == normalizedRoot ||
      normalizedPath.startsWith('$normalizedRoot/');
}

/// 规范化根目录列表：去重并移除被父目录覆盖的子目录（返回按长度倒序）。
List<String> normalizeCloudRootPaths(Iterable<String> rawRoots) {
  final normalized = <String>{};
  for (final raw in rawRoots) {
    final path = normalizeCloudPath(raw);
    normalized.add(path);
  }
  if (normalized.isEmpty) return const [];
  if (normalized.contains('/')) return const ['/'];
  final sorted = normalized.toList()..sort((a, b) => a.length.compareTo(b.length));
  final kept = <String>[];
  for (final path in sorted) {
    final covered = kept.any(
      (parent) => path == parent || path.startsWith('$parent/'),
    );
    if (!covered) kept.add(path);
  }
  kept.sort((a, b) => b.length.compareTo(a.length));
  return kept;
}

/// 归一化媒体库列表：规范路径并按路径去重（保留先出现的配置）。
List<CloudLibrary> normalizeCloudLibraries(Iterable<CloudLibrary> raw) {
  final result = <CloudLibrary>[];
  final seen = <String>{};
  for (final lib in raw) {
    final path = normalizeCloudPath(lib.path);
    if (!seen.add(path)) continue;
    final name = lib.name.trim().isEmpty ? cloudPathBasename(path) : lib.name.trim();
    result.add(CloudLibrary(name: name, path: path, type: lib.type));
  }
  return result;
}

/// 指定媒体类型应扫描的库目录（包含混合库）。
List<String> mediaLibraryRoots(
  Iterable<CloudLibrary> libraries,
  CloudMediaType media,
) {
  final result = <String>[];
  for (final lib in normalizeCloudLibraries(libraries)) {
    if (!lib.covers(media)) continue;
    result.add(lib.path);
  }
  return result;
}

/// 过滤掉超出授权范围的媒体库（重新授权缩小目录后调用）。
List<CloudLibrary> filterCloudLibrariesUnderRoots(
  Iterable<CloudLibrary> libraries,
  Iterable<String> authorizedPaths,
) {
  final roots = normalizeCloudRootPaths(authorizedPaths);
  if (roots.isEmpty) return libraries.toList();
  return libraries
      .where(
        (lib) => roots.any((root) => cloudPathUnderRoot(lib.path, root)),
      )
      .toList();
}

/// 根据目录名猜测媒体类型；无法判断时返回混合，保持扫描兼容性。
CloudMediaType guessCloudMediaType(String folderName) {
  final compact = folderName
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-（）()【】\[\]]+'), '');
  if (compact.isEmpty) return CloudMediaType.mixed;

  bool hasAny(List<String> keys) => keys.any(compact.contains);
  const ebookKeys = [
    '电子书', '书籍', '图书', '小说', '漫画', '书库', '书架', '阅读',
    'ebook', 'books', 'book', 'comic', 'manga', 'novel', 'kindle',
  ];
  const musicKeys = [
    '音乐', '歌曲', '歌单', '专辑', 'music', 'songs', 'audio', 'albums',
  ];
  const videoKeys = [
    '电影', '剧集', '电视剧', '动漫', '动画', '番剧', '视频', '影视', '纪录片',
    '综艺', 'movies', 'movie', 'videos', 'video', 'anime', 'films', 'film',
    'drama', 'tv',
  ];
  const strmKeys = ['strm'];
  if (hasAny(strmKeys)) return CloudMediaType.strm;
  if (hasAny(ebookKeys)) return CloudMediaType.ebook;
  if (hasAny(musicKeys)) return CloudMediaType.music;
  if (hasAny(videoKeys)) return CloudMediaType.video;
  return CloudMediaType.mixed;
}

/// 从 OAuth 授权目录生成默认媒体库（按目录名猜测类型，未知归为混合）。
List<CloudLibrary> librariesFromAuthorizedPaths(Iterable<String> authorizedPaths) {
  final result = <CloudLibrary>[];
  final seen = <String>{};
  for (final path in normalizeCloudRootPaths(authorizedPaths)) {
    if (!seen.add(path)) continue;
    final name = cloudPathBasename(path);
    result.add(
      CloudLibrary(
        name: name,
        path: path,
        type: path == '/' ? CloudMediaType.mixed : guessCloudMediaType(name),
      ),
    );
  }
  return result;
}
