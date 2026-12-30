import 'package:flutter/services.dart';

/// 轻量窗口屏幕亮度控制（Android 原生 MethodChannel，其余平台优雅降级）。
class ScreenBrightness {
  ScreenBrightness._();

  static const _channel =
      MethodChannel('com.nxplayer.nxplayer/screen_brightness');

  /// 读取当前窗口亮度覆盖值（0.0~1.0），未设置或不支持时返回 null。
  static Future<double?> get() async {
    try {
      final value = await _channel.invokeMethod<double>('get');
      return value?.clamp(0.0, 1.0);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 设置当前窗口亮度（0.01~1.0），不影响系统全局亮度设置。
  static Future<void> set(double value) async {
    try {
      await _channel.invokeMethod<void>(
        'set',
        {'value': value.clamp(0.01, 1.0)},
      );
    } on PlatformException {
      // 忽略不支持场景
    } on MissingPluginException {
      // 忽略不支持平台
    }
  }

  /// 恢复系统默认亮度控制。
  static Future<void> reset() async {
    try {
      await _channel.invokeMethod<void>('reset');
    } on PlatformException {
      // 忽略不支持场景
    } on MissingPluginException {
      // 忽略不支持平台
    }
  }
}
