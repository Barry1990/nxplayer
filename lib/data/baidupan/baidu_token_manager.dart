import 'baidu_exceptions.dart';
import 'baidu_oauth.dart';
import 'baidu_token.dart';
import 'baidu_token_store.dart';

/// 令牌管理：按需提前刷新，并保证并发刷新只执行一次（refresh_token 单次有效）。
class BaiduTokenManager {
  final String serverId;
  final BaiduTokenStore store;
  final BaiduOAuthService oauth;

  BaiduToken? _cached;
  Future<BaiduToken>? _refreshing;

  BaiduTokenManager({
    required this.serverId,
    required this.store,
    required this.oauth,
  });

  Future<BaiduToken> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final stored = await store.read(serverId);
    if (stored == null || stored.accessToken.isEmpty) {
      throw const BaiduAuthException('百度网盘登录已失效，请重新授权');
    }
    _cached = stored;
    return stored;
  }

  Future<void> save(BaiduToken token) async {
    _cached = token;
    await store.write(serverId, token);
  }

  /// 返回可用的 access_token；临近过期自动刷新。
  Future<String> ensureValidToken({bool forceRefresh = false}) async {
    final token = await load();
    if (!forceRefresh && !token.needsRefresh) {
      return token.accessToken;
    }
    final refreshed = await _refreshSerialized(token);
    return refreshed.accessToken;
  }

  /// 令牌失效（如 errno 31045）时强制刷新并返回新 token。
  Future<String> refreshNow() async {
    final token = await load();
    final refreshed = await _refreshSerialized(token);
    return refreshed.accessToken;
  }

  Future<BaiduToken> _refreshSerialized(BaiduToken current) {
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        final fresh = await oauth.refresh(current);
        _cached = fresh;
        await store.write(serverId, fresh);
        return fresh;
      } on BaiduAuthException catch (e) {
        if (e.message.contains('重新授权')) {
          // 刷新凭证失效：清理本地令牌，提示用户重新走授权流程
          _cached = null;
          await store.delete(serverId);
        }
        rethrow;
      } finally {
        _refreshing = null;
      }
    }();
    _refreshing = future;
    return future;
  }
}
