import '../models/server_config.dart';
import 'ebook_models.dart';

/// 网盘上的电子书文件描述（与具体网盘无关）
class CloudEbookFile {
  final String remoteId;
  final String name;
  final String path;
  final int size;
  final int mtime;
  final String root;
  final EbookFormat format;

  const CloudEbookFile({
    required this.remoteId,
    required this.name,
    required this.path,
    required this.size,
    required this.mtime,
    required this.root,
    required this.format,
  });
}

/// 下载授权（直链 + 请求头）。直链可能过期，解析失败时重新获取即可。
class CloudDownloadGrant {
  final String url;
  final Map<String, String> headers;
  final DateTime? expiresAt;

  const CloudDownloadGrant({
    required this.url,
    this.headers = const {},
    this.expiresAt,
  });
}

class CloudScanProgress {
  final String root;
  final int scanned;
  final int page;

  const CloudScanProgress({
    required this.root,
    required this.scanned,
    required this.page,
  });
}

/// 云盘电子书来源统一抽象。
///
/// 新增网盘（123 云盘 / 115 网盘 / 阿里云盘等）时只需实现本接口并在
/// `cloud_ebook_source_factory.dart` 中注册，阅读器与书架无需改动。
abstract class CloudEbookSource {
  ServerConfig get config;

  String get serverId => config.id;

  String get driveName;

  /// 扫描授权目录下的 .mobi / .azw3 等电子书文件
  Future<List<CloudEbookFile>> scanEbookFiles({
    required List<String> roots,
    void Function(CloudScanProgress progress)? onProgress,
  });

  /// 解析文件下载授权（直链/请求头）
  Future<CloudDownloadGrant> resolveDownload(EbookEntry entry);
}
