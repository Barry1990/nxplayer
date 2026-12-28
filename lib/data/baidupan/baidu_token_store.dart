import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'baidu_token.dart';

/// 百度网盘令牌存储：按服务器 ID 隔离，存放于系统安全存储（Android Keystore / Keychain）。
class BaiduTokenStore {
  static const _keyPrefix = 'nxplayer_baidu_token_';

  final FlutterSecureStorage _storage;

  BaiduTokenStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  String _key(String serverId) => '$_keyPrefix$serverId';

  Future<BaiduToken?> read(String serverId) async {
    final raw = await _storage.read(key: _key(serverId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return BaiduToken.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String serverId, BaiduToken token) async {
    await _storage.write(
      key: _key(serverId),
      value: jsonEncode(token.toJson()),
    );
  }

  Future<void> delete(String serverId) async {
    await _storage.delete(key: _key(serverId));
  }
}
