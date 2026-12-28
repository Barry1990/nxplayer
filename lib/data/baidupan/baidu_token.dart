/// 百度网盘 OAuth 令牌模型（持久化在 flutter_secure_storage 中）。
class BaiduToken {
  final String accessToken;
  final String refreshToken;

  /// 过期时间（UTC 秒级时间戳）
  final int expiresAt;
  final String scope;
  final List<String> authorizedPaths;
  final String redirectUri;

  const BaiduToken({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.scope,
    required this.authorizedPaths,
    required this.redirectUri,
  });

  int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  int get remainingSeconds => expiresAt - _nowSeconds;

  /// 距离过期不足 5 分钟时提前刷新
  bool get needsRefresh => remainingSeconds <= 300;

  bool get isExpired => remainingSeconds <= 0;

  factory BaiduToken.fromApi(
    Map<String, dynamic> data, {
    String? fallbackRedirectUri,
    BaiduToken? previous,
  }) {
    final nowSeconds =
        (data['server_time'] as num?)?.toInt() ?? (_nowMs ~/ 1000);
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 30 * 24 * 3600;
    final pathsRaw = data['authorized_paths'];
    final paths = pathsRaw is List
        ? pathsRaw.whereType<String>().toList()
        : previous?.authorizedPaths ?? const <String>[];
    return BaiduToken(
      accessToken: data['access_token'] as String? ?? '',
      refreshToken: data['refresh_token'] as String? ?? '',
      expiresAt: nowSeconds + expiresIn,
      scope: data['scope'] as String? ?? previous?.scope ?? '',
      authorizedPaths: paths,
      redirectUri: (data['redirect_uri'] as String?) ??
          previous?.redirectUri ??
          fallbackRedirectUri ??
          '',
    );
  }

  static int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() {
    return {
      'access_token': accessToken,
      'refresh_token': refreshToken,
      'expires_at': expiresAt,
      'scope': scope,
      'authorized_paths': authorizedPaths,
      'redirect_uri': redirectUri,
    };
  }

  factory BaiduToken.fromJson(Map<String, dynamic> json) {
    return BaiduToken(
      accessToken: json['access_token'] as String? ?? '',
      refreshToken: json['refresh_token'] as String? ?? '',
      expiresAt: (json['expires_at'] as num?)?.toInt() ?? 0,
      scope: json['scope'] as String? ?? '',
      authorizedPaths: (json['authorized_paths'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      redirectUri: json['redirect_uri'] as String? ?? '',
    );
  }
}
