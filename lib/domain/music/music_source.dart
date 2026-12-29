import 'dart:typed_data';

/// 音乐网盘来源异常。
class MusicSourceException implements Exception {
  final String message;

  const MusicSourceException(this.message);

  @override
  String toString() => message;
}

/// 网盘音频文件条目（扫描结果）。
class MusicCloudFile {
  final int fsId;
  final String name;
  final String path;
  final int size;
  final int mtime;
  final bool isDir;

  const MusicCloudFile({
    required this.fsId,
    required this.name,
    required this.path,
    required this.size,
    required this.mtime,
    this.isDir = false,
  });
}

/// 音频分类分页结果。
class MusicScanPage {
  final List<MusicCloudFile> files;
  final int nextStart;
  final bool hasMore;

  const MusicScanPage({
    required this.files,
    required this.nextStart,
    required this.hasMore,
  });
}

/// 文件元信息（时长/码率，来自 filemetas needmedia）。
class MusicFileMetaInfo {
  final int? durationMs;
  final int? bitrate;

  const MusicFileMetaInfo({this.durationMs, this.bitrate});
}

/// 解析后的下载直链凭证。
class MusicDlinkGrant {
  final String url;
  final Map<String, String> headers;
  final int resolvedAtMs;

  const MusicDlinkGrant({
    required this.url,
    required this.headers,
    required this.resolvedAtMs,
  });
}

/// 上游流式响应（Range 透传或缓存追加）。
class MusicUpstreamResponse {
  final int statusCode;
  final int? contentLength;
  final int? contentRangeStart;
  final int? contentRangeEnd;

  /// 完整文件大小：优先 Content-Range 的 total，其次 Content-Length（200 时）。
  final int? totalSize;
  final Map<String, String> headers;
  final Stream<List<int>> stream;

  const MusicUpstreamResponse({
    required this.statusCode,
    this.contentLength,
    this.contentRangeStart,
    this.contentRangeEnd,
    this.totalSize,
    required this.headers,
    required this.stream,
  });
}

/// 音乐来源抽象（先实现百度网盘，后续可扩展 Emby / WebDAV 等）。
abstract class MusicSource {
  String get serverId;

  /// 按分类递归分页扫描音频文件（category=2）。
  Future<MusicScanPage> scanAudioPage({
    required String root,
    int start = 0,
    int limit = 1000,
  });

  /// 列出目录（用于匹配同名 .lrc 与封面图片）。
  Future<List<MusicCloudFile>> listDir(String dir);

  /// 批量解析下载直链（内部按 100 个/批）。
  Future<Map<int, MusicDlinkGrant>> resolveDlinks(List<int> fsIds);

  /// 解析单个直链（内部带缓存）。
  Future<MusicDlinkGrant?> resolveDlink(int fsId);

  /// 使直链缓存失效（直链过期时刷新）。
  void invalidateDlink(int fsId);

  /// 批量探测时长/码率等元信息（不带 dlink）。
  Future<Map<int, MusicFileMetaInfo>> probeFileMetas(List<int> fsIds);

  /// 打开带 Range 的上游流；`refresh` 为 true 时强制刷新直链后重试。
  Future<MusicUpstreamResponse> openStream(
    int fsId, {
    int? start,
    int? end,
    bool refresh = false,
  });

  /// 读取指定字节区间（用于内嵌标签探测、读取 .lrc / 封面）。
  Future<Uint8List> fetchBytes(
    int fsId, {
    int? start,
    int? end,
    int maxBytes = 8 * 1024 * 1024,
  });
}
