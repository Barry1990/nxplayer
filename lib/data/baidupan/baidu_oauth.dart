import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:url_launcher/url_launcher.dart';

import 'baidu_config.dart';
import 'baidu_exceptions.dart';
import 'baidu_token.dart';

/// 百度网盘 OAuth 目录授权流程。
///
/// 采用「应用内本地回环回调 + 系统浏览器授权页」：
/// 1. App 启动本地 HttpServer 监听 redirect_uri（默认 127.0.0.1:18080）
/// 2. 打开系统浏览器跳转百度授权页（show_dir=1，用户可选指定目录或全盘）
/// 3. 百度回调本地地址携带一次性 code，校验 state 后用 code 换 token
class BaiduOAuthService {
  final BaiduConfig config;
  final Dio _dio;
  final Future<bool> Function(Uri url)? _launcher;

  BaiduOAuthService({
    required this.config,
    Dio? dio,
    Future<bool> Function(Uri url)? launcher,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                sendTimeout: const Duration(seconds: 15),
                headers: {'Accept': 'application/json'},
              ),
            ),
        _launcher = launcher;

  Uri buildAuthorizeUri(String state) {
    return Uri.https('pan.baidu.com', '/union/oauth/authorize', {
      'client_id': config.appKey,
      'redirect_uri': config.redirectUri,
      'response_type': 'code',
      'state': state,
      'show_dir': '1',
    });
  }

  static String generateState() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// 发起完整授权流程并返回令牌。
  ///
  /// [onStage] 会回调 `waiting_browser` / `exchanging` 便于 UI 展示进度；
  /// [cancel] 完成后会立即中止等待并关闭本地回调服务。
  Future<BaiduToken> authorize({
    Duration timeout = const Duration(minutes: 5),
    void Function(String stage)? onStage,
    Future<void>? cancel,
  }) async {
    if (!config.isConfigured) {
      throw const BaiduAuthException(
        '尚未配置百度网盘应用凭证（构建时需传入 BAIDU_APP_KEY 与 BAIDU_SECRET_KEY）',
      );
    }
    final redirectUri = Uri.tryParse(config.redirectUri);
    if (redirectUri == null ||
        redirectUri.scheme != 'http' ||
        redirectUri.host.isEmpty) {
      throw const BaiduAuthException('回调地址配置无效，应为本地 http 地址');
    }

    final host = redirectUri.host == 'localhost'
        ? InternetAddress.loopbackIPv4
        : InternetAddress.tryParse(redirectUri.host);
    if (host == null) {
      throw const BaiduAuthException('回调地址主机需为 127.0.0.1 或 localhost');
    }
    final port = redirectUri.hasPort ? redirectUri.port : 80;
    final callbackPath = redirectUri.path.isEmpty ? '/' : redirectUri.path;

    HttpServer server;
    try {
      server = await HttpServer.bind(host, port);
    } on SocketException {
      throw BaiduAuthException('本地回调端口 $port 被占用，请关闭占用该端口的程序后重试');
    }

    final state = generateState();
    final authUri = buildAuthorizeUri(state);
    onStage?.call('waiting_browser');

    try {
      final launched = _launcher != null
          ? await _launcher(authUri)
          : await launchUrl(authUri, mode: LaunchMode.externalApplication);
      if (!launched) {
        throw const BaiduAuthException('无法打开系统浏览器，请检查浏览器是否可用后重试');
      }

      final completer = Completer<Map<String, String>>();
      final sub = server.listen((request) async {
        if (request.uri.path != callbackPath) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final params = request.uri.queryParameters;
        final ok = (params['code'] ?? '').isNotEmpty &&
            (params['errno'] ?? '').isEmpty &&
            params['state'] == state;
        final message = ok
            ? '授权成功，请返回 nxplayer 继续操作，可关闭此页面。'
            : '授权未完成或校验失败，请返回 nxplayer 查看提示。';
        final html = '<!doctype html><html><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1">'
            '<title>nxplayer</title></head><body style="font-family:sans-serif;'
            'padding:32px;text-align:center;background:#0B0D13;color:#fff">'
            '<h2>$message</h2></body></html>';
        request.response
          ..statusCode = ok ? HttpStatus.ok : HttpStatus.badRequest
          ..headers.contentType =
              ContentType('text', 'html', charset: 'utf-8')
          ..write(html);
        await request.response.close();
        if (!completer.isCompleted) {
          completer.complete(params);
        }
      });

      Map<String, String> callback;
      try {
        final callbackFuture = completer.future;
        final signal = cancel == null
            ? callbackFuture
            : Future.any<Map<String, String>>([
                callbackFuture,
                cancel.then<Map<String, String>>(
                  (_) => throw const BaiduAuthException('已取消授权'),
                ),
              ]);
        callback = await signal.timeout(timeout);
      } on TimeoutException {
        throw const BaiduAuthException('等待授权超时，请重新发起授权');
      } finally {
        await sub.cancel();
      }

      final errnoRaw = callback['errno'];
      if (errnoRaw != null && errnoRaw.isNotEmpty) {
        final errno = int.tryParse(errnoRaw) ?? -1;
        final errmsg = callback['errmsg'] ?? '';
        throw BaiduAuthException(
          oauthErrorText(errno, errmsg.isEmpty ? null : errmsg),
        );
      }
      if ((callback['state'] ?? '') != state) {
        throw const BaiduAuthException('授权校验失败（state 不匹配），请重试');
      }
      final code = callback['code'] ?? '';
      if (code.isEmpty) {
        throw const BaiduAuthException('未获取到授权码，请重试');
      }

      onStage?.call('exchanging');
      return await exchangeCode(code: code, state: state);
    } finally {
      await server.close(force: true);
    }
  }

  /// 使用一次性 code 换取 access_token / refresh_token。
  Future<BaiduToken> exchangeCode({
    required String code,
    String? state,
  }) async {
    final body = <String, dynamic>{
      'client_id': config.appKey,
      'client_secret': config.secretKey,
      'code': code,
      'redirect_uri': config.redirectUri,
    };
    if (state != null) body['state'] = state;
    final data = await _oauthPost('/xpan/oauth/code2token', body);
    _throwIfOAuthError(data);
    final token = BaiduToken.fromApi(data, fallbackRedirectUri: config.redirectUri);
    if (token.accessToken.isEmpty || token.refreshToken.isEmpty) {
      throw const BaiduAuthException('授权响应缺少令牌信息，请重试');
    }
    return token;
  }

  /// 刷新 access_token。
  ///
  /// 注意：refresh_token 单次有效，成功后必须覆盖保存；刷新失败后旧 refresh_token
  /// 也可能失效，需要引导用户重新授权。
  Future<BaiduToken> refresh(BaiduToken current) async {
    if (current.refreshToken.isEmpty) {
      throw const BaiduAuthException('百度网盘授权已失效，请重新授权');
    }
    final data = await _oauthPost('/xpan/oauth/refreshtoken', {
      'client_id': config.appKey,
      'client_secret': config.secretKey,
      'refresh_token': current.refreshToken,
    });
    _throwIfOAuthError(data);
    final refreshed = BaiduToken.fromApi(
      data,
      fallbackRedirectUri: config.redirectUri,
      previous: current,
    );
    if (refreshed.accessToken.isEmpty) {
      throw const BaiduAuthException('刷新授权响应异常，请重新授权');
    }
    if (refreshed.refreshToken.isEmpty) {
      throw const BaiduAuthException('刷新授权缺少新的刷新凭证，请重新授权');
    }
    return refreshed;
  }

  Future<Map<String, dynamic>> _oauthPost(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await _dio.post<String>(
        'https://pan.baidu.com$path',
        data: jsonEncode(body),
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.plain,
          headers: {
            'User-Agent': 'pan.baidu.com',
            'Accept': 'application/json',
          },
          validateStatus: (status) =>
              status != null && status >= 200 && status < 600,
        ),
      );
      final raw = response.data ?? '';
      final dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        throw BaiduAuthException('百度网盘返回异常响应（HTTP ${response.statusCode}）');
      }
      if (decoded is Map<String, dynamic>) return decoded;
      throw BaiduAuthException('百度网盘返回异常响应（HTTP ${response.statusCode}）');
    } on DioException catch (e) {
      final raw = e.response?.data;
      if (raw is String && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            _throwIfOAuthError(decoded);
          }
        } on BaiduAuthException {
          rethrow;
        } catch (_) {
          // 忽略解析失败，走通用网络错误
        }
      }
      throw const BaiduAuthException('无法连接百度网盘，请检查网络后重试');
    }
  }

  void _throwIfOAuthError(Map<String, dynamic> data) {
    final errno = (data['errno'] as num?)?.toInt() ?? 0;
    if (errno == 0) return;
    final errmsg = data['errmsg'] as String?;
    throw BaiduAuthException(oauthErrorText(errno, errmsg));
  }

  static String oauthErrorText(int errno, String? errmsg) {
    switch (errno) {
      case 20025:
        return '授权参数缺失，请检查应用配置';
      case 20030:
        return '回调地址与应用后台配置不一致，请检查 redirect_uri';
      case 20031:
        return '应用权限配置无效，请检查开放平台权限申请';
      case 20034:
      case 20036:
        return '授权码无效或已过期，请重新授权';
      case 20037:
      case 20040:
        return '百度网盘授权已失效，请重新授权';
      case 20038:
        return '应用凭证校验失败，请检查 AppKey / SecretKey';
      case 20039:
        return '授权凭证与应用不匹配，请重新授权';
      case 20033:
        return '百度网盘服务繁忙，请稍后重试';
      default:
        final detail =
            (errmsg != null && errmsg.trim().isNotEmpty) ? '：$errmsg' : '';
        return '百度网盘授权失败（errno $errno）$detail';
    }
  }
}
