import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 应用跨平台自适应形态分级。
enum DeviceFormFactor {
  /// 竖屏手机（width < 720）
  mobilePortrait,

  /// 横屏手机（width >= 720 && height < 520，触控优先）
  mobileLandscape,

  /// 平板 / 桌面（width >= 720 && height >= 520，键鼠/触控）
  tabletDesktop,

  /// Android TV / 10-foot 客厅设备（遥控器 D-Pad 优先）
  tv,
}

/// 纯函数判定形态，方便单元测试直接校验边界。
DeviceFormFactor resolveDeviceFormFactor({
  required Size size,
  required bool isTv,
}) {
  if (isTv) return DeviceFormFactor.tv;
  if (size.width < 720) return DeviceFormFactor.mobilePortrait;
  if (size.height < 520) return DeviceFormFactor.mobileLandscape;
  return DeviceFormFactor.tabletDesktop;
}

/// 设备形态检测与 TV 模式入口（可通过 `--dart-define=TV_MODE=true` 强制预览 TV 模式）。
class DeviceForm {
  DeviceForm._();

  static const _channel = MethodChannel('com.nxplayer.nxplayer/device_info');
  static const bool _forcedTv = bool.fromEnvironment('TV_MODE');

  static bool _isTvPlatform = _forcedTv;

  static bool get isTvPlatform => _isTvPlatform;

  @visibleForTesting
  static void setTvPlatformForTesting(bool value) {
    _isTvPlatform = value;
  }

  /// 在应用启动时检测当前设备是否为 Android TV。
  static Future<void> init() async {
    if (_forcedTv) {
      _isTvPlatform = true;
      return;
    }
    if (kIsWeb || !Platform.isAndroid) {
      _isTvPlatform = false;
      return;
    }
    try {
      final result = await _channel.invokeMethod<bool>('isTv');
      _isTvPlatform = result ?? false;
    } catch (_) {
      _isTvPlatform = false;
    }
  }
}

extension DeviceFormBuildContext on BuildContext {
  DeviceFormFactor get formFactor => resolveDeviceFormFactor(
        size: MediaQuery.sizeOf(this),
        isTv: DeviceForm.isTvPlatform,
      );

  bool get isTv => formFactor == DeviceFormFactor.tv;
  bool get isMobilePortrait => formFactor == DeviceFormFactor.mobilePortrait;
  bool get isMobileLandscape => formFactor == DeviceFormFactor.mobileLandscape;
  bool get isTabletOrDesktop => formFactor == DeviceFormFactor.tabletDesktop;

  /// TV 10-foot 过扫描安全边距（Android TV 推荐 48x27dp）。
  EdgeInsets get tvOverscanPadding =>
      isTv ? const EdgeInsets.symmetric(horizontal: 48, vertical: 27) : EdgeInsets.zero;
}
