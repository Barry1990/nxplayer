import '../../domain/ebooks/cloud_ebook_source.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/server_config.dart';
import '../../core/storage/local_storage.dart';

/// 归一化云盘授权根目录（去重、去除子目录、按长度倒序）
List<String> normalizeCloudRoots(Iterable<String> rawRoots) {
  final normalized = <String>{};
  for (final raw in rawRoots) {
    var path = raw.trim().replaceAll(RegExp(r'/+'), '/');
    if (path.isEmpty) continue;
    if (!path.startsWith('/')) path = '/$path';
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    normalized.add(path);
  }
  final roots = normalized.toList()
    ..sort((a, b) {
      final byLength = a.length.compareTo(b.length);
      return byLength != 0 ? byLength : a.compareTo(b);
    });
  final result = <String>[];
  for (final root in roots) {
    final covered = result.any(
      (parent) =>
          root == parent ||
          (parent == '/' && root.startsWith('/')) ||
          root.startsWith('$parent/'),
    );
    if (!covered) result.add(root);
  }
  result.sort((a, b) {
    final byLength = b.length.compareTo(a.length);
    return byLength != 0 ? byLength : a.compareTo(b);
  });
  return result;
}

class EbookScanOutcome {
  final int totalBooks;
  final List<String> roots;

  const EbookScanOutcome({required this.totalBooks, required this.roots});
}

/// 电子书书架目录与阅读进度的持久化 + 扫描编排（与具体网盘解耦）
class EbookLibraryService {
  final LocalStorage storage;

  EbookLibraryService(this.storage);

  EbookCatalogCache loadCatalog(String serverId) {
    final raw = storage.loadEbookCatalogRaw(serverId);
    if (raw == null || raw.isEmpty) return EbookCatalogCache.empty();
    try {
      final decoded = storage.decodeRaw(raw);
      if (decoded is Map<String, dynamic>) {
        return EbookCatalogCache.fromJson(decoded);
      }
    } catch (_) {
      // 损坏缓存回退为空
    }
    return EbookCatalogCache.empty();
  }

  Map<String, EbookProgress> loadProgress(String serverId) {
    final raw = storage.loadEbookProgressRaw(serverId);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = storage.decodeRaw(raw);
      if (decoded is Map<String, dynamic>) {
        final map = <String, EbookProgress>{};
        decoded.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            map[key] = EbookProgress.fromJson(value);
          }
        });
        return map;
      }
    } catch (_) {
      // 忽略损坏数据
    }
    return {};
  }

  Future<void> saveProgress(
    String serverId,
    Map<String, EbookProgress> progress,
  ) async {
    final encoded = storage.encodeRaw({
      for (final entry in progress.entries) entry.key: entry.value.toJson(),
    });
    await storage.saveEbookProgressRaw(serverId, encoded);
  }

  Future<void> saveCatalog(String serverId, EbookCatalogCache cache) async {
    await storage.saveEbookCatalogRaw(serverId, cache.encode());
  }

  /// 回填单本书的解析元信息（封面、标题、作者、页数、类型），保留其余目录数据
  Future<void> updateEntryMeta(String serverId, EbookEntry entry) async {
    final current = loadCatalog(serverId);
    if (current.entries.every((e) => e.id != entry.id)) return;
    final nextEntries = [
      for (final e in current.entries) e.id == entry.id ? entry : e,
    ];
    await saveCatalog(
      serverId,
      EbookCatalogCache(
        scannedAtMs: current.scannedAtMs,
        roots: current.roots,
        entries: nextEntries,
      ),
    );
  }

  /// 电子书扫描根目录：已配置媒体库时只扫描电子书/混合库，否则回退到全部授权目录。
  List<String> resolveEbookRoots(ServerConfig server) {
    final libraries = storage.loadCloudLibraries(server.id);
    if (libraries.isNotEmpty) {
      return normalizeCloudRoots(
        mediaLibraryRoots(libraries, CloudMediaType.ebook),
      );
    }
    return normalizeCloudRoots(server.authorizedPaths);
  }

  /// 扫描网盘电子书并更新本地目录（保留未变化文件的解析元信息）
  Future<EbookScanOutcome> scan({
    required ServerConfig server,
    required CloudEbookSource source,
    void Function(CloudScanProgress progress)? onProgress,
  }) async {
    final roots = resolveEbookRoots(server);
    final old = loadCatalog(server.id);
    final oldById = {for (final e in old.entries) e.id: e};

    final files = await source.scanEbookFiles(roots: roots, onProgress: onProgress);
    final entries = <EbookEntry>[];
    for (final f in files) {
      final id = ebookEntryId(server.id, f.remoteId);
      final prev = oldById[id];
      final sameFile =
          prev != null && prev.size == f.size && prev.mtime == f.mtime;
      entries.add(
        EbookEntry(
          id: id,
          serverId: server.id,
          remoteId: f.remoteId,
          name: f.name,
          path: f.path,
          format: f.format,
          size: f.size,
          mtime: f.mtime,
          root: f.root,
          coverFile: sameFile ? prev.coverFile : null,
          title: sameFile ? prev.title : null,
          author: sameFile ? prev.author : null,
          pageCount: sameFile ? prev.pageCount : null,
          kind: sameFile ? prev.kind : null,
        ),
      );
    }
    entries.sort((a, b) {
      final byTime = b.mtime.compareTo(a.mtime);
      if (byTime != 0) return byTime;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    final cache = EbookCatalogCache(
      scannedAtMs: DateTime.now().millisecondsSinceEpoch,
      roots: roots,
      entries: entries,
    );
    await saveCatalog(server.id, cache);
    return EbookScanOutcome(totalBooks: entries.length, roots: roots);
  }

  Future<void> clearServer(String serverId) async {
    await storage.clearEbookCatalog(serverId);
    await storage.clearEbookProgress(serverId);
  }
}
