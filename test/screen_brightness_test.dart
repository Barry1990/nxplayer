import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/utils/screen_brightness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.nxplayer.nxplayer/screen_brightness');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('ScreenBrightness 正常转发 get / set（钳制范围） / reset', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'get') return 0.72;
      return null;
    });

    expect(await ScreenBrightness.get(), closeTo(0.72, 0.001));
    await ScreenBrightness.set(2.0);
    await ScreenBrightness.set(0.0);
    await ScreenBrightness.reset();

    expect(calls[1].method, 'set');
    expect((calls[1].arguments as Map)['value'], 1.0);
    expect((calls[2].arguments as Map)['value'], 0.01);
    expect(calls[3].method, 'reset');
  });

  test('平台不支持时不抛异常', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });

    expect(await ScreenBrightness.get(), isNull);
    await ScreenBrightness.set(0.5);
    await ScreenBrightness.reset();
  });
}
