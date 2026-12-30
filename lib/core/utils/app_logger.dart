import 'package:flutter/foundation.dart';

/// 日志级别（Release 下仅输出 info 及以上到控制台，并始终执行脱敏）。
enum AppLogLevel {
  debug('D'),
  info('I'),
  warn('W'),
  error('E');

  const AppLogLevel(this.shortLabel);

  final String shortLabel;
}

class AppLogEntry {
  final DateTime timestamp;
  final AppLogLevel level;
  final String tag;
  final String message;
  final String? error;

  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
  });

  String format() {
    final t = timestamp.toIso8601String();
    final errPart = error != null && error!.isNotEmpty ? ' | $error' : '';
    return '[$t][${level.shortLabel}][$tag] $message$errPart';
  }
}

/// 统一分级日志工具：
/// - 环形缓冲保留最近 [_maxEntries] 条记录，供诊断导出；
/// - 自动脱敏 token / dlink / api_key / sign 等敏感信息；
/// - 预留 [onError] 钩子，便于后续接入 Sentry / Crashlytics。
class AppLogger {
  AppLogger._();

  static const int _maxEntries = 300;
  static final List<AppLogEntry> _buffer = <AppLogEntry>[];

  /// 可选的错误上报回调（如 Sentry / Crashlytics）。
  static void Function(AppLogEntry entry, Object? error, StackTrace? stackTrace)?
      onError;

  static final RegExp _sensitiveQueryOrPair = RegExp(
    r'((?:access_token|refresh_token|api_key|client_secret|secret_key|sign|dlink|token)\s*[=:]\s*)([^&\s,;"]+)',
    caseSensitive: false,
  );
  static final RegExp _bearerHeader = RegExp(
    r'(Bearer\s+)([A-Za-z0-9\-._~+/]+=*)',
    caseSensitive: false,
  );

  /// 脱敏敏感字段，防止凭据或下载直链进入日志与诊断报告。
  static String redact(String input) {
    if (input.isEmpty) return input;
    return input
        .replaceAllMapped(_bearerHeader, (m) => '${m.group(1)}***')
        .replaceAllMapped(_sensitiveQueryOrPair, (m) => '${m.group(1)}***');
  }

  static List<AppLogEntry> get entries => List.unmodifiable(_buffer);

  static void clear() => _buffer.clear();

  static String exportText({String? header}) {
    final buf = StringBuffer();
    if (header != null && header.isNotEmpty) {
      buf.writeln(header);
      buf.writeln('---');
    }
    if (_buffer.isEmpty) {
      buf.writeln('(暂无日志)');
      return buf.toString();
    }
    for (final entry in _buffer) {
      buf.writeln(entry.format());
    }
    return buf.toString();
  }

  static void d(String tag, String message) =>
      _log(AppLogLevel.debug, tag, message);

  static void i(String tag, String message) =>
      _log(AppLogLevel.info, tag, message);

  static void w(String tag, String message, [Object? error]) =>
      _log(AppLogLevel.warn, tag, message, error: error);

  static void e(
    String tag,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) =>
      _log(
        AppLogLevel.error,
        tag,
        message,
        error: error,
        stackTrace: stackTrace,
      );

  static void _log(
    AppLogLevel level,
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final safeMessage = redact(message);
    final safeError = error != null ? redact(error.toString()) : null;
    final entry = AppLogEntry(
      timestamp: DateTime.now(),
      level: level,
      tag: tag,
      message: safeMessage,
      error: safeError,
    );
    _buffer.add(entry);
    if (_buffer.length > _maxEntries) {
      _buffer.removeRange(0, _buffer.length - _maxEntries);
    }

    if (!kReleaseMode || level.index >= AppLogLevel.info.index) {
      final line = entry.format();
      if (stackTrace != null && !kReleaseMode) {
        debugPrint('$line\n${redact(stackTrace.toString())}');
      } else {
        debugPrint(line);
      }
    }

    if (level == AppLogLevel.error) {
      onError?.call(entry, error, stackTrace);
    }
  }
}
