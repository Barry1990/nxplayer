import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../domain/music/lyric_parser.dart';
import '../../domain/music/music_models.dart';

/// 音乐本地存储：目录缓存、用户数据、歌词与封面文件。
///
/// 布局：`<appSupport>/nxplayer_music/<serverId>/`
/// - `catalog.json` 曲目目录
/// - `user_data.json` 喜欢/歌单/最近播放/队列快照
/// - `lyrics/<fsId>.json` 歌词
/// - `covers/<stableKey>.img` 专辑封面
/// - `audio/` 边听边缓存的音频（由 AudioCacheManager 管理）
class MusicCatalogStore {
  static const String _dirName = 'nxplayer_music';
  static String? _defaultBasePath;
  final String? _baseDirOverride;

  MusicCatalogStore({String? baseDir}) : _baseDirOverride = baseDir;

  static Future<void> ensureInitialized() async {
    if (_defaultBasePath != null) return;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(_joinPath(support.path, _dirName));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _defaultBasePath = dir.path;
  }

  static String get defaultBasePath => _defaultBasePath ?? '';

  String get _base => _baseDirOverride ?? _defaultBasePath ?? '';

  static String _joinPath(String a, String b) {
    final sep = Platform.pathSeparator;
    final left = a.endsWith(sep) ? a.substring(0, a.length - 1) : a;
    return '$left$sep$b';
  }

  static String _sanitize(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
    return cleaned.isEmpty ? '_' : cleaned;
  }

  /// 稳定短键（FNV-1a 64 位），用于封面等按内容键命名的文件。
  static String stableKey(String raw) {
    var hash = BigInt.parse('0xcbf29ce484222325');
    final prime = BigInt.parse('0x100000001b3');
    final mask = (BigInt.one << 64) - BigInt.one;
    final bytes = utf8.encode(raw);
    for (final b in bytes) {
      hash = ((hash ^ BigInt.from(b)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  String serverDirPath(String serverId) {
    if (_base.isEmpty) return '';
    return _joinPath(_base, _sanitize(serverId));
  }

  String _catalogPath(String serverId) => _joinPath(serverDirPath(serverId), 'catalog.json');
  String _userDataPath(String serverId) => _joinPath(serverDirPath(serverId), 'user_data.json');
  String _playbackPath(String serverId) => _joinPath(serverDirPath(serverId), 'playback.json');
  String lyricsDirPath(String serverId) => _joinPath(serverDirPath(serverId), 'lyrics');
  String coversDirPath(String serverId) => _joinPath(serverDirPath(serverId), 'covers');
  String audioDirPath(String serverId) => _joinPath(serverDirPath(serverId), 'audio');

  String _lyricPath(String serverId, int fsId) =>
      _joinPath(lyricsDirPath(serverId), '$fsId.json');

  String _coverPath(String serverId, String coverKey) =>
      _joinPath(coversDirPath(serverId), '${_sanitize(coverKey)}.img');

  Future<void> _ensureDir(String path) async {
    final dir = Directory(path);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
  }

  Future<void> _atomicWrite(String path, String content) async {
    final file = File(path);
    final parent = file.parent;
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content, flush: true);
    try {
      if (file.existsSync()) await file.delete();
      await tmp.rename(path);
    } catch (_) {
      // Windows 上 rename 覆盖可能失败，退回直接写入
      await file.writeAsString(content, flush: true);
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
    }
  }

  // -------------------------------------------------------------------------
  // 曲目目录
  // -------------------------------------------------------------------------

  MusicCatalogCache loadCatalog(String serverId) {
    if (_base.isEmpty) return MusicCatalogCache.empty;
    final file = File(_catalogPath(serverId));
    if (!file.existsSync()) return MusicCatalogCache.empty;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return MusicCatalogCache.fromJson(decoded);
      }
    } catch (_) {
      // 损坏缓存回退为空
    }
    return MusicCatalogCache.empty;
  }

  Future<void> saveCatalog(String serverId, MusicCatalogCache cache) async {
    if (_base.isEmpty) return;
    await _atomicWrite(_catalogPath(serverId), cache.encode());
  }

  // -------------------------------------------------------------------------
  // 用户数据
  // -------------------------------------------------------------------------

  MusicUserData loadUserData(String serverId) {
    if (_base.isEmpty) return MusicUserData.empty;
    final file = File(_userDataPath(serverId));
    if (!file.existsSync()) return MusicUserData.empty;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return MusicUserData.fromJson(decoded);
      }
    } catch (_) {
      // 损坏数据回退为空
    }
    return MusicUserData.empty;
  }

  Future<void> saveUserData(String serverId, MusicUserData data) async {
    if (_base.isEmpty) return;
    await _atomicWrite(_userDataPath(serverId), jsonEncode(data.toJson()));
  }

  // -------------------------------------------------------------------------
  // 播放队列快照
  // -------------------------------------------------------------------------

  MusicPlaybackSnapshot loadPlaybackSnapshot(String serverId) {
    if (_base.isEmpty) return MusicPlaybackSnapshot.empty;
    final file = File(_playbackPath(serverId));
    if (!file.existsSync()) return MusicPlaybackSnapshot.empty;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return MusicPlaybackSnapshot.fromJson(decoded);
      }
    } catch (_) {
      // 损坏快照回退为空
    }
    return MusicPlaybackSnapshot.empty;
  }

  Future<void> savePlaybackSnapshot(
    String serverId,
    MusicPlaybackSnapshot snapshot,
  ) async {
    if (_base.isEmpty) return;
    await _atomicWrite(_playbackPath(serverId), jsonEncode(snapshot.toJson()));
  }

  // -------------------------------------------------------------------------
  // 歌词
  // -------------------------------------------------------------------------

  bool hasLyric(String serverId, int fsId) {
    if (_base.isEmpty) return false;
    return File(_lyricPath(serverId, fsId)).existsSync();
  }

  MusicLyric? loadLyric(String serverId, int fsId) {
    if (_base.isEmpty) return null;
    final file = File(_lyricPath(serverId, fsId));
    if (!file.existsSync()) return null;
    try {
      return MusicLyric.decode(file.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLyric(String serverId, int fsId, MusicLyric lyric) async {
    if (_base.isEmpty) return;
    await _ensureDir(lyricsDirPath(serverId));
    await _atomicWrite(_lyricPath(serverId, fsId), lyric.encode());
  }

  Future<void> deleteLyric(String serverId, int fsId) async {
    if (_base.isEmpty) return;
    final file = File(_lyricPath(serverId, fsId));
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  // -------------------------------------------------------------------------
  // 封面
  // -------------------------------------------------------------------------

  String? coverPath(String serverId, String coverKey) {
    if (_base.isEmpty || coverKey.isEmpty) return null;
    final file = File(_coverPath(serverId, coverKey));
    return file.existsSync() ? file.path : null;
  }

  bool hasCover(String serverId, String coverKey) =>
      coverPath(serverId, coverKey) != null;

  Future<String?> saveCover(
    String serverId,
    String coverKey,
    Uint8List bytes,
  ) async {
    if (_base.isEmpty || coverKey.isEmpty || bytes.isEmpty) return null;
    await _ensureDir(coversDirPath(serverId));
    final path = _coverPath(serverId, coverKey);
    final tmp = File('$path.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    final file = File(path);
    try {
      if (file.existsSync()) await file.delete();
      await tmp.rename(path);
    } catch (_) {
      await file.writeAsBytes(bytes, flush: true);
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
    }
    return path;
  }

  /// 专辑封面缓存键：同一专辑共享封面；无专辑时按曲目独立。
  static String albumCoverKey(MusicTrack track) => 'a_${stableKey(track.albumKey)}';

  static String trackCoverKey(MusicTrack track) => 't_${track.id}';

  Future<void> deleteCover(String serverId, String coverKey) async {
    if (_base.isEmpty || coverKey.isEmpty) return;
    final file = File(_coverPath(serverId, coverKey));
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  // -------------------------------------------------------------------------
  // 清理
  // -------------------------------------------------------------------------

  Future<void> deleteServer(String serverId) async {
    if (_base.isEmpty) return;
    final dir = Directory(serverDirPath(serverId));
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> clearServerCaches(String serverId) async {
    if (_base.isEmpty) return;
    for (final path in [lyricsDirPath(serverId), coversDirPath(serverId), audioDirPath(serverId)]) {
      final dir = Directory(path);
      if (dir.existsSync()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }
}
