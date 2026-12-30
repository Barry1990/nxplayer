import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/cloud_library.dart';
import '../../domain/models/player_settings.dart';
import '../../domain/models/server_config.dart';
import '../utils/app_logger.dart';
import 'local_index_store.dart';
import 'secure_secrets_store.dart';

class LocalStorage {
  static const _serversKey = 'nxplayer_servers';
  static const _activeServerIdKey = 'nxplayer_active_server_id';
  static const _deviceIdKey = 'nxplayer_device_id';
  static const _playerSettingsKey = 'nxplayer_player_settings';
  static const _recentSearchesKey = 'nxplayer_recent_searches';
  static const _tmdbSettingsKey = 'nxplayer_tmdb_settings';
  static const _musicSettingsKey = 'nxplayer_music_settings';

  static const _baiduCachePrefix = 'nxplayer_baidu_cache_';
  static const _scrapeCachePrefix = 'nxplayer_scrape_cache_';
  static const _ebookCatalogPrefix = 'nxplayer_ebook_catalog_';

  final SharedPreferences _prefs;
  final SecretsStore? _secretsStore;
  final LocalIndexStore? _indexStore;

  final Map<String, String> _serverTokens = {};
  String? _tmdbApiKey;

  LocalStorage(
    this._prefs, {
    this._secretsStore,
    this._indexStore,
  });

  static Future<LocalStorage> create({
    SecretsStore? secretsStore,
    LocalIndexStore? indexStore,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorage(
      prefs,
      secretsStore: secretsStore,
      indexStore: indexStore,
    );
    await storage.migrateLegacyData();
    return storage;
  }

  /// 将旧版本保存在 SharedPreferences 中的明文凭据与大体积索引迁出。
  Future<void> migrateLegacyData() async {
    await _migrateSecrets();
    await _migrateIndexes();
  }

  Future<void> _migrateSecrets() async {
    final store = _secretsStore;
    if (store == null) return;

    // 1. 预读并迁移服务器 accessToken（Emby 等非百度源）
    final servers = _readRawServers();
    var serversDirty = false;
    final sanitized = <Map<String, dynamic>>[];
    for (final server in servers) {
      var token = server.accessToken;
      if (token.isNotEmpty) {
        final ok = await store.writeServerToken(server.id, token);
        if (ok) {
          _serverTokens[server.id] = token;
          serversDirty = true;
          sanitized.add(server.copyWith(accessToken: '').toJson());
          continue;
        }
      } else {
        final saved = await store.readServerToken(server.id);
        if (saved != null && saved.isNotEmpty) {
          _serverTokens[server.id] = saved;
        }
      }
      sanitized.add(server.toJson());
    }
    if (serversDirty) {
      await _prefs.setString(_serversKey, jsonEncode(sanitized));
      AppLogger.i('LocalStorage', '已将服务器令牌迁移至安全存储');
    }

    // 2. 预读并迁移 TMDB API Key
    final rawTmdb = _prefs.getString(_tmdbSettingsKey);
    if (rawTmdb != null && rawTmdb.isNotEmpty) {
      try {
        final map = Map<String, dynamic>.from(jsonDecode(rawTmdb) as Map);
        final apiKey = (map['apiKey'] as String? ?? '').trim();
        if (apiKey.isNotEmpty) {
          final ok = await store.writeTmdbApiKey(apiKey);
          if (ok) {
            _tmdbApiKey = apiKey;
            map.remove('apiKey');
            if (map.isEmpty) {
              await _prefs.remove(_tmdbSettingsKey);
            } else {
              await _prefs.setString(_tmdbSettingsKey, jsonEncode(map));
            }
            AppLogger.i('LocalStorage', '已将 TMDB Key 迁移至安全存储');
          }
          return;
        }
      } catch (e) {
        AppLogger.w('LocalStorage', '解析旧 TMDB 设置失败，跳过迁移', e);
      }
    }
    final savedKey = await store.readTmdbApiKey();
    if (savedKey != null && savedKey.isNotEmpty) {
      _tmdbApiKey = savedKey;
    }
  }

  Future<void> _migrateIndexes() async {
    final indexStore = _indexStore;
    if (indexStore == null) return;
    await indexStore.ensureLoaded();

    final legacyKeys = _prefs.getKeys().where(
          (k) =>
              k.startsWith(_baiduCachePrefix) ||
              k.startsWith(_scrapeCachePrefix) ||
              k.startsWith(_ebookCatalogPrefix),
        );
    var migrated = 0;
    for (final key in legacyKeys.toList()) {
      final raw = _prefs.getString(key);
      if (raw == null || raw.isEmpty) {
        await _prefs.remove(key);
        continue;
      }
      final ok = await indexStore.write(key, raw);
      if (ok) {
        await _prefs.remove(key);
        migrated++;
      }
    }
    if (migrated > 0) {
      AppLogger.i('LocalStorage', '已将 $migrated 项大体积索引迁出 SharedPreferences');
    }
  }

  String getOrCreateDeviceId() {
    final existing = _prefs.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final id = const Uuid().v4();
    _prefs.setString(_deviceIdKey, id);
    return id;
  }

  List<ServerConfig> _readRawServers() {
    final raw = _prefs.getString(_serversKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(ServerConfig.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<ServerConfig> loadServers() {
    final servers = _readRawServers();
    if (_secretsStore == null) return servers;
    return [
      for (final server in servers)
        if (server.accessToken.isEmpty &&
            (_serverTokens[server.id]?.isNotEmpty ?? false))
          server.copyWith(accessToken: _serverTokens[server.id]!)
        else
          server,
    ];
  }

  Future<void> saveServers(List<ServerConfig> servers) async {
    final store = _secretsStore;
    if (store == null) {
      final encoded = jsonEncode(servers.map((e) => e.toJson()).toList());
      await _prefs.setString(_serversKey, encoded);
      return;
    }

    final activeIds = {for (final s in servers) s.id};
    for (final oldId in _serverTokens.keys.toList()) {
      if (!activeIds.contains(oldId)) {
        _serverTokens.remove(oldId);
        await store.deleteServerToken(oldId);
      }
    }

    final payload = <Map<String, dynamic>>[];
    for (final server in servers) {
      if (server.accessToken.isNotEmpty) {
        final ok = await store.writeServerToken(server.id, server.accessToken);
        _serverTokens[server.id] = server.accessToken;
        payload.add(
          ok ? server.copyWith(accessToken: '').toJson() : server.toJson(),
        );
      } else {
        if (server.type != ServerType.baiduPan) {
          _serverTokens.remove(server.id);
          await store.deleteServerToken(server.id);
        }
        payload.add(server.toJson());
      }
    }
    await _prefs.setString(_serversKey, jsonEncode(payload));
  }

  String? loadActiveServerId() => _prefs.getString(_activeServerIdKey);

  Future<void> saveActiveServerId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs.remove(_activeServerIdKey);
    } else {
      await _prefs.setString(_activeServerIdKey, id);
    }
  }

  PlayerSettings loadPlayerSettings() {
    final raw = _prefs.getString(_playerSettingsKey);
    if (raw == null || raw.isEmpty) return const PlayerSettings();
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return PlayerSettings.fromJson(map);
    } catch (_) {
      return const PlayerSettings();
    }
  }

  Future<void> savePlayerSettings(PlayerSettings settings) async {
    await _prefs.setString(_playerSettingsKey, jsonEncode(settings.toJson()));
  }

  List<String> loadRecentSearches() {
    return _prefs.getStringList(_recentSearchesKey) ?? const [];
  }

  Future<void> saveRecentSearches(List<String> queries) async {
    await _prefs.setStringList(_recentSearchesKey, queries);
  }

  // ---------- 云盘媒体库目录配置 ----------

  static String _cloudLibrariesKey(String serverId) =>
      'nxplayer_cloud_libraries_$serverId';

  List<CloudLibrary> loadCloudLibraries(String serverId) {
    final raw = _prefs.getString(_cloudLibrariesKey(serverId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return normalizeCloudLibraries(
        decoded
            .whereType<Map<String, dynamic>>()
            .map(CloudLibrary.fromJson),
      );
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCloudLibraries(
    String serverId,
    List<CloudLibrary> libraries,
  ) async {
    final normalized = normalizeCloudLibraries(libraries);
    final encoded = jsonEncode(normalized.map((e) => e.toJson()).toList());
    await _prefs.setString(_cloudLibrariesKey(serverId), encoded);
  }

  Future<void> clearCloudLibraries(String serverId) async {
    await _prefs.remove(_cloudLibrariesKey(serverId));
  }

  // ---------- 索引文件读写辅助（无 indexStore 时回退 SharedPreferences） ----------

  String? _loadIndexRaw(String key) {
    final indexStore = _indexStore;
    if (indexStore != null) {
      final cached = indexStore.readSync(key);
      if (cached != null) return cached;
    }
    return _prefs.getString(key);
  }

  Future<void> _saveIndexRaw(String key, String json) async {
    final indexStore = _indexStore;
    if (indexStore != null) {
      final ok = await indexStore.write(key, json);
      if (ok) {
        await _prefs.remove(key);
        return;
      }
    }
    await _prefs.setString(key, json);
  }

  Future<void> _clearIndexRaw(String key) async {
    await _indexStore?.remove(key);
    await _prefs.remove(key);
  }

  // ---------- 百度网盘本地目录缓存与播放进度 ----------

  static String _baiduCacheKey(String serverId) => '$_baiduCachePrefix$serverId';
  static String _baiduProgressKey(String serverId) =>
      'nxplayer_baidu_progress_$serverId';

  String? loadBaiduCacheRaw(String serverId) =>
      _loadIndexRaw(_baiduCacheKey(serverId));

  Future<void> saveBaiduCacheRaw(String serverId, String json) =>
      _saveIndexRaw(_baiduCacheKey(serverId), json);

  Future<void> clearBaiduCache(String serverId) =>
      _clearIndexRaw(_baiduCacheKey(serverId));

  String? loadBaiduProgressRaw(String serverId) =>
      _prefs.getString(_baiduProgressKey(serverId));

  Future<void> saveBaiduProgressRaw(String serverId, String json) async {
    await _prefs.setString(_baiduProgressKey(serverId), json);
  }

  Future<void> clearBaiduProgress(String serverId) async {
    await _prefs.remove(_baiduProgressKey(serverId));
  }

  // ---------- 刮削缓存与 TMDB 设置 ----------

  static String _scrapeCacheKey(String serverId) =>
      '$_scrapeCachePrefix$serverId';

  String? loadScrapeCacheRaw(String serverId) =>
      _loadIndexRaw(_scrapeCacheKey(serverId));

  Future<void> saveScrapeCacheRaw(String serverId, String json) =>
      _saveIndexRaw(_scrapeCacheKey(serverId), json);

  Future<void> clearScrapeCache(String serverId) =>
      _clearIndexRaw(_scrapeCacheKey(serverId));

  String? loadTmdbSettingsRaw() {
    final raw = _prefs.getString(_tmdbSettingsKey);
    if (_secretsStore == null) return raw;
    final key = _tmdbApiKey?.trim() ?? '';
    if (raw == null || raw.isEmpty) {
      if (key.isEmpty) return null;
      return jsonEncode({'apiKey': key});
    }
    try {
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (key.isNotEmpty) {
        map['apiKey'] = key;
      }
      return jsonEncode(map);
    } catch (_) {
      return raw;
    }
  }

  Future<void> saveTmdbSettingsRaw(String json) async {
    final store = _secretsStore;
    if (store == null) {
      await _prefs.setString(_tmdbSettingsKey, json);
      return;
    }
    try {
      final map = Map<String, dynamic>.from(jsonDecode(json) as Map);
      final apiKey = (map['apiKey'] as String? ?? '').trim();
      if (apiKey.isNotEmpty) {
        final ok = await store.writeTmdbApiKey(apiKey);
        _tmdbApiKey = apiKey;
        if (ok) map.remove('apiKey');
      } else {
        _tmdbApiKey = null;
        await store.deleteTmdbApiKey();
        map.remove('apiKey');
      }
      if (map.isEmpty) {
        await _prefs.remove(_tmdbSettingsKey);
      } else {
        await _prefs.setString(_tmdbSettingsKey, jsonEncode(map));
      }
    } catch (_) {
      await _prefs.setString(_tmdbSettingsKey, json);
    }
  }

  // ---------- 云盘电子书目录与阅读进度 ----------

  static String _ebookCatalogKey(String serverId) =>
      '$_ebookCatalogPrefix$serverId';
  static String _ebookProgressKey(String serverId) =>
      'nxplayer_ebook_progress_$serverId';
  static const _readerSettingsKey = 'nxplayer_reader_settings';

  String? loadEbookCatalogRaw(String serverId) =>
      _loadIndexRaw(_ebookCatalogKey(serverId));

  Future<void> saveEbookCatalogRaw(String serverId, String json) =>
      _saveIndexRaw(_ebookCatalogKey(serverId), json);

  Future<void> clearEbookCatalog(String serverId) =>
      _clearIndexRaw(_ebookCatalogKey(serverId));

  String? loadEbookProgressRaw(String serverId) =>
      _prefs.getString(_ebookProgressKey(serverId));

  Future<void> saveEbookProgressRaw(String serverId, String json) async {
    await _prefs.setString(_ebookProgressKey(serverId), json);
  }

  Future<void> clearEbookProgress(String serverId) async {
    await _prefs.remove(_ebookProgressKey(serverId));
  }

  dynamic decodeRaw(String raw) => jsonDecode(raw);

  String encodeRaw(Object? value) => jsonEncode(value);

  String? loadMusicSettingsRaw() => _prefs.getString(_musicSettingsKey);

  Future<void> saveMusicSettingsRaw(String json) async {
    await _prefs.setString(_musicSettingsKey, json);
  }

  String? loadReaderSettingsRaw() => _prefs.getString(_readerSettingsKey);

  Future<void> saveReaderSettingsRaw(String json) async {
    await _prefs.setString(_readerSettingsKey, json);
  }
}
