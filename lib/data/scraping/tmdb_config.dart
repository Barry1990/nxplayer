/// TMDB 运行时覆盖设置（保存在本地，优先于构建期 dart-define）。
class TmdbSettings {
  final String apiKey;
  final String apiBase;
  final String imageBase;

  const TmdbSettings({
    this.apiKey = '',
    this.apiBase = '',
    this.imageBase = '',
  });

  bool get isEmpty =>
      apiKey.trim().isEmpty && apiBase.trim().isEmpty && imageBase.trim().isEmpty;

  Map<String, dynamic> toJson() {
    return {
      if (apiKey.trim().isNotEmpty) 'apiKey': apiKey.trim(),
      if (apiBase.trim().isNotEmpty) 'apiBase': apiBase.trim(),
      if (imageBase.trim().isNotEmpty) 'imageBase': imageBase.trim(),
    };
  }

  factory TmdbSettings.fromJson(Map<String, dynamic> json) {
    return TmdbSettings(
      apiKey: json['apiKey'] as String? ?? '',
      apiBase: json['apiBase'] as String? ?? '',
      imageBase: json['imageBase'] as String? ?? '',
    );
  }
}

/// TMDB 生效配置。
///
/// 默认接口域名使用 `api.tmdb.org`（实测国内移动网络可直连，
/// `api.themoviedb.org` 存在 DNS 污染/无法建连），图片域名 `image.tmdb.org`。
/// 两者都支持在设置页改写为自定义反代。
class TmdbConfig {
  static const String defaultApiBase = 'https://api.tmdb.org/3';
  static const String defaultImageBase = 'https://image.tmdb.org/t/p';

  final String apiKey;
  final String apiBase;
  final String imageBase;

  const TmdbConfig({
    required this.apiKey,
    required this.apiBase,
    required this.imageBase,
  });

  static const TmdbConfig fromEnv = TmdbConfig(
    apiKey: String.fromEnvironment('TMDB_API_KEY'),
    apiBase: String.fromEnvironment(
      'TMDB_API_BASE',
      defaultValue: defaultApiBase,
    ),
    imageBase: String.fromEnvironment(
      'TMDB_IMAGE_BASE',
      defaultValue: defaultImageBase,
    ),
  );

  factory TmdbConfig.resolve({
    TmdbSettings settings = const TmdbSettings(),
    TmdbConfig env = fromEnv,
  }) {
    String pick(String override, String fallback) {
      final trimmed = override.trim();
      return trimmed.isNotEmpty ? trimmed : fallback.trim();
    }

    final api = pick(settings.apiBase, env.apiBase);
    final img = pick(settings.imageBase, env.imageBase);
    return TmdbConfig(
      apiKey: pick(settings.apiKey, env.apiKey),
      apiBase: api.isEmpty ? defaultApiBase : _stripTrailingSlash(api),
      imageBase: img.isEmpty ? defaultImageBase : _stripTrailingSlash(img),
    );
  }

  bool get isConfigured => apiKey.trim().isNotEmpty;

  /// v4 Read Access Token 为 JWT（三段点分），v3 API Key 直接作为查询参数。
  bool get usesBearerToken {
    final key = apiKey.trim();
    return key.startsWith('eyJ') && key.split('.').length == 3;
  }

  String get normalizedApiBase => _stripTrailingSlash(apiBase);
  String get normalizedImageBase => _stripTrailingSlash(imageBase);

  /// 是否来自构建期注入（设置页展示用）：设置未覆盖 apiKey 且 env 有值。
  bool get apiKeyFromEnv => fromEnv.apiKey.trim().isNotEmpty;

  static String _stripTrailingSlash(String value) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }
}
