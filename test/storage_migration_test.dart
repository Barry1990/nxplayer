import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_index_store.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/core/storage/secure_secrets_store.dart';
import 'package:nxplayer/domain/models/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecretsStore implements SecretsStore {
  final Map<String, String> serverTokens = {};
  String? tmdbApiKey;

  @override
  Future<void> deleteServerToken(String serverId) async =>
      serverTokens.remove(serverId);

  @override
  Future<void> deleteTmdbApiKey() async => tmdbApiKey = null;

  @override
  Future<String?> readServerToken(String serverId) async =>
      serverTokens[serverId];

  @override
  Future<String?> readTmdbApiKey() async => tmdbApiKey;

  @override
  Future<bool> writeServerToken(String serverId, String token) async {
    serverTokens[serverId] = token;
    return true;
  }

  @override
  Future<bool> writeTmdbApiKey(String apiKey) async {
    tmdbApiKey = apiKey;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('旧明文服务器 Token 与 TMDB Key 自动迁入安全存储并从 SharedPreferences 擦除', () async {
    final legacyServer = ServerConfig(
      id: 'emby_1',
      name: 'Home Emby',
      type: ServerType.emby,
      url: 'http://192.168.1.10:8096',
      username: 'admin',
      userId: 'u1',
      accessToken: 'emby_secret_token',
      createdAt: DateTime(2026, 1, 1),
    );
    SharedPreferences.setMockInitialValues({
      'nxplayer_servers': jsonEncode([legacyServer.toJson()]),
      'nxplayer_tmdb_settings': jsonEncode({
        'apiKey': 'tmdb_secret_key',
        'apiBase': 'https://custom.tmdb.example',
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final secrets = _MemorySecretsStore();
    final storage = LocalStorage(prefs, secretsStore: secrets);
    await storage.migrateLegacyData();

    // SharedPreferences 中不再留明文
    expect(prefs.getString('nxplayer_servers'), isNot(contains('emby_secret_token')));
    expect(prefs.getString('nxplayer_tmdb_settings'), isNot(contains('tmdb_secret_key')));
    expect(secrets.serverTokens['emby_1'], 'emby_secret_token');
    expect(secrets.tmdbApiKey, 'tmdb_secret_key');

    // 同步读取仍完整还原
    final loaded = storage.loadServers();
    expect(loaded.single.accessToken, 'emby_secret_token');
    final tmdb = jsonDecode(storage.loadTmdbSettingsRaw()!) as Map<String, dynamic>;
    expect(tmdb['apiKey'], 'tmdb_secret_key');
    expect(tmdb['apiBase'], 'https://custom.tmdb.example');
  });

  test('旧大体积索引自动迁出 SharedPreferences 到独立文件', () async {
    final tempDir = await Directory.systemTemp.createTemp('nxplayer_idx_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'nxplayer_baidu_cache_b1': '{"videos":[1,2]}',
      'nxplayer_scrape_cache_b1': '{"entries":{}}',
      'nxplayer_ebook_catalog_b1': '{"books":[]}',
    });
    final prefs = await SharedPreferences.getInstance();
    final indexStore = LocalIndexStore(tempDir);
    final storage = LocalStorage(prefs, indexStore: indexStore);
    await storage.migrateLegacyData();

    // SharedPreferences 已清空旧键
    expect(prefs.getString('nxplayer_baidu_cache_b1'), isNull);
    expect(prefs.getString('nxplayer_scrape_cache_b1'), isNull);
    expect(prefs.getString('nxplayer_ebook_catalog_b1'), isNull);

    // 独立文件存在且可读取
    expect(storage.loadBaiduCacheRaw('b1'), '{"videos":[1,2]}');
    expect(storage.loadScrapeCacheRaw('b1'), '{"entries":{}}');
    expect(storage.loadEbookCatalogRaw('b1'), '{"books":[]}');

    // clear 同步清理文件与缓存
    await storage.clearBaiduCache('b1');
    expect(storage.loadBaiduCacheRaw('b1'), isNull);
  });
}
