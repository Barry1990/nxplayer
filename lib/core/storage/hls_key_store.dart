import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/app_logger.dart';

/// HLS AES-128 解密密钥管理（16 字节）。
///
/// 读取优先级：系统安全存储（运行时导入/粘贴） > 编译期 `--dart-define=HLS_KEY_HEX=...`。
/// 严禁在任何日志或错误文案中打印密钥明文。
class HlsKeyStore {
  static const String _storageKey = 'nxplayer_hls_key_hex';
  static const String _envHex = String.fromEnvironment('HLS_KEY_HEX');

  final FlutterSecureStorage _storage;
  Uint8List? _overrideBytes;
  bool _loaded = false;

  HlsKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  /// 解析并校验 16 字节 AES-128 Hex 密钥（允许空白、冒号、`0x` 前缀）。
  static Uint8List? parseHexKey(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('0x') || cleaned.startsWith('0X')) {
      cleaned = cleaned.substring(2);
    }
    cleaned = cleaned.replaceAll(RegExp(r'[\s:\-]'), '');
    if (cleaned.length != 32) return null;
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(cleaned)) return null;
    final out = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// 是否从编译期 `--dart-define=HLS_KEY_HEX` 注入了合法密钥。
  static bool get hasEnvKey => parseHexKey(_envHex) != null;

  /// 当前生效的 16 字节密钥（运行时覆盖优先于编译期注入）。
  Uint8List? get activeKeyBytes => _overrideBytes ?? parseHexKey(_envHex);

  bool get isConfigured => activeKeyBytes != null;

  /// 启动或首次读取前加载安全存储中的密钥覆盖值。
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw != null && raw.isNotEmpty) {
        _overrideBytes = parseHexKey(raw);
      }
    } catch (e) {
      AppLogger.w('HlsKeyStore', '读取本地 HLS 密钥失败', e);
    }
  }

  /// 校验并保存 32 位 Hex 密钥到安全存储。
  Future<bool> saveHex(String rawHex) async {
    final parsed = parseHexKey(rawHex);
    if (parsed == null) return false;
    final normalized = rawHex
        .trim()
        .replaceFirst(RegExp(r'^0[xX]'), '')
        .replaceAll(RegExp(r'[\s:\-]'), '')
        .toLowerCase();
    _overrideBytes = parsed;
    _loaded = true;
    try {
      await _storage.write(key: _storageKey, value: normalized);
      return true;
    } catch (e) {
      AppLogger.w('HlsKeyStore', '保存 HLS 密钥到安全存储失败', e);
      return false;
    }
  }

  /// 清除运行时保存的密钥（若存在编译期注入，将回退到编译期密钥）。
  Future<void> clear() async {
    _overrideBytes = null;
    _loaded = true;
    try {
      await _storage.delete(key: _storageKey);
    } catch (e) {
      AppLogger.w('HlsKeyStore', '清除 HLS 密钥失败', e);
    }
  }
}
