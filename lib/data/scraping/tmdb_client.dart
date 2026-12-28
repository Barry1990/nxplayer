import 'package:dio/dio.dart';

import '../../domain/scraping/media_matcher.dart';
import 'tmdb_config.dart';

class TmdbException implements Exception {
  final String message;
  final int? statusCode;

  const TmdbException(this.message, {this.statusCode});

  bool get isAuthError => statusCode == 401;

  @override
  String toString() => message;
}

/// TMDB v3 API 客户端（兼容 v3 API Key 与 v4 Read Access Token）。
class TmdbClient {
  final TmdbConfig config;
  final Dio _dio;

  TmdbClient({required this.config, Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
                sendTimeout: const Duration(seconds: 12),
                headers: const {'Accept': 'application/json'},
              ),
            ) {
    if (config.usesBearerToken) {
      _dio.options.headers['Authorization'] = 'Bearer ${config.apiKey.trim()}';
    }
  }

  Uri _buildUri(String path, Map<String, String>? query) {
    final base = config.normalizedApiBase;
    final uri = Uri.parse('$base$path');
    final params = <String, String>{
      if (!config.usesBearerToken) 'api_key': config.apiKey.trim(),
      ...?query,
    };
    return uri.replace(queryParameters: {...uri.queryParameters, ...params});
  }

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final uri = _buildUri(path, query);
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _dio.getUri<dynamic>(
          uri,
          options: Options(responseType: ResponseType.json),
        );
        final data = response.data;
        if (data is Map<String, dynamic>) return data;
        if (data is Map) return Map<String, dynamic>.from(data);
        throw const TmdbException('TMDB 返回了无法解析的数据');
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (status == 429 && attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          continue;
        }
        throw _mapError(e);
      }
    }
    throw const TmdbException('TMDB 请求失败，请稍后重试');
  }

  TmdbException _mapError(DioException e) {
    final status = e.response?.statusCode;
    if (status == 401) {
      return TmdbException('TMDB API Key 无效或未授权，请在设置中检查', statusCode: 401);
    }
    if (status == 404) {
      return const TmdbException('TMDB 未找到对应条目', statusCode: 404);
    }
    if (status != null) {
      return TmdbException('TMDB 请求失败（HTTP $status）', statusCode: status);
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const TmdbException('连接 TMDB 超时，请检查网络或自定义接口域名');
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
      case DioExceptionType.badCertificate:
        return const TmdbException('无法连接 TMDB 服务，请检查网络或自定义接口域名');
      case DioExceptionType.cancel:
        return const TmdbException('TMDB 请求已取消');
      case DioExceptionType.badResponse:
        return TmdbException('TMDB 请求失败（HTTP ${status ?? '未知'}）', statusCode: status);
    }
  }

  Future<List<ScrapeCandidate>> search(
    String query, {
    required bool isTv,
    int? year,
    String language = 'zh-CN',
  }) async {
    final data = await _get(
      isTv ? '/search/tv' : '/search/movie',
      {
        'query': query,
        'language': language,
        'include_adult': 'false',
        'page': '1',
        if (year != null)
          isTv ? 'first_air_date_year' : 'year': '$year',
      },
    );
    final raw = data['results'];
    if (raw is! List) return const [];
    final candidates = <ScrapeCandidate>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = (map['id'] as num?)?.toInt();
      if (id == null) continue;
      final title = isTv
          ? (map['name'] as String? ?? map['original_name'] as String? ?? '')
          : (map['title'] as String? ?? map['original_title'] as String? ?? '');
      if (title.trim().isEmpty) continue;
      final originalTitle =
          isTv ? map['original_name'] as String? : map['original_title'] as String?;
      final date =
          isTv ? map['first_air_date'] as String? : map['release_date'] as String?;
      candidates.add(
        ScrapeCandidate(
          id: id,
          title: title,
          originalTitle: originalTitle,
          year: yearFromDate(date),
          popularity: (map['popularity'] as num?)?.toDouble() ?? 0,
          posterPath: map['poster_path'] as String?,
          backdropPath: map['backdrop_path'] as String?,
          voteAverage: (map['vote_average'] as num?)?.toDouble(),
        ),
      );
    }
    return candidates;
  }

  /// 搜索并自动回退：带年份无结果 → 去掉年份；中文无结果 → 英文。
  Future<List<ScrapeCandidate>> searchWithFallback(
    String query, {
    required bool isTv,
    int? year,
  }) async {
    var results = await search(query, isTv: isTv, year: year);
    if (results.isEmpty && year != null) {
      results = await search(query, isTv: isTv);
    }
    if (results.isEmpty) {
      results = await search(query, isTv: isTv, year: year, language: 'en-US');
      if (results.isEmpty && year != null) {
        results = await search(query, isTv: isTv, language: 'en-US');
      }
    }
    return results;
  }

  Future<Map<String, dynamic>> movieDetail(int tmdbId) {
    return _get('/movie/$tmdbId', {
      'language': 'zh-CN',
      'append_to_response': 'credits,images,recommendations',
      'include_image_language': 'zh,en,null',
    });
  }

  Future<Map<String, dynamic>> tvDetail(int tmdbId) {
    return _get('/tv/$tmdbId', {
      'language': 'zh-CN',
      'append_to_response': 'credits,images,recommendations',
      'include_image_language': 'zh,en,null',
    });
  }

  Future<Map<String, dynamic>> tvSeason(int tmdbId, int seasonNumber) {
    return _get('/tv/$tmdbId/season/$seasonNumber', {'language': 'zh-CN'});
  }
}
