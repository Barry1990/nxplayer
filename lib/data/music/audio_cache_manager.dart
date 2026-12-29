import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'music_catalog_store.dart';

/// 单曲缓存状态：`downloadedBytes` 为从 0 开始的连续前缀长度。
class AudioCacheEntry {
  final String trackId;
  final String format;
  final int size;
  final int downloadedBytes;
  final bool complete;
  final int lastAccessAtMs;

  const AudioCacheEntry({
    required this.trackId,
    required this.format,
    required this.size,
    required this.downloadedBytes,
    required this.complete,
    required this.lastAccessAtMs,
  });

  double get progress {
    if (complete) return 1;
    if (size <= 0) return 0;
    return (downloadedBytes / size).clamp(0.0, 1.0);
  }

  AudioCacheEntry copyWith({
    String? format,
    int? size,
    int? downloadedBytes,
    bool? complete,
    int? lastAccessAtMs,
  }) {
    return AudioCacheEntry(
      trackId: trackId,
      format: format ?? this.format,
      size: size ?? this.size,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      complete: complete ?? this.complete,
      lastAccessAtMs: lastAccessAtMs ?? this.lastAccessAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'format': format,
    'size': size,
    'downloadedBytes': downloadedBytes,
    'complete': complete,
    'lastAccessAtMs': lastAccessAtMs,
  };

  factory AudioCacheEntry.fromJson(String trackId, Map<String, dynamic> json) {
    return AudioCacheEntry(
      trackId: trackId,
      format: (json['format'] as String? ?? 'mp3').toLowerCase(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      downloadedBytes: (json['downloadedBytes'] as num?)?.toInt() ?? 0,
      complete: json['complete'] == true,
      lastAccessAtMs: (json['lastAccessAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 音频边听边缓存：按服务器分目录，只缓存从 0 开始的连续前缀，支持 LRU 淘汰。
class AudioCacheManager {
  final String serverId;
  final MusicCatalogStore store;
  final Map<String, AudioCacheEntry> _entries = {};
  bool _loaded = false;
  Future<void>? _loading;
  Timer? _saveTimer;
  int _totalBytes = 0;
  bool _dirty = false;

  AudioCacheManager({required this.serverId, required this.store});

  String get audioDirPath => store.audioDirPath(serverId);

  String get _indexPath => '$audioDirPath${Platform.pathSeparator}cache_index.json';

  static String _sanitize(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  File fileFor(String trackId, String format) {
    final ext = format.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final name = '${_sanitize(trackId)}.${ext.isEmpty ? 'audio' : ext}';
    return File('$audioDirPath${Platform.pathSeparator}$name');
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loading ??= _load();
    await _loading;
  }

  Future<void> _load() async {
    _loaded = true;
    if (audioDirPath.isEmpty) return;
    final indexFile = File(_indexPath);
    if (!indexFile.existsSync()) return;
    try {
      final decoded = jsonDecode(indexFile.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return;
      final rawEntries = decoded['entries'];
      if (rawEntries is! Map<String, dynamic>) return;
      rawEntries.forEach((trackId, value) {
        if (value is! Map<String, dynamic>) return;
        final entry = AudioCacheEntry.fromJson(trackId, value);
        final file = fileFor(entry.trackId, entry.format);
        if (!file.existsSync()) return;
        final len = file.lengthSync();
        final downloaded = entry.size > 0 ? math.min(len, entry.size) : len;
        if (downloaded <= 0) return;
        final complete = entry.size > 0 && downloaded >= entry.size;
        _entries[trackId] = entry.copyWith(
          downloadedBytes: downloaded,
          complete: complete,
        );
        _totalBytes += len;
      });
    } catch (_) {
      _entries.clear();
      _totalBytes = 0;
    }
  }

  void _scheduleSave({bool immediate = false}) {
    _dirty = true;
    if (immediate) {
      _saveTimer?.cancel();
      _saveTimer = null;
      unawaited(_writeIndex());
      return;
    }
    _saveTimer ??= Timer(const Duration(milliseconds: 1200), () {
      _saveTimer = null;
      unawaited(_writeIndex());
    });
  }

  Future<void> _writeIndex() async {
    if (!_dirty || audioDirPath.isEmpty) return;
    _dirty = false;
    try {
      final dir = Directory(audioDirPath);
      if (!dir.existsSync()) await dir.create(recursive: true);
      final payload = jsonEncode({
        'version': 1,
        'entries': {
          for (final e in _entries.entries) e.key: e.value.toJson(),
        },
      });
      await File(_indexPath).writeAsString(payload, flush: true);
    } catch (_) {
      // 索引写入失败不影响播放
    }
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _dirty = true;
    await _writeIndex();
  }

  AudioCacheEntry? entry(String trackId) => _entries[trackId];

  bool isComplete(String trackId) => _entries[trackId]?.complete ?? false;

  /// 已完整缓存的音频文件（未完成或文件缺失返回 null）。
  Future<File?> completeFile(String trackId) async {
    await ensureLoaded();
    final entry = _entries[trackId];
    if (entry == null || !entry.complete || entry.size <= 0) return null;
    final file = fileFor(entry.trackId, entry.format);
    if (!file.existsSync()) return null;
    try {
      if (file.lengthSync() < entry.size) return null;
    } catch (_) {
      return null;
    }
    return file;
  }

  /// 记录最近访问时间（LRU 依据）。
  Future<void> markAccess(String trackId) async {
    await ensureLoaded();
    final existing = _entries[trackId];
    if (existing == null) return;
    _entries[trackId] = existing.copyWith(
      lastAccessAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _scheduleSave();
  }

  Future<int> totalBytes() async {
    await ensureLoaded();
    return _totalBytes;
  }

  Future<List<AudioCacheEntry>> allEntries() async {
    await ensureLoaded();
    return _entries.values.toList();
  }

  /// 播放前准备：校正已缓存前缀（以磁盘文件长度为准）并记录访问时间。
  Future<int> prepareForPlayback(
    String trackId,
    String format,
    int size,
  ) async {
    await ensureLoaded();
    final ext = format.toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = _entries[trackId];
    final file = fileFor(trackId, ext);
    final exists = file.existsSync();
    final len = exists ? file.lengthSync() : 0;
    final downloaded = size > 0 ? math.min(len, size) : len;
    if (existing == null) {
      if (downloaded <= 0) {
        // 尚无缓存，仅记录访问，等待首次追加时创建
        _entries[trackId] = AudioCacheEntry(
          trackId: trackId,
          format: ext,
          size: size,
          downloadedBytes: 0,
          complete: false,
          lastAccessAtMs: now,
        );
      } else {
        _entries[trackId] = AudioCacheEntry(
          trackId: trackId,
          format: ext,
          size: size,
          downloadedBytes: downloaded,
          complete: size > 0 && downloaded >= size,
          lastAccessAtMs: now,
        );
        _totalBytes += len;
      }
      _scheduleSave();
      return downloaded;
    }
    if (existing.format != ext && exists) {
      // 格式变更（罕见）：重置缓存
      try {
        await file.delete();
      } catch (_) {}
      _totalBytes = math.max(0, _totalBytes - len);
      final reset = existing.copyWith(
        format: ext,
        size: size,
        downloadedBytes: 0,
        complete: false,
        lastAccessAtMs: now,
      );
      _entries[trackId] = reset;
      _scheduleSave();
      return 0;
    }
    final updated = existing.copyWith(
      size: size,
      downloadedBytes: downloaded,
      complete: size > 0 && downloaded >= size,
      lastAccessAtMs: now,
    );
    _entries[trackId] = updated;
    return downloaded;
  }

  Future<File> ensureFile(String trackId, String format) async {
    await ensureLoaded();
    final dir = Directory(audioDirPath);
    if (!dir.existsSync()) await dir.create(recursive: true);
    final file = fileFor(trackId, format);
    if (!file.existsSync()) {
      await file.create();
    }
    return file;
  }

  /// 流式写入时更新前缀进度（内存即时更新，索引节流落盘）。
  Future<void> recordProgress({
    required String trackId,
    required String format,
    required int size,
    required int downloadedBytes,
    bool forceSave = false,
  }) async {
    await ensureLoaded();
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = _entries[trackId];
    final clamped = size > 0 ? math.min(downloadedBytes, size) : downloadedBytes;
    final complete = size > 0 && clamped >= size;
    if (existing == null) {
      _entries[trackId] = AudioCacheEntry(
        trackId: trackId,
        format: format.toLowerCase(),
        size: size,
        downloadedBytes: clamped,
        complete: complete,
        lastAccessAtMs: now,
      );
    } else {
      final delta = clamped - existing.downloadedBytes;
      if (delta != 0) _totalBytes = math.max(0, _totalBytes + delta);
      _entries[trackId] = existing.copyWith(
        format: format.toLowerCase(),
        size: size,
        downloadedBytes: clamped,
        complete: complete,
        lastAccessAtMs: now,
      );
    }
    _scheduleSave(immediate: complete || forceSave);
  }

  /// 删除单曲缓存。
  Future<void> deleteTrack(String trackId) async {
    await ensureLoaded();
    await _deleteEntry(trackId);
    _scheduleSave();
  }

  Future<void> _deleteEntry(String trackId) async {
    final entry = _entries.remove(trackId);
    if (entry == null) return;
    final file = fileFor(entry.trackId, entry.format);
    var len = 0;
    try {
      if (file.existsSync()) {
        len = file.lengthSync();
        await file.delete();
      }
    } catch (_) {}
    _totalBytes = math.max(0, _totalBytes - len);
  }

  /// 超出上限时按最近访问时间淘汰（跳过受保护曲目）。
  Future<void> evictIfNeeded({
    required int maxBytes,
    Set<String> protectedIds = const {},
  }) async {
    await ensureLoaded();
    if (maxBytes <= 0 || _totalBytes <= maxBytes) return;
    final candidates = _entries.values
        .where((e) => !protectedIds.contains(e.trackId))
        .toList()
      ..sort((a, b) => a.lastAccessAtMs.compareTo(b.lastAccessAtMs));
    for (final entry in candidates) {
      if (_totalBytes <= maxBytes) break;
      await _deleteEntry(entry.trackId);
    }
    _scheduleSave(immediate: true);
  }

  /// 清空该服务器全部音频缓存。
  Future<void> clear() async {
    await ensureLoaded();
    _entries.clear();
    _totalBytes = 0;
    final dir = Directory(audioDirPath);
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    _dirty = true;
    await flush();
  }
}
