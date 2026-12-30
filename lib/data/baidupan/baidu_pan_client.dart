import 'dart:convert';

import 'package:dio/dio.dart';

import 'baidu_exceptions.dart';
import 'baidu_token_manager.dart';

int _asInt(dynamic value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

bool _asFlag(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == '1' || value.toLowerCase() == 'true';
  return false;
}

String _pickThumbUrl(dynamic thumbs) {
  if (thumbs is Map) {
    for (final key in const ['url3', 'url2', 'url1', 'thumb', 'icon']) {
      final v = thumbs[key];
      if (v is String && v.isNotEmpty) return v;
    }
    for (final v in thumbs.values) {
      if (v is String && v.isNotEmpty) return v;
    }
  }
  return '';
}

String _basename(String path) {
  final idx = path.lastIndexOf('/');
  return idx >= 0 && idx < path.length - 1 ? path.substring(idx + 1) : path;
}

class BaiduUserInfo {
  final String uk;
  final String baiduName;
  final String netdiskName;
  final String avatarUrl;
  final int vipType;

  const BaiduUserInfo({
    required this.uk,
    required this.baiduName,
    required this.netdiskName,
    required this.avatarUrl,
    required this.vipType,
  });

  String get displayName {
    if (netdiskName.trim().isNotEmpty) return netdiskName.trim();
    if (baiduName.trim().isNotEmpty) return baiduName.trim();
    return '百度网盘';
  }

  bool get isSvip => vipType == 2;
}

class BaiduCloudFile {
  final int fsId;
  final String path;
  final String name;
  final int size;
  final int mtime;
  final int category;
  final bool isDir;
  final String? thumbUrl;

  const BaiduCloudFile({
    required this.fsId,
    required this.path,
    required this.name,
    required this.size,
    required this.mtime,
    required this.category,
    required this.isDir,
    this.thumbUrl,
  });

  factory BaiduCloudFile.fromJson(Map<String, dynamic> json) {
    final path = json['path'] as String? ?? '';
    final rawName = (json['server_filename'] as String?) ??
        (json['filename'] as String?) ??
        _basename(path);
    final thumb = _pickThumbUrl(json['thumbs']);
    return BaiduCloudFile(
      fsId: _asInt(json['fs_id']),
      path: path,
      name: rawName,
      size: _asInt(json['size']),
      mtime: _asInt(json['server_mtime']),
      category: _asInt(json['category']),
      isDir: _asFlag(json['isdir']),
      thumbUrl: thumb.isEmpty ? null : thumb,
    );
  }
}

class BaiduCategoryPage {
  final List<BaiduCloudFile> files;
  final int nextStart;
  final bool hasMore;

  const BaiduCategoryPage({
    required this.files,
    required this.nextStart,
    required this.hasMore,
  });
}

class BaiduFileMeta {
  final int fsId;
  final int errno;
  final String filename;
  final String path;
  final int size;
  final String? dlink;
  final Map<String, dynamic>? mediaInfo;
  final String? thumbUrl;

  const BaiduFileMeta({
    required this.fsId,
    required this.errno,
    required this.filename,
    required this.path,
    required this.size,
    this.dlink,
    this.mediaInfo,
    this.thumbUrl,
  });

  factory BaiduFileMeta.fromJson(Map<String, dynamic> json) {
    final path = json['path'] as String? ?? '';
    final rawName = (json['filename'] as String?) ??
        (json['server_filename'] as String?) ??
        _basename(path);
    final thumb = _pickThumbUrl(json['thumbs']);
    final dlinkRaw = json['dlink'] as String?;
    return BaiduFileMeta(
      fsId: _asInt(json['fs_id']),
      errno: _asInt(json['errno']),
      filename: rawName,
      path: path,
      size: _asInt(json['size']),
      dlink: (dlinkRaw == null || dlinkRaw.isEmpty) ? null : dlinkRaw,
      mediaInfo: json['media_info'] is Map<String, dynamic>
          ? json['media_info'] as Map<String, dynamic>
          : null,
      thumbUrl: thumb.isEmpty ? null : thumb,
    );
  }

  /// 时长（毫秒）：兼容 duration（秒）与 duration_ms（毫秒）两种字段
  int? get durationMs {
    final info = mediaInfo;
    if (info == null) return null;
    final msRaw = info['duration_ms'];
    if (msRaw is num && msRaw > 0) return msRaw.toInt();
    final secRaw = info['duration'];
    if (secRaw is num && secRaw > 0) {
      // 视频时长若数值异常大，按毫秒处理
      return secRaw > 86400 ? secRaw.toInt() : (secRaw * 1000).round();
    }
    return null;
  }

  int? get width {
    final info = mediaInfo;
    final v = info?['width'];
    return v is num && v > 0 ? v.toInt() : null;
  }

  int? get height {
    final info = mediaInfo;
    final v = info?['height'];
    return v is num && v > 0 ? v.toInt() : null;
  }
}

/// 百度网盘开放接口客户端（仅只读能力：用户信息 / 视频列表 / 文件元信息与直链）。
class BaiduPanClient {
  static const String apiBase = 'https://pan.baidu.com';

  final BaiduTokenManager tokenManager;
  final Dio _dio;

  BaiduPanClient({required this.tokenManager, Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                headers: {
                  'User-Agent': 'pan.baidu.com',
                  'Accept': 'application/json',
                },
              ),
            );

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, dynamic> params, {
    bool allowRetry = true,
  }) async {
    final token = await tokenManager.ensureValidToken();
    final query = <String, dynamic>{...params, 'access_token': token};

    String raw;
    int? statusCode;
    try {
      final response = await _dio.get<String>(
        '$apiBase$path',
        queryParameters: query,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 600,
        ),
      );
      raw = response.data ?? '';
      statusCode = response.statusCode;
    } on DioException {
      throw const BaiduApiException(-1, '无法连接百度网盘，请检查网络后重试');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw BaiduApiException(
        -1,
        '百度网盘返回异常响应（HTTP ${statusCode ?? '?'}）',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw BaiduApiException(
        -1,
        '百度网盘返回异常响应（HTTP ${statusCode ?? '?'}）',
      );
    }

    final errnoRaw = decoded['errno'];
    final errno = (errnoRaw as num?)?.toInt() ?? 0;
    if (errnoRaw == null || errno == 0) {
      return decoded;
    }

    if (allowRetry && _isTokenInvalid(errno)) {
      // 令牌失效：强制刷新一次后重试
      await tokenManager.refreshNow();
      return _get(path, params, allowRetry: false);
    }

    throw BaiduApiException(
      errno,
      friendlyErrorText(errno, decoded['errmsg'] as String?),
    );
  }

  static bool _isTokenInvalid(int errno) {
    return errno == 31045 || errno == 110 || errno == 111 || errno == 20040;
  }

  static String friendlyErrorText(int errno, String? errmsg) {
    switch (errno) {
      case 31045:
      case 110:
      case 111:
      case 20040:
        return '百度网盘登录状态已失效，请重新授权';
      case 31066:
        return '网盘文件不存在或已被删除';
      case 20011:
        return '无访问权限或超出授权用户数（个人应用最多 10 个用户）';
      case 20012:
      case 31034:
        return '请求过于频繁，请稍后再试';
      case 20013:
        return '应用暂无该接口访问权限';
      case 42213:
        return '共享目录无权限访问';
      case 31326:
        return '下载直链校验失败，请稍后重试';
      case 31360:
        return '下载直链已过期，请重试';
      default:
        final detail =
            (errmsg != null && errmsg.trim().isNotEmpty) ? '：$errmsg' : '';
        return '百度网盘接口错误（errno $errno）$detail';
    }
  }

  Future<BaiduUserInfo> uinfo() async {
    final data = await _get('/rest/2.0/xpan/nas', {
      'method': 'uinfo',
      'vip_version': 'v2',
    });
    return BaiduUserInfo(
      uk: '${data['uk'] ?? ''}',
      baiduName: data['baidu_name'] as String? ?? '',
      netdiskName: data['netdisk_name'] as String? ?? '',
      avatarUrl: data['avatar_url'] as String? ?? '',
      vipType: _asInt(data['vip_type']),
    );
  }

  /// 递归列出指定目录下的全部视频（category=1，每页最多 1000）。
  Future<BaiduCategoryPage> categoryListVideos(
    String parentPath, {
    int start = 0,
    int limit = 1000,
  }) {
    return _categoryList(
      1,
      parentPath,
      start: start,
      limit: limit,
    );
  }

  /// 递归列出指定目录下的全部音频（category=2，每页最多 1000）。
  Future<BaiduCategoryPage> categoryListAudio(
    String parentPath, {
    int start = 0,
    int limit = 1000,
  }) {
    return _categoryList(
      2,
      parentPath,
      start: start,
      limit: limit,
    );
  }

  /// 递归列出指定目录下的其它文件（category=6，用于发现归类为“其他”的 `.m3u8` 清单）。
  Future<BaiduCategoryPage> categoryListOther(
    String parentPath, {
    int start = 0,
    int limit = 1000,
  }) {
    return _categoryList(
      6,
      parentPath,
      start: start,
      limit: limit,
    );
  }

  Future<BaiduCategoryPage> _categoryList(
    int category,
    String parentPath, {
    int start = 0,
    int limit = 1000,
  }) async {
    final data = await _get('/rest/2.0/xpan/multimedia', {
      'method': 'categorylist',
      'category': category,
      'parent_path': parentPath,
      'recursion': 1,
      'start': start,
      'limit': limit,
      'order': 'time',
      'desc': 1,
    });
    final rawList = data['list'] as List<dynamic>? ?? const [];
    final files = rawList
        .whereType<Map<String, dynamic>>()
        .map(BaiduCloudFile.fromJson)
        .toList();
    final hasMore = _asFlag(data['has_more']);
    final cursorRaw = data['cursor'];
    final nextStart =
        cursorRaw != null ? _asInt(cursorRaw, start + files.length) : start + files.length;
    return BaiduCategoryPage(
      files: files,
      nextStart: nextStart,
      hasMore: hasMore,
    );
  }

  /// 按目录分页列出文件（目录结构、外挂字幕匹配用）。
  Future<List<BaiduCloudFile>> listDir(
    String dir, {
    int start = 0,
    int limit = 1000,
  }) async {
    final data = await _get('/rest/2.0/xpan/file', {
      'method': 'list',
      'dir': dir,
      'start': start,
      'limit': limit,
      'order': 'time',
      'desc': 1,
      'web': 1,
    });
    final rawList = data['list'] as List<dynamic>? ?? const [];
    return rawList
        .whereType<Map<String, dynamic>>()
        .map(BaiduCloudFile.fromJson)
        .toList();
  }

  /// 批量获取文件元信息与下载直链（fsids 最多 100 个/次）。
  Future<List<BaiduFileMeta>> fileMetas(
    List<int> fsIds, {
    bool dlink = false,
    bool thumb = false,
    bool needMedia = false,
    bool detail = false,
  }) async {
    if (fsIds.isEmpty) return const [];
    final data = await _get('/rest/2.0/xpan/multimedia', {
      'method': 'filemetas',
      'fsids': jsonEncode(fsIds),
      if (dlink) 'dlink': 1,
      if (thumb) 'thumb': 1,
      if (needMedia) 'needmedia': 1,
      if (detail) 'detail': 1,
    });
    final rawList = data['list'] as List<dynamic>? ?? const [];
    return rawList
        .whereType<Map<String, dynamic>>()
        .map(BaiduFileMeta.fromJson)
        .toList();
  }

  /// 为 dlink 追加 access_token 查询参数（保留原始参数编码，避免破坏 sign 签名）。
  static String buildDownloadUrl(String dlink, String accessToken) {
    final trimmed = dlink.trim();
    if (trimmed.isEmpty) return dlink;
    final encodedToken = Uri.encodeQueryComponent(accessToken);
    if (RegExp(r'([?&])access_token=').hasMatch(trimmed)) {
      return trimmed.replaceFirstMapped(
        RegExp(r'([?&])access_token=[^&]*'),
        (m) => '${m.group(1)}access_token=$encodedToken',
      );
    }
    final sep = trimmed.contains('?') ? '&' : '?';
    return '$trimmed${sep}access_token=$encodedToken';
  }
}
