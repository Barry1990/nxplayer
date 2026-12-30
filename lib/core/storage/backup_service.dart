import 'dart:convert';

import '../../domain/models/cloud_library.dart';
import '../../domain/models/player_settings.dart';
import '../../domain/models/server_config.dart';
import 'local_storage.dart';

class BackupFormatException implements Exception {
  final String message;

  const BackupFormatException(this.message);

  @override
  String toString() => message;
}

class BackupImportSummary {
  final int serverCount;
  final int libraryCount;
  final int progressEntryCount;
  final bool settingsUpdated;

  const BackupImportSummary({
    required this.serverCount,
    required this.libraryCount,
    required this.progressEntryCount,
    required this.settingsUpdated,
  });
}

/// 本地配置备份与恢复服务（不含任何明文令牌或 API Key）。
class BackupService {
  static const String appId = 'nxplayer';
  static const int schemaVersion = 1;

  /// 导出脱敏配置 JSON（剥离 Emby accessToken 与 TMDB apiKey）。
  static String exportJson(
    LocalStorage storage, {
    String? appVersion,
  }) {
    final servers = storage.loadServers();
    final cloudLibraries = <String, dynamic>{};
    final baiduProgress = <String, dynamic>{};
    final ebookProgress = <String, dynamic>{};

    for (final s in servers) {
      final libs = storage.loadCloudLibraries(s.id);
      if (libs.isNotEmpty) {
        cloudLibraries[s.id] = libs.map((e) => e.toJson()).toList();
      }
      final bp = storage.loadBaiduProgressRaw(s.id);
      if (bp != null && bp.isNotEmpty) {
        baiduProgress[s.id] = _tryDecode(bp);
      }
      final ep = storage.loadEbookProgressRaw(s.id);
      if (ep != null && ep.isNotEmpty) {
        ebookProgress[s.id] = _tryDecode(ep);
      }
    }

    Map<String, dynamic>? safeTmdb;
    final rawTmdb = storage.loadTmdbSettingsRaw();
    if (rawTmdb != null && rawTmdb.isNotEmpty) {
      final decoded = _tryDecode(rawTmdb);
      if (decoded is Map) {
        final copy = Map<String, dynamic>.from(decoded)..remove('apiKey');
        if (copy.isNotEmpty) safeTmdb = copy;
      }
    }

    final payload = <String, dynamic>{
      'app': appId,
      'schemaVersion': schemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      if (appVersion != null && appVersion.isNotEmpty) 'appVersion': appVersion,
      'activeServerId': storage.loadActiveServerId(),
      'servers': [
        for (final s in servers) s.copyWith(accessToken: '').toJson(),
      ],
      'cloudLibraries': cloudLibraries,
      'playerSettings': storage.loadPlayerSettings().toJson(),
      if (storage.loadReaderSettingsRaw() != null)
        'readerSettings': _tryDecode(storage.loadReaderSettingsRaw()!),
      if (storage.loadMusicSettingsRaw() != null)
        'musicSettings': _tryDecode(storage.loadMusicSettingsRaw()!),
      'tmdbSettings': ?safeTmdb,
      'baiduProgress': baiduProgress,
      'ebookProgress': ebookProgress,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 导入备份 JSON，保留本机已有的 accessToken 与 TMDB apiKey。
  static Future<BackupImportSummary> importJson(
    LocalStorage storage,
    String raw,
  ) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const BackupFormatException('备份内容为空');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const BackupFormatException('备份 JSON 格式无效');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupFormatException('备份结构无效，应为 JSON 对象');
    }
    if (decoded['app'] != appId) {
      throw const BackupFormatException('不是有效的 nxplayer 备份文件');
    }
    final version = (decoded['schemaVersion'] as num?)?.toInt();
    if (version != schemaVersion) {
      throw BackupFormatException('不支持的备份版本（$version）');
    }

    // 1. 合并服务器（保留本机已有 accessToken，避免恢复后掉登录）
    final existingTokens = <String, String>{
      for (final s in storage.loadServers())
        if (s.accessToken.isNotEmpty) s.id: s.accessToken,
    };
    final serverCount = await _restoreServers(
      storage,
      decoded['servers'],
      existingTokens,
    );

    final activeId = decoded['activeServerId'] as String?;
    if (activeId != null && activeId.isNotEmpty) {
      final hasServer = storage.loadServers().any((s) => s.id == activeId);
      if (hasServer) {
        await storage.saveActiveServerId(activeId);
      }
    }

    // 2. 恢复云盘目录绑定
    var libraryCount = 0;
    final rawLibs = decoded['cloudLibraries'];
    if (rawLibs is Map) {
      for (final entry in rawLibs.entries) {
        final serverId = entry.key.toString();
        if (entry.value is! List) continue;
        final libs = (entry.value as List)
            .whereType<Map<String, dynamic>>()
            .map(CloudLibrary.fromJson)
            .toList();
        await storage.saveCloudLibraries(serverId, libs);
        libraryCount += libs.length;
      }
    }

    // 3. 恢复设置（TMDB 仅覆盖非敏感域名配置，保留本机 apiKey）
    var settingsUpdated = false;
    final playerRaw = decoded['playerSettings'];
    if (playerRaw is Map<String, dynamic>) {
      await storage.savePlayerSettings(PlayerSettings.fromJson(playerRaw));
      settingsUpdated = true;
    }
    final readerRaw = decoded['readerSettings'];
    if (readerRaw != null) {
      await storage.saveReaderSettingsRaw(jsonEncode(readerRaw));
      settingsUpdated = true;
    }
    final musicRaw = decoded['musicSettings'];
    if (musicRaw != null) {
      await storage.saveMusicSettingsRaw(jsonEncode(musicRaw));
      settingsUpdated = true;
    }
    final tmdbRaw = decoded['tmdbSettings'];
    if (tmdbRaw is Map) {
      final current = _tryDecode(storage.loadTmdbSettingsRaw() ?? '{}');
      final merged = <String, dynamic>{
        if (current is Map) ...Map<String, dynamic>.from(current),
      };
      final apiBase = tmdbRaw['apiBase'] as String?;
      final imageBase = tmdbRaw['imageBase'] as String?;
      if (apiBase != null) merged['apiBase'] = apiBase;
      if (imageBase != null) merged['imageBase'] = imageBase;
      if (merged.isNotEmpty) {
        await storage.saveTmdbSettingsRaw(jsonEncode(merged));
        settingsUpdated = true;
      }
    }

    // 4. 恢复进度
    var progressCount = 0;
    final bpRaw = decoded['baiduProgress'];
    if (bpRaw is Map) {
      for (final entry in bpRaw.entries) {
        await storage.saveBaiduProgressRaw(
          entry.key.toString(),
          jsonEncode(entry.value),
        );
        progressCount++;
      }
    }
    final epRaw = decoded['ebookProgress'];
    if (epRaw is Map) {
      for (final entry in epRaw.entries) {
        await storage.saveEbookProgressRaw(
          entry.key.toString(),
          jsonEncode(entry.value),
        );
        progressCount++;
      }
    }

    return BackupImportSummary(
      serverCount: serverCount,
      libraryCount: libraryCount,
      progressEntryCount: progressCount,
      settingsUpdated: settingsUpdated,
    );
  }

  static Future<int> _restoreServers(
    LocalStorage storage,
    dynamic rawServers,
    Map<String, String> existingTokens,
  ) async {
    if (rawServers is! List) return 0;
    final existing = {for (final s in storage.loadServers()) s.id: s};
    final incoming = rawServers
        .whereType<Map<String, dynamic>>()
        .map(ServerConfig.fromJson)
        .where((s) => s.id.isNotEmpty)
        .toList();
    if (incoming.isEmpty) return 0;

    for (final s in incoming) {
      final keptToken = existingTokens[s.id] ?? '';
      existing[s.id] = s.copyWith(accessToken: keptToken);
    }
    await storage.saveServers(existing.values.toList());
    return incoming.length;
  }

  static dynamic _tryDecode(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }
}
