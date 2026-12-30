import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../utils/app_logger.dart';

/// 大体积索引文件存储（原子写入 + 内存预读缓存），避免撑爆 SharedPreferences。
///
/// 存放目录：`<appSupport>/nxplayer/indexes/<key>.json`。
class LocalIndexStore {
  final Directory _dir;
  final Map<String, String> _cache = {};
  bool _loaded = false;

  LocalIndexStore(this._dir);

  /// 生产环境初始化（基于应用支持目录）。
  static Future<LocalIndexStore?> createDefault() async {
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}nxplayer${Platform.pathSeparator}indexes');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      final store = LocalIndexStore(dir);
      await store.ensureLoaded();
      return store;
    } catch (e) {
      AppLogger.w('LocalIndexStore', '初始化文件索引目录失败，降级使用 SharedPreferences', e);
      return null;
    }
  }

  static String _safeName(String key) {
    return key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  }

  File _fileFor(String key) =>
      File('${_dir.path}${Platform.pathSeparator}${_safeName(key)}.json');

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (!_dir.existsSync()) return;
      await for (final entity in _dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (!name.endsWith('.json')) continue;
        final key = name.substring(0, name.length - '.json'.length);
        try {
          _cache[key] = await entity.readAsString();
        } catch (e) {
          AppLogger.w('LocalIndexStore', '读取索引文件失败: $name', e);
        }
      }
    } catch (e) {
      AppLogger.w('LocalIndexStore', '遍历索引目录失败', e);
    }
  }

  String? readSync(String key) => _cache[_safeName(key)];

  Future<bool> write(String key, String content) async {
    final safe = _safeName(key);
    _cache[safe] = content;
    try {
      if (!_dir.existsSync()) {
        await _dir.create(recursive: true);
      }
      final target = _fileFor(safe);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(content, flush: true);
      await tmp.rename(target.path);
      return true;
    } catch (e) {
      AppLogger.w('LocalIndexStore', '写入索引文件失败: $safe', e);
      return false;
    }
  }

  Future<void> remove(String key) async {
    final safe = _safeName(key);
    _cache.remove(safe);
    try {
      final target = _fileFor(safe);
      if (target.existsSync()) {
        await target.delete();
      }
    } catch (e) {
      AppLogger.w('LocalIndexStore', '删除索引文件失败: $safe', e);
    }
  }
}
