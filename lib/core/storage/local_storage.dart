import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/player_settings.dart';
import '../../domain/models/server_config.dart';

class LocalStorage {
  static const _serversKey = 'nxplayer_servers';
  static const _activeServerIdKey = 'nxplayer_active_server_id';
  static const _deviceIdKey = 'nxplayer_device_id';
  static const _playerSettingsKey = 'nxplayer_player_settings';
  static const _recentSearchesKey = 'nxplayer_recent_searches';
  static const _tmdbSettingsKey = 'nxplayer_tmdb_settings';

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
}
