import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/theme/device_form.dart';

void main() {
  group('resolveDeviceFormFactor', () {
    test('TV 平台优先返回 tv 形态', () {
      expect(
        resolveDeviceFormFactor(size: const Size(1280, 720), isTv: true),
        DeviceFormFactor.tv,
      );
      expect(
        resolveDeviceFormFactor(size: const Size(400, 800), isTv: true),
        DeviceFormFactor.tv,
      );
    });

    test('准确区分手机竖屏、手机横屏与平板桌面', () {
      expect(
        resolveDeviceFormFactor(size: const Size(412, 915), isTv: false),
        DeviceFormFactor.mobilePortrait,
      );
      expect(
        resolveDeviceFormFactor(size: const Size(915, 412), isTv: false),
        DeviceFormFactor.mobileLandscape,
      );
      expect(
        resolveDeviceFormFactor(size: const Size(1024, 768), isTv: false),
        DeviceFormFactor.tabletDesktop,
      );
    });
  });
}
