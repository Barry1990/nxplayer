import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/playback_info.dart';
import '../../domain/models/server_config.dart';
import '../../domain/providers/media_server_provider.dart';

class EmbyProvider implements MediaServerProvider {
  static const String clientName = 'nxplayer';
  static const String clientVersion = '0.1.0';
  static const String _defaultFields =
      'Overview,ProductionYear,CommunityRating,Genres,PrimaryImageAspectRatio,UserData,RunTimeTicks,Taglines,OfficialRating,Studios,MediaSources';

  @override
  final ServerConfig config;
  final String deviceId;
  final String deviceName;
  final Dio _dio;

  EmbyProvider({
    required this.config,
    required this.deviceId,
    String? deviceName,
    Dio? dio,
  })  : deviceName = deviceName ?? _detectDeviceName(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
                sendTimeout: const Duration(seconds: 12),
                headers: {'Accept': 'application/json'},
              ),
            );

  static String _detectDeviceName() {
    if (kIsWeb) return 'Web';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isLinux) return 'Linux';
    return 'Unknown';
  }

  /// 规范化 Emby 服务器地址：
  /// - 自动去除末尾斜杠
  /// - 缺失协议头时默认补全 http://
  /// - 保留反向代理子路径（例如 https://example.com/emby）
  static String normalizeServerUrl(String rawUrl) {
    var trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// 生成规范的 X-Emby-Authorization 请求头
  static String buildAuthHeader({
    required String deviceName,
    required String deviceId,
    String? token,
    String? userId,
  }) {
    final safeDevice = deviceName.replaceAll('"', '');
    final parts = <String>[
      if (userId != null && userId.isNotEmpty) 'UserId="$userId"',
      'Client="$clientName"',
      'Device="$safeDevice"',
      'DeviceId="$deviceId"',
      'Version="$clientVersion"',
      if (token != null && token.isNotEmpty) 'Token="$token"',
    ];
    return 'MediaBrowser ${parts.join(', ')}';
  }

  /// 拼接 API 路径，避免双斜杠
  String _endpoint(String path, [String? baseUrlOverride]) {
    final base = normalizeServerUrl(baseUrlOverride ?? config.url);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return '$base$normalizedPath';
  }

  Options _authOptions({
    String? token,
    String? userId,
    Duration? receiveTimeout,
  }) {
    return Options(
      receiveTimeout: receiveTimeout,
      headers: {
        'X-Emby-Authorization': buildAuthHeader(
          deviceName: deviceName,
          deviceId: deviceId,
          token: token ?? config.accessToken,
          userId: userId ?? config.userId,
        ),
      },
    );
  }

  @override
  Map<String, String> get playbackHeaders => {
        'X-Emby-Authorization': buildAuthHeader(
          deviceName: deviceName,
          deviceId: deviceId,
          token: config.accessToken,
          userId: config.userId,
        ),
      };

  /// 解析 Emby 返回的 DirectStreamUrl，兼容绝对地址、含反代子路径的相对地址和普通相对地址
  String _resolveDirectStreamUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }

    final base = normalizeServerUrl(config.url);
    final baseUri = Uri.parse(base);
    final basePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;

    final normalizedRel = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    final relUri = Uri.parse(normalizedRel);

    final fullPath = (basePath.isNotEmpty &&
            (relUri.path == basePath || relUri.path.startsWith('$basePath/')))
        ? relUri.path
        : '$basePath${relUri.path}';

    final queryParams = Map<String, String>.from(relUri.queryParameters);
    final hasApiKey =
        queryParams.keys.any((k) => k.toLowerCase() == 'api_key' || k.toLowerCase() == 'apikey');
    if (!hasApiKey && config.accessToken.isNotEmpty) {
      queryParams['api_key'] = config.accessToken;
    }

    return baseUri
        .replace(
          path: fullPath,
          queryParameters: queryParams.isEmpty ? null : queryParams,
        )
        .toString();
  }

  String _buildImageUrl({
    required String itemId,
    String type = 'Primary',
    int maxWidth = 400,
    int quality = 85,
  }) {
    final query = <String, String>{
      'maxWidth': '$maxWidth',
      'quality': '$quality',
      if (config.accessToken.isNotEmpty) 'api_key': config.accessToken,
    };
    return Uri.parse(_endpoint('/Items/$itemId/Images/$type'))
        .replace(queryParameters: query)
        .toString();
  }

  /// 构造直连播放流 URL（Direct Play，不触发服务端转码）
  String buildDirectPlayUrl({
    required String itemId,
    required String mediaSourceId,
  }) {
    final query = <String, String>{
      'static': 'true',
      'MediaSourceId': mediaSourceId,
      if (config.accessToken.isNotEmpty) 'api_key': config.accessToken,
    };
    return Uri.parse(_endpoint('/Videos/$itemId/stream'))
        .replace(queryParameters: query)
        .toString();
  }

  /// 构造外挂字幕直链 URL
  String buildExternalSubtitleUrl({
    required String itemId,
    required String mediaSourceId,
    required int streamIndex,
    required String codec,
  }) {
    final ext = _normalizeSubtitleExtension(codec);
    final query = <String, String>{
      if (config.accessToken.isNotEmpty) 'api_key': config.accessToken,
    };
    return Uri.parse(
      _endpoint(
        '/Videos/$itemId/$mediaSourceId/Subtitles/$streamIndex/Stream.$ext',
      ),
    ).replace(queryParameters: query.isEmpty ? null : query).toString();
  }

  String _normalizeSubtitleExtension(String codec) {
    final lower = codec.trim().toLowerCase();
    switch (lower) {
      case 'subrip':
        return 'srt';
      case 'ass':
      case 'ssa':
        return 'ass';
      case 'webvtt':
      case 'vtt':
        return 'vtt';
      case 'pgssub':
      case 'pgs':
        return 'sup';
      default:
        return lower.isEmpty ? 'srt' : lower;
    }
  }

  /// 客户端对单文件容器 100% 走 Direct Play；
  /// 排除 hls/m3u8，让 Emby 对本地 m3u8 走纯流拷贝 VOD HLS 封装并重建连续时间戳。
  Map<String, dynamic> _buildDirectPlayDeviceProfile() {
    return {
      'MaxStreamingBitrate': 140000000,
      'MaxStaticBitrate': 140000000,
      'DirectPlayProfiles': [
        {
          'Container':
              'mkv,mp4,m4v,mov,avi,webm,flv,wmv,ts,m2ts,mpg,mpeg,ogv,3gp,asf',
          'Type': 'Video',
        },
        {'Type': 'Audio'},
      ],
      'TranscodingProfiles': [
        {
          'Container': 'ts',
          'Type': 'Video',
          'AudioCodec': 'aac,mp3,ac3,eac3,dts,truehd,flac,opus',
          'VideoCodec': 'h264,hevc,av1,vp9,mpeg2video',
          'Context': 'Streaming',
          'Protocol': 'hls',
          'MaxAudioChannels': '8',
          'MinSegments': '1',
          'BreakOnNonKeyFrames': false,
          'CopyTimestamps': false,
        },
      ],
      'SubtitleProfiles': [
        {'Format': 'srt', 'Method': 'External'},
        {'Format': 'ass', 'Method': 'External'},
        {'Format': 'ssa', 'Method': 'External'},
        {'Format': 'vtt', 'Method': 'External'},
        {'Format': 'sub', 'Method': 'External'},
        {'Format': 'sup', 'Method': 'Embed'},
        {'Format': 'pgssub', 'Method': 'Embed'},
        {'Format': 'dvdsub', 'Method': 'Embed'},
      ],
    };
  }

  @override
  Future<ServerConfig> authenticate({
    required String serverUrl,
    required String username,
    required String password,
    String? displayName,
  }) async {
    final normalizedUrl = normalizeServerUrl(serverUrl);
    if (normalizedUrl.isEmpty) {
      throw const FormatException('请输入有效的服务器地址');
    }

    final response = await _dio.post<Map<String, dynamic>>(
      _endpoint('/Users/AuthenticateByName', normalizedUrl),
      data: {
        'Username': username.trim(),
        'Pw': password,
      },
      options: _authOptions(token: '', userId: ''),
    );

    final data = response.data ?? {};
    final token = data['AccessToken'] as String? ?? '';
    final user = data['User'] as Map<String, dynamic>? ?? {};
    final userId = user['Id'] as String? ?? '';
    final resolvedUser = user['Name'] as String? ?? username.trim();

    if (token.isEmpty || userId.isEmpty) {
      throw StateError('认证响应缺少 AccessToken 或 UserId');
    }

    final uri = Uri.tryParse(normalizedUrl);
    final defaultName = uri?.host.isNotEmpty == true ? uri!.host : 'Emby 服务器';

    return ServerConfig(
      id: config.id.isNotEmpty ? config.id : const Uuid().v4(),
      name: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : defaultName,
      type: ServerType.emby,
      url: normalizedUrl,
      username: resolvedUser,
      userId: userId,
      accessToken: token,
      createdAt: DateTime.now(),
    );
  }

  @override
  Future<List<MediaLibrary>> getLibraries() async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Users/${config.userId}/Views'),
      options: _authOptions(),
    );
    final items = response.data?['Items'] as List<dynamic>? ?? [];
    return items.whereType<Map<String, dynamic>>().map((json) {
      final id = json['Id'] as String? ?? '';
      final imageTags = json['ImageTags'] as Map<String, dynamic>? ?? {};
      final hasPrimary = imageTags.containsKey('Primary');
      return MediaLibrary(
        id: id,
        name: json['Name'] as String? ?? '未命名媒体库',
        collectionType: json['CollectionType'] as String? ?? '',
        imageUrl: hasPrimary && id.isNotEmpty
            ? _buildImageUrl(itemId: id, maxWidth: 640)
            : null,
      );
    }).toList();
  }

  @override
  Future<List<MediaItem>> getResumeItems({int limit = 20}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Users/${config.userId}/Items/Resume'),
      queryParameters: {
        'Limit': limit,
        'Recursive': true,
        'Fields': _defaultFields,
        'MediaTypes': 'Video',
        'ImageTypeLimit': 1,
      },
      options: _authOptions(),
    );
    final items = response.data?['Items'] as List<dynamic>? ?? [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
  }

  @override
  Future<List<MediaItem>> getLatestItems({
    required String libraryId,
    int limit = 20,
  }) async {
    final response = await _dio.get<List<dynamic>>(
      _endpoint('/Users/${config.userId}/Items/Latest'),
      queryParameters: {
        'ParentId': libraryId,
        'Limit': limit,
        'Fields': _defaultFields,
        'ImageTypeLimit': 1,
      },
      options: _authOptions(),
    );
    final items = response.data ?? [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
  }

  @override
  Future<MediaPage> getItems({
    required String libraryId,
    int startIndex = 0,
    int limit = 30,
    MediaSortOption sort = MediaSortOption.dateCreatedDesc,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Users/${config.userId}/Items'),
      queryParameters: {
        'ParentId': libraryId,
        'StartIndex': startIndex,
        'Limit': limit,
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Series,Video',
        'SortBy': sort.sortBy,
        'SortOrder': sort.sortOrder,
        'Fields': _defaultFields,
        'ImageTypeLimit': 1,
      },
      options: _authOptions(),
    );
    final data = response.data ?? {};
    final items = (data['Items'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
    final total = data['TotalRecordCount'] as int? ?? items.length;
    return MediaPage(items: items, totalCount: total);
  }

  @override
  Future<List<MediaItem>> searchItems({
    required String query,
    int limit = 40,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Users/${config.userId}/Items'),
      queryParameters: {
        'SearchTerm': trimmed,
        'Recursive': true,
        'Limit': limit,
        'IncludeItemTypes': 'Movie,Series,Episode,Video',
        'Fields': _defaultFields,
        'ImageTypeLimit': 1,
      },
      options: _authOptions(),
    );
    final items = response.data?['Items'] as List<dynamic>? ?? [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
  }

  @override
  Future<List<MediaItem>> getSimilarItems(String itemId, {int limit = 12}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        _endpoint('/Items/$itemId/Similar'),
        queryParameters: {
          'UserId': config.userId,
          'Limit': limit,
          'Fields': _defaultFields,
          'ImageTypeLimit': 1,
        },
        options: _authOptions(),
      );
      final items = response.data?['Items'] as List<dynamic>? ?? [];
      return items
          .whereType<Map<String, dynamic>>()
          .map(parseMediaItem)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<MediaItem> getItemDetail(String itemId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Users/${config.userId}/Items/$itemId'),
      options: _authOptions(),
    );
    return parseMediaItem(response.data ?? {});
  }

  @override
  Future<List<MediaItem>> getSeasons(String seriesId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Shows/$seriesId/Seasons'),
      queryParameters: {
        'UserId': config.userId,
        'Fields': _defaultFields,
      },
      options: _authOptions(),
    );
    final items = response.data?['Items'] as List<dynamic>? ?? [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
  }

  @override
  Future<List<MediaItem>> getEpisodes({
    required String seriesId,
    String? seasonId,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _endpoint('/Shows/$seriesId/Episodes'),
      queryParameters: {
        'UserId': config.userId,
        if (seasonId != null && seasonId.isNotEmpty) 'SeasonId': seasonId,
        'Fields': _defaultFields,
      },
      options: _authOptions(),
    );
    final items = response.data?['Items'] as List<dynamic>? ?? [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(parseMediaItem)
        .toList();
  }

  @override
  Future<PlaybackInfo> getPlaybackInfo(String itemId) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        _endpoint('/Items/$itemId/PlaybackInfo'),
        queryParameters: {
          'UserId': config.userId,
          'IsPlayback': true,
        },
        data: {
          'UserId': config.userId,
          'MaxStreamingBitrate': 140000000,
          'AutoOpenLiveStream': false,
          'EnableDirectPlay': true,
          'EnableDirectStream': true,
          'EnableTranscoding': true,
          'DeviceProfile': _buildDirectPlayDeviceProfile(),
        },
        options: _authOptions(receiveTimeout: const Duration(seconds: 60)),
      );
      return parsePlaybackInfo(itemId, response.data ?? {});
    } on DioException {
      return _fallbackPlaybackInfo(itemId);
    }
  }

  /// PlaybackInfo 超时或服务端异常时的降级策略：
  /// 1. 先尝试从快速接口读取已入库的 MediaSources
  /// 2. 若仍不可用，直接拼接 Direct Play 地址交给 libmpv 拉流
  Future<PlaybackInfo> _fallbackPlaybackInfo(String itemId) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        _endpoint('/Users/${config.userId}/Items/$itemId'),
        options: _authOptions(receiveTimeout: const Duration(seconds: 15)),
      );
      final parsed = parsePlaybackInfo(itemId, response.data ?? {});
      if (parsed.mediaSources.isNotEmpty) {
        return parsed;
      }
    } catch (_) {
      // 继续兜底直链
    }

    return PlaybackInfo(
      itemId: itemId,
      playSessionId: '',
      mediaSources: [
        MediaSourceInfo(
          id: itemId,
          name: '直连播放（降级模式）',
          directPlayUrl: buildDirectPlayUrl(
            itemId: itemId,
            mediaSourceId: itemId,
          ),
        ),
      ],
    );
  }

  @override
  Future<void> reportPlaybackStart({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  }) async {
    await _safePost(
      '/Sessions/Playing',
      {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PlaySessionId': playSessionId,
        'PositionTicks': durationToTicks(position),
        'PlayMethod': 'DirectPlay',
        'CanSeek': true,
        'IsPaused': false,
      },
    );
  }

  @override
  Future<void> reportPlaybackProgress({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
    required bool isPaused,
  }) async {
    await _safePost(
      '/Sessions/Playing/Progress',
      {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PlaySessionId': playSessionId,
        'PositionTicks': durationToTicks(position),
        'PlayMethod': 'DirectPlay',
        'CanSeek': true,
        'IsPaused': isPaused,
        'EventName': 'TimeUpdate',
      },
    );
  }

  @override
  Future<void> reportPlaybackStopped({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  }) async {
    await _safePost(
      '/Sessions/Playing/Stopped',
      {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PlaySessionId': playSessionId,
        'PositionTicks': durationToTicks(position),
      },
    );
  }

  Future<void> _safePost(String path, Map<String, dynamic> body) async {
    try {
      await _dio.post<void>(
        _endpoint(path),
        data: body,
        options: _authOptions(),
      );
    } catch (_) {
      // 进度回传失败不打断用户观影
    }
  }

  @visibleForTesting
  MediaItem parseMediaItem(Map<String, dynamic> json) {
    final id = json['Id'] as String? ?? '';
    final type = MediaType.fromEmbyType(json['Type'] as String?);
    final userData = json['UserData'] as Map<String, dynamic>? ?? {};
    final imageTags = json['ImageTags'] as Map<String, dynamic>? ?? {};
    final backdropTags = json['BackdropImageTags'] as List<dynamic>? ?? [];
    final parentBackdropTags =
        json['ParentBackdropImageTags'] as List<dynamic>? ?? [];
    final seriesId = json['SeriesId'] as String?;

    String? posterUrl;
    if (id.isNotEmpty && imageTags.containsKey('Primary')) {
      posterUrl = _buildImageUrl(itemId: id, type: 'Primary', maxWidth: 400);
    } else if (seriesId != null &&
        seriesId.isNotEmpty &&
        json['SeriesPrimaryImageTag'] != null) {
      posterUrl =
          _buildImageUrl(itemId: seriesId, type: 'Primary', maxWidth: 400);
    }

    String? backdropUrl;
    if (id.isNotEmpty && backdropTags.isNotEmpty) {
      backdropUrl =
          _buildImageUrl(itemId: id, type: 'Backdrop/0', maxWidth: 1280);
    } else if (seriesId != null &&
        seriesId.isNotEmpty &&
        parentBackdropTags.isNotEmpty) {
      backdropUrl =
          _buildImageUrl(itemId: seriesId, type: 'Backdrop/0', maxWidth: 1280);
    } else if (json['ParentBackdropItemId'] is String &&
        (json['ParentBackdropItemId'] as String).isNotEmpty) {
      backdropUrl = _buildImageUrl(
        itemId: json['ParentBackdropItemId'] as String,
        type: 'Backdrop/0',
        maxWidth: 1280,
      );
    }

    String? logoUrl;
    if (id.isNotEmpty && imageTags.containsKey('Logo')) {
      logoUrl = _buildImageUrl(itemId: id, type: 'Logo', maxWidth: 640, quality: 90);
    } else if (seriesId != null &&
        seriesId.isNotEmpty &&
        json['ParentLogoImageTag'] != null) {
      logoUrl =
          _buildImageUrl(itemId: seriesId, type: 'Logo', maxWidth: 640, quality: 90);
    } else if (json['ParentLogoItemId'] is String &&
        (json['ParentLogoItemId'] as String).isNotEmpty) {
      logoUrl = _buildImageUrl(
        itemId: json['ParentLogoItemId'] as String,
        type: 'Logo',
        maxWidth: 640,
        quality: 90,
      );
    }

    final genresRaw = json['Genres'] as List<dynamic>? ?? [];
    final taglinesRaw = json['Taglines'] as List<dynamic>? ?? [];
    final tagline = taglinesRaw.whereType<String>().firstWhere(
          (t) => t.trim().isNotEmpty,
          orElse: () => '',
        );

    final studiosRaw = json['Studios'] as List<dynamic>? ?? [];
    final studios = studiosRaw
        .map((e) => e is Map<String, dynamic> ? e['Name'] as String? : e as String?)
        .whereType<String>()
        .where((s) => s.trim().isNotEmpty)
        .toList();

    final peopleRaw = json['People'] as List<dynamic>? ?? [];
    final people = peopleRaw
        .whereType<Map<String, dynamic>>()
        .take(20)
        .map((p) {
          final pid = p['Id'] as String? ?? '';
          final hasImg = p['PrimaryImageTag'] is String &&
              (p['PrimaryImageTag'] as String).isNotEmpty;
          return PersonInfo(
            id: pid,
            name: p['Name'] as String? ?? '',
            role: p['Role'] as String?,
            type: p['Type'] as String? ?? 'Actor',
            imageUrl: hasImg && pid.isNotEmpty
                ? _buildImageUrl(itemId: pid, type: 'Primary', maxWidth: 240)
                : null,
          );
        })
        .where((p) => p.name.trim().isNotEmpty)
        .toList();

    final techInfo = _parseMediaTechInfo(json);

    return MediaItem(
      id: id,
      name: json['Name'] as String? ?? '未知标题',
      type: type,
      overview: json['Overview'] as String?,
      tagline: tagline.isEmpty ? null : tagline,
      officialRating: json['OfficialRating'] as String?,
      productionYear: json['ProductionYear'] as int?,
      communityRating: (json['CommunityRating'] as num?)?.toDouble(),
      runTimeTicks: json['RunTimeTicks'] as int?,
      playbackPositionTicks: userData['PlaybackPositionTicks'] as int? ?? 0,
      played: userData['Played'] as bool? ?? false,
      posterUrl: posterUrl,
      backdropUrl: backdropUrl,
      logoUrl: logoUrl,
      seriesId: seriesId,
      seriesName: json['SeriesName'] as String?,
      seasonId: json['SeasonId'] as String?,
      parentIndexNumber: json['ParentIndexNumber'] as int?,
      indexNumber: json['IndexNumber'] as int?,
      genres: genresRaw.whereType<String>().toList(),
      studios: studios,
      people: people,
      techInfo: techInfo,
    );
  }

  MediaTechInfo? _parseMediaTechInfo(Map<String, dynamic> json) {
    final sources = json['MediaSources'] as List<dynamic>? ?? [];
    final firstSource = sources.whereType<Map<String, dynamic>>().firstOrNull;
    if (firstSource == null) return null;

    final streams = (firstSource['MediaStreams'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final videoStream = streams.where((s) => s['Type'] == 'Video').firstOrNull;
    final audioStream = streams
            .where((s) => s['Type'] == 'Audio' && s['IsDefault'] == true)
            .firstOrNull ??
        streams.where((s) => s['Type'] == 'Audio').firstOrNull;

    String? resolution;
    String? dynamicRange;
    String? videoCodec;
    if (videoStream != null) {
      final width = videoStream['Width'] as int? ?? 0;
      final height = videoStream['Height'] as int? ?? 0;
      if (width >= 3600 || height >= 2000) {
        resolution = '4K';
      } else if (width >= 1800 || height >= 1000) {
        resolution = '1080P';
      } else if (width >= 1200 || height >= 700) {
        resolution = '720P';
      }

      final rangeRaw = [
        videoStream['VideoRange'] as String? ?? '',
        videoStream['VideoRangeType'] as String? ?? '',
        videoStream['DisplayTitle'] as String? ?? '',
      ].join(' ').toLowerCase();
      if (rangeRaw.contains('dolby vision') || rangeRaw.contains('dovi')) {
        dynamicRange = 'Dolby Vision';
      } else if (rangeRaw.contains('hdr10+')) {
        dynamicRange = 'HDR10+';
      } else if (rangeRaw.contains('hdr10')) {
        dynamicRange = 'HDR10';
      } else if (rangeRaw.contains('hlg')) {
        dynamicRange = 'HLG';
      } else if (rangeRaw.contains('hdr')) {
        dynamicRange = 'HDR';
      }

      final vCodec = (videoStream['Codec'] as String? ?? '').toLowerCase();
      if (vCodec == 'hevc' || vCodec == 'h265') {
        videoCodec = 'HEVC';
      } else if (vCodec == 'h264' || vCodec == 'avc') {
        videoCodec = 'H.264';
      } else if (vCodec.isNotEmpty) {
        videoCodec = vCodec.toUpperCase();
      }
    }

    String? audioLabel;
    if (audioStream != null) {
      final aTitle = (audioStream['DisplayTitle'] as String? ?? '').toLowerCase();
      final aCodec = (audioStream['Codec'] as String? ?? '').toLowerCase();
      final channels = audioStream['Channels'] as int? ?? 0;
      String codecName;
      if (aTitle.contains('atmos')) {
        codecName = 'Atmos';
      } else if (aCodec == 'truehd') {
        codecName = 'TrueHD';
      } else if (aCodec == 'dts' || aCodec == 'dca') {
        codecName = 'DTS';
      } else if (aCodec == 'eac3') {
        codecName = 'DD+';
      } else if (aCodec == 'ac3') {
        codecName = 'DD';
      } else if (aCodec.isNotEmpty) {
        codecName = aCodec.toUpperCase();
      } else {
        codecName = '';
      }
      final chLabel = channels >= 8
          ? '7.1'
          : (channels >= 6 ? '5.1' : (channels == 2 ? '2.0' : ''));
      if (codecName.isNotEmpty && chLabel.isNotEmpty && codecName != 'Atmos') {
        audioLabel = '$codecName $chLabel';
      } else if (codecName.isNotEmpty) {
        audioLabel = codecName;
      } else if (chLabel.isNotEmpty) {
        audioLabel = chLabel;
      }
    }

    final containerRaw = (firstSource['Container'] as String? ?? '').split(',').first.trim();
    final container = containerRaw.isEmpty ? null : containerRaw.toUpperCase();

    return MediaTechInfo(
      resolution: resolution,
      dynamicRange: dynamicRange,
      videoCodec: videoCodec,
      audioLabel: audioLabel,
      container: container,
      bitrate: firstSource['Bitrate'] as int?,
      sizeBytes: firstSource['Size'] as int?,
    );
  }

  @visibleForTesting
  PlaybackInfo parsePlaybackInfo(String itemId, Map<String, dynamic> json) {
    final playSessionId = json['PlaySessionId'] as String? ?? '';
    final sourcesRaw = json['MediaSources'] as List<dynamic>? ?? [];

    final mediaSources = sourcesRaw.whereType<Map<String, dynamic>>().map((s) {
      final sourceId = s['Id'] as String? ?? itemId;
      final streamsRaw = s['MediaStreams'] as List<dynamic>? ?? [];
      final audioTracks = <MediaTrack>[];
      final subtitleTracks = <MediaTrack>[];

      for (final stream in streamsRaw.whereType<Map<String, dynamic>>()) {
        final streamType = stream['Type'] as String?;
        final index = stream['Index'] as int? ?? 0;
        final isExternal = stream['IsExternal'] as bool? ?? false;
        final codec = stream['Codec'] as String? ?? '';
        final title = (stream['DisplayTitle'] as String?) ??
            (stream['Title'] as String?) ??
            '';
        final language = stream['Language'] as String?;
        final isDefault = stream['IsDefault'] as bool? ?? false;

        if (streamType == 'Audio') {
          audioTracks.add(
            MediaTrack(
              index: index,
              type: MediaTrackType.audio,
              title: title,
              language: language,
              codec: codec,
              isDefault: isDefault,
            ),
          );
        } else if (streamType == 'Subtitle') {
          final externalUrl = isExternal
              ? buildExternalSubtitleUrl(
                  itemId: itemId,
                  mediaSourceId: sourceId,
                  streamIndex: index,
                  codec: codec,
                )
              : null;
          subtitleTracks.add(
            MediaTrack(
              index: index,
              type: MediaTrackType.subtitle,
              title: title,
              language: language,
              codec: codec,
              isExternal: isExternal,
              isDefault: isDefault,
              externalUrl: externalUrl,
            ),
          );
        }
      }

      final container = s['Container'] as String?;
      final containerLower = (container ?? '').toLowerCase();
      final isHlsContainer =
          containerLower.contains('hls') || containerLower.contains('m3u8');
      final directStreamUrl = s['DirectStreamUrl'] as String?;
      final supportsDirectPlay = s['SupportsDirectPlay'] as bool? ?? true;
      final transcodingUrl = s['TranscodingUrl'] as String?;
      final hasTranscodingUrl =
          transcodingUrl != null && transcodingUrl.trim().isNotEmpty;
      final hasDirectStreamUrl =
          directStreamUrl != null && directStreamUrl.trim().isNotEmpty;

      final String resolvedUrl;
      if (isHlsContainer && hasTranscodingUrl) {
        resolvedUrl = _resolveDirectStreamUrl(transcodingUrl);
      } else if (hasDirectStreamUrl) {
        resolvedUrl = _resolveDirectStreamUrl(directStreamUrl);
      } else if (!supportsDirectPlay && hasTranscodingUrl) {
        resolvedUrl = _resolveDirectStreamUrl(transcodingUrl);
      } else {
        resolvedUrl = buildDirectPlayUrl(
          itemId: itemId,
          mediaSourceId: sourceId,
        );
      }

      return MediaSourceInfo(
        id: sourceId,
        name: s['Name'] as String? ?? '默认片源',
        container: container,
        bitrate: s['Bitrate'] as int?,
        sizeBytes: s['Size'] as int?,
        runTimeTicks: s['RunTimeTicks'] as int?,
        directPlayUrl: resolvedUrl,
        audioTracks: audioTracks,
        subtitleTracks: subtitleTracks,
      );
    }).toList();

    return PlaybackInfo(
      itemId: itemId,
      playSessionId: playSessionId,
      mediaSources: mediaSources,
    );
  }
}
