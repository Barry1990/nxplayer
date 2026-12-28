/// 百度网盘 OAuth 应用配置。
///
/// 凭证不入库、不打印，构建时通过 `--dart-define` 注入：
///   --dart-define=BAIDU_APP_KEY=...
///   --dart-define=BAIDU_SECRET_KEY=...
///   --dart-define=BAIDU_REDIRECT_URI=http://127.0.0.1:18080/baidu/callback
class BaiduConfig {
  final String appKey;
  final String secretKey;
  final String redirectUri;

  const BaiduConfig({
    required this.appKey,
    required this.secretKey,
    required this.redirectUri,
  });

  static const BaiduConfig fromEnv = BaiduConfig(
    appKey: String.fromEnvironment('BAIDU_APP_KEY'),
    secretKey: String.fromEnvironment('BAIDU_SECRET_KEY'),
    redirectUri: String.fromEnvironment(
      'BAIDU_REDIRECT_URI',
      defaultValue: 'http://127.0.0.1:18080/baidu/callback',
    ),
  );

  bool get isConfigured => appKey.isNotEmpty && secretKey.isNotEmpty;
}
