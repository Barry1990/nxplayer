import '../../domain/ebooks/cloud_ebook_source.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/server_config.dart';
import '../baidupan/baidu_exceptions.dart';
import '../baidupan/baidu_pan_client.dart';
import '../baidupan/baidu_token_manager.dart';
import '../ebooks/ebook_library_service.dart';

/// 百度网盘电子书来源：递归遍历电子书媒体库目录，筛选 .mobi / .azw3 / .azw 文件。
///
/// 只应传入电子书/混合媒体库根目录（由 EbookLibraryService.resolveEbookRoots 解析）。
class BaiduEbookSource implements CloudEbookSource {
  static const int _pageLimit = 1000;
  static const int _pacingMs = 120;

  @override
  final ServerConfig config;
  final BaiduPanClient client;
  final BaiduTokenManager tokenManager;

  BaiduEbookSource({
    required this.config,
    required this.client,
    required this.tokenManager,
  });

  @override
  String get driveName => '百度网盘';

  @override
  String get serverId => config.id;

  @override
  Future<List<CloudEbookFile>> scanEbookFiles({
    required List<String> roots,
    void Function(CloudScanProgress progress)? onProgress,
  }) async {
    final normalized = normalizeCloudRoots(roots);
    final results = <CloudEbookFile>[];
    final seenIds = <int>{};
    final visitedDirs = <String>{};
    var requestCount = 0;

    Future<void> walk(String dir, String root) async {
      if (visitedDirs.contains(dir)) return;
      visitedDirs.add(dir);

      var start = 0;
      while (true) {
        if (requestCount > 0) {
          await Future<void>.delayed(const Duration(milliseconds: _pacingMs));
        }
        requestCount += 1;
        final files = await client.listDir(dir, start: start, limit: _pageLimit);

        for (final file in files) {
          if (file.isDir) {
            if (_skipDir(file.name)) continue;
            final childPath = file.path.isNotEmpty
                ? file.path
                : _joinPath(dir, file.name);
            await walk(childPath, root);
          } else {
            final format = EbookFormat.fromFileName(file.name);
            if (format == null) continue;
            if (file.fsId == 0 || !seenIds.add(file.fsId)) continue;
            final path = file.path.isNotEmpty
                ? file.path
                : _joinPath(dir, file.name);
            results.add(
              CloudEbookFile(
                remoteId: '${file.fsId}',
                name: file.name,
                path: path,
                size: file.size,
                mtime: file.mtime,
                root: root,
                format: format,
              ),
            );
            onProgress?.call(
              CloudScanProgress(
                root: root,
                scanned: results.length,
                page: requestCount,
              ),
            );
          }
        }
        onProgress?.call(
          CloudScanProgress(
            root: root,
            scanned: results.length,
            page: requestCount,
          ),
        );
        if (files.length < _pageLimit) break;
        start += _pageLimit;
        if (start > 200000) break; // 防御异常目录
      }
    }

    for (final root in normalized) {
      await walk(root, root);
    }
    return results;
  }

  @override
  Future<CloudDownloadGrant> resolveDownload(EbookEntry entry) async {
    final fsId = int.tryParse(entry.remoteId);
    if (fsId == null) {
      throw const BaiduApiException(-1, '无效的网盘文件标识');
    }
    final metas = await client.fileMetas([fsId], dlink: true);
    BaiduFileMeta? meta;
    for (final m in metas) {
      if (m.dlink != null && m.dlink!.isNotEmpty) {
        meta = m;
        break;
      }
    }
    if (meta == null) {
      throw const BaiduApiException(31326, '无法获取文件下载直链，请稍后重试');
    }
    final token = await tokenManager.ensureValidToken();
    final url = BaiduPanClient.buildDownloadUrl(meta.dlink!, token);
    return CloudDownloadGrant(
      url: url,
      headers: const {'User-Agent': 'pan.baidu.com'},
    );
  }

  static const _skippedDirs = {
    r'$RECYCLE.BIN',
    r'$$RECYCLE.BIN',
    '#recycle',
    '@eaDir',
    '@Recycle',
    'lost+found',
    'System Volume Information',
  };

  static bool _skipDir(String name) {
    if (name.isEmpty) return true;
    if (name.startsWith('.')) return true;
    return _skippedDirs.contains(name);
  }

  static String _joinPath(String dir, String name) {
    if (dir.endsWith('/')) return '$dir$name';
    return '$dir/$name';
  }
}
