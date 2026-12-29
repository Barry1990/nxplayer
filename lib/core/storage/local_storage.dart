import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/cloud_library.dart';
import '../../domain/models/player_settings.dart';
import '../../domain/models/server_config.dart';

class LocalStorage {
  static const _serversKey = 'nxplayer_servers';
  static const _activeServerIdKey = 'nxplayer_active_server_id';
  static const _deviceIdKey = 'nxplayer_device_id';
  static const _playerSettingsKey = 'nxplayer_player_settings';
  static const _recentSearchesKey = 'nxplayer_recent_searches';
  static const _tmdbSettingsKey = 'nxplayer_tmdb_settings';
  static const _musicSettingsKey = 'nxplayer_music_settings';

  final SharedPreferences _prefs;

  LocalStorage(this._prefs);

  static Future<LocalStorage> create() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStorage(prefs);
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

  List<ServerConfig> loadServers() {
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

  Future<void> saveServers(List<ServerConfig> servers) async {
    final encoded = jsonEncode(servers.map((e) => e.toJson()).toList());
    await _prefs.setString(_serversKey, encoded);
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

  // ---------- 百度网盘本地目录缓存与播放进度 ----------

  static String _baiduCacheKey(String serverId) =>
      'nxplayer_baidu_cache_$serverId';
  static String _baiduProgressKey(String serverId) =>
      'nxplayer_baidu_progress_$serverId';

  String? loadBaiduCacheRaw(String serverId) =>
      _prefs.getString(_baiduCacheKey(serverId));

  Future<void> saveBaiduCacheRaw(String serverId, String json) async {
    await _prefs.setString(_baiduCacheKey(serverId), json);
  }

  Future<void> clearBaiduCache(String serverId) async {
    await _prefs.remove(_baiduCacheKey(serverId));
  }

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
      'nxplayer_scrape_cache_$serverId';

  String? loadScrapeCacheRaw(String serverId) =>
      _prefs.getString(_scrapeCacheKey(serverId));

  Future<void> saveScrapeCacheRaw(String serverId, String json) async {
    await _prefs.setString(_scrapeCacheKey(serverId), json);
  }

  Future<void> clearScrapeCache(String serverId) async {
    await _prefs.remove(_scrapeCacheKey(serverId));
  }

  String? loadTmdbSettingsRaw() => _prefs.getString(_tmdbSettingsKey);

  Future<void> saveTmdbSettingsRaw(String json) async {
    await _prefs.setString(_tmdbSettingsKey, json);
  }

  // ---------- 云盘电子书目录与阅读进度 ----------

  static String _ebookCatalogKey(String serverId) =>
      'nxplayer_ebook_catalog_$serverId';
  static String _ebookProgressKey(String serverId) =>
      'nxplayer_ebook_progress_$serverId';
  static const _readerSettingsKey = 'nxplayer_reader_settings';

  String? loadEbookCatalogRaw(String serverId) =>
      _prefs.getString(_ebookCatalogKey(serverId));

  Future<void> saveEbookCatalogRaw(String serverId, String json) async {
    await _prefs.setString(_ebookCatalogKey(serverId), json);
  }

  Future<void> clearEbookCatalog(String serverId) async {
    await _prefs.remove(_ebookCatalogKey(serverId));
  }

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
