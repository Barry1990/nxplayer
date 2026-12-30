import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/app_logger.dart';

/// 敏感凭据抽象接口（便于生产使用系统安全存储、单元测试注入内存实现）。
abstract class SecretsStore {
  Future<String?> readServerToken(String serverId);
  Future<bool> writeServerToken(String serverId, String token);
  Future<void> deleteServerToken(String serverId);

  Future<String?> readTmdbApiKey();
  Future<bool> writeTmdbApiKey(String apiKey);
  Future<void> deleteTmdbApiKey();
}

/// 基于 [FlutterSecureStorage] 的凭据存储（Android Keystore / iOS Keychain）。
class SecureSecretsStore implements SecretsStore {
  static const _serverTokenPrefix = 'nxplayer_server_token_';
  static const _tmdbApiKeyName = 'nxplayer_tmdb_api_key';

  final FlutterSecureStorage _storage;

  SecureSecretsStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  String _serverKey(String serverId) => '$_serverTokenPrefix$serverId';

  @override
  Future<String?> readServerToken(String serverId) async {
    try {
      return await _storage.read(key: _serverKey(serverId));
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '读取服务器令牌失败', e);
      return null;
    }
  }

  @override
  Future<bool> writeServerToken(String serverId, String token) async {
    try {
      await _storage.write(key: _serverKey(serverId), value: token);
      return true;
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '写入服务器令牌失败', e);
      return false;
    }
  }

  @override
  Future<void> deleteServerToken(String serverId) async {
    try {
      await _storage.delete(key: _serverKey(serverId));
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '删除服务器令牌失败', e);
    }
  }

  @override
  Future<String?> readTmdbApiKey() async {
    try {
      return await _storage.read(key: _tmdbApiKeyName);
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '读取 TMDB Key 失败', e);
      return null;
    }
  }

  @override
  Future<bool> writeTmdbApiKey(String apiKey) async {
    try {
      await _storage.write(key: _tmdbApiKeyName, value: apiKey);
      return true;
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '写入 TMDB Key 失败', e);
      return false;
    }
  }

  @override
  Future<void> deleteTmdbApiKey() async {
    try {
      await _storage.delete(key: _tmdbApiKeyName);
    } catch (e) {
      AppLogger.w('SecureSecretsStore', '删除 TMDB Key 失败', e);
    }
  }
}
